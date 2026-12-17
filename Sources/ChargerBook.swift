import Foundation

struct ChargerProfile:Codable,Identifiable {
    var id:String,rated:Int?,options:[PowerOption],since:Date,last:Date
    var segments=0,seconds=0.0,incomingWh=0.0,peak:Double?,peakTemp:Double?,faults=0
    var cables=Set<String>()
    var mean:Double? {seconds>0 ? incomingWh*3600/seconds:nil}
    static func signature(_ r:Reading)->String? {
        guard r.external==true,let adapter=r.adapter,adapter.rated != nil || !adapter.options.isEmpty else {return nil}
        let list=adapter.options.map{"\($0.mv)/\($0.ma)"}.sorted().joined(separator:",")
        return fingerprint("pd|\(adapter.rated ?? 0)|"+list)
    }
    mutating func update(_ r:Reading,last prior:Reading?,port:PortReport?,errors:Int) {
        last=r.time
        if let w=r.input {peak=max(w,peak ?? w)}
        if let t=r.temperature {peakTemp=max(t,peakTemp ?? t)}
        if port?.independentMarker==true,let key=port?.cableKey {cables.insert(key)}
        faults+=errors
        guard let prior else {segments+=1;return}
        if let x=prior.input,let y=r.input {
            let dt=r.time.timeIntervalSince(prior.time)
            seconds+=dt;incomingWh+=dt*(x+y)/7200
        }
    }
}
final class ChargerBook {
    private var profiles=[String:ChargerProfile](),dirty=Set<String>()
    private(set) var active:String?
    var rows:[ChargerProfile] {profiles.values.sorted{$0.last>$1.last}}
    func open(_ db:Archive) {
        db.query("SELECT v FROM log WHERE kind=11 ORDER BY t DESC",ChargerProfile.self){profiles[$0.id]=$0}
    }
    func reset(){active=nil}
    func add(_ r:Reading,prior:Reading?,switched:Bool,port:PortReport?,errors:Int) {
        guard let id=ChargerProfile.signature(r),let a=r.adapter else {reset();return}
        let seen=active==id && !switched && (prior.map{r.continuous(after:$0)} ?? false)
        var profile=profiles[id] ?? ChargerProfile(id:id,rated:a.rated,options:a.options,since:r.time,last:r.time)
        profile.update(r,last:seen ? prior:nil,port:seen ? port:nil,errors:seen ? errors:0)
        profiles[id]=profile;dirty.insert(id);active=id
    }
    func flush(_ db:Archive) {
        for k in dirty {if let profile=profiles[k] {db.save(11,k,profile.last,profile)}}
        dirty.removeAll()
    }
}
