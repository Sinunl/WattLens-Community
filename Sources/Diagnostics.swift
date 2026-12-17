import Foundation

extension CCState {
    var text:String {
        if !active {return "CC 未激活"}
        return status=="Idle" ? "空闲（Idle）":status ?? "未报告"
    }
    var requirement:String {
        guard active,let required else {return "未报告要求"}
        return required ? "系统要求认证":"系统未要求认证"
    }
}

struct InputPoint {
    let time:Date
    let volts:Double
    let amps:Double
}
struct InputStats {
    let mean:Double?, spreadMV:Double?, deviationMV:Double?
    var low:Double?, high:Double?, dropMV:Double?, pathMO:Double?, fit:Double?
    var note="等待同一档位下的电压和电流样本。"
    init(_ points:[InputPoint]){
        let vs=points.map(\.volts)
        let n=Double(points.count)
        let avg=vs.reduce(0,+)/max(n,1)
        let vv=vs.reduce(0){$0+($1-avg)*($1-avg)}
        mean=vs.isEmpty ? nil:avg
        spreadMV=n<2 ? nil:((vs.max() ?? 0)-(vs.min() ?? 0))*1000
        deviationMV=n<2 ? nil:sqrt(vv/n)*1000
        guard n>=12 else {note="采满 12 组后比较轻、重负载，当前 \(points.count) 组。";return}
        let sorted=points.sorted {$0.amps<$1.amps}
        let q=points.count/4
        let a=sorted.prefix(q),b=sorted.suffix(q)
        let minAvg=a.map(\.amps).reduce(0,+)/Double(q)
        let maxAvg=b.map(\.amps).reduce(0,+)/Double(q)
        guard maxAvg-minAvg>=0.25 else {
            note="轻、重负载的平均电流差小于 0.25 A，等待负载自然变化。";return
        }
        low=minAvg;high=maxAvg
        dropMV=(a.map(\.volts).reduce(0,+)-b.map(\.volts).reduce(0,+))*1000/Double(q)
        guard n>=24, maxAvg-minAvg>=0.5 else {
            note="估算路径电阻需要 24 组样本，轻、重负载平均电流需相差至少 0.5 A。";return
        }
        let avgi=points.map(\.amps).reduce(0,+)/n
        var ii=0.0,iv=0.0
        for p in points {
            ii+=(p.amps-avgi)*(p.amps-avgi)
            iv+=(p.amps-avgi)*(p.volts-avg)
        }
        guard ii>0,vv>0 else {note="读数变化不足，无法拟合。";return}
        let r2=min(1,iv*iv/(ii*vv))
        fit=r2
        guard iv<0,r2>=0.75 else {note="电压与负载的负相关性不足，暂不显示电阻。";return}
        pathMO = -iv/ii*1000
        note="估算包含充电器调压、接头和线缆的共同影响，仅供比较。"
    }
}

struct InspectionEntry {
    let time:Date
    let text:String
}
struct CableInspection {
    let start:Date
    private(set) var events=[InspectionEntry]()
    private(set) var points=[InputPoint]()
    private(set) var disconnects=0,reconnects=0,negotiations=0
    private(set) var faultDeltas=[String:Int]()
    private(set) var signal:CCState?
    private(set) var lastSignalTime:Date?
    private(set) var previous:PortReport?
    private(set) var lastTime:Date?
    private var lastDetach:Date?
    private(set) var pd=[Fact]()
    private(set) var signalChanges=0,ccDrops=0
    var faultCount:Int {faultDeltas.values.reduce(0,+)}
    var hasCounters:Bool {previous?.faults.isEmpty==false || !faultDeltas.isEmpty}
    var stats:InputStats {
        var result=InputStats(points)
        if previous?.canCompareLoads != true {
            result.low=nil;result.high=nil;result.dropMV=nil;result.pathMO=nil;result.fit=nil
            result.note="需要唯一的恒压供电输入。暂不比较可调电源或供电条件不明确的样本。"
        }
        return result
    }
    init(at:Date=Date()){start=at}

    private mutating func add(_ text:String,_ at:Date) {
        events.insert(InspectionEntry(time:at,text:text),at:0)
        if events.count>80 {events.removeLast()}
    }
    // CC transport and physical port presence can disagree. Log them
    // independently. An absent entry is not a detected disconnect.
    @discardableResult
    mutating func observe(_ value:CCState,at:Date)->String? {
        guard at>=start,lastSignalTime.map({at >= $0}) ?? true else {return nil}
        lastSignalTime=at
        let prior=signal
        guard value != prior else {return nil}
        signal=value
        if prior?.active != value.active {points=[]}
        if !value.active && prior?.active==true {ccDrops+=1}
        if !value.active && prior==nil {return nil}
        if value.active && prior?.active==true {signalChanges+=1}
        let prefix=(prior?.active==true && value.active) ? "认证状态变化":"接口状态"
        let message=prefix+" · "+value.text+(value.active ? " · "+value.requirement:"")
        add(message,at)
        return prior==nil ? nil:message
    }
    mutating func update(_ p:PortReport,at now:Date,record:(String)->Void) {
        guard now>=start,lastTime.map({now>$0}) ?? true else {return}
        let gap=lastTime.map{now.timeIntervalSince($0)>7} ?? false
        if gap {points=[];lastDetach=nil;signal=nil;add("采样中断，重新建立基线",now)}
        let last=gap ? nil:previous
        let changedID=last?.cableKey != p.cableKey
        let changedPD=p.limit != last?.limit || p.contractMV != last?.contractMV || p.powerSource != last?.powerSource
        let plugs=(p.pluggedCount ?? 0)-(last?.pluggedCount ?? p.pluggedCount ?? 0)
        if let last {
            if p.active != last.active {
                if p.active {
                    if let time=lastDetach,now.timeIntervalSince(time)<15 {reconnects+=1}
                    add("已连接",now)
                } else {disconnects+=1;lastDetach=now;add("已断开",now)}
            } else if p.active && plugs>=2 {
                add("控制器插拔计数增加 \(plugs) 次",now)
            }
            for (key,v) in p.faults.sorted(by:{$0.key<$1.key}) {
                if let before=last.faults[key],v>before {
                    faultDeltas[key,default:0]+=v-before
                    add(key+" +\(v-before)",now)
                }
            }
        } else if p.active {add("开始观察已连接的接口",now)}
        if let cc=p.ccState {
            if let message=observe(cc,at:now) {record(message)}
        } else if lastSignalTime.map({now.timeIntervalSince($0)>3}) ?? true {
            signal=nil
        }
        if p.changedSource && last?.active==true && p.active {
            add("供电节点已换新，重新采集",now)
            record("供电节点已换新")
        }
        if p.changedSource || p.canCompareLoads != last?.canCompareLoads {points=[]}
        if changedID || changedPD || plugs>0 || last?.active != p.active {points=[]}
        if !p.events.isEmpty && p.events != pd {
            if !pd.isEmpty {
                let msg="PD 缓冲区更新 · \(p.events.count) 条记录"
                add(msg,now);record(msg)
            }
            pd=p.events
        }
        if p.active && (changedID || p.changedSource || last?.active != true),let id=p.cableAssessment?.identifier {
            let text="线缆标识 "+id
            add(text,now)
            if last != nil {record(text)}
        }
        if p.active && changedPD, let w=p.limit {
            if last?.active==true && last?.limit != nil {negotiations+=1}
            let text=(p.powerSource ?? "协商")+" · 上限 "+decimal(w)+" W"
            add(text,now)
            if last != nil && last?.limit==p.limit {record(text)}
        }
        if p.active,p.inputRail,let v=p.meter?.v,let a=p.meter?.a,
           v.isFinite,a.isFinite,v>=3,a>=0,signal?.active != false,
           let mv=p.contractMV,mv>0 {
            if let t=points.last?.time,now.timeIntervalSince(t)>7 {points=[]}
            if points.last.map({now.timeIntervalSince($0.time)>1.0}) ?? true {
                points.append(InputPoint(time:now,volts:v,amps:a))
                if points.count>300 {points.removeFirst(points.count-300)}
            }
        } else {points=[]}
        previous=p;lastTime=now
    }
}
