import Foundation

enum Channel: Int, CaseIterable, Identifiable {
    case battery, input, load
    var id: Int { rawValue }
    var name: String {
        switch self {
        case .battery: return "电池净功率"
        case .input: return "外接输入"
        case .load: return "整机功耗"
        }
    }
    func value(_ r: Reading) -> Double? {
        switch self {
        case .battery: return r.battery
        case .input: return r.displayedInput
        case .load: return r.load
        }
    }
    func format(_ value: Double) -> String {
        self == .battery ? signedDecimal(value) : decimal(value)
    }
}

final class History {
    private(set) var rows:ArraySlice<Reading> = []
    private var cached:(Double,[Reading])?
    private(set) var revision:UInt64=0
    private func invalidate(){cached=nil;revision &+= 1}

    static let retention: TimeInterval = 24 * 3600

    func record(_ reading: Reading?, now: Date = Date()) {
        let cutoff = now.addingTimeInterval(-Self.retention)
        if let first=rows.first,first.time<cutoff {
            rows.removeFirst(rows.prefix{$0.time<cutoff}.count)
            if rows.startIndex>=2048 {rows=Array(rows)[...]}
            invalidate()
        }
        guard let reading, reading.time >= cutoff else { return }
        var historyReading=reading
        historyReading.heatSensors=nil
        historyReading.adapter?.options=[]
        historyReading.adapter?.brick=[]
        if let last = rows.last {
            if last.time == reading.time {
                rows[rows.endIndex - 1] = historyReading;invalidate()
                return
            }
            if last.time > reading.time {
                // Ignore a stale driver response. Start a new timeline if the system clock moved back.
                guard last.time > now.addingTimeInterval(5) else { return }
                rows.removeAll()
            } else if !reading.measured, !last.measured, reading.time.timeIntervalSince(last.time) < 5,
                      reading.flow == last.flow { return }
        }
        rows.append(historyReading)
        invalidate()
    }

    func csv()->String { Self.csv(Array(rows)) }
    static func csv(_ rows:[Reading]) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.timeZone = .current
        formatter.formatOptions = [.withInternetDateTime,.withFractionalSeconds]
        let extra=rows.contains{$0.heat != nil}
        let zones=extra ? Hardware.zones.filter{$0.id != "battery"} : []
        var text = "\u{feff}时间(含时区),时间来源,状态,电量(%),电池净功率(W),功率来源,外接输入(W),整机功耗(W),电池电压(V),电池电流(A),循环次数,充电器标称(W),协商电压(V),协商电流(A),协商功率(W),实际输入电压(V),实际输入电流(A),电池温度(°C),满充设计比(%),输入来源,负载来源"
        if extra {
            text += ","+(zones.map{$0.name+"最高温(°C)"}+["风扇1(RPM)","风扇2(RPM)","系统热压力"]).joined(separator:",")
        }
        text += "\r\n"
        func n(_ v: Double?) -> String { v.map { decimal($0, places: 3) } ?? "" }
        func i(_ v: Int?) -> String { v.map(String.init) ?? "" }
        func scaled(_ v: Int?) -> String { n(v.map { Double($0) / 1000 }) }
        for row in rows {
            let offer = row.adapter?.selected
            let source = row.batterySource
            var data: [String] = [formatter.string(from: row.time), row.livePower != nil ? "SMC" : row.measured ? "系统更新" : "应用读取",
                                  row.flow.rawValue, i(row.percent), n(row.battery), source, n(row.input), n(row.load),
                                  scaled(row.voltage), scaled(row.current), i(row.cycles), i(row.adapter?.rated),
                                  scaled(offer?.mv), scaled(offer?.ma), n(offer?.watts), n(row.inputVolts), n(row.inputAmps), n(row.temperature), n(row.capacityRatio),
                                  row.input == nil ? "" : row.smcInput == true ? "SMC" : "系统遥测", row.load == nil ? "" : row.smcLoad == true ? "SMC" : "系统遥测"]
            if extra {
                data.append(contentsOf:zones.map{zone in zone.value(row).map{decimal($0)} ?? ""})
                data.append(contentsOf:Hardware.fans.map{key in row.heat?[key].map{String(Int($0))} ?? ""})
                data.append(row.thermalPressure ?? "")
            }
            text += data.joined(separator: ",") + "\r\n"
        }
        return text
    }
}

extension History {
    func plot(seconds:Double)->[Reading] {
        if let cached,cached.0==seconds {return cached.1}
        let result=reduceSeries(seconds:seconds)
        cached=(seconds,result)
        return result
    }
    // Both the reduced load path and the original values used for inspection
    // must cover the identical time window, including a nonzero slice index.
    func powerWindow(seconds:Double)->ArraySlice<Reading> {
        guard let end=rows.last?.time else {return []}
        var lo=rows.startIndex, hi=rows.endIndex
        while lo<hi {
            let mid=(lo+hi)/2
            if end.timeIntervalSince(rows[mid].time)>seconds {lo=mid+1} else {hi=mid}
        }
        return rows[lo...]
    }
    private func reduceSeries(seconds:Double)->[Reading] {
        let part=powerWindow(seconds:seconds)
        let lo=part.startIndex
        guard part.count>1600 else {return Array(part)}
        var indices=Set<Int>()
        let width=max(1,part.count/340)
        for first in stride(from:lo,to:rows.endIndex,by:width) {
            let block=rows[first..<min(rows.endIndex,first+width)]
            indices.insert(first);indices.insert(block.endIndex-1)
            for kind in Channel.allCases {
                var low=Double.infinity,high = -Double.infinity, li=first,hi=first
                for i in block.indices {
                    if let value=kind.value(block[i]) {
                        if value<low {li=i;low=value}
                        if value>high {hi=i;high=value}
                    }
                    if i>lo && (!block[i].continuous(after:rows[i-1]) || (kind.value(block[i])==nil) != (kind.value(rows[i-1])==nil)) {
                        indices.insert(i);indices.insert(max(lo,i-1))
                    }
                }
                indices.insert(li);indices.insert(hi)
            }
        }
        return indices.sorted().map { i in
            var r = rows[i]
            r.gapBefore = i > lo && !r.continuous(after:rows[i-1])
            return r
        }
    }
}
