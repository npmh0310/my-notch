import SwiftUI

/// A connected Bluetooth device and its battery, as `system_profiler` reports it.
nonisolated struct ConnectedDevice: Equatable, Sendable {
    let name: String
    let kind: String?
    /// "80%" for one battery, "T 80% · P 75% · Hộp 50%" for earbuds; nil when the device doesn't report one.
    let battery: String?
    /// The lowest of the device's batteries (the case aside), for the notch wing.
    var percent: Int?

    var symbol: String {
        switch kind {
        case "Headphones", "Headset", "Handsfree": "headphones"
        case "Speaker": "hifispeaker"
        case "Mouse": "computermouse"
        case "Keyboard": "keyboard"
        case "Trackpad": "rectangle.and.hand.point.up.left"
        case "Gamepad": "gamecontroller"
        default: "dot.radiowaves.left.and.right"
        }
    }

    static func read() async -> [ConnectedDevice] {
        guard let result = try? await ShellRunner.run("/usr/sbin/system_profiler", arguments: ["SPBluetoothDataType", "-json"]),
              result.succeeded else { return [] }
        let accessories = await accessoryBatteries()
        // Headsets that report over HFP (most non-Apple ones) only show up in pmset's accessory list.
        return parse(Data(result.stdout.utf8)).map { device in
            guard device.battery == nil, let percent = accessories[device.name] else { return device }
            return ConnectedDevice(name: device.name, kind: device.kind, battery: "\(percent)%", percent: percent)
        }
    }

    /// Accessory batteries by name, from `pmset -g accps` (" -soundcore Space One (id=…)\t90%; discharging …").
    static func accessoryBatteries() async -> [String: Int] {
        guard let result = try? await ShellRunner.run("/usr/bin/pmset", arguments: ["-g", "accps"]) else { return [:] }
        return parseAccessories(result.stdout)
    }

    static func parseAccessories(_ text: String) -> [String: Int] {
        var result: [String: Int] = [:]
        for line in text.split(separator: "\n") {
            guard let match = line.firstMatch(of: /^\s*-(.+?) \(id=\d+\)\s+(\d+)%/),
                  !match.1.hasPrefix("InternalBattery") else { continue }
            result[String(match.1)] = Int(match.2)
        }
        return result
    }

    static func parse(_ json: Data) -> [ConnectedDevice] {
        guard let root = try? JSONSerialization.jsonObject(with: json) as? [String: Any],
              let controllers = root["SPBluetoothDataType"] as? [[String: Any]] else { return [] }
        let labels = [("Main", ""), ("Left", "T "), ("Right", "P "), ("Case", "Hộp ")]
        return controllers.flatMap { ($0["device_connected"] as? [[String: [String: Any]]]) ?? [] }
            .flatMap { $0 }
            .map { name, info in
                let levels = labels.compactMap { key, label in
                    (info["device_batteryLevel\(key)"] as? String).map { label + $0 }
                }
                let percents = ["Main", "Left", "Right"].compactMap { key in
                    (info["device_batteryLevel\(key)"] as? String).flatMap { Int($0.filter(\.isNumber)) }
                }
                return ConnectedDevice(name: name, kind: info["device_minorType"] as? String,
                                       battery: levels.isEmpty ? nil : levels.joined(separator: " · "), percent: percents.min())
            }
            .sorted { $0.name < $1.name }
    }
}

/// Connected Bluetooth devices; AppState refreshes it for the Tools tab and the notch wing.
@Observable
final class ConnectedDevicesStore {
    private(set) var devices: [ConnectedDevice] = []

    /// The device to show beside the notch: the one with the least battery.
    var lowest: ConnectedDevice? { devices.filter { $0.percent != nil }.min { $0.percent! < $1.percent! } }

    func refresh() async { devices = await ConnectedDevice.read() }
}

/// Connected devices with their battery.
struct ConnectedDevicesList: View {
    let store: ConnectedDevicesStore
    private var devices: [ConnectedDevice] { store.devices }

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.xxs) {
            GroupLabel(title: "Thiết bị", count: devices.count).padding(.top, DS.Space.s)
            if devices.isEmpty {
                Text("Không có thiết bị Bluetooth nào").font(DS.Typography.caption).foregroundStyle(.tertiary)
                    .padding(.horizontal, DS.Space.s)
            }
            ForEach(devices, id: \.name) { device in
                HStack(spacing: DS.Space.s) {
                    Image(systemName: device.symbol).font(DS.Typography.caption).foregroundStyle(.secondary).frame(width: 16)
                    Text(device.name).font(DS.Typography.bodyMedium).lineLimit(1)
                    Spacer(minLength: DS.Space.s)
                    Text(device.battery ?? "Đã kết nối").font(DS.Typography.caption.monospacedDigit())
                        .foregroundStyle(.secondary).lineLimit(1)
                }
                .padding(.horizontal, DS.Space.s)
                .frame(height: 30)
            }
        }
    }
}
