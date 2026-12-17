import Foundation

// Narrow schema shared by both renderers. Only numeric values, known enum
// labels and app-owned descriptions may cross this boundary. Never pass
// through free text, registry data, process names or persistent identifiers.
struct ShareReport:Encodable {
    struct Block:Encodable {
        let title:String
        let metrics:[String:Double]
        let flags:[String:Bool]
        init(_ title:String,_ metrics:[String:Double?],_ flags:[String:Bool?]=[:]) {
            self.title=title
            self.metrics=metrics.compactMapValues{value in value.flatMap{$0.isFinite ? $0:nil}}
            self.flags=flags.compactMapValues{$0}
        }
    }
    let format=1
    var title:String
    var blocks=[Block]()
    static func diagnostic(_ r:Reading?,_ hw:HardwareReport,_ drives:[DriveInfo],alarms:Int?=nil)->Self {
        var result=Self(title:"硬件诊断")
        result.blocks.append(Block("概况",["活跃接口":Double(hw.ports.filter(\.active).count),"已报告显示器":Double(hw.screens.count),
            "显示器提示":Double(hw.screens.filter(\.warning).count),"当日提醒":alarms.map(Double.init)]))
        if let r {
            result.blocks.append(Block(r.systemOnly==true ? "系统供电":r.flow.rawValue,
                ["电量 %":r.percent.map(Double.init),"电池净功率 W":r.battery,"外接输入 W":r.input,"整机功耗 W":r.load,
                 "电池温度 °C":r.temperature,"CPU 性能区 °C":r.heat?["performance"],"GPU °C":r.heat?["graphics"],
                 "循环次数":r.cycles.map(Double.init),"容量比 %":r.capacityRatio,"额定功率 W":r.adapter?.rated.map(Double.init)],
                 ["已接电":r.external,"暂缓信号":hw.charging?.paused]))
            for fan in FanInfo.all(r) {
                result.blocks.append(Block("风扇 \(fan.id+1)",["实际 rpm":fan.speed,"目标 rpm":fan.target,"最低 rpm":fan.minimum,"最高 rpm":fan.maximum]))
            }
        }
        result.blocks+=links(hw).blocks
        for (i,d) in drives.enumerated() {
            let link=DriveLink.resolve(d,in:hw.ports)
            result.blocks.append(Block("硬盘 \(i+1)",["温度 °C":d.smart?.temperatureC,"耐久度已用 %":d.smart.map{Double($0.percentageUsed)},
                "介质错误":d.smart?.mediaErrors.map(Double.init),"设备速率 Gb/s":link?.node.gbps],
                ["内置":d.location,"固态":d.ssd,"有健康提示":d.alerts.isEmpty ? (d.smart != nil || d.status?.lowercased()=="verified" ? false:nil):true]))
        }
        return result
    }
    static func links(_ h:HardwareReport,cables:[KnownCable]=[])->Self {
        var result=Self(title:"线缆与接口")
        for (i,p) in h.ports.enumerated() where p.active {
            result.blocks.append(Block("接口 \(i+1)",["功率 W":p.meter?.w,"协商功率上限 W":p.limit,"链路 Gb/s":p.speed,
                "线缆上限 Gb/s":p.topSpeed,"路径电阻 mΩ":p.resistanceMO,"设备树行数":p.topology.map{Double($0.count)}],
                ["供电输入":p.inputRail,"存在提示":p.warning,"进液信号":p.liquid,"接口认证空闲":p.ccState?.status.map{$0=="Idle"}]))
        }
        for (i,c) in cables.enumerated() {
            result.blocks.append(Block("线缆 \(i+1)",["近期记录":Double(c.visits.count),"有提示的记录":Double(c.visits.filter{!$0.issues.isEmpty}.count),
                "峰值功率 W":c.visits.compactMap(\.measuredPeak).max(),"最高链路 Gb/s":c.visits.compactMap(\.speed).max()]))
        }
        return result
    }
    static func compare(_ a:PowerRun,_ b:PowerRun)->Self {
        var result=Self(title:"供电对比")
        for (label,r) in [("A",a),("B",b)] {
            result.blocks.append(Block(label,["时长 s":r.elapsed,"有效输入时长 s":r.railSpan,"起始电量 %":r.from.map(Double.init),
                "额定功率 W":r.rated.map(Double.init),"平均输入 W":r.avgInput,"峰值输入 W":r.inputPeak,"平均充入 W":r.avg,
                "有效电池时长 s":r.span,"累计充入 Wh":r.span>0 ? r.stored:nil,
                "电池净变化 Wh":r.netChange,"平均电池净功率 W":r.netW,"电池温升 °C":r.rise,"平均负载 W":r.avgLoad,"异常增量":Double(r.faultCount)],["手动测试":r.manual,"已记录净变化":r.netChange != nil]))
        }
        func difference(_ x:Double?,_ y:Double?)->Double? {guard let x,let y else {return nil};return x-y}
        result.blocks.append(Block("A − B",["平均输入 W":difference(a.avgInput,b.avgInput),"平均充入 W":difference(a.avg,b.avg),
            "电池净变化 Wh":difference(a.netChange,b.netChange),"平均电池净功率 W":difference(a.netW,b.netW),
            "平均负载 W":difference(a.avgLoad,b.avgLoad),"电池温升 °C":difference(a.rise,b.rise)]))
        return result
    }
    func render(json:Bool)throws->Data {
        if json {
            let encoder=JSONEncoder()
            encoder.outputFormatting=[.prettyPrinted,.sortedKeys,.withoutEscapingSlashes]
            return try encoder.encode(self)
        }
        var lines=["# WattLens · "+title,"","仅列可用读数。设备和线缆按本份报告内的序号区分，无法凭此判断原装身份。",""]
        for b in blocks {
            lines.append("## "+b.title);lines.append("")
            for k in b.metrics.keys.sorted() {if let x=b.metrics[k] {lines.append("- "+k+"　"+decimal(x,places:x.rounded()==x ? 0:3))}}
            for k in b.flags.keys.sorted() {lines.append("- "+k+"　"+(b.flags[k]==true ? "是":"否"))}
            if b.metrics.isEmpty && b.flags.isEmpty {lines.append("未报告")}
            lines.append("")
        }
        return Data(lines.map(wl).joined(separator:"\n").utf8)
    }
}
