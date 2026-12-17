import Foundation
import SQLite3

struct Usage: Codable, Identifiable {
    var id = UUID()
    var start:Date
    var end:Date
    var connected:Bool?
    var name:String
    var initial:Int?
    var final:Int?
    var incoming=0.0, outgoing=0.0, externalWh=0.0, loadWh=0.0
    var peak=0.0, peakTemp: Double?
    var samples=1
    var observed:Double=0
    var kind:String
    static func category(_ r:Reading)->String {
        if r.segmentFlow.chargingNow {return "充电"}
        if r.segmentFlow.losing || r.external == false {return "放电"}
        return r.external == true ? "接电待机" : "未知"
    }
    init(_ r:Reading) {
        start=r.time; end=r.time; connected=r.external; initial=r.percent; final=r.percent
        name=r.adapter?.port ?? (r.external==false ? "电池" : "外接电源")
        kind=Self.category(r); peak=abs(r.battery ?? 0); peakTemp=r.temperature
    }
    mutating func add(_ r:Reading, after previous:Reading) {
        let delta=r.time.timeIntervalSince(previous.time)
        guard delta>0 else {return}
        samples+=1; final=r.percent; end=r.time
        peak=max(peak,abs(r.battery ?? 0))
        if let t=r.temperature {peakTemp=max(peakTemp ?? t,t)}
        guard r.continuous(after:previous) else {return}
        func energy(_ a:Double?,_ b:Double?)->Double {
            guard let a,let b else {return 0}
            return (a+b)*delta/7200
        }
        if let a=previous.battery,let b=r.battery {
            let net=BatteryEnergy(a,b,seconds:delta)
            observed+=delta;incoming+=net.incoming;outgoing+=net.outgoing
        }
        externalWh+=energy(previous.input,r.input); loadWh+=energy(previous.load,r.load)
    }
}

struct CableVisit: Codable, Identifiable {
    var id=UUID()
    var start:Date, end:Date, port:String
    var ceiling: Double?, measuredPeak: Double?, speed:Double?, ratedSpeed:Double?, rating:Int?
    var result:String
    var issues:[String]
    var identity:String
}
struct KnownCable: Codable, Identifiable {
    var id:String
    var name:String
    var note:String
    var visits=[CableVisit]()
    var verdict:String {
        guard let last=visits.first else {return "等待连接"}
        return last.issues.isEmpty ? "最近未见异常" : "最近有提示"
    }
}
struct Observation: Codable, Identifiable {
    var id=UUID()
    let time:Date
    let text:String
    var alarm=false
}

// A single local file. Identifiers are hashes of public capability fields only.
// High-frequency samples expire after 24 h. Sessions and manually saved
// cable timelines survive restarts. No device serial or registry dump is stored.
final class Archive {
    private let store=RecordStore()
    private var dirtyCables=Set<String>()
    private var sessionDirty=false
    private static let recentVisitLimit=200
    private func stageVisit(_ c:String,_ v:CableVisit){save(7,c+"."+v.id.uuidString,v.start,v)}
    private func loadCable(_ saved:KnownCable){
        var item=saved
        guard !saved.id.isEmpty,saved.id.utf8.allSatisfy({(48...57).contains($0) || (97...102).contains($0)}) else {
            cables.append(item);return
        }
        if !saved.visits.isEmpty {
            // 3.0.x stored everything in the metadata. Keep every visit and
            // only replace the old record in the same successful transaction.
            for v in saved.visits {stageVisit(saved.id,v)}
            item.visits=Array(saved.visits.prefix(Self.recentVisitLimit))
            dirtyCables.insert(item.id)
        } else {
            let sql="SELECT v FROM log WHERE kind=7 AND k GLOB '"+saved.id+".*' ORDER BY t DESC LIMIT 200"
            item.visits=store.read(sql,CableVisit.self)
        }
        cables.append(item)
    }
    private var batch=[Reading]()
    private var session:Usage?
    private var prior: Reading?
    private var previousPorts=[String:PortReport]()
    private var lastPortAt:Date?
    private var monitorStart=Date()
    private var recentDisconnect=[String:Date]()
    private(set) var usage=[Usage]()
    private(set) var cables=[KnownCable]()
    private(set) var observations=[Observation]()
    var problem:String? {store.problem}
    func acknowledgeProblem(){store.acknowledge()}
    func waitForWrites(){store.drain()}
    private(set) var enabled=false
    private(set) var folder:URL?
    var current:Usage? {session}

    func open(_ dir:URL?, history:History) {
        guard let dir,!enabled,store.open(dir) else {return}
        folder=dir;enabled=true
        let cutoff=Date().timeIntervalSince1970-History.retention
        query("SELECT v FROM samples WHERE t >= \(cutoff) ORDER BY t",Reading.self) { row in var r=row;r.screenGPU();history.record(r) }
        query("SELECT v FROM log WHERE kind=1 ORDER BY t DESC LIMIT 2000",Usage.self) {usage.append($0)}
        query("SELECT v FROM log WHERE kind=2 ORDER BY t DESC",KnownCable.self) {loadCable($0)}
        if !dirtyCables.isEmpty {flush()}
        query("SELECT v FROM log WHERE kind=3 ORDER BY t DESC LIMIT 200",Observation.self) {observations.append($0)}
    }

    func query<T:Decodable>(_ sql:String,_ type:T.Type,_ body:(T)->Void) {
        for value in store.read(sql,type) {body(value)}
    }
    func save<T:Encodable>(_ kind:Int,_ id:String,_ date:Date,_ value:T) {
        if enabled {store.save(kind,id,date,value)}
    }
    func flush() {
        guard enabled else {return}
        let changed=cables.filter{dirtyCables.contains($0.id)}
        store.submit(batch,usage:sessionDirty ? session:nil,cables:changed)
        sessionDirty=false
        batch=[];dirtyCables.removeAll()
    }
    func close() {
        guard enabled else {return}
        flush();store.close();enabled=false
    }
    var onNotification:((Observation)->Void)?
    var onAlarm:((Date)->Void)?
    func log(_ message:String,at time:Date=Date(),alarm:Bool=false) {
        if alarm {onAlarm?(time)}
        let v=Observation(time:time,text:message,alarm:alarm)
        observations.insert(v,at:0)
        if alarm {onNotification?(v)}
        if observations.count>200 {observations.removeLast()}
        save(3,v.id.uuidString,time,v)
    }
    func breakSession() {
        if let last=session {save(1,last.id.uuidString,last.start,last)}
        prior=nil;session=nil
    }
    func record(_ r:Reading,now:Date=Date()) {
        if let prior,r.time<=prior.time {
            guard r.time<prior.time,prior.time>now.addingTimeInterval(5),r.time<=now.addingTimeInterval(5) else {return}
            breakSession()
            log("系统时间回拨，已重新开始记录",at:r.time)
        }
        if enabled {batch.append(r)}
        guard r.systemOnly != true else {
            if prior != nil {breakSession()}
            if batch.count>=15 {flush()}
            return
        }
        let gap=prior.map{!r.continuous(after:$0)} ?? false
        let changed = session?.kind != Usage.category(r) || r.external != prior?.external || r.adapter?.port != prior?.adapter?.port
        if gap || changed || session == nil {
            if let last=session {save(1,last.id.uuidString,last.start,last)}
            let u=Usage(r)
            session=u; usage.insert(u,at:0)
            if usage.count>2000 {usage.removeLast()}
            if prior != nil {log((gap ? "恢复采样 · " : "")+r.flow.rawValue,at:r.time)}
        } else if let prior {
            session?.add(r,after:prior)
            if let session,!usage.isEmpty {usage[0]=session}
        }
        if let prev=prior,!gap,r.external == true,prev.external == true,
           let a=prev.input,let b=r.input,a>25,b<0.35*a, r.flow != .full {
            log("输入突降  "+decimal(a)+" → "+decimal(b)+" W · 负载改变也会造成波动",at:r.time,alarm:true)
        }
        prior=r;sessionDirty=true
        if batch.count>=15 {flush()}
    }
    @discardableResult func addCable(_ p:PortReport,name:String)->Bool {
        guard let k=p.cableKey, !cables.contains(where:{$0.id==k}), !name.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else {return false}
        cables.insert(KnownCable(id:k,name:String(name.prefix(70)),note:p.cableNote ?? ""),at:0)
        appendVisit(p,index:0,at:Date(),issues:[])
        flush();return true
    }
    func rename(_ k:String,_ name:String) {
        let value=name.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !value.isEmpty, let i=cables.firstIndex(where:{$0.id==k}) else {return}
        cables[i].name=String(value.prefix(70));dirtyCables.insert(k);flush()
    }
    func forget(_ id:String) {
        guard cables.contains(where:{$0.id==id}),id.utf8.allSatisfy({(48...57).contains($0) || (97...102).contains($0)}) else {return}
        cables.removeAll{$0.id==id}
        dirtyCables.remove(id)
        if enabled {store.removeCable(id)}
    }
    private func appendVisit(_ p:PortReport,index i:Int,at date:Date,issues:[String]) {
        dirtyCables.insert(cables[i].id)
        let signature=p.id+"|"+String(p.limit ?? -1)+"|"+String(p.speed ?? -1)
        var labels=issues
        if p.warning {labels.append("协商或链路提示")}
        if let last=cables[i].visits.first,last.identity==signature,last.end>=monitorStart,date.timeIntervalSince(last.end)<12,previousPorts[p.id]?.active != false {
            cables[i].visits[0].end=date
            if let w=p.meter?.w {cables[i].visits[0].measuredPeak=max(last.measuredPeak ?? w,w)}
            for warning in labels where !last.issues.contains(warning) {cables[i].visits[0].issues.append(warning)}
        } else {
            if let old=cables[i].visits.first {stageVisit(cables[i].id,old)}
            let row=CableVisit(start:date,end:date,port:p.name,ceiling:p.limit,measuredPeak:p.meter?.w,speed:p.speed,ratedSpeed:p.topSpeed,rating:p.ratedCable,result:p.headline,issues:labels,identity:signature)
            cables[i].visits.insert(row,at:0)
            if cables[i].visits.count>Self.recentVisitLimit {cables[i].visits.removeLast()}
        }
    }
    func ingest(_ h:HardwareReport) {
        if h.error != nil {return}
        let now=h.time
        if let t=lastPortAt, now.timeIntervalSince(t)>12 {previousPorts.removeAll();recentDisconnect.removeAll()}
        for p in h.ports {
            var problems=[String]()
            if let last=previousPorts[p.id] {
                if p.active != last.active {
                    if !p.active {recentDisconnect[p.id]=now}
                    log(p.name+(p.active ? " 已连接" : " 已断开"),at:now)
                    if p.active,let at=recentDisconnect[p.id],now.timeIntervalSince(at)<15 {
                        problems.append("短时重新连接")
                    }
                }
                if p.active && last.active && last.limit != p.limit && p.limit != nil {
                    log(p.name+" 重新协商至 "+decimal(p.limit ?? 0)+" W",at:now)
                }
                for (key,v) in p.faults {
                    if let before=last.faults[key],v>before { problems.append(key+" +\(v-before)") }
                }
                if p.liquid==true && last.liquid != true {problems.append("控制器报告液体")}
                if p.active && last.active && (p.pluggedCount ?? 0)-(last.pluggedCount ?? 0)>=2 {problems.append("连接抖动")}
            } else if p.liquid==true {problems.append("控制器报告液体")}
            for prob in problems {log(p.name+" · "+prob,at:now,alarm:true)}
            if p.active, let k=p.cableKey,let i=cables.firstIndex(where:{$0.id==k}) {appendVisit(p,index:i,at:now,issues:problems)}
            else if !problems.isEmpty,let k=previousPorts[p.id]?.cableKey,let i=cables.firstIndex(where:{$0.id==k}),!cables[i].visits.isEmpty {
                dirtyCables.insert(k)
                cables[i].visits[0].issues.append(contentsOf:problems)
            }
            previousPorts[p.id]=p
        }
        lastPortAt=now
    }
}
