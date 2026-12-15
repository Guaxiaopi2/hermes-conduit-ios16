import AVFAudio
import Foundation

// iOS 16 compat: AVAudioApplication (iOS 17) -> AVAudioSession equivalents.
// Existing call sites keep their shape through this same-named shim.

enum CompatAudioApplication {
    enum RecordPermission {
        case undetermined, denied, granted
    }

    static var shared: CompatAudioApplication.Type { CompatAudioApplication.self }

    static var recordPermission: RecordPermission {
        switch AVAudioSession.sharedInstance().recordPermission {
        case .undetermined: return .undetermined
        case .denied: return .denied
        case .granted: return .granted
        @unknown default: return .undetermined
        }
    }

    static func requestRecordPermission() async -> Bool {
        await withCheckedContinuation { continuation in
            AVAudioSession.sharedInstance().requestRecordPermission { granted in
                continuation.resume(returning: granted)
            }
        }
    }

    static var isInputMuted: Bool { AVAudioSession.sharedInstance().isInputAvailable == false }

    static func setInputMuted(_ muted: Bool) throws {
        // iOS 16 has no programmatic input mute; the system mutes it.
    }

    static let inputMuteStateChangeNotification = Notification.Name("ConduitAudioInputMuteChanged")
}
