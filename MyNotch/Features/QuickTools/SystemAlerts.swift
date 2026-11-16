import Defaults
import Foundation
import IOKit.ps
import Network

extension Defaults.Keys {
    /// Drop-down pills for charger in/out, low battery and the network going away and back.
    static let systemAlerts = Key<Bool>("systemAlerts", default: true)
}

/// Watches the charger, battery and network; reports changes worth a glance.
final class SystemAlerts {
    struct Power: Equatable {
        var onCharger: Bool
        var percent: Int
    }

    /// Text and SF Symbol for the pill under the notch.
    var onAlert: ((_ text: String, _ symbol: String, _ badge: String?) -> Void)?

    private var power: Power?
    private var powerSource: CFRunLoopSource?
    private let network = NWPathMonitor()
    private var online: Bool?

    func start() {
        power = Self.readPower()
        let context = Unmanaged.passUnretained(self).toOpaque()
        if let source = IOPSNotificationCreateRunLoopSource({ context in
            guard let context else { return }
            let alerts = Unmanaged<SystemAlerts>.fromOpaque(context).takeUnretainedValue()
            MainActor.assumeIsolated { alerts.powerChanged() }
        }, context)?.takeRetainedValue() {
            powerSource = source
            CFRunLoopAddSource(CFRunLoopGetMain(), source, .defaultMode)
        }
        network.pathUpdateHandler = { [weak self] path in
            let isOnline = path.status == .satisfied
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.networkChanged(isOnline) } }
        }
        network.start(queue: .global(qos: .utility))
    }

    private func powerChanged() {
        guard let now = Self.readPower() else { return }
        defer { power = now }
        guard Defaults[.systemAlerts], let before = power,
              let alert = Self.alert(from: before, to: now) else { return }
        onAlert?(alert.text, alert.symbol, alert.badge)
    }

    private func networkChanged(_ isOnline: Bool) {
        defer { online = isOnline }
        // The first report is the state at launch, not a change.
        guard Defaults[.systemAlerts], let before = online, before != isOnline else { return }
        if isOnline { onAlert?("Đã có mạng lại", "wifi", nil) } else { onAlert?("Mất kết nối mạng", "wifi.slash", "Mất mạng") }
    }

    /// What changed between two readings: charger plugged / unplugged, or the battery crossing 20 % or 10 %.
    nonisolated static func alert(from before: Power, to now: Power) -> (text: String, symbol: String, badge: String?)? {
        if now.onCharger != before.onCharger {
            return now.onCharger ? ("Đang sạc · \(now.percent)%", "bolt.fill", "Cắm sạc")
                                 : ("Đã rút sạc · \(now.percent)%", "battery.75", nil)
        }
        guard !now.onCharger else { return nil }
        for level in [10, 20] where before.percent > level && now.percent <= level {
            return ("Pin còn \(now.percent)%", level == 10 ? "battery.0" : "battery.25", "Pin yếu")
        }
        return nil
    }

    /// The internal battery; nil on a Mac without one.
    nonisolated static func readPower() -> Power? {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return nil }
        for source in list {
            guard let description = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any],
                  description[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
                  let current = description[kIOPSCurrentCapacityKey] as? Int,
                  let max = description[kIOPSMaxCapacityKey] as? Int, max > 0 else { continue }
            return Power(onCharger: description[kIOPSPowerSourceStateKey] as? String == kIOPSACPowerValue,
                         percent: current * 100 / max)
        }
        return nil
    }
}
