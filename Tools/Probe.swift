import Foundation
@main struct Probe {
    static func main() {
        guard let r = Sensor.sample() else { print("No internal battery data"); exit(2) }
        print("状态 \(r.flow.rawValue) · 电量 \(r.percent.map(String.init) ?? "—")%")
        print(Channel.allCases.map { c in c.name + " " + (c.value(r).map { c.format($0) + " W" } ?? "—") }.joined(separator: " · "))
        if let a = r.adapter {
            print("\(a.port ?? "外接电源") · \(a.source ?? "供电") · \(a.selected?.label ?? "—") · \(a.options.count) 个档位 · \(a.brick.count) 个备用档位")
        }
        let h = History()
        h.record(r)
        print(h.csv())
    }
}
