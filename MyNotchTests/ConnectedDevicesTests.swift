import Foundation
import Testing
@testable import MyNotch

struct ConnectedDevicesTests {
    @Test func readsBatteryOfConnectedDevicesOnly() {
        let json = """
        {"SPBluetoothDataType":[{
          "device_connected":[
            {"AirPods":{"device_minorType":"Headphones","device_batteryLevelLeft":"80%","device_batteryLevelRight":"75%","device_batteryLevelCase":"50%"}},
            {"Magic Mouse":{"device_minorType":"Mouse","device_batteryLevelMain":"42%"}},
            {"Speaker":{"device_minorType":"Speaker"}}
          ],
          "device_not_connected":[{"Old":{"device_batteryLevelMain":"10%"}}]
        }]}
        """
        let devices = ConnectedDevice.parse(Data(json.utf8))
        #expect(devices.map(\.name) == ["AirPods", "Magic Mouse", "Speaker"])
        #expect(devices.map(\.battery) == ["T 80% · P 75% · Hộp 50%", "42%", nil])
        #expect(devices[1].symbol == "computermouse")
    }

    @Test func readsAccessoryBatteriesFromPmset() {
        let text = "Now drawing from 'AC Power'\n -InternalBattery-0 (id=22741091)\t94%; charging; 0:22 remaining present: true\n -soundcore Space One (id=26022809)\t90%; discharging present: true\n"
        #expect(ConnectedDevice.parseAccessories(text) == ["soundcore Space One": 90])
    }
}
