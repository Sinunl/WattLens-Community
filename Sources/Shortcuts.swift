import AppIntents
import Foundation

enum ReadingError:LocalizedError {
    case missing
    var errorDescription:String? {wl("本次未能取得该硬件读数。")}
}

struct ReadBatteryPower:AppIntent {
    static var title:LocalizedStringResource="读取电池净功率"
    static var description=IntentDescription("返回瓦数，正值为充电，负值为放电。")
    func perform() async throws -> some IntentResult & ReturnsValue<Double> {
        guard let watts=Sensor.sample()?.battery else {throw ReadingError.missing}
        return .result(value:watts)
    }
}
struct ReadMacPower:AppIntent {
    static var title:LocalizedStringResource="读取整机功耗"
    static var description=IntentDescription("返回当前整机功耗，单位为瓦。")
    func perform() async throws -> some IntentResult & ReturnsValue<Double> {
        guard let watts=Sensor.sample()?.load else {throw ReadingError.missing}
        return .result(value:watts)
    }
}
struct ReadBatteryTemperature:AppIntent {
    static var title:LocalizedStringResource="读取电池温度"
    static var description=IntentDescription("返回当前电池温度，单位为摄氏度。")
    func perform() async throws -> some IntentResult & ReturnsValue<Double> {
        guard let t=Sensor.sample()?.temperature else {throw ReadingError.missing}
        return .result(value:t)
    }
}
struct ReadPowerSummary:AppIntent {
    static var title:LocalizedStringResource="读取供电摘要"
    static var description=IntentDescription("返回供电状态、电量和可用的功率数据。")
    func perform() async throws -> some IntentResult & ReturnsValue<String> {
        guard let r=Sensor.sample() else {throw ReadingError.missing}
        let title=r.systemOnly==true ? "系统供电":r.flow.rawValue
        let parts:[String?]=[title,r.percent.map{"\($0)%"},r.battery.map{"电池 "+signedDecimal($0)+" W"},
                            r.input.map{"输入 "+decimal($0)+" W"},r.load.map{"整机 "+decimal($0)+" W"}]
        return .result(value:parts.compactMap{$0}.map(wl).joined(separator:WLStrings.english ? ", ":"，"))
    }
}
struct PowerShortcuts:AppShortcutsProvider {
    static var appShortcuts:[AppShortcut] {
        AppShortcut(intent:ReadPowerSummary(),phrases:["用 \(.applicationName) 看供电状态"],shortTitle:"读取供电摘要",systemImageName:"bolt.circle")
        AppShortcut(intent:ReadMacPower(),phrases:["用 \(.applicationName) 查整机功耗"],shortTitle:"读取整机功耗",systemImageName:"desktopcomputer")
        AppShortcut(intent:ReadBatteryPower(),phrases:["用 \(.applicationName) 查电池净功率"],shortTitle:"读取电池净功率",systemImageName:"battery.75")
        AppShortcut(intent:ReadBatteryTemperature(),phrases:["用 \(.applicationName) 查电池温度"],shortTitle:"读取电池温度",systemImageName:"thermometer.medium")
    }
}
