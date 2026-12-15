//
//  LocationBackgroundMonitor.swift
//  Conduit
//
//  The low-power signals behind "in the background" (Always permission):
//  saved places as CLMonitor circular conditions (prompt arrive and leave),
//  visits, and significant moves (only above Places precision). All three
//  relaunch Conduit in the background without the `location` background
//  mode, so they are set up at launch, not in a scene, under an Always
//  CLServiceSession taken again at each launch (issue 4595). Also the APNs token
//  for the agent's on-demand locate (the Location Push extension), and the
//  movement check while a voice call runs (When In Use is enough there:
//  the call keeps Conduit running).
//

import CoreLocation
import CryptoKit
import Foundation
import OSLog

@MainActor
final class LocationBackgroundMonitor: NSObject, CLLocationManagerDelegate {
    /// Letters and digits only: CoreLocation aborts the app on any other
    /// character ("Monitor name is not valid").
    nonisolated static let monitorName = "conduitSavedPlaces"
    /// What the monitor was last given, so a launch doesn't re-add all.
    static let monitoredDigestKey = "conduit.location.monitoredPlaces.v1"
    static let callMoveDistance: CLLocationDistance = 200

    private let manager = CLLocationManager()
    private var callManager: CLLocationManager?
    /// iOS 16: region monitoring on a CLLocationManager instead of CLMonitor (iOS 17).
    private var regionsManager: CLLocationManager?
    private var monitoredRegionIDs: Set<String> = []
    /// Held while background sharing is on with Always: since iOS 18 Always
    /// only takes effect under an explicit session, and without one CLMonitor
    /// holds the saved places' (and walking past's) events until Conduit is
    /// next in use, dated then (issue 4595). A session can only be started in
    /// the foreground, but one taken again within seconds of a relaunch takes
    /// over the last one's, so `configure` takes it before anything awaits.
    /// iOS 16: no CLServiceSession; kept as a placeholder for the calls above.
    private var serviceSession: AnyObject?
    private var eventsTask: Task<Void, Never>?
    private var configuring: Task<Void, Never>?
    private var visitsOn = false
    private var significantOn = false
    private var pushesOn = false
    /// Whether this launch has said if there's a location push token: the
    /// first configure always does, even with pushes off (notifier #287).
    private var pushesReported = false

    /// A saved place's state: inside or not, and when.
    var placeStateChanged: ((_ placeID: String, _ inside: Bool, _ at: Date) -> Void)?
    var visited: ((CLVisit) -> Void)?
    var movedSignificantly: ((CLLocation) -> Void)?
    var movedDuringCall: ((CLLocation) -> Void)?
    var locationPushToken: ((String?) -> Void)?

    override init() {
        super.init()
        manager.delegate = self
    }

    /// Starts or stops each signal for what the user chose. Runs at every
    /// launch while background sharing is on.
    func configure(settings: LocationSharingSettings, places: [LocationSavedPlace], bound: Bool) {
        holdServiceSession(Self.wantsAlways(bound: bound, background: settings.background,
                                            status: manager.authorizationStatus))
        let previous = configuring
        configuring = Task { @MainActor [weak self] in
            await previous?.value
            await self?.apply(settings: settings, places: places, bound: bound)
        }
    }

    /// Whether the background signals run, and so the Always session is held.
    nonisolated static func wantsAlways(bound: Bool, background: Bool, status: CLAuthorizationStatus) -> Bool {
        bound && background && status == .authorizedAlways
    }

    private func holdServiceSession(_ wanted: Bool) {
        // iOS 16: an Always grant needs no explicit session.
        serviceSession = nil
    }

    private func apply(settings: LocationSharingSettings, places: [LocationSavedPlace], bound: Bool) async {
        let on = Self.wantsAlways(bound: bound, background: settings.background, status: manager.authorizationStatus)
        let approximate = manager.accuracyAuthorization == .reducedAccuracy

        if on, !visitsOn {
            manager.startMonitoringVisits()
            visitsOn = true
        } else if !on, visitsOn {
            manager.stopMonitoringVisits()
            visitsOn = false
        }
        // At Places only, the saved places say all there is to say.
        let wantsSignificant = on && settings.backgroundPrecision != .places
        if wantsSignificant, !significantOn {
            manager.startMonitoringSignificantLocationChanges()
            significantOn = true
        } else if !wantsSignificant, significantOn {
            manager.stopMonitoringSignificantLocationChanges()
            significantOn = false
        }
        // Geofences need precise location.
        await syncPlaces(on && !approximate ? places : [])
        setLocationPushes(on)
    }

    // MARK: Saved places

    private func syncPlaces(_ places: [LocationSavedPlace]) async {
        // Only a hash goes in UserDefaults (which is backed up): the saved
        // places' coordinates stay in the backup-excluded config.json.
        let digest = Self.monitoredDigest(places)
        if places.isEmpty, regionsManager == nil, UserDefaults.standard.string(forKey: Self.monitoredDigestKey) == nil { return }
        let manager = regionsMonitor()
        if UserDefaults.standard.string(forKey: Self.monitoredDigestKey) != digest {
            for region in manager.monitoredRegions where region.identifier.hasPrefix("conduit.place.") {
                manager.stopMonitoring(for: region)
            }
            monitoredRegionIDs.removeAll()
            for place in places.prefix(LocationSavedPlace.maxCount) {
                let region = CLCircularRegion(center: place.coordinate, radius: place.radius, identifier: "conduit.place.\(place.id)")
                region.notifyOnEntry = true
                region.notifyOnExit = true
                manager.startMonitoring(for: region)
                monitoredRegionIDs.insert(region.identifier)
            }
            if places.isEmpty {
                UserDefaults.standard.removeObject(forKey: Self.monitoredDigestKey)
            } else {
                UserDefaults.standard.set(digest, forKey: Self.monitoredDigestKey)
            }
        }
    }

    /// SHA-256 of what the monitor watches, to tell when it changed.
    nonisolated static func monitoredDigest(_ places: [LocationSavedPlace]) -> String {
        let plain = places.prefix(LocationSavedPlace.maxCount)
            .map { "\($0.id)@\($0.latitude),\($0.longitude),\($0.radius)" }
            .joined(separator: ";")
        return SHA256.hash(data: Data(plain.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    /// The region-monitoring manager, made once and reused (iOS 16).
    private func regionsMonitor() -> CLLocationManager {
        if let regionsManager { return regionsManager }
        let created = CLLocationManager()
        created.delegate = self
        regionsManager = created
        return created
    }

    /// A saved place's region entered or left (CLLocationManagerDelegate).
    private func handleRegion(_ region: CLRegion, inside: Bool, at date: Date) {
        guard region.identifier.hasPrefix("conduit.place.") else { return }
        let placeID = String(region.identifier.dropFirst("conduit.place.".count))
        placeStateChanged?(placeID, inside, date)
    }

    // MARK: On-demand locate

    private func setLocationPushes(_ on: Bool) {
        guard on != pushesOn || !pushesReported else { return }
        pushesReported = true
        pushesOn = on
        if on {
            manager.startMonitoringLocationPushes { [weak self] token, error in
                let hex = token.map { $0.map { String(format: "%02x", $0) }.joined() }
                let failed = hex == nil && error != nil
                if let error {
                    LocationSyncEngine.log.info("Location pushes unavailable: \(LogRedaction.message(error), privacy: .public)")
                }
                Task { @MainActor in
                    guard let self, self.pushesOn else { return }
                    // A failed fetch says nothing about the token: keep the
                    // relay's and ask again at the next configure (#287).
                    guard !failed else {
                        self.pushesReported = false
                        return
                    }
                    self.locationPushToken?(hex)
                }
            }
        } else {
            manager.stopMonitoringLocationPushes()
            locationPushToken?(nil)
        }
    }

    // MARK: Calls

    /// Watches for a move of more than 200 m while a voice call runs.
    func startCallUpdates() {
        guard callManager == nil else { return }
        let status = manager.authorizationStatus
        guard status == .authorizedWhenInUse || status == .authorizedAlways else { return }
        let callManager = CLLocationManager()
        callManager.delegate = self
        callManager.desiredAccuracy = kCLLocationAccuracyHundredMeters
        callManager.distanceFilter = Self.callMoveDistance
        // A pause wouldn't resume on its own; the call ends the updates.
        callManager.pausesLocationUpdatesAutomatically = false
        callManager.startUpdatingLocation()
        self.callManager = callManager
    }

    func stopCallUpdates() {
        callManager?.stopUpdatingLocation()
        callManager?.delegate = nil
        callManager = nil
    }

    // MARK: Delegate

    nonisolated func locationManager(_ manager: CLLocationManager, didVisit visit: CLVisit) {
        Task { @MainActor in self.visited?(visit) }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let location = locations.last else { return }
        Task { @MainActor in
            if manager === self.callManager {
                self.movedDuringCall?(location)
            } else if manager === self.manager {
                self.movedSignificantly?(location)
            }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {}

    // MARK: - Region events (iOS 16 region monitoring)

    nonisolated func locationManager(_ manager: CLLocationManager, didEnterRegion region: CLRegion) {
        let date = Date()
        Task { @MainActor [weak self] in self?.handleRegion(region, inside: true, at: date) }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didExitRegion region: CLRegion) {
        let date = Date()
        Task { @MainActor [weak self] in self?.handleRegion(region, inside: false, at: date) }
    }
}
