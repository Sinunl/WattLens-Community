import Foundation

@main
struct LogicTests {
    static func main() {
        var passed = 0
        func check(_ expr: @autoclosure () -> Bool, _ name: String) {
            if !expr() { fatalError("FAILED: \(name)") }
            passed += 1
        }
        func close(_ value: Double?, _ expected: Double) -> Bool {
            guard let value else { return false }
            return abs(value - expected) < 0.000001
        }
        let now = Date(timeIntervalSince1970: 1797305299)
        let choice: Fields = ["Voltage (mV)": 20000, "Max Current (mA)": 3240]
        let low: Fields = ["Voltage (mV)": 5000, "Max Current (mA)": 2960]
        let pd: Fields = ["PowerSourceName": "USB-PD", "ParentBuiltInPortNumber": 1,
                          "ParentBuiltInPortTypeDescription": "MagSafe 3","WinningPowerSourceOption": choice,
                          "PowerSourceOptions": NSSet(array: [choice, low])]
        let brick: Fields = ["PowerSourceName": "Brick ID", "ParentBuiltInPortNumber": 1,
                             "ParentBuiltInPortTypeDescription": "MagSafe 3",
                             "PowerSourceOptions": [["Voltage (mV)": 5000, "Max Current (mA)": 500]]]
        let live: Fields = ["UpdateTime": 1797305299, "ExternalConnected": true, "IsCharging": true, "FullyCharged": false,
                            "CurrentCapacity": 100, "MaxCapacity": 100, "Voltage": 12652, "InstantAmperage": 432,
                            "PowerTelemetryData": ["BatteryPower": 5478,"SystemPowerIn": 39221,"SystemLoad": 33743],
                            "AdapterDetails": ["AdapterVoltage": 20000, "Current": 3240, "Watts": 65],
                            "BatteryData": ["AppleRawCurrentCapacity": 4696, "AppleRawMaxCapacity":4772, "DesignCapacity":6075, "BatteryPower": 5000]]
        let read = Reading.read(battery: live, ports: [pd,brick], now: now)!
        check(read.measured && read.time == now, "system time")
        check(read.flow == .finishing && read.percent == 100, "100% and still charging")
        check(close(read.battery, 5.478) && !read.calculated, "telemetry wins over V × I")
        check(close(read.input,39.221) && close(read.load,33.743), "input and load remain distinct")
        check(read.capacity == 4696 && read.fullCapacity == 4772 && read.design == 6075, "nested capacity")
        check(read.adapter?.rated == 65 && close(read.adapter?.selected?.watts,64.8), "rating vs negotiated ceiling")
        check(read.adapter?.options.first?.mv == 5000 && read.adapter?.options.count == 2, "unordered CFSet sorted")
        check(read.adapter?.port == "MagSafe 3" && read.adapter?.source == "USB-PD", "active port")
        check(close(read.adapter?.brick.first?.watts,2.5), "brick kept separate")
        let stale: Fields = ["Voltage": 12000, "InstantAmperage": NSNumber(value: UInt64.max - 1499), "ExternalConnected": false,
                             "PowerTelemetryData": ["SystemPowerIn": 45000,"BatteryPower": 18000], "AvgTimeToEmpty":65535,
                             "AdapterDetails":["Watts":65]]
        let unplugged = Reading.read(battery: stale, ports: [pd])!
        check(unplugged.current == -1500 && close(unplugged.battery,-18) && unplugged.calculated, "64 bit unsigned negative current")
        check(unplugged.input == nil && unplugged.adapter == nil && unplugged.minutes == nil, "unplugged stale input and invalid ETA")
        check(unplugged.flow == .discharging, "battery discharge")
        let negative = Reading.read(battery: ["ExternalConnected":true, "IsCharging":false, "PowerTelemetryData":["BatteryPower": NSNumber(value: UInt32.max - 11999)]])!
        check(close(negative.battery,-12) && negative.flow == .assisting, "connected and discharging, unsigned 32")
        let full = Reading.read(battery:["ExternalConnected":true,"FullyCharged":true,"IsCharging":false,"PowerTelemetryData":["BatteryPower":0]])!
        check(full.flow == .full && full.battery == 0, "full battery with zero telemetry")
        let idle = Reading.read(battery:["ExternalConnected":true,"IsCharging":false,"CurrentCapacity":80,"MaxCapacity":100])!
        check(idle.flow == .idle && idle.battery == nil && idle.input == nil, "paused battery with missing power")
        let fallback = Reading.read(battery:[:],status:["Type":"InternalBattery","Power Source State":"Battery Power","Current Capacity":2450,"Max Capacity":4900,"Time to Empty":65])!
        check(fallback.percent == 50 && fallback.minutes == 65 && fallback.flow == .onBattery && fallback.load == nil, "IOPS fallback")
        let usb = Reading.read(battery: ["ExternalConnected":true,"AdapterDetails":["UsbHvcHvcIndex":1,"UsbHvcMenu":[["Index":1,"MaxVoltage":15000,"MaxCurrent":3000]]]])!
        check(usb.adapter?.selected?.watts == 45 && usb.adapter?.options.count == 1 && usb.adapter?.port == nil, "adapter fallback")
        check(Reading.read(battery: [:]) == nil && Reading.read(battery:["BatteryInstalled":false]) == nil, "no internal battery")
        check(signedDecimal(-0.0001) == "0.0" && signedDecimal(-1.25) == "−1.2" && signedDecimal(1.3) == "+1.3", "sign and negative zero")
        let h = History()
        h.record(read,now:now)
        h.record(read,now:now.addingTimeInterval(5))
        check(h.rows.count == 1, "deduplicate timestamp")
        var later = read
        later.time = now.addingTimeInterval(60)
        later.battery = -5.0
        h.record(later,now:later.time)
        h.record(read,now:later.time)
        check(h.rows.count == 2 && h.rows.last?.battery == -5, "new readings and out-of-order input")
        let table = h.csv().components(separatedBy:"\r\n").filter { !$0.isEmpty }
        check(table.count == 3 && table.allSatisfy { $0.components(separatedBy:",").count == 21 }, "CSV column counts")
        check(table[1].contains("5.478,系统遥测,39.221,33.743") && table[2].contains(",-5.000,"), "CSV signed decimal")
        h.record(nil,now:now.addingTimeInterval(86401))
        check(h.rows.count == 1 && h.rows.first?.time == later.time, "24h cutoff")
        print("\(passed) checks passed")
    }
}
