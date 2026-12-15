//
//  BotFaceShape.swift
//  Conduit
//
//  The shape bot faces, profile pictures and group room icons are drawn in,
//  picked in Settings > Appearance > Avatar shape. A person's own picture
//  stays round (BotAvatarView's `round`).
//

import SwiftUI

/// The outline of every bot face and group room icon, picked in Settings >
/// Appearance > Face shape: a squircle (the default, corner radius 28.57% of
/// the side, 8 pt on 28 pt, the ratio of the app icon) or a circle.
enum BotFaceStyle: String, CaseIterable, Identifiable, Sendable {
    case squircle, circle

    static let storageKey = "conduit.botFaceStyle"
    /// The look before the user picks one: the squircle (#3915).
    static let defaultStyle = BotFaceStyle.squircle

    var id: String { rawValue }

    /// The corner radius as a share of the side: half the side is a circle.
    var cornerRatio: CGFloat {
        switch self {
        case .squircle: return 0.2857
        case .circle: return 0.5
        }
    }

    var cornerStyle: RoundedCornerStyle { self == .circle ? .circular : .continuous }

    var title: String {
        switch self {
        case .squircle: return AppLocalization.string("Squircle", table: .settings)
        case .circle: return AppLocalization.string("Circle", table: .settings)
        }
    }

    /// The corner radius of a face `side` points wide.
    func cornerRadius(side: CGFloat) -> CGFloat { side * cornerRatio }

    /// The corner radius of a pill holding a face `side` points wide with
    /// `padding` around it, so its corner runs at the face's distance
    /// (concentric): a capsule round a circle, a rounded rectangle round a
    /// squircle, never a corner of the face poking past the pill.
    func concentricRadius(side: CGFloat, padding: CGFloat) -> CGFloat {
        cornerRadius(side: side) + padding
    }
}

/// The picked face shape. Observable, so a view that drew a `BotFaceShape()`
/// draws again when the pick changes, without each view reading a setting.
final class BotFaceStyleSetting: ObservableObject, @unchecked Sendable {
    static let shared = BotFaceStyleSetting()

    private let defaults: UserDefaults

    @Published var style: BotFaceStyle {
        didSet {
            defaults.set(style.rawValue, forKey: BotFaceStyle.storageKey)
            // Picked, here or in the tip: the tip has done its job.
            AvatarShapeTip.learned()
        }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        style = defaults.string(forKey: BotFaceStyle.storageKey).flatMap(BotFaceStyle.init(rawValue:))
            ?? BotFaceStyle.defaultStyle
    }
}

/// The outline of a bot's face, in the picked BotFaceStyle. An
/// InsettableShape so a ring is drawn with `strokeBorder`, inside its frame,
/// where no clipping parent cuts it.
struct BotFaceShape: InsettableShape {
    var style: BotFaceStyle
    var insetAmount: CGFloat = 0
    /// For a ring around a face: how far the frame reaches past the face
    /// on each side (the ring's padding). The corner is the face's plus
    /// this, so the ring stays concentric with the face it holds.
    var ringGap: CGFloat = 0

    /// The picked shape, read where the view draws, so it draws again on a new pick.
    init(ringGap: CGFloat = 0) {
        style = BotFaceStyleSetting.shared.style
        self.ringGap = ringGap
    }

    init(style: BotFaceStyle, ringGap: CGFloat = 0) {
        self.style = style
        self.ringGap = ringGap
    }

    /// The corner is the face's (the frame less ringGap on each side) plus
    /// ringGap, and moves with the inset, so a ring drawn in or around the
    /// face stays concentric with it. An inset past the corner draws square
    /// corners rather than a negative radius; no caller insets that far.
    func path(in rect: CGRect) -> Path {
        let inner = rect.insetBy(dx: insetAmount, dy: insetAmount)
        let faceSide = max(0, min(rect.width, rect.height) - 2 * ringGap)
        let radius = max(0, style.cornerRadius(side: faceSide) + ringGap - insetAmount)
        return RoundedRectangle(cornerRadius: radius, style: style.cornerStyle)
            .path(in: inner)
    }

    func inset(by amount: CGFloat) -> BotFaceShape {
        var shape = self
        shape.insetAmount += amount
        return shape
    }
}

/// The avatar shape's tip under the Chats bar (Eric, 2026-12-05): both
/// shapes side by side, a tap on one switches at once, and Open Appearance
/// goes to where it's kept. Shown once; it goes for good when it's closed,
/// a shape is picked (here or in Settings), or Appearance opens from it.
struct AvatarShapeTip: Identifiable {
    var id: String { "AvatarShapeTip" }

    var title: Text { Text(AppLocalization.string("Pick a shape for avatars", table: .settings)) }

    var message: Text? {
        Text(AppLocalization.string("Bot and profile pictures and group chat icons can be squircles or circles. Tap one to try it.", table: .settings))
    }

    /// The person has picked a shape, or gone to Appearance.
    static func learned() {
        // iOS 16: TipKit unavailable; no tip card is shown.
    }
}

/// AvatarShapeTip's card: a tip with the two shapes to tap and a way to
/// Appearance, which a plain TipView has no room for.



