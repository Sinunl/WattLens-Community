import Foundation

typealias Fields = [String: Any]

private extension Dictionary where Key == String, Value == Any {
    func number(_ key: String) -> Int? { (self[key] as? NSNumber)?.intValue }
    func flag(_ key: String) -> Bool? { (self[key] as? NSNumber)?.boolValue }
    func sub(_ key: String) -> Fields { self[key] as? Fields ?? [:] }
    func list(_ key: String) -> [Fields] {
        // IORegistry can expose an unordered CFSet even where ioreg -a shows an array.
        if let set = self[key] as? NSSet { return set.allObjects.compactMap { $0 as? Fields } }
        return self[key] as? [Fields] ?? []
    }
    func positive(_ key: String) -> Int? { number(key).flatMap { $0 > 0 ? $0 : nil } }
    // Some drivers expose a negative signed value as an unsigned 32- or 64-bit integer.
    func signed(_ key: String, limit: Int) -> Int? {
        guard let raw = number(key) else { return nil }
        let n = (2147483648...4294967295).contains(raw) ? Int(Int32(truncatingIfNeeded: raw)) : raw
        return (-limit...limit).contains(n) ? n : nil
    }
}

func decimal(_ n: Double, places: Int = 1) -> String {
    String(format: "%.*f", locale: Locale(identifier: "en_US_POSIX"), places, n)
}

func signedDecimal(_ n: Double, places: Int = 1) -> String {
    let v = decimal(abs(n), places: places)
    guard (Double(v) ?? 0) != 0 else { return v }
    return (n > 0 ? "+" : "−") + v
}

struct PowerOption: Codable, Equatable {
    let mv: Int
    let ma: Int
    var volts: String { mv % 1000 == 0 ? String(mv / 1000) : decimal(Double(mv) / 1000, places: 2) }
    var amps: String { decimal(Double(ma) / 1000, places: ma % 10 == 0 ? 2 : 3) }
    var watts: Double { Double(mv) * Double(ma) / 1_000_000 }
    var label: String { "\(volts) V × \(amps) A" }

    init?(_ mv: Int?, _ ma: Int?) {
        guard let mv, let ma, (1...60000).contains(mv), (1...20000).contains(ma) else { return nil }
        self.mv = mv
        self.ma = ma
    }
    init?(source: Fields) {
        self.init(source.positive("Voltage (mV)"), source.positive("Max Current (mA)"))
    }
}

struct Adapter: Codable, Equatable {
    var port: String?
    var source: String?
    var rated: Int?
    var selected: PowerOption?
    var options: [PowerOption] = []
    var brick: [PowerOption] = []

    init(_ b: Fields, _ ports: [Fields]) {
        var info = b.sub("AdapterDetails")
        if info.isEmpty {
            let all = b.list("AppleRawAdapterDetails")
            if let i = b.number("BestAdapterIndex"), all.indices.contains(i) { info = all[i] }
            else if all.count == 1 { info = all[0] }
        }
        rated = info.positive("Watts").flatMap { $0 <= 500 ? $0 : nil }
        selected = PowerOption(info.positive("AdapterVoltage"), info.positive("Current"))
        let winners = ports.filter { PowerOption(source: $0.sub("WinningPowerSourceOption")) != nil }
        let candidates = winners.count < 2 ? winners : winners.filter { PowerOption(source: $0.sub("WinningPowerSourceOption")) == selected }
        if candidates.count == 1, let winner = candidates.first {
            let offer = PowerOption(source: winner.sub("WinningPowerSourceOption"))
            // A port and the battery may be refreshed at different times during a cable change.
            if selected == nil || offer?.mv == selected?.mv {
                let type = winner["ParentBuiltInPortTypeDescription"] as? String ?? winner["ParentPortTypeDescription"] as? String
                let index = winner.positive("ParentBuiltInPortNumber") ?? winner.positive("ParentPortNumber")
                port = type.map { t in t == "USB-C" ? (index.map { "\(t) #\($0)" } ?? t) : t }
                source = winner["PowerSourceName"] as? String
                selected = selected ?? offer
                options = winner.list("PowerSourceOptions").compactMap(PowerOption.init(source:))
                if let type, let index, source != "Brick ID" {
                    brick = ports.filter {
                        ($0["PowerSourceName"] as? String) == "Brick ID" &&
                        ($0["ParentBuiltInPortTypeDescription"] as? String) == type &&
                        $0.number("ParentBuiltInPortNumber") == index
                    }.flatMap { $0.list("PowerSourceOptions").compactMap(PowerOption.init(source:)) }
                }
            }
        }
        if options.isEmpty {
            let menu = info.list("UsbHvcMenu")
            options = menu.compactMap { PowerOption($0.positive("MaxVoltage"), $0.positive("MaxCurrent")) }
            if let i = info.number("UsbHvcHvcIndex"), let item = menu.first(where: { $0.number("Index") == i }), selected == nil {
                selected = PowerOption(item.positive("MaxVoltage"), item.positive("MaxCurrent"))
            }
        }
        options.sort { ($0.mv, $0.ma) < ($1.mv, $1.ma) }
    }
}

enum Flow: String, Codable {
    case charging = "正在充电"
    case finishing = "收尾充电"
    case discharging = "正在放电"
    case assisting = "接电放电"
    case full = "已充满"
    case idle = "已接电，未充电"
    case onBattery = "电池供电"
    case unknown = "状态未知"
    var chargingNow: Bool { self == .charging || self == .finishing }
    var losing: Bool { self == .discharging || self == .assisting }
}

// A linear transition through 0 W has two triangles of different duration.
// Integrate each direction separately, retaining the signed trapezoid as their difference.
struct BatteryEnergy {
    let incoming:Double, outgoing:Double
    init(_ a:Double,_ b:Double,seconds:Double) {
        let hi=max(a,b),lo=min(a,b)
        if lo<0 && hi>0 {
            let scale=seconds/7200/(hi-lo)
            incoming=hi*hi*scale
            outgoing=lo*lo*scale
        } else {
            let net=(a+b)*seconds/7200
            incoming=max(0,net);outgoing=max(0,-net)
        }
    }
}

struct Reading: Codable {
    var time: Date
    var measured: Bool
    var external: Bool?
    var percent: Int?
    var flow: Flow
    var battery: Double?
    var input: Double?
    var load: Double?
    var calculated = false
    var voltage: Int?
    var current: Int?
    var cycles: Int?
    var capacity: Int?
    var fullCapacity: Int?
    var design: Int?
    var minutes: Int?
    var adapter: Adapter?
    var livePower: String?
    var inputVolts: Double?
    var inputAmps: Double?
    var temperature: Double?
    var heat: [String:Double]?
    var heatSensors: [String:Double]?
    var thermalPressure: String?
    var smcLoad: Bool?
    var smcInput: Bool?
    var cellsMV:[Int]?
    var gaugeAt: Date?
    var gapBefore: Bool?
    var suspectGPU:Double?
    var systemOnly:Bool?
    // Presentation only. Preserve the raw sample for diagnostics and export.
    var displayedInput:Double? {external == false ? nil : input}
    var cpuTemperature:Double? {[heat?["performance"],heat?["efficiency"]].compactMap{$0}.max()}
    var fastSample:Bool {livePower != nil || systemOnly==true}
    var maxInterval:Double {fastSample ? 7:150}
    func continuous(after r:Reading)->Bool {
        let dt=time.timeIntervalSince(r.time)
        return dt>0 && dt<=min(maxInterval,r.maxInterval) && gapBefore != true
    }
    // Keep instantaneous numbers intact. Ignore tiny reversals only when
    // segmenting an attached battery, not for the raw graph or CSV.
    var segmentFlow:Flow {
        guard external==true,let power=battery,abs(power)<0.30 else {return flow}
        return flow == .full ? .full:.idle
    }
    var batterySource: String {
        livePower ?? (battery == nil ? "" : calculated ? "电压乘电流" : "系统遥测")
    }
    var capacityRatio: Double? {
        guard let fullCapacity, let design, fullCapacity > 0, design > 0 else { return nil }
        return 100 * Double(fullCapacity)/Double(design)
    }

    static func read(battery b: Fields, status s: Fields = [:], ports: [Fields] = [], now: Date = Date()) -> Reading? {
        guard !b.isEmpty || !s.isEmpty, b.flag("BatteryInstalled") != false, s.flag("Is Present") != false else { return nil }
        let data = b.sub("BatteryData")
        let telemetry = b.sub("PowerTelemetryData")
        var time = now
        var measured = false
        if let t = b.positive("UpdateTime") {
            let sample = Date(timeIntervalSince1970: TimeInterval(t))
            if (-5...604800).contains(now.timeIntervalSince(sample)) {
                time = sample
                measured = true
            }
        }
        let state = s["Power Source State"] as? String
        let external = b.flag("ExternalConnected") ?? (state == "AC Power" ? true : state == "Battery Power" ? false : nil)
        let charging = s.flag("Is Charging") ?? b.flag("IsCharging")
        let full = b.flag("FullyCharged") ?? s.flag("Is Charged") ?? data.flag("FullyCharged")
        func level(_ d: Fields, _ cur: String, _ max: String) -> Int? {
            guard let a = d.number(cur), a >= 0, let m = d.positive(max), a <= m else { return nil }
            return Int((100 * Double(a) / Double(m)).rounded())
        }
        let percent = level(s, "Current Capacity", "Max Capacity") ?? level(b, "CurrentCapacity", "MaxCapacity") ?? level(data, "CurrentCapacity", "MaxCapacity")
        let voltage = (b.positive("Voltage") ?? b.positive("AppleRawBatteryVoltage")).flatMap { $0 < 60000 ? $0 : nil }
        let current = b.signed("InstantAmperage", limit: 50000) ?? b.signed("Amperage", limit: 50000) ?? s.signed("Current", limit: 50000)
        func power(_ key: String) -> Double? {
            telemetry.signed(key, limit: 500000).map { Double($0) / 1000 }
        }
        let input = external == false ? nil : power("SystemPowerIn").flatMap { $0 >= 0 ? $0 : nil }
        let load = power("SystemLoad").flatMap { $0 >= 0 ? $0 : nil }
        var battery = power("BatteryPower") ?? data.signed("BatteryPower", limit: 500000).map { Double($0) / 1000 }
        var calculated = false
        if let current, let voltage {
            let watts = Double(current) * Double(voltage) / 1_000_000
            // Some machines only report a magnitude. Do not turn discharge into charging.
            if battery == nil || (abs(watts) > 0.15 && (battery ?? 0) * watts <= 0) {
                battery = watts
                calculated = true
            }
        }
        if external == false, let watts = battery, watts > 0 { battery = nil }
        let flow: Flow
        if let watts = battery, watts <= -0.05 {
            flow = external == true ? .assisting : .discharging
        } else if external == false {
            flow = .onBattery
        } else if charging == true || (battery ?? 0) >= 0.05 {
            flow = s.flag("Is Finishing Charge") == true || percent == 100 ? .finishing : .charging
        } else if full == true && external == true {
            flow = .full
        } else if external == true, charging == false || battery != nil {
            flow = .idle
        } else { flow = .unknown }
        func duration(_ n: Int?) -> Int? { n.flatMap { (1...10080).contains($0) ? $0 : nil } }
        var minutes: Int?
        if flow.chargingNow {
            minutes = duration(s.positive("Time to Full Charge")) ?? duration(b.positive("AvgTimeToFull"))
        } else if external == false {
            minutes = duration(s.positive("Time to Empty")) ?? duration(b.positive("AvgTimeToEmpty"))
        }
        let cells = (data["CellVoltage"] ?? b["CellVoltage"] ?? data["CellVoltages"] ?? b["CellVoltages"]) as? [Int]
        let validCells=cells.flatMap { list -> [Int]? in
            let live=list.filter{$0 != 0}
            guard (2...12).contains(live.count),live.allSatisfy({(1800...4900).contains($0)}) else {return nil}
            return live
        }
        return Reading(time: time, measured: measured, external: external, percent: percent, flow: flow, battery: battery, input: input, load: load, calculated: calculated, voltage: voltage, current: current,
                       cycles: b.number("CycleCount").flatMap { (0...50000).contains($0) ? $0 : nil },
                       capacity: data.number("AppleRawCurrentCapacity") ?? b.number("AppleRawCurrentCapacity") ?? data.number("RemainingCapacity"),
                       fullCapacity: data.positive("AppleRawMaxCapacity") ?? b.positive("AppleRawMaxCapacity") ?? data.positive("FullChargeCapacity"),
                       design: data.positive("DesignCapacity") ?? b.positive("DesignCapacity"), minutes: minutes,
                       adapter: external == true ? Adapter(b,ports) : nil,cellsMV:validCells)
    }
}
