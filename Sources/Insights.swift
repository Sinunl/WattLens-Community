import Foundation
import IOKit.pwr_mgt

struct ChargeSignals:Codable {
    let paused:Bool?, idleCode:Int?, slowCode:Int?, thermalCounter:Int?
    func describe(_ reading:Reading)->String {
        guard reading.external==true else {return reading.external==false ? "正在使用电池供电。":"暂时没有可靠的供电状态。"}
        let flow=reading.segmentFlow
        if flow == .assisting {return "外接电源已连接，电池仍有净输出。请对照当前输入、整机负载和协商功率。"}
        if flow == .full {return "系统报告已充满，当前无需持续向电池充电。"}
        if flow.chargingNow {
            if let n=slowCode,n != 0 {return "系统报告慢充信号，原因码 \(n)。可对照供电档位和负载，具体限制原因未公开。"}
            return flow == .finishing ? "电量接近满电，电池仍在吸收功率。":"电池正在充电，部分输入功率同时供应整机。"
        }
        if paused==true {return "检测到充电暂缓信号。系统暂未给出具体策略，无法确定是否为优化充电。"}
        return "已接电，尚未确认持续充电的功率。系统没有给出可确定的原因。"
    }
    var evidence:String {
        func code(_ v:Int?)->String {v.map(String.init) ?? "—"}
        return "未充电码 "+code(idleCode)+"　慢充码 "+code(slowCode)+"　热限制累计值 "+code(thermalCounter)
    }
}

struct FanInfo:Identifiable {
    let id:Int, speed:Double, minimum:Double?, target:Double?, maximum:Double?
    var percent:Double? {
        guard let maximum,maximum>0,maximum>=speed,maximum >= minimum ?? 0 else {return nil}
        return 100*speed/maximum
    }
    static func all(_ r:Reading?)->[FanInfo] {
        Hardware.fans.enumerated().compactMap{i,key in
            guard let data=r?.heat,let rpm=data[key] else {return nil}
            let prefix=String(key.prefix(2))
            return FanInfo(id:i,speed:rpm,minimum:data[prefix+"Mn"],target:data[prefix+"Tg"],maximum:data[prefix+"Mx"])
        }
    }
}
struct ChargeHabits:Codable {
    var valid=0.0,plugged=0.0,high=0.0,full=0.0,low=0.0,warm=0.0,withTemp=0.0
    mutating func add(_ r:Reading,_ before:Reading,_ dt:Double) {
        guard dt>0,let ext=r.external,before.external==ext,let a=before.percent,let b=r.percent else {return}
        valid+=dt
        if max(a,b)<=20 {low+=dt}
        if ext {
            plugged+=dt
            if min(a,b)>=80 {high+=dt}
            if min(a,b)>=100 {full+=dt}
            if r.segmentFlow.chargingNow,before.segmentFlow.chargingNow,let x=before.temperature,let y=r.temperature {
                withTemp+=dt
                if min(x,y)>=35 {warm+=dt}
            }
        }
    }
    mutating func merge(_ h:Self) {
        valid+=h.valid;plugged+=h.plugged;high+=h.high;full+=h.full;low+=h.low;warm+=h.warm;withTemp+=h.withTemp
    }
}

struct SleepClues:Codable,Equatable {
    var system=[String](),display=[String]()
    static func collect()->SleepClues? {
        var raw:Unmanaged<CFDictionary>?
        guard IOPMCopyAssertionsByProcess(&raw)==0,let result=raw?.takeRetainedValue() as? [AnyHashable:Any] else {return nil}
        return parse(result.values.flatMap{$0 as? [[String:Any]] ?? []})
    }
    static func parse(_ assertions:[[String:Any]])->SleepClues {
        var a=Set<String>(),b=Set<String>()
        for row in assertions {
            if (row["AssertLevel"] as? NSNumber)?.intValue==0 {continue}
            let name=String(((row["Process Name"] as? String) ?? "未知进程").prefix(60))
            switch (row["AssertionTrueType"] ?? row["AssertType"]) as? String {
            case "PreventUserIdleSystemSleep","PreventSystemSleep","NoIdleSleepAssertion":a.insert(name)
            case "PreventUserIdleDisplaySleep","NoDisplaySleepAssertion":b.insert(name)
            default:break
            }
        }
        return SleepClues(system:a.sorted(),display:b.sorted())
    }
    static func wakeSignal()->String? {
        let service=IOServiceGetMatchingService(kIOMainPortDefault,IOServiceMatching("IOPMrootDomain"))
        guard service != 0 else {return nil}
        defer {IOObjectRelease(service)}
        let values=["Wake Type","Wake Reason"].compactMap{key->String? in
            guard let s=IORegistryEntryCreateCFProperty(service,key as CFString,kCFAllocatorDefault,0)?.takeRetainedValue() as? String,!s.isEmpty else {return nil}
            return String(s.prefix(100))
        }
        return values.isEmpty ? nil:values.joined(separator:" · ")
    }
}
