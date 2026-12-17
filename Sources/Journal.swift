import Foundation

struct DayLog:Codable,Identifiable {
    let id:Date
    var full:Int?, design:Int?, cycle:Int?
    var charge=0.0,drain=0.0,load=0.0,active=0.0
    var thermalSum=0.0,thermalCount=0,peakBattery:Double?,peakCPU:Double?,peakGPU:Double?
    var written=0.0,read=0.0,diskSeconds=0.0
    var lifeWrite:Double?,wear:Int?,errors:UInt64?
    var upload=0.0,download=0.0,trafficSeconds=0.0
    var alarms=0
    var habits:ChargeHabits?
    var diskKey:String?,unsafeStops:UInt64?
    var mean:Double? {thermalCount>0 ? thermalSum/Double(thermalCount):nil}
    var ratio:Double? {guard let f=full,let d=design,d>0 else {return nil};return 100*Double(f)/Double(d)}
    mutating func collect(_ r:Reading,last:Reading?) {
        if let cap=r.fullCapacity,cap>0 {full=cap}
        if let cap=r.design,cap>0 {design=cap}
        if let n=r.cycles {cycle=n}
        if let t=r.temperature {thermalSum+=t;thermalCount+=1;peakBattery=max(peakBattery ?? t,t)}
        if let t=r.heat?["performance"] {peakCPU=max(peakCPU ?? t,t)}
        if let t=r.heat?["graphics"] {peakGPU=max(peakGPU ?? t,t)}
        if let last {integrate(r,after:last)}
    }
    // Split a continuous sample at a civil-day boundary without manufacturing
    // another temperature, capacity or cycle observation.
    mutating func integrate(_ r:Reading,after last:Reading,from:Double=0,to:Double=1) {
        guard r.continuous(after:last),to>from else {return}
        let dt=r.time.timeIntervalSince(last.time)*(to-from)
        func endpoints(_ a:Double,_ b:Double)->(Double,Double) {
            (from==0 ? a:a+(b-a)*from,to==1 ? b:a+(b-a)*to)
        }
        active+=dt
        if r.systemOnly != true {
            var h=habits ?? ChargeHabits()
            h.add(r,last,dt);habits=h
        }
        if let a=last.load,let b=r.load {
            let (x,y)=endpoints(a,b)
            load+=(x+y)*dt/7200
        }
        if let a=last.battery,let b=r.battery {
            let (x,y)=endpoints(a,b)
            let net=BatteryEnergy(x,y,seconds:dt)
            charge+=net.incoming;drain+=net.outgoing
        }
    }
    mutating func integrate(_ p:Pulse,seconds:Double) {
        guard seconds>0 else {return}
        if let u=p.up,let v=p.down {upload+=u*seconds;download+=v*seconds;trafficSeconds+=seconds}
        if let w=p.write,let r=p.read {written+=w*seconds;read+=r*seconds;diskSeconds+=seconds}
    }
}
struct Nap:Codable,Identifiable {
    var id=UUID()
    let start:Date, end:Date
    let from:Int?, to:Int?
    let externalBefore:Bool?,externalAfter:Bool?
    var assertions:SleepClues?,wakeSignal:String?
    var elapsed:Double {end.timeIntervalSince(start)}
    var delta:Int? {guard let from,let to else {return nil};return from-to}
    var perHour:Double? {
        guard elapsed>=300,externalBefore==false,externalAfter==false,let delta,delta>=0 else {return nil}
        return Double(delta)*3600/elapsed
    }
    var label:String {
        guard let a=externalBefore,let b=externalAfter else {return "供电未知"}
        return a != b ? "电源有变化":(a ? "两端接电":"两端电池")
    }
}
struct PowerRun:Codable,Identifiable {
    var id=UUID()
    let start:Date
    var end:Date
    var manual:Bool, name:String, key:String?,rated:Int?, limit:Double?
    var from:Int?, to:Int?,initialTemp:Double?,lastTemp:Double?,peakTemp:Double?
    var incoming=0.0,stored=0.0,load=0.0,span=0.0,railSpan=0.0,loadSpan=0.0
    // Optional fields keep pre-3.5 runs honest. Positive intake cannot reconstruct net energy.
    var signedWh:Double?,sourceID:String?,connector:String?,fullSeen:Bool?
    var independentMarker:Bool?
    var netChange:Double? {
        guard span>0,let signedWh else {return nil}
        return abs(signedWh)<1e-12 ? 0:signedWh
    }
    var netW:Double? {netChange.map{$0*3600/span}}
    var peak=0.0,inputPeak:Double?, minV:Double?,maxV:Double?
    var points=[Double](),strides=1,count=0
    var faultCount=0
    var reason:String?
    var elapsed:Double {end.timeIntervalSince(start)}
    var avg:Double? {span>0 ? stored*3600/span:nil}
    var avgInput:Double? {railSpan>0 ? incoming*3600/railSpan:nil}
    var avgLoad:Double? {loadSpan>0 ? load*3600/loadSpan:nil}
    var share:Double? {
        guard span>0,abs(railSpan-span)<0.01,incoming>0,stored>0,stored<=incoming else {return nil}
        return stored*100/incoming
    }
    var rise:Double? {guard let a=initialTemp,let b=lastTemp else {return nil};return b-a}
    init(_ r:Reading,_ p:PortReport?,manual:Bool,label:String?) {
        start=r.time;end=r.time;self.manual=manual
        name=label ?? p?.cableName ?? r.adapter?.port ?? "外接电源"
        signedWh=0;fullSeen=false;sourceID=ChargerProfile.signature(r)
        connector=p?.id ?? r.adapter?.port
        independentMarker=p?.independentMarker
        key=p?.cableKey;rated=r.adapter?.rated;limit=p?.limit ?? r.adapter?.selected?.watts
        from=r.percent;to=r.percent;initialTemp=r.temperature;lastTemp=r.temperature
        add(r,last:nil)
    }
    mutating func add(_ r:Reading,last:Reading?) {
        end=r.time;to=r.percent;lastTemp=r.temperature
        if r.flow == .full || r.percent==100 {fullSeen=true}
        if let t=r.temperature {peakTemp=max(t,peakTemp ?? t)}
        if let b=r.battery {peak=max(peak,b)}
        if let w=r.input {inputPeak=max(inputPeak ?? w,w)}
        if let v=r.inputVolts,v>0 {minV=min(minV ?? v,v);maxV=max(maxV ?? v,v)}
        if let y=manual ? r.input:r.battery {
            if count%strides==0 {points.append(y)}
            count+=1
            if points.count>=240 {points=stride(from:0,to:points.count,by:2).map{points[$0]};strides*=2}
        }
        guard let last else {return}
        let dt=r.time.timeIntervalSince(last.time)
        guard r.continuous(after:last) else {return}
        if let a=last.battery,let b=r.battery {
            let energy=BatteryEnergy(a,b,seconds:dt)
            stored+=energy.incoming;span+=dt
            signedWh?+=energy.incoming-energy.outgoing
        }
        if let a=last.input,let b=r.input {incoming+=(a+b)*dt/7200;railSpan+=dt}
        if let a=last.load,let b=r.load {load+=(a+b)*dt/7200;loadSpan+=dt}
    }
}

struct AlarmSettings:Codable {
    var cpu=92.0,battery=42.0,disk=70.0,writeMB=100.0,wear=90.0
    var capacityDrop=5.0,sleepRate=3.0
    init(){}
    init(from decoder:Decoder)throws {
        let c=try decoder.container(keyedBy:CodingKeys.self)
        func value(_ key:CodingKeys,_ fallback:Double)->Double {
            guard let n=try? c.decode(Double.self,forKey:key),n.isFinite,n>=0 else {return fallback}
            return n
        }
        cpu=value(.cpu,cpu);battery=value(.battery,battery);disk=value(.disk,disk)
        writeMB=value(.writeMB,writeMB);wear=value(.wear,wear)
        capacityDrop=value(.capacityDrop,capacityDrop);sleepRate=value(.sleepRate,sleepRate)
    }
}
struct AlarmGate {
    private var active=[String:Date](),last=[String:Date]()
    mutating func crossed(_ key:String,_ exceeds:Bool,now:Date,delay:Double=0,quiet:Double=1800)->Bool {
        guard exceeds else {active[key]=nil;return false}
        if active[key]==nil {active[key]=now}
        guard now.timeIntervalSince(active[key] ?? now)>=delay,now.timeIntervalSince(last[key] ?? .distantPast)>quiet else {return false}
        last[key]=now;return true
    }
    mutating func pause(){active.removeAll()}
}

final class Journal {
    private let db:Archive
    private var previous:Reading?
    private var prevPort:PortReport?
    private var sleeping:(Date,Reading?)?
    private var wakeAt:Date?
    private var beforeSleep:SleepClues?,wakeSignal:String?
    private let trends=TrendStore()
    let externals=ExternalBook()
    let chargers=ChargerBook()
    private var dirtyDays=Set<Date>()
    private var sourceMissingAt:Date?
    private var dayTable=[Date:DayLog]()
    private var gate=AlarmGate()
    var thresholds=AlarmSettings()
    private(set) var naps=[Nap]()
    private(set) var runs=[PowerRun]()
    private(set) var charge:PowerRun?, test:PowerRun?
    private(set) var lowClock=false
    private var lowStart:Date?
    var days:[DayLog] {dayTable.values.sorted{$0.id>$1.id}}
    var current:DayLog {dayTable[day(Date())] ?? DayLog(id:day(Date()))}
    func day(_ t:Date)->Date {Calendar.current.startOfDay(for:t)}
    init(_ archive:Archive){db=archive}
    private func collect(_ r:Reading,on d:Date,last:Reading?) {
        if let last,last.time<d,r.continuous(after:last) {
            let prior=day(last.time)
            let part=d.timeIntervalSince(last.time)/r.time.timeIntervalSince(last.time)
            dayTable[prior,default:DayLog(id:prior)].integrate(r,after:last,to:part)
            dayTable[d,default:DayLog(id:d)].collect(r,last:nil)
            dayTable[d,default:DayLog(id:d)].integrate(r,after:last,from:part)
            dirtyDays.insert(prior)
        } else {
            dayTable[d,default:DayLog(id:d)].collect(r,last:last)
        }
    }
    func open(_ history:History) {
        trends.open(db,history);externals.open(db);chargers.open(db)
        db.query("SELECT v FROM log WHERE kind=4 ORDER BY t DESC LIMIT 1096",DayLog.self){dayTable[$0.id]=$0}
        db.query("SELECT v FROM log WHERE kind=5 ORDER BY t DESC LIMIT 500",Nap.self){naps.append($0)}
        db.query("SELECT v FROM log WHERE kind=6 ORDER BY t DESC LIMIT 500",PowerRun.self){r in
            var x=r
            if x.reason==nil {x.reason="上次采样中止"}
            runs.append(x)
        }
        if dayTable.isEmpty {
            var last:Reading?
            for r in history.rows {
                let d=day(r.time)
                collect(r,on:d,last:last)
                last=r
            }
            for x in dayTable.values {save(x)}
        }
        db.onAlarm={ [weak self] time in
            guard let self else {return}
            let d=self.day(time)
            self.dayTable[d,default:DayLog(id:d)].alarms+=1;self.dirtyDays.insert(d)
        }
    }
    private func save(_ x:DayLog){db.save(4,String(Int(x.id.timeIntervalSince1970)),x.id,x)}
    func flush(){
        trends.flush(db);externals.flush(db);chargers.flush(db)
        for d in dirtyDays {if let x=dayTable[d]{save(x)}}
        dirtyDays.removeAll()
        for x in [charge,test].compactMap({$0}) {db.save(6,x.id.uuidString,x.start,x)}
    }
    func close(){end(false,"应用退出");end(true,"应用退出");flush()}
    func sleep(_ r:Reading?,at:Date=Date(),assertions:SleepClues?=nil) {
        if sleeping==nil {
            let fresh=r.flatMap{abs(at.timeIntervalSince($0.time))<=$0.maxInterval ? $0:nil}
            sleeping=(at,fresh);beforeSleep=assertions
        }
        previous=nil;prevPort=nil;sourceMissingAt=nil;gate.pause();lowStart=nil;lowClock=false
        externals.reset();chargers.reset()
        end(false,"进入睡眠");end(true,"进入睡眠");flush()
    }
    func wake(at:Date=Date(),signal:String?=nil){wakeAt=at;wakeSignal=signal}
    func beginTest(_ r:Reading,_ port:PortReport?,label:String?) {
        guard test==nil,r.external==true,r.input != nil else {return}
        test=PowerRun(r,port,manual:true,label:label)
    }
    func end(_ manual:Bool,_ reason:String) {
        guard var r=manual ? test:charge else {return}
        if manual {test=nil} else {charge=nil}
        r.reason=reason
        runs.insert(r,at:0)
        if runs.count>500 {runs.removeLast()}
        db.save(6,r.id.uuidString,r.start,r)
    }
    private func alert(_ id:String,_ exceeds:Bool,_ text:@autoclosure ()->String,at:Date,delay:Double=0,quiet:Double=1800) {
        if gate.crossed(id,exceeds,now:at,delay:delay,quiet:quiet) {db.log(text(),at:at,alarm:true)}
    }
    func record(_ r:Reading,_ p:PortReport?,label:String?,clock:Date=Date()) {
        let now=r.time
        if let wake=wakeAt,now>=wake {
            if let (start,before)=sleeping,wake>start {
                let fresh=now.timeIntervalSince(wake)<=r.maxInterval
                let n=Nap(start:start,end:wake,from:before?.percent,to:fresh ? r.percent:nil,externalBefore:before?.external,externalAfter:fresh ? r.external:nil,assertions:beforeSleep,wakeSignal:wakeSignal)
                naps.insert(n,at:0);if naps.count>500 {naps.removeLast()}
                db.save(5,n.id.uuidString,n.start,n)
                let frequent=naps.prefix(3).filter{(0..<1800).contains(wake.timeIntervalSince($0.end))}.count>=3
                alert("wake",frequent,"30 分钟内已观察到至少 3 次唤醒",at:now)
                if let rate=n.perHour {alert("sleep",n.elapsed>=1800 && rate>0 && rate>=thresholds.sleepRate,"睡眠掉电较快 · 每小时 "+decimal(rate)+" 个百分点",at:now)}
            }
            wakeAt=nil;sleeping=nil;beforeSleep=nil;wakeSignal=nil
        }
        if let last=previous,now<last.time,last.time>clock.addingTimeInterval(5),now<=clock.addingTimeInterval(5) {
            end(false,"系统时间变化");end(true,"系统时间变化")
            previous=nil;prevPort=nil;sourceMissingAt=nil;gate.pause()
        }
        guard sleeping==nil,previous.map({now>$0.time}) ?? true else {return}
        let d=day(now)
        collect(r,on:d,last:previous)
        trends.add(r,db)
        dirtyDays.insert(d)
        let interrupted=previous.map{!r.continuous(after:$0)} ?? false
        let missing = prevPort != nil && p==nil && r.external==true
        if missing && sourceMissingAt==nil {sourceMissingAt=now}
        let uncertain=sourceMissingAt != nil
        let expired = missing && now.timeIntervalSince(sourceMissingAt ?? now)>=6
        let differentPort = prevPort != nil && p != nil && (prevPort?.id != p?.id ||
            (prevPort?.cableKey != nil && p?.cableKey != nil && prevPort?.cableKey != p?.cableKey))
        let changedRating = previous?.adapter?.rated != nil && r.adapter?.rated != nil && previous?.adapter?.rated != r.adapter?.rated
        let changedMenu = previous?.adapter?.options.isEmpty==false && r.adapter?.options.isEmpty==false && previous.flatMap(ChargerProfile.signature) != ChargerProfile.signature(r)
        let switched=differentPort || p?.changedSource==true || changedRating || changedMenu || expired
        let reliableLast = uncertain ? nil:previous
        if !missing || expired {sourceMissingAt=nil}
        if interrupted {gate.pause()}
        if interrupted || switched || r.external != true {
            let reason=interrupted ? "采样中断":r.external != true ? "电源断开":"供电来源变化"
            end(true,reason);end(false,reason)
        }
        if r.segmentFlow.chargingNow && r.external==true {
            if charge==nil {charge=PowerRun(r,p,manual:false,label:label)}
            else {charge?.add(r,last:reliableLast)}
        } else {end(false,"充电结束")}
        var errors=0
        if !switched,!interrupted,let p,let last=prevPort,last.id==p.id {
            let extra=p.faults.reduce(0){$0+max(0,$1.value-(last.faults[$1.key] ?? $1.value))}
            charge?.faultCount+=extra;test?.faultCount+=extra;errors=extra
        }
        if let x=test,now>x.end {
            test?.add(r,last:reliableLast)
            if let trial=test,trial.elapsed>=60 {
                let reliable=trial.elapsed<=65 && trial.railSpan>=54 && trial.count>=3
                end(true,reliable ? "60 秒测试完成":"有效采样不足")
            }
        }
        chargers.add(r,prior:reliableLast,switched:switched,port:p,errors:errors)
        previous=r
        if !missing || expired || interrupted {prevPort=p}
        let cpu=r.cpuTemperature
        alert("hot",cpu.map{$0>=thresholds.cpu} ?? false,"CPU 持续高温 · "+decimal(cpu ?? 0)+" °C",at:now,delay:20)
        alert("bat",r.temperature.map{$0>=thresholds.battery} ?? false,"电池温度持续偏高 · "+decimal(r.temperature ?? 0)+" °C",at:now,delay:20)
        alert("assist",r.external==true && (r.battery ?? 0) < -5,"接电时持续放电，请检查负载与供电",at:now,delay:60)
        alert("thermal",["较高","很高"].contains(r.thermalPressure ?? ""),"系统报告较高热压力",at:now,delay:10)
        if let ratio=r.capacityRatio,let last=dayTable.keys.filter({$0<d && d.timeIntervalSince($0)<8*86400}).max(),
           let base=dayTable[last]?.ratio {
            alert("fade",base-ratio>=thresholds.capacityDrop,"满充容量比下降 "+decimal(base-ratio)+" 个百分点，建议持续观察",at:now,delay:180,quiet:86400)
        }
    }
    func live(_ p:Pulse,heat:String?,health:DriveHealth?,status:String?,diskKey:String?=nil){
        let t=p.time,d=day(t)
        if p.dt==0 {lowStart=nil;gate.pause()}
        var a=dayTable[d] ?? DayLog(id:d)
        let today=min(p.dt,t.timeIntervalSince(d))
        if p.dt>today && p.dt.isFinite {
            let prior=day(d.addingTimeInterval(-1))
            dayTable[prior,default:DayLog(id:prior)].integrate(p,seconds:p.dt-today)
            dirtyDays.insert(prior)
        }
        a.integrate(p,seconds:today)
        if let h=health {
            a.lifeWrite=h.bytesWritten;a.wear=h.percentageUsed;a.errors=h.mediaErrors
            a.diskKey=diskKey;a.unsafeStops=h.unsafeShutdowns
        }
        dayTable[d]=a;dirtyDays.insert(d)
        alert("disk",!(health?.issues ?? []).isEmpty || status?.lowercased()=="failing","硬盘健康记录有警告，请检查「硬盘」",at:t,quiet:86400)
        alert("wear",health.map{Double($0.percentageUsed)>=thresholds.wear} ?? false,"SSD 耐久度已用达到提醒阈值",at:t,quiet:86400)
        alert("ssdT",health?.temperatureC.map{$0>=thresholds.disk} ?? false,"SSD 综合温度达到提醒阈值",at:t)
        alert("write",(p.write ?? 0)>thresholds.writeMB*1e6,"内置盘连续 60 秒写入量偏高",at:t,delay:60)
        let low=p.busySlow && ["较高","很高"].contains(heat ?? "")
        if !low {lowStart=nil} else if lowStart==nil {lowStart=t}
        lowClock=lowStart.map{t.timeIntervalSince($0)>=12} ?? false
        alert("clock",lowClock,"高负载与热压力下频率偏低，可能存在热降频",at:t)
    }
}

struct HeatAssociation {
    let count:Int
    var coefficient:Double?
    init(_ days:[DayLog]) {
        // Pair the average battery temperature with successive daily changes
        // in capacity ratio. Skip missing dates and changes in design capacity.
        let ordered=days.sorted{$0.id<$1.id}
        var values=[(Double,Double)]()
        for (before,after) in zip(ordered,ordered.dropFirst()) {
            guard Calendar.current.dateComponents([.day],from:before.id,to:after.id).day==1,
                  before.design==after.design,let x=before.ratio,let y=after.ratio,
                  let temp=after.mean,after.active>=1200,before.active>=1200 else {continue}
            values.append((temp,y-x))
        }
        count=values.count
        guard count>=7 else {return}
        let x=values.map{$0.0}.reduce(0,+)/Double(count)
        let y=values.map{$0.1}.reduce(0,+)/Double(count)
        var xx=0.0,yy=0.0,xy=0.0
        for (t,d) in values {
            xx+=(t-x)*(t-x);yy+=(d-y)*(d-y);xy+=(t-x)*(d-y)
        }
        if xx>0,yy>0 {coefficient=min(1,max(-1,xy/sqrt(xx*yy)))}
    }
}
