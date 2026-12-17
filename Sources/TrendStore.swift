import Foundation

// Counters are per metric. Missing input must not dilute measured power.
struct Moment:Codable {
    var n=0,sum=0.0,lo=0.0,hi=0.0
    var average:Double? {n>0 ? sum/Double(n):nil}
    mutating func add(_ v:Double?) {
        guard let v,v.isFinite else {return}
        lo=n==0 ? v:min(lo,v);hi=n==0 ? v:max(hi,v);sum+=v;n+=1
    }
    mutating func merge(_ m:Moment) {
        guard m.n>0 else {return}
        lo=n==0 ? m.lo:min(lo,m.lo);hi=n==0 ? m.hi:max(hi,m.hi);sum+=m.sum;n+=m.n
    }
}
enum TrendSignal:Int,CaseIterable,Identifiable {
    case load,input,battery,level,temperature,cpu,gpu
    var id:Int {rawValue}
    var title:String {["整机功耗","外接输入","电池净功率","电量","电池温度","CPU 性能区","GPU"][id]}
    var unit:String {id<3 ? " W":self == .level ? "%":" °C"}
}
struct TrendBucket:Codable {
    var id=UUID()
    let start:Int
    var latest:Date?
    var values=[Moment](repeating:Moment(),count:TrendSignal.allCases.count)
    mutating func add(_ r:Reading) {
        let array:[Double?]=[r.load,r.input,r.battery,r.percent.map(Double.init),r.temperature,r.heat?["performance"],r.heat?["graphics"]]
        for (i,v) in array.enumerated() where i<values.count {values[i].add(v)}
        latest=r.time
    }
}
struct TrendPlot {
    var slots=[Moment](),summary=Moment()
    var first:Int
    let step:Int
    init(rows:[TrendBucket],signal:TrendSignal,days:Int,now:Date) {
        step=days==7 ? 900:days==30 ? 3600:43200
        let count=days*86400/step+1
        first=Int(now.timeIntervalSince1970)/step*step-(count-1)*step
        slots=Array(repeating:Moment(),count:count)
        for row in rows where row.start>=first && row.start<=Int(now.timeIntervalSince1970) && row.values.indices.contains(signal.id) {
            let m=row.values[signal.id]
            slots[(row.start-first)/step].merge(m);summary.merge(m)
        }
    }
    var focused:TrendPlot {
        guard let a=slots.firstIndex(where:{$0.n>0}),let b=slots.lastIndex(where:{$0.n>0}) else {return self}
        var result=self
        result.first+=a*step
        result.slots=Array(slots[a...b])
        return result
    }
    func date(_ i:Int)->Date {Date(timeIntervalSince1970:Double(first+step*i))}
}

final class TrendStore {
    private var working=[Int:TrendBucket]()
    private var changed=Set<Int>()
    private let widths=[(8,60),(9,3600)]
    func open(_ db:Archive,_ history:History) {
        for (kind,_) in widths {
            db.query("SELECT v FROM log WHERE kind=\(kind) AND t<=\(Date().timeIntervalSince1970) ORDER BY t DESC LIMIT 1",TrendBucket.self){working[kind]=$0}
        }
        // Backfill only the retained raw samples not already rolled up.
        let cut=working.mapValues{$0.latest ?? Date.distantPast}
        for r in history.rows where r.time>(cut[8] ?? .distantPast) || r.time>(cut[9] ?? .distantPast) {add(r,db,after:cut)}
        if !changed.isEmpty {flush(db);db.flush()}
    }
    func add(_ r:Reading,_ db:Archive,after:[Int:Date]=[:]) {
        for (kind,width) in widths where r.time>(after[kind] ?? .distantPast) {
            let start=Int(r.time.timeIntervalSince1970)/width*width
            if working[kind]?.start != start || (working[kind]?.latest ?? .distantPast)>=r.time {
                persist(kind,db)
                working[kind]=TrendBucket(start:start)
            }
            working[kind]?.add(r);changed.insert(kind)
        }
    }
    private func persist(_ kind:Int,_ db:Archive) {
        if changed.remove(kind) != nil,let b=working[kind] {
            db.save(kind,b.id.uuidString,Date(timeIntervalSince1970:Double(b.start)),b)
        }
    }
    func flush(_ db:Archive) {for (k,_) in widths {persist(k,db)}}
    static func plot(_ db:Archive,signal:TrendSignal,days:Int,now:Date=Date())->TrendPlot {
        var rows=[TrendBucket]()
        let step=days==7 ? 900:days==30 ? 3600:43200
        let first=Int(now.timeIntervalSince1970)/step*step-days*86400
        let kind=days==7 ? 8:9
        db.query("SELECT v FROM log WHERE kind=\(kind) AND t>=\(first) ORDER BY t",TrendBucket.self){rows.append($0)}
        return TrendPlot(rows:rows,signal:signal,days:days,now:now)
    }
}
