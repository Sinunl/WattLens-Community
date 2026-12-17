import Foundation

// Compare only contiguous samples from one power source. The oldest edge is
// interpolated when it crosses the requested time boundary.
struct SupplyWindow {
    var duration=0.0,railSeconds=0.0,batterySeconds=0.0,loadSeconds=0.0
    private var incoming=0.0,net=0.0,system=0.0
    private(set) var assistSeconds=0.0
    var input:Double? {railSeconds>0 ? incoming/railSeconds:nil}
    var battery:Double? {batterySeconds>0 ? net/batterySeconds:nil}
    var load:Double? {loadSeconds>0 ? system/loadSeconds:nil}
    init(_ history:History,after:Date?=nil,span:TimeInterval=60) {
        guard let head=history.rows.last,head.external==true,span>0 else {return}
        let cutoff=max(head.time.addingTimeInterval(-span),after ?? .distantPast)
        var b=head
        for a in history.rows.dropLast().reversed() {
            guard b.time>cutoff,b.continuous(after:a),a.external==true,
                  a.adapter?.port==b.adapter?.port,a.adapter?.rated==b.adapter?.rated,
                  a.adapter?.selected==b.adapter?.selected else {break}
            let full=b.time.timeIntervalSince(a.time)
            let dt=min(full,b.time.timeIntervalSince(cutoff))
            func area(_ first:Double?,_ last:Double?)->Double? {
                guard let x=first,let y=last,x.isFinite,y.isFinite else {return nil}
                return dt*(y+(x-y)*dt/full/2)
            }
            duration+=dt
            if let value=area(a.input,b.input) {incoming+=value;railSeconds+=dt}
            if let value=area(a.battery,b.battery) {
                net+=value;batterySeconds+=dt
                if (a.battery ?? 0) < -0.3 && (b.battery ?? 0) < -0.3 {assistSeconds+=dt}
            }
            if let value=area(a.load,b.load) {system+=value;loadSeconds+=dt}
            b=a
        }
    }
}

enum CheckState:String {case ok,attention,unknown,info}
struct Finding {
    let state:CheckState
    let title:String
    let advice:String
    init(_ state:CheckState,_ title:String,_ advice:String) {
        self.state=state;self.title=title;self.advice=advice
    }
}

struct SupplyDiagnosis {
    enum Reason {case stale,desktop,unplugged,unknown,assist,limit,full,paused,slow,charging,settling}
    let reason:Reason
    let limit:Double?
    let window:SupplyWindow
    var finding:Finding {
        switch reason {
        case .stale:return Finding(.unknown,"等待读数更新","最近的采样已过期。刷新后再判断供电状态。")
        case .desktop:return Finding(.info,"整机供电","未检测到内置电池。可以查看整机功耗及外设供电。")
        case .unplugged:return Finding(.info,"电池供电中","接入电源后可观察协商上限和电池净功率。")
        case .unknown:return Finding(.unknown,"供电信息不足","暂时无法确认电源状态。")
        case .assist:return Finding(.attention,"接电时持续使用电池","先降低负载，观察电池净功率能否恢复。若仍在放电，尝试直连电源并分别替换线缆和充电器。")
        case .limit:return Finding(.attention,"接近协商上限，电池仍在供电","持续放电至少 30 秒，平均输入已达协商上限的 90%。可降低负载或对比其他供电组合。")
        case .full:return Finding(.ok,"电池已充满","此时输入功率主要取决于整机负载，低输入无法判断充电器能力。")
        case .paused:return Finding(.info,"系统暂缓充电","可查看系统电池设置。暂缓信号无法区分具体策略。")
        case .slow:return Finding(.attention,"系统报告慢充信号","对照协商档位、负载和温度，再通过直连测试排查供电路径。")
        case .charging:return Finding(.ok,"电池正在充电","部分输入同时供应整机。充电功率会随电量、负载和温度变化。")
        case .settling:return Finding(.info,"正在观察接电状态","持续观察至少 30 秒，避免根据短暂的功率波动判断供电不足。")
        }
    }
    init(_ history:History,hw:HardwareReport,now:Date,after:Date?=nil) {
        let r=history.rows.last
        let fresh=abs(now.timeIntervalSince(hw.time))<=7 && hw.error==nil
        let inputs=hw.ports.filter{$0.inputRail && $0.active}
        let port=fresh && inputs.count==1 ? inputs.first:nil
        let signals=fresh ? hw.charging:nil
        window=SupplyWindow(history,after:after)
        limit=r?.external==true ? (r?.adapter?.selected?.watts ?? port?.limit):nil
        guard let r else {reason = .unknown;return}
        guard (-5...r.maxInterval).contains(now.timeIntervalSince(r.time)) else {reason = .stale;return}
        if r.systemOnly==true {reason = .desktop}
        else if r.external==false {reason = .unplugged}
        else if r.external==nil {reason = .unknown}
        else if window.assistSeconds>=30 && window.assistSeconds>=window.duration*0.8 &&
                    (window.battery ?? 0) < -0.3 && (r.battery ?? 0) < -0.3 {
            if let limit,limit>0,window.railSeconds>=0.9*window.duration,
               let input=window.input,input>=limit*0.9,input<=limit*1.1 {reason = .limit}
            else {reason = .assist}
        } else if r.flow == .full {reason = .full}
        else if r.segmentFlow.chargingNow {reason=(signals?.slowCode ?? 0) != 0 ? .slow:.charging}
        else if signals?.paused==true {reason = .paused}
        else {reason = .settling}
    }
}

struct CableDiagnosis {
    let result:Finding
    let reference:Double?
    let relatedVisits:Int
    init(_ p:PortReport,session:CableInspection,book:[KnownCable],now:Date) {
        let visits=book.first{$0.id==p.cableKey}?.visits.filter{$0.port==p.name && $0.end<session.start} ?? []
        relatedVisits=visits.count
        reference=visits.compactMap(\.ceiling).max()
        guard p.active else {result=Finding(.unknown,"接口未连接","连接设备后重新检测。");return}
        guard let last=session.lastTime,abs(now.timeIntervalSince(last))<=7 else {
            result=Finding(.unknown,"等待接口采样","更新后再判断协商和稳定性。");return
        }
        if p.liquid==true || p.warning {
            result=Finding(.attention,"接口报告了提示","请查看接口控制器与供电协商详情。")
        } else if session.faultCount>0 || session.reconnects>=2 {
            result=Finding(.attention,"观察到接口异常或多次重连","针对同一接口分别更换线缆和充电器复测。计数归属整个接口观察期，不能直接认定线缆损坏。")
        } else if let rating=p.ratedCable,rating>0,let limit=p.limit,limit>Double(rating)+1 {
            result=Finding(.attention,"标记与协商功率有差异","重新读取电子标记和协商档位，检查是否存在多个供电来源。")
        } else if let old=reference,let w=p.limit,w<old-1 {
            result=Finding(.info,"当前档位低于近期记录","同一接口上相同线缆特征曾协商到 "+decimal(old)+" W。请核对所用电源、扩展坞和多口分配。")
        } else if !session.hasCounters {
            result=Finding(.unknown,"缺少接口故障计数","可核对协商档位，但无法完整评估接口稳定性。")
        } else {
            result=Finding(.ok,"观察期内未见故障增量","电子标记和电压变化只能描述供电路径，无法据此确认原装身份。")
        }
    }
}

struct NapPeriod {
    let all:Int,eligible:Int,long:Int,fast:Int
    let seconds:Double,loss:Int
    let worst:Nap?
    let frequentSignals:[(String,Int)]
    var rate:Double? {seconds>0 ? Double(loss)*3600/seconds:nil}
    init(_ naps:[Nap],start:Date,end:Date,threshold:Double) {
        let observed=naps.filter{$0.end>start && $0.end<=end && $0.elapsed>0}
        let valid=observed.filter{$0.perHour != nil}
        let extended=valid.filter{$0.elapsed>=1800}
        let flagged=extended.filter{($0.perHour ?? 0)>=threshold && ($0.delta ?? 0)>0}
        all=observed.count;eligible=valid.count;long=extended.count;fast=flagged.count
        seconds=valid.reduce(0){$0+$1.elapsed}
        loss=valid.reduce(0){$0+($1.delta ?? 0)}
        worst=extended.max{($0.perHour ?? 0)<($1.perHour ?? 0)}
        var hints=[String:Int]()
        for nap in flagged {
            for label in Set(nap.assertions?.system ?? []) {hints[label,default:0]+=1}
        }
        frequentSignals=hints.filter{$0.value>=2}.map{($0.key,$0.value)}
            .sorted{$0.1==$1.1 ? $0.0<$1.0:$0.1>$1.1}
    }
}
struct SleepAnalysis {
    let current:NapPeriod,previous:NapPeriod
    var change:Double? {
        guard current.seconds>=3600,previous.seconds>=3600,
              let x=current.rate,let y=previous.rate else {return nil}
        return x-y
    }
    init(_ naps:[Nap],days:Int,now:Date,threshold:Double) {
        let t=Double(days)*86400
        current=NapPeriod(naps,start:now.addingTimeInterval(-t),end:now,threshold:threshold)
        previous=NapPeriod(naps,start:now.addingTimeInterval(-2*t),end:now.addingTimeInterval(-t),threshold:threshold)
    }
}

struct ChargerDiff {
    let a:ChargerProfile,b:ChargerProfile
    var enough:Bool {a.seconds>=60 && b.seconds>=60}
    var meanDelta:Double? {
        guard enough,let x=a.mean,let y=b.mean else {return nil}
        return x-y
    }
    var commonOptions:[PowerOption] {a.options.filter{b.options.contains($0)}}
    var commonCables:Int {a.cables.intersection(b.cables).count}
    var recommendation:String {
        if !enough {return "每组至少需要 60 秒有效输入，才能比较平均功率。"}
        if commonCables==0 {return "未找到共同的线缆特征。建议在相同线缆、设备负载和电量下各做一次供电对比。"}
        return "两组有共同线缆特征。平均输入反映实际负载，不能直接用来比较转换效率。"
    }
}


struct DriveDiagnosis {
    let result:Finding
    var baseline:Date?
    var written:Double?,wear:Int?,errors:UInt64?,stops:UInt64?
    var reset=false
    init(_ disk:DriveInfo,days:[DayLog],settings:AlarmSettings,now:Date) {
        guard let h=disk.smart else {
            let failed=disk.status?.lowercased()=="failing"
            result=failed ? Finding(.attention,"系统报告硬盘故障风险","请先核对备份，再检查磁盘。"):
                Finding(.unknown,"缺少 NVMe 健康页","仍可查看系统状态和可用空间。未返回的计数保留为空。")
            return
        }
        let today=Calendar.current.startOfDay(for:now)
        if let key=disk.healthKey,disk.location==true,
           let old=days.filter({$0.id<today && $0.id>=today.addingTimeInterval(-30*86400) && $0.diskKey==key}).min(by:{$0.id<$1.id}) {
            baseline=old.id
            if let a=old.lifeWrite,let b=h.bytesWritten {if b>=a {written=b-a} else {reset=true}}
            if let a=old.wear {if h.percentageUsed>=a {wear=h.percentageUsed-a} else {reset=true}}
            if let a=old.errors,let b=h.mediaErrors {if b>=a {errors=b-a} else {reset=true}}
            if let a=old.unsafeStops,let b=h.unsafeShutdowns {if b>=a {stops=b-a} else {reset=true}}
            if reset {written=nil;wear=nil;errors=nil;stops=nil}
        }
        if !disk.alerts.isEmpty {
            result=Finding(.attention,disk.alerts.joined(separator:" · "),
                (errors ?? 0)>0 ? "本期出现新增介质错误。请核对备份，并尽快检查磁盘。":"请核对备份及错误增量。累计值本身不能说明最近发生的时间。")
        } else if h.temperatureC.map({$0>=settings.disk})==true {
            result=Finding(.attention,"温度达到提醒阈值","检查正在写入的应用，待负载下降后重新检测。")
        } else if Double(h.percentageUsed)>=settings.wear {
            result=Finding(.attention,"耐久度已用达到提醒阈值","关注写入变化并核对备份。耐久度百分比无法预测故障日期。")
        } else if reset {
            result=Finding(.unknown,"硬盘计数回退","本期不比较跨日增量，请核对磁盘信息。")
        } else if (stops ?? 0)>0 {
            result=Finding(.info,"检测到非正常关机计数增加","可结合停电或强制关机记录核查，此计数不能确定原因。")
        } else {
            result=Finding(.ok,"健康页未见告警","持续关注介质错误增量、备用空间和耐久度。")
        }
    }
}

struct CheckItem:Identifiable {
    enum Area:String {case power,capacity,thermal,memory,drive,port,sleep}
    let id:Area
    let finding:Finding
    let detail:String
    init(_ id:Area,_ finding:Finding,_ detail:String) {self.id=id;self.finding=finding;self.detail=detail}
}
struct Checkup {
    let date:Date
    var items=[CheckItem]()
    private var metrics=[CheckItem.Area:[String:Double?]]()
    var alerts:Int {items.filter{$0.finding.state == .attention}.count}
    var missing:Int {items.filter{$0.finding.state == .unknown}.count}
    var summary:String {
        if alerts>0 {return "\(alerts) 项需关注"}
        return missing>0 ? "已检项目未见告警":"本次未见告警"
    }
    init(history:History,hw:HardwareReport,port:CableDiagnosis?,pulse:Pulse,drive:DriveInfo?,
         days:[DayLog],naps:[Nap],settings:AlarmSettings,since:Date?,now:Date) {
        date=now
        let r=history.rows.last
        let fresh=r.map{abs(now.timeIntervalSince($0.time)) <= $0.maxInterval} ?? false
        let supply=SupplyDiagnosis(history,hw:hw,now:now,after:since)
        if fresh {
            metrics[.power]=["平均输入 W":supply.window.input,"电池净功率均值 W":supply.window.battery,"负载均值 W":supply.window.load,"协商上限 W":supply.limit,"有效输入秒数":supply.window.railSeconds]
            metrics[.capacity]=["容量比 %":r?.capacityRatio,"循环次数":r?.cycles.map(Double.init)]
            metrics[.thermal]=["CPU °C":r?.cpuTemperature,"电池 °C":r?.temperature]
        }
        let empty=Finding(.unknown,"数据不足","等待有效采样后重新体检。")
        if r?.systemOnly != true {
            items.append(CheckItem(.power,supply.finding,""))
            var health=empty
            var level="—"
            if fresh,let ratio=r?.capacityRatio {
                level=decimal(ratio)+"%"
                let start=Calendar.current.startOfDay(for:now)
                let base=days.filter{$0.id<start && $0.id>=start.addingTimeInterval(-7*86400) && $0.design==r?.design && $0.ratio != nil}.max{$0.id<$1.id}
                if let before=base?.ratio,before-ratio>=settings.capacityDrop && before>ratio {
                    health=Finding(.attention,"满充容量比下降 "+decimal(before-ratio)+" 个百分点","与最近有效日相比。请在相同条件下多次复测，容量估计会波动。")
                } else {
                    health=Finding(.info,"满充与设计容量比","来自电池容量读数。可结合循环次数与长期趋势观察。")
                }
            }
            items.append(CheckItem(.capacity,health,level))
        }
        var heat=empty
        if fresh,let r {
            let cpu=r.cpuTemperature.map{$0>=settings.cpu} ?? false
            let battery=r.temperature.map{$0>=settings.battery} ?? false
            if cpu || battery || ["较高","很高"].contains(r.thermalPressure ?? "") {
                heat=Finding(.attention,"温度或系统热压力偏高","查看热区和当前负载，并在负载下降后复测。")
            } else if r.thermalPressure != nil || r.cpuTemperature != nil {
                heat=Finding(.ok,"已读热区未触发提醒","所选热区可查看完整温度趋势。")
            }
        }
        items.append(CheckItem(.thermal,heat,fresh ? r?.cpuTemperature.map{decimal($0)+" °C"} ?? "—":"—"))
        var memory=empty
        if abs(now.timeIntervalSince(pulse.time))<=7,[1,2,4].contains(pulse.pressure) {
            memory=pulse.pressure==1 ? Finding(.ok,"内存压力正常","结合内存压力和交换空间观察。"):
                Finding(.attention,"内存压力"+pulse.pressureLabel,"检查内存排行和交换写出速率。")
        }
        if memory.state != .unknown {metrics[.memory]=["压力级别":Double(pulse.pressure),"已用字节":pulse.memory]}
        items.append(CheckItem(.memory,memory,memory.state == .unknown ? "—":memorySize(pulse.memory)))
        let report=drive.map{DriveDiagnosis($0,days:days,settings:settings,now:now)}
        metrics[.drive]=["耐久度已用 %":drive?.smart.map{Double($0.percentageUsed)},"介质错误累计":drive?.smart?.mediaErrors.map(Double.init),
            "新增写入字节":report?.written,"新增介质错误":report?.errors.map(Double.init)]
        items.append(CheckItem(.drive,report?.result ?? empty,drive?.smart.map{"\($0.percentageUsed)% 已用"} ?? "—"))
        let active=hw.ports.filter{$0.active}
        var link=empty
        if abs(now.timeIntervalSince(hw.time))<=7,hw.error==nil,!hw.ports.isEmpty {
            if active.contains(where:{$0.warning || $0.liquid==true}) {
                link=Finding(.attention,"接口报告了提示","查看当前连接的供电与传输协商。")
            } else if let port {link=port.result}
            else {link=Finding(.info,active.isEmpty ? "当前没有活跃连接":"接口未报告提示","连接设备后可在接口页查看详情。")}
        }
        if link.state != .unknown {metrics[.port]=["活动接口数":Double(active.count),"接口数":Double(hw.ports.count)]}
        items.append(CheckItem(.port,link,link.state == .unknown ? "—":"\(active.count) / \(hw.ports.count)"))
        if r?.systemOnly != true {
            let week=SleepAnalysis(naps,days:7,now:now,threshold:settings.sleepRate).current
            let sleep=week.long==0 ? Finding(.unknown,"缺少长睡眠样本","需两端均为电池，且睡眠至少 30 分钟。"):
                (week.fast>0 ? Finding(.attention,"\(week.fast) 次睡眠掉电偏快","查看近 7 天的睡眠时长、掉电率和睡前线索。"):
                Finding(.ok,"长睡眠未触发掉电提醒","仅统计两端均为电池的长睡眠。"))
            metrics[.sleep]=["长睡眠次数":Double(week.long),"掉电偏快次数":Double(week.fast),"每小时下降百分点":week.rate]
            items.append(CheckItem(.sleep,sleep,"\(week.long) 次"))
        }
    }
    var report:ShareReport {
        var report=ShareReport(title:"硬件体检")
        report.blocks=items.map{x in
            ShareReport.Block(x.id.rawValue,metrics[x.id] ?? [:],["需关注":x.finding.state == .attention,"数据不足":x.finding.state == .unknown,"仅供参考":x.finding.state == .info])
        }
        return report
    }
}

// Follow the newest measurements until a user picks any row. Pin the
// entire set at that point, even when a newer run arrives or retention trims it.
struct RunSelection {
    private var pinned:[UUID]?
    var isPinned:Bool {pinned != nil}
    func resolve(_ rows:[PowerRun],count:Int,chronological:Bool)->[PowerRun]? {
        guard rows.count>=count else {return nil}
        if let pinned {
            let chosen=pinned.compactMap{id in rows.first{$0.id==id}}
            return chosen.count==count ? chosen:nil
        }
        return chronological ? Array(rows.prefix(count).reversed()):Array(rows.prefix(count))
    }
    mutating func select(_ id:UUID,at index:Int,in selection:[PowerRun]) {
        guard selection.indices.contains(index) else {return}
        var ids=selection.map(\.id)
        ids[index]=id
        pinned=ids
    }
}

struct Retest {
    enum Change {case cable,charger}
    let a:PowerRun,b:PowerRun,again:PowerRun
    let change:Change
    var valid:Bool {issue==nil}
    var issue:String? {
        let runs=[a,b,again]
        guard Set(runs.map(\.id)).count==3,a.end<=b.start,b.end<=again.start else {return "请按时间顺序选择不重叠的三次测试。"}
        guard runs.allSatisfy({$0.manual && $0.reason=="60 秒测试完成" && (60...65).contains($0.elapsed)}) else {
            return "有测试提前结束、换源或采样中断。请重新测满 60 秒。"
        }
        func present(_ text:String?)->Bool {text?.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty==false}
        guard present(a.connector),runs.allSatisfy({$0.connector==a.connector}) else {return "接口不同或未识别，请在同一接口复测。"}
        guard runs.allSatisfy({$0.independentMarker==true && present($0.key)}) else {
            return "部分记录缺少独立线缆标记。仅展示实测值，无法核对更换情况。"
        }
        guard runs.allSatisfy({present($0.sourceID)}),again.sourceID==a.sourceID,a.key==again.key else {
            return "两次 A 的充电器或线缆特征不一致，或缺少电源信息。"
        }
        switch change {
        case .cable:
            guard b.sourceID==a.sourceID else {return "更换线缆时，充电器规格也发生变化或未读到。"}
            guard b.key != a.key else {return "三次线缆标记相同。同型号线缆可能共用标记，无法确认更换。"}
        case .charger:
            guard b.key==a.key else {return "更换充电器时，线缆特征变化或无法核对。"}
            guard b.sourceID != a.sourceID else {return "三次充电器规格相同，无法确认更换。"}
        }
        guard runs.allSatisfy({r in
            [r.avgLoad,r.avgInput,r.netW,r.initialTemp,r.lastTemp].allSatisfy{$0?.isFinite==true} &&
            [r.from,r.to].allSatisfy{(0...100).contains($0 ?? -1)} &&
            [r.span,r.railSpan,r.loadSpan].allSatisfy{$0>=0.9*r.elapsed && $0<=r.elapsed+0.001}
        }) else {
            return "关键读数不足，或有效覆盖低于 90%。请检查电量、温度及三项功率是否可读。"
        }
        guard !runs.contains(where:{$0.fullSeen != false || ($0.netW ?? 0)<=0.3}) else {return "有满电、待机或放电记录，仅比较输入与稳定性。"}
        guard !runs.contains(where:{$0.faultCount>0}) else {return "有接口异常计数增加，请先排查连接后复测。"}
        let levels=runs.compactMap(\.from),loads=runs.compactMap(\.avgLoad)
        if (levels.max() ?? 0)-(levels.min() ?? 0)>10 {return "起始电量相差超过 10 个百分点。"}
        if (loads.max() ?? 0)-(loads.min() ?? 0)>3 {return "平均负载相差超过 3 W。"}
        guard let x=a.netW,let y=b.netW,let z=again.netW else {return "缺少电池净功率。"}
        guard abs(x-z)<=3 else {return "两次 A 的平均电池净功率相差超过 3 W，结果不稳定。"}
        if (x-y)*(z-y)<0 {return "两次 A 相对 B 的差异方向相反，暂时不能稳定复现。"}
        return nil
    }
    var difference:Double? {
        guard valid,let x=a.netW,let y=b.netW,let z=again.netW else {return nil}
        return (x+z)/2-y
    }
    var finding:Finding {
        if let issue {return Finding(.unknown,"暂时无法可靠比较",issue)}
        return Finding(.info,"A 两次均值 − B  "+signedDecimal(difference ?? 0,places:2)+" W",
                       "仅比较本次条件下的电池净功率。配件标记可能重复，无法单独证明因果或转换效率。")
    }
    var report:ShareReport {
        var result=ShareReport(title:"供电复测")
        for (name,r) in [("A1",a),("B",b),("A2",again)] {
            result.blocks.append(.init(name,["起始电量 %":r.from.map(Double.init),"起始温度 °C":r.initialTemp,"温升 °C":r.rise,
                "平均电池净功率 W":r.netW,"平均输入 W":r.avgInput,"平均负载 W":r.avgLoad,"电池净变化 Wh":r.netChange,
                "有效输入 s":r.railSpan,"有效负载 s":r.loadSpan,"有效电池 s":r.span,"持续时间 s":r.elapsed,
                "异常增量":Double(r.faultCount)],["独立线缆标记":r.independentMarker,"完成 60 秒测试":r.reason=="60 秒测试完成"]))
        }
        result.blocks.append(.init(issue ?? "A − B",["平均电池净功率差 W":difference],["满足比较条件":valid,"更换线缆":change == .cable]))
        return result
    }
}

extension PowerRun {
    static func csv(_ runs:[PowerRun])->String {
        let header="开始时间 UTC,结束时间 UTC,手动测试,平均输入 W,平均负载 W,累计充入 Wh,电池净变化 Wh,平均电池净功率 W,有效电池 s,有效输入 s,有效负载 s,起始电量 %,结束电量 %,起始温度 °C,结束温度 °C,异常增量"
        let iso=ISO8601DateFormatter()
        func value(_ x:Double?)->String {x.map{decimal($0,places:6)} ?? ""}
        let lines=runs.map{r in
            let fields:[String]=[iso.string(from:r.start),iso.string(from:r.end),r.manual ? "1":"0",value(r.avgInput),value(r.avgLoad),
                value(r.span>0 ? r.stored:nil),value(r.netChange),value(r.netW),value(r.span),value(r.railSpan),value(r.loadSpan),
                r.from.map(String.init) ?? "",r.to.map(String.init) ?? "",value(r.initialTemp),value(r.lastTemp),String(r.faultCount)]
            return fields.joined(separator:",")
        }
        return "\u{feff}"+([header]+lines).joined(separator:"\r\n")+"\r\n"
    }
}
