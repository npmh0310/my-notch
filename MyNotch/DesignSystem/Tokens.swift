import Defaults
import SwiftUI

/// Design tokens. Feature views use these instead of hard-coded values,
/// so the whole look can be tuned from this file.
enum DS {
    /// A text size scaled by the "Cỡ chữ" setting (Nhỏ / Vừa / Lớn).
    static func text(_ size: CGFloat) -> CGFloat { size * Defaults[.textSize].scale }

    enum Space {
        static let xxs: CGFloat = 2
        static let xs: CGFloat = 4
        static let s: CGFloat = 8
        static let m: CGFloat = 12
        static let l: CGFloat = 16
        static let xl: CGFloat = 20
    }

    enum Radius {
        static let panel: CGFloat = 18
        static let control: CGFloat = 10
        static let row: CGFloat = 7
    }

    enum Size {
        static let panelWidth: CGFloat = 320
        static let bar: CGFloat = 6
        static let icon: CGFloat = 16
        /// Label column in detail views.
        static let infoLabel: CGFloat = 84
    }


    enum Palette {
        static let accent = Color.accentColor
        static let track = Color.primary.opacity(0.12)
        static let divider = Color.primary.opacity(0.08)
        static let hover = Color.primary.opacity(0.07)
        /// A selected row: brighter, not coloured.
        static let selected = Color.primary.opacity(0.14)
        static let border = Color.white.opacity(0.25)
        static let success = Color(red: 0.30, green: 0.70, blue: 0.56)
        static let warning = Color(red: 0.93, green: 0.62, blue: 0.20)
        static let danger = Color(red: 0.90, green: 0.33, blue: 0.30)
        /// Status dot for something stopped on purpose, not broken.
        static let idle = Color.secondary.opacity(0.5)
    }

    enum Calendar {
        static let selected = Color.white
        static let selectedInk = Color.black
        static let detailWidth: CGFloat = 252
        static var number: Font { Font.system(size: DS.text(17), weight: .semibold).monospacedDigit() }
    }

    enum Brand {
        static let claude = Color(red: 0.78, green: 0.47, blue: 0.34)
        static let codex = Color(red: 0.29, green: 0.66, blue: 0.58)
        static let deepseek = Color(red: 0.30, green: 0.42, blue: 1.0)
        static let antigravity = Color(red: 0.26, green: 0.52, blue: 0.96)
    }

    enum Typography {
        // One scale for every tab: 11 / 12 / 13 / 15 / 24. Figures use tabular digits in the
        // text face; monospace is kept for commands and paths (monoSmall).
        static var title: Font { Font.system(size: DS.text(15), weight: .semibold) }
        static var body: Font { Font.system(size: DS.text(13)) }
        static var bodyMedium: Font { Font.system(size: DS.text(13), weight: .medium) }
        static var caption: Font { Font.system(size: DS.text(12)) }
        static var tab: Font { Font.system(size: DS.text(12), weight: .medium) }
        static var badge: Font { Font.system(size: DS.text(11), weight: .medium) }
        static var mono: Font { Font.system(size: DS.text(13), weight: .medium).monospacedDigit() }
        static var monoSmall: Font { Font.system(size: DS.text(12), design: .monospaced) }
        static var calendarDay: Font { Font.system(size: DS.text(40), weight: .light).monospacedDigit() }
        static var display: Font { Font.system(size: DS.text(24), weight: .semibold).monospacedDigit() }
    }
}
