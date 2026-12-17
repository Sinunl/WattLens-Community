import Foundation
import Darwin

/// Sensor groups, not a map of one physical core per SMC channel.
/// The raw keys below are read-only. Model-specific assignments and
/// regional estimates are described in README.md.
struct HeatZone:Identifiable {
    let id:String
    let name:String
    let icon:String
    let keys:[String]
    let detail:String
    let estimated:Bool
    init(_ id:String,_ name:String,_ icon:String,_ keys:[String],_ detail:String,_ estimate:Bool=false) {
        self.id=id;self.name=name;self.icon=icon;self.keys=keys; self.detail=detail;estimated=estimate
    }
    func value(_ r:Reading)->Double? {
        r.heat?[id] ?? (id=="battery" ? r.temperature : nil)
    }
}

enum Hardware {
    static func info(_ name:String)->String {
        var n=0
        guard sysctlbyname(name,nil,&n,nil,0)==0,n>0 && n<512 else {return ""}
        var bytes=[CChar](repeating:0,count:n)
        guard sysctlbyname(name,&bytes,&n,nil,0)==0 else {return ""}
        return String(cString:bytes)
    }
    static let chip=info("machdep.cpu.brand_string")
    static let model=info("hw.model")
    private static let profileLock=NSLock()
    private static var known=profile(chip:chip,model:model)
    static var zones:[HeatZone] {profileLock.lock();defer {profileLock.unlock()};return known}
    static func discover(_ keys:[String]){
        let updated=profile(chip:chip,model:model,discovered:keys)
        profileLock.lock();known=updated;profileLock.unlock()
    }
    static func family(_ chip:String)->String {
        let words=chip.split(separator:" ")
        guard words.count>=2,words[0]=="Apple",["M1","M2","M3","M4","M5"].contains(words[1]) else {return "other"}
        return String(words[1])
    }
    static func profile(chip:String,model:String,discovered:[String]=[])->[HeatZone] {
        var performance=[String](), efficiency=[String](), gpu=[String]()
        let generation=family(chip)
        let mainMachine=model=="MacBookPro18,3" && chip=="Apple M1 Pro"
        if generation=="M1" {
            performance=["Tp01","Tp05","Tp0D","Tp0H","Tp0L","Tp0P","Tp0X","Tp0b"]
            if chip=="Apple M1" {efficiency=["Tp09","Tp0T"]} else {
                performance=["Tp01","Tp05","Tp09","Tp0D","Tp0H","Tp0L","Tp0P","Tp0T","Tp0X","Tp0b"]
                efficiency=["Te01"]
            }
            gpu=chip=="Apple M1 Pro" ? ["Tg05","Tg0D"]:["Tg05","Tg0D","Tg0L","Tg0T"]
        } else if generation=="M2" {
            performance=["Tp01","Tp05","Tp09","Tp0D","Tp0X","Tp0b","Tp0f","Tp0j"]
            efficiency=["Tp1h","Tp1t","Tp1p","Tp1l"]
            gpu=["Tg0f","Tg0j"]
        } else if generation=="M3" {
            performance=["Tp05","Tp0D","Tp0L","Tp0b","Tp0h","Tp0n","Tp1F","Tp1R","Tp0z"]
            efficiency=["Te05","Te0H","Te0Q","Te0S","Te0L"]
            gpu=["Tg05","Tg0D","Tg0L"]
        } else if generation=="M4" {
            performance=["Tp01","Tp05","Tp09","Tp0D","Tp0V","Tp0Y","Tp0b","Tp0e"]
            efficiency=["Te05","Te0S","Te09","Te0H"]
            gpu=["Tg0G","Tg0H","Tg1U","Tg1k","Tg0K","Tg0L","Tg0d","Tg0e","Tg0j","Tg0k"]
        }
        let recent=generation=="M5" || generation=="other"
        if !mainMachine && !discovered.isEmpty {
            func extended(_ keys:[String],_ prefix:String,excluding:[String]=[])->[String]{
                let additions=discovered.filter{$0.utf8.count==4 && $0.hasPrefix(prefix) && !excluding.contains($0)}
                return Array(Set(keys+additions).sorted().prefix(80))
            }
            efficiency=extended(efficiency,"Te",excluding:performance)
            performance=extended(performance,"Tp",excluding:efficiency)
            gpu=extended(gpu,"Tg")
        }
        var z=[HeatZone("performance","CPU 性能区","cpu",performance,"性能核心附近的测温区。测点个数与 CPU 核心数量可能不同。",!mainMachine),
               HeatZone("efficiency","CPU 能效区","cpu",efficiency,"能效核心附近的测温区。",!mainMachine),
               HeatZone("graphics","GPU","rectangle.3.group",gpu,"图形处理区域，芯片空闲时部分测点可能暂时关闭。",true),
               HeatZone("battery","电池","battery.100",["TB0T","TB1T","TB2T"],"电池组的最高有效测温值，与电源页口径相同。"),
               HeatZone("flash","SSD 闪存","internaldrive",["TH0x","TH0a","TH0b"],"内置 SSD 闪存及附近的测温点。"),
               HeatZone("charger","充电电路","bolt.circle",["TCHP"],"Mac 主板上的充电调节电路。外置充电头和线缆的温度无法由此读出。"),
               HeatZone("wireless","Wi-Fi / 蓝牙","wifi",["TW0P"],"无线通信模块附近的温度。")]
        if recent {
            let keys=Array(Set(discovered.filter{$0.hasPrefix("Ts") && $0.utf8.count==4 && $0 != "Ts0P"}).sorted().prefix(64))
            if !keys.isEmpty {z.append(HeatZone("extraCPU","附加测点","cpu",keys,"芯片附近的候选测点。未确认物理位置，单独显示。",true))}
        }
        if mainMachine {
            z += [HeatZone("memoryRail","内存供电","memorychip",["TMVR"],"内存稳压电路附近的读数，无法直接测量内存颗粒内部温度。",true),
                  HeatZone("pmu","电源管理","bolt.horizontal",["TPMP"],"电源管理单元附近的测温点。",true),
                  HeatZone("power","主板供电","powerplug",["TPSP"],"主板电源电路附近的测温点。",true),
                  HeatZone("skin","机身表面","laptopcomputer",["TVS0","TVS1","TVS2"],"机身近表面测温点，可能和触摸位置的实际温度不同。",true),
                  HeatZone("palm","掌托附近","hand.raised",["Ts0P"],"掌托附近的机内温度。",true)]
        }
        return z.filter{!$0.keys.isEmpty}
    }

    static var pressure:String {
        switch ProcessInfo.processInfo.thermalState {
        case .nominal:return "正常"
        case .fair:return "轻度"
        case .serious:return "较高"
        case .critical:return "很高"
        @unknown default:return "未知"
        }
    }
    static let fans=["F0Ac","F1Ac"]
    static func collect(_ row:inout Reading,profile:[HeatZone]=zones,read:(String)->Double?) {
        var values=[String:Double]()
        var raw=[String:Double]()
        for group in profile where row.systemOnly != true || group.id != "battery" {
            for key in group.keys {
                guard let n=read(key),n.isFinite,(1...(group.id=="battery" ? 95.0:125.0)).contains(n) else {continue}
                raw[key]=(n*10).rounded()/10
            }
            if let top=group.keys.compactMap({raw[$0]}).max() {
                values[group.id]=top
                if group.id=="battery" {row.temperature=top}
            }
        }
        for key in fans {
            guard let value=read(key),value.isFinite,(0...15000).contains(value) else {continue}
            values[key]=value.rounded()
            for suffix in ["Mn","Mx","Tg"] {
                let id=String(key.prefix(2))+suffix
                if let n=read(id),n.isFinite,(0...15000).contains(n),suffix=="Tg" || n>0 {values[id]=n.rounded()}
            }
        }
        row.heat=values.isEmpty ? nil : values
        row.screenGPU()
        row.heatSensors=raw.isEmpty ? nil : raw
        row.thermalPressure=pressure
    }
}

extension Reading {
    // This repeated raw value is specific to the observed M1 Pro profile.
    // Keep it for inspection, exclude it only with corroborating warm sensors.
    mutating func screenGPU(model:String=Hardware.model) {
        guard model=="MacBookPro18,3",let g=heat?["graphics"],g==9.2,
              ["performance","efficiency","skin"].compactMap({heat?[$0]}).contains(where:{$0>30})
        else {return}
        suspectGPU=g
        heat?["graphics"]=nil
    }
}
