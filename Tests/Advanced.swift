import Foundation
import SQLite3
import WhatCableCore

@main struct Advanced {
    static func main() async throws {
        try releaseChecks()
        await checkDiskScan()
        var count=0
        func check(_ value:Bool,_ message:String) {
            guard value else { fatalError(message) }
            count+=1
        }
        func close(_ x:Double?,_ y:Double)->Bool { x.map{abs($0-y)<0.00001} ?? false }
        let idle=PortReport(id:"0",name:"idle",active:false,headline:"",subtitle:"")
        let firstLive=PortReport(id:"1",name:"USB-C",active:true,headline:"",subtitle:"")
        let secondLive=PortReport(id:"2",name:"MagSafe",active:true,headline:"",subtitle:"")
        let mixedPorts=HardwareReport(ports:[idle,firstLive,secondLive])
        check(mixedPorts.portSelection("0",activeOnly:true)=="1","filter chooses the first connected port")
        check(mixedPorts.portSelection("2",activeOnly:true)=="2","filter preserves a connected selection")
        check(mixedPorts.portSelection("0",activeOnly:false)=="0","turning the filter off preserves selection")
        check(HardwareReport(ports:[idle]).portSelection("0",activeOnly:true).isEmpty,"filter with no active ports")
        let start=Date().addingTimeInterval(-240)
        func reading(_ t:Double, _ ma:Int,_ mw:Int?,_ plugged:Bool=true)->Reading {
            var r=Reading.read(battery:["ExternalConnected":true,"IsCharging":true,"CurrentCapacity":68,"MaxCapacity":100,
                                        "AdapterDetails":["Watts":65,"AdapterVoltage":20000,"Current":3240]])!
            r.apply(RailSnapshot(time:start.addingTimeInterval(t),voltsMV:12000,ampsMA:ma,batteryMW:mw,
                                 input:33,load:21,volts:20,amps:1.65,temp:32,full:false,plugged:plugged,fcc:4600))
            return r
        }
        let a=reading(0,1000,12000), b=reading(2,1000,12000)
        check(a.flow == .charging && a.livePower == "SMC · B0AP" && close(a.battery,12),"fast charge")
        check(close(a.input,33) && close(a.load,21) && close(a.adapter?.selected?.watts,64.8),"separate rails and rated power")
        let c=reading(4,-1500,-18000,false),d=reading(6,-1500,18000,false)
        check(c.flow == .discharging && close(c.battery,-18) && c.livePower == "SMC · B0AP","negative sample")
        check(c.input==nil && c.inputVolts==nil && c.adapter==nil,"unplug clears stale values")
        check(d.flow == .discharging && close(d.battery,-18) && d.calculated,"magnitude-only fallback")
        check(reading(0,-1000,nil).flow == .assisting,"external power with discharge")
        check(reading(0,0,0).flow == .idle,"idle with external supply")
        check(reading(0,0,0,false).flow == .onBattery,"idle on battery")
        check(reading(0,1000,12000,false).battery == nil,"stale positive power on battery")
        check(CCReport.describe(levelMA:3000,active:true,raw:[])[1].text=="10 kΩ","CC 3A")
        check(CCReport.describe(levelMA:1500,active:true,raw:[])[1].text=="22 kΩ","CC 1.5A")
        check(CCReport.describe(levelMA:500,active:true,raw:[])[1].text=="56 kΩ","CC default")
        check(CCReport.describe(levelMA:3240,active:true,raw:[])[0].text.contains("未报告"),"PD is not Rp")
        check(CCReport.describe(levelMA:3000,active:false,raw:[])[0].text=="未连接","detached CC")
        let measured=PortPowerMerge.smcSample(channel:SMCPortPowerChannel(channel:1,present:true,volts:5,amps:1.5,uuid:"test"),portKey:"2/1")
        check(close(Meter.perPort(measured)?.v,5) && close(Meter.perPort(measured)?.w,7.5),"SMC port voltage and power")
        let model=Hardware.profile(chip:"Apple M1 Pro",model:"MacBookPro18,3")
        let fixture:[String:Double]=["Tp01":54.6,"Tp05":65.25,"Tp09":0,"Tp0T":Double.nan,"Te01":40.2,"Tg05":57.4,
                                    "TB0T":32.1,"TB2T":34.5,"TH0x":180,"TH0a":32.4,"TCHP":0,"F0Ac":0,"F1Ac":2400.1]
        var hot=a
        Hardware.collect(&hot,profile:model,read:{fixture[$0]})
        check(model.count==12 && model.flatMap{$0.keys}.count==28,"M1 Pro profile")
        check(close(hot.heat?["performance"],65.3) && close(hot.heat?["efficiency"],40.2),"CPU groups")
        check(hot.heat?["charger"]==nil && hot.heatSensors?["Tp0T"]==nil && close(hot.heat?["flash"],32.4),"omit invalid sensors")
        check(close(hot.temperature,34.5) && close(hot.heat?["battery"],34.5),"battery maximum")
        check(hot.heat?["F0Ac"]==0 && hot.heat?["F1Ac"]==2400,"fan zero distinct from missing")
        check(hot.battery==a.battery && hot.time==a.time,"thermal read preserves energy time and value")
        let legacy=try JSONDecoder().decode(Reading.self,from:JSONEncoder().encode(a))
        check(legacy.heat==nil && legacy.time==a.time,"legacy readings")
        let mixed=History.csv([legacy,hot]).components(separatedBy:"\r\n").filter{!$0.isEmpty}
        check(mixed.count==3 && Set(mixed.map{$0.components(separatedBy:",").count}).count==1 && mixed[0].contains("风扇1"),"CSV mixed records")
        let apple=CableAssessment(magSafe:true,vid:0x05ac,pid:0x7800,transport:"Idle")
        check(apple.matchesReference && apple.transport=="Idle" && apple.note.contains("无法证明"),"reported identity is not authentication")
        check(!CableAssessment(magSafe:false,vid:0x05ac,pid:0x7800,transport:nil).matchesReference,"no MagSafe assumption for USB-C")
        check(!CableAssessment(magSafe:true,vid:0x05ac,pid:nil,transport:nil).matchesReference,"missing product")
        // NVMe 02h wire order, units, unavailable values and attention states.
        var buffer=[UInt8](repeating:0,count:512)
        check(DriveHealth(buffer)==nil && DriveHealth([1,2,3])==nil,"empty or short SMART page")
        check(DriveHealth([UInt8](repeating:255,count:512))==nil,"unavailable SMART page")
        buffer[1]=49;buffer[2]=1;buffer[3]=100;buffer[4]=99;buffer[5]=3
        buffer[32]=2;buffer[49]=2;buffer[112]=18;buffer[129]=4;buffer[144]=3
        let normal=DriveHealth(buffer)!
        check(close(normal.temperatureC,31.85) && normal.spare==100 && normal.percentageUsed==3,"Kelvin temperature")
        check(normal.bytesRead==1_024_000 && normal.bytesWritten==262_144_000,"512000 byte data units")
        check(normal.mediaErrors==0 && normal.issues.isEmpty && normal.hours==1024 && normal.cycles==18 && normal.unsafeShutdowns==3,"lifetime counters")
        buffer[0]=1;buffer[5]=111;buffer[3]=98;buffer[160]=2;buffer[32]=0;buffer[56]=1
        let bad=DriveHealth(buffer)!
        check(bad.issues.count==4 && bad.percentageUsed==111 && bad.mediaErrors==2,"do not clamp estimates or silence warnings")
        check(bad.bytesRead==nil && bad.bytesWritten==nil,"zero and unrepresentable byte totals")
        var missing=DriveInfo(id:"disk10",model:"Test")
        check(missing.smart==nil && missing.headline.contains("未报告"),"unknown drive health")
        missing.status="Failing"
        check(!missing.alerts.isEmpty,"failing system status")
        check(StorageReader.physicalID("disk10") && !StorageReader.physicalID("disk1s1") && !StorageReader.physicalID("-disk") && !StorageReader.physicalID("disk"),"physical identifiers")
        let containers:[Fields]=[
            ["ContainerReference":"disk7","PhysicalStores":[["DeviceIdentifier":"disk10s2"]],"CapacityCeiling":10000,"CapacityFree":60],
            ["ContainerReference":"disk3","PhysicalStores":[["DeviceIdentifier":"disk1s2"]],"CapacityCeiling":120,"CapacityFree":60],
            ["ContainerReference":"disk4","PhysicalStores":[["DeviceIdentifier":"disk1s1"]],"CapacityCeiling":50,"CapacityFree":51],
            ["ContainerReference":"disk8","PhysicalStores":[["DeviceIdentifier":"disk1s3"],["DeviceIdentifier":"disk2s1"]],"CapacityCeiling":30,"CapacityFree":10]]
        let pools=StoragePool.on("disk1",in:containers)
        check(pools.map(\.id)==["disk3","disk8"] && pools.last?.shared==true && pools.first?.used==60,"isolate disk1 vs disk10, handle APFS stores")
        let old=DiskCounters(device:1,uptime:25,read:300,written:100)
        var instant=DiskCounters(device:1,uptime:27,read:500,written:180)
        check(instant.rate(after:old)?.read==100 && instant.rate(after:old)?.write==40,"storage rate using elapsed time")
        instant=DiskCounters(device:2,uptime:27,read:500,written:180)
        check(instant.rate(after:old)==nil,"reused BSD name")
        check(DiskCounters(device:1,uptime:27,read:200,written:180).rate(after:old)==nil,"counter reset")
        check(DiskCounters(device:1,uptime:65,read:500,written:180).rate(after:old)==nil,"suspend interval")
        let baseline=Date()
        var inspection=CableInspection(at:baseline)
        var cable=PortReport(id:"17/1",name:"MagSafe",active:true,headline:"",subtitle:"")
        cable.inputRail=true;cable.canCompareLoads=true;cable.cableKey="001";cable.cableAssessment=apple
        cable.faults=["过流":3];cable.limit=65;cable.contractMV=20000
        cable.ccState=CCState(active:true,status:"Idle",required:false)
        cable.events=[Fact("F1","电源就绪")]
        var recorded=[String]()
        func update(_ seconds:Double){
            inspection.update(cable,at:baseline.addingTimeInterval(seconds)){recorded.append($0)}
        }
        for i in 0..<30 {
            let amps=i<15 ? 0.5:1.5
            cable.meter=Meter(w:nil,v:20-amps*0.12,a:amps,origin:"mock")
            update(Double(2*i))
        }
        check(inspection.points.count==30 && inspection.signal?.required==false && recorded.isEmpty,"idle is not a verdict and no duplicate events")
        check(close(inspection.stats.pathMO,120) && close(inspection.stats.dropMV,120) && close(inspection.stats.spreadMV,120),"load and resistance regression")
        check(close(inspection.stats.fit,1) && close(inspection.stats.deviationMV,60),"fit and standard deviation")
        check(InputStats(Array(inspection.points.prefix(15))).dropMV==nil,"no spurious result at constant current")
        let reverse=inspection.points.map{InputPoint(time:$0.time,volts:40-$0.volts,amps:$0.amps)}
        check(InputStats(reverse).pathMO==nil && (InputStats(reverse).dropMV ?? 0)<0,"negative voltage drop does not create resistance")
        let changed=CCState(active:true,status:"Observing",required:true)
        check(inspection.observe(changed,at:baseline.addingTimeInterval(58.25)) != nil,"fast auth event")
        check(inspection.observe(changed,at:baseline.addingTimeInterval(58.5))==nil && inspection.observe(cable.ccState!,at:baseline.addingTimeInterval(58.1))==nil,"duplicate and old signal")
        cable.faults["过流"]=4;cable.contractMV=15000;cable.limit=45;cable.events.append(Fact("F0","已请求"))
        cable.meter=Meter(w:15,v:15,a:1,origin:"mock")
        update(60)
        check(inspection.points.count==1 && inspection.negotiations==1 && inspection.faultCount==1,"reset on renegotiation and count fault deltas")
        check(inspection.signalChanges==2 && recorded.count==2 && inspection.pd.count==2,"record authentication and PD changes")
        let connected=cable
        cable=PortReport(id:"17/1",name:"MagSafe",active:false,headline:"",subtitle:"")
        cable.ccState=CCState(active:false)
        update(62)
        check(inspection.points.isEmpty && inspection.disconnects==1 && inspection.ccDrops==1,"physical and transport disconnect")
        cable=connected;update(64)
        check(inspection.points.count==1 && inspection.reconnects==1 && inspection.pd.count==2,"replug")
        update(66);cable.cableKey="002";update(68)
        check(inspection.points.count==1,"separate changed identity")
        update(70);update(120)
        check(inspection.points.count==1 && inspection.reconnects==1,"restart baseline after sleep")
        cable.canCompareLoads=false;update(122)
        check(inspection.stats.pathMO==nil && inspection.stats.note.contains("恒压"),"exclude variable sources")
        cable.canCompareLoads=true;update(124);update(126)
        cable.changedSource=true;update(128)
        check(inspection.points.count==1,"source node replaced on same physical port")
        cable.inputRail=false;update(130)
        check(inspection.points.isEmpty,"exclude unmeasured output")
        let slot=PDO.decode(rawValue:(400 << 10)+324)
        check(slot == .fixed(voltage:20000,maxCurrent:3240),"PD 20V 3.24A")
        let pd=PDContract(activeRdo:0x558511D6,pdoSlots:[nil,nil,nil,nil,slot],pdoCount:5,eprPdoCount:0,maxPower:64800,capMismatch:false,srcTypes:0)
        check(pd.selectedPDO(for:pd.activeRdo)==slot && pd.selectedPDO(for:0)==nil,"RDO slot and missing selection")
        let pin=USBCPinMap.from(pinConfiguration:["tx1":"5","rx1":"1","sbu1":"1"],plugOrientation:1)
        check(pin?.topRow.count==12 && pin?.bottomRow.count==12 && pin?.topRow[1].signal == .dpLane(0),"USB-C pin map")
        let marker=PDVDO.decodeCableVDO(0x00020643,isActive:false)
        check(marker.eprCapable && marker.maxVolts==50 && marker.maxWatts==240,"5 A EPR VDO")
        check(PDVDO.decodeActiveCableVDO2(0x500).physicalConnection == .optical,"optical cable")
        check(PDEventRecord(event:.sourceReady,argument:0x81).isSourceReadyRejected,"rejected request")
        // Standalone EDID fixture, 1920 x 1080 at 60 Hz, no device identifiers.
        var edid=[UInt8](repeating:0,count:128)
        edid.replaceSubrange(0...7,with:[0,255,255,255,255,255,255,0])
        edid[18]=1;edid[19]=4;edid[20]=128;edid[24]=2
        edid.replaceSubrange(38..<54,with:Array(repeating:1,count:16))
        edid.replaceSubrange(54..<72,with:[0x02,0x3a,0x80,0x18,0x71,0x38,0x2d,0x40,0x58,0x2c,0x45,0,0,0,0,0,0,0x1e])
        edid[127]=0 &- edid.reduce(0,&+)
        let screen=EDIDInfo(Data(edid))
        check(screen?.preferredWidth==1920 && screen?.preferredHeight==1080 && screen?.preferredRefreshHz==60,"EDID 1080p")
        check(EDIDInfo(Data([0,255]))==nil,"truncated EDID")
        var u=Usage(a)
        u.add(b,after:a)
        check(close(u.incoming,12/1800) && close(u.externalWh,33/1800) && close(u.loadWh,21/1800),"Wh")
        u.add(reading(16,1000,12000),after:b)
        check(close(u.incoming,12/1800) && u.observed==2,"sleep gap")
        let root=FileManager.default.temporaryDirectory.appendingPathComponent("WattLens-\(UUID())")
        defer {try? FileManager.default.removeItem(at:root)}
        let db=Archive(),h=History()
        db.open(root,history:h)
        check(db.enabled && db.problem==nil,"SQLite open")
        for r in [a,b,c,d,d,a,reading(120,-1500,-18000,false)] { db.record(r) }
        check(db.usage.count==3 && db.usage[1].samples==2 && close(db.usage[1].outgoing,18/1800),"charge discharge and gap split")
        var p=PortReport(id:"2/1",name:"USB-C 1",active:true,headline:"test",subtitle:"")
        p.cableKey="ab120f";p.limit=65;p.faults=["过流":0]; p.meter=Meter(w:12,v:12,a:1,origin:"fixture")
        check(db.addCable(p,name:"A") && !db.addCable(p,name:"B"),"unique marker")
        let t=Date()
        db.ingest(HardwareReport(time:t,ports:[p]))
        p.faults["过流"]=1
        db.ingest(HardwareReport(time:t.addingTimeInterval(2),ports:[p]))
        check(db.cables.first?.visits.count==1 && db.observations.first?.alarm==true,"warning timeline")
        check(db.cables.first?.verdict=="最近有提示","verdict")
        let other=PortReport(id:"2/1",name:"USB-C 1",active:false,headline:"empty",subtitle:"")
        db.ingest(HardwareReport(time:t.addingTimeInterval(4),ports:[other]))
        db.ingest(HardwareReport(time:t.addingTimeInterval(6),ports:[p]))
        check(db.cables.first?.visits.count==2 && db.observations.first?.text.contains("短时重新连接")==true,"replug")
        db.rename("ab120f","测试线")
        db.close()
        let reload=Archive()
        reload.open(root,history:h)
        check(h.rows.count==5 && reload.usage.count==3 && reload.problem==nil,"reopen samples")
        check(reload.cables.first?.name=="测试线" && !reload.observations.isEmpty,"reopen cable")
        check(close(h.rows[2].battery,-18) && close(h.rows[0].adapter?.selected?.watts,64.8),"reopen signs and PD")
        reload.forget("ab120f");reload.close()
        let third=Archive()
        third.open(root,history:History())
        check(third.cables.isEmpty,"delete persisted cable")
        third.close()
        let series=History()
        let now=Date()
        for n in 0..<43200 {
            var r=a
            r.time=now.addingTimeInterval(Double(2*n-86400+(n>=21000 ? 18:0)))
            r.battery=n==13568 ? -42:10
            series.record(r,now:now)
        }
        let plot=series.plot(seconds:86400)
        check(plot.count<4000 && plot.contains{$0.battery == -42},"peak preserving reduction")
        check(plot.filter{$0.gapBefore==true}.count==1,"gap visibility after reduction")
        check(series.plot(seconds:60).count==31,"minute plot")
        // Independent journal to avoid altering user history or system settings.
        let jFolder=root.appendingPathComponent("journal",isDirectory:true)
        let store=Archive(),seed=History()
        store.open(jFolder,history:seed)
        let journal=Journal(store)
        journal.open(seed)
        let fixtureCells=Reading.read(battery:["CellVoltage":[4161,4150,4157,0]])
        check(fixtureCells?.cellsMV==[4161,4150,4157],"cell channels padded with zero")
        check(Reading.read(battery:["CellVoltage":[12,2150]])?.cellsMV==nil,"invalid cell samples")
        let baseline3=Calendar.current.startOfDay(for:Date()).addingTimeInterval(300)
        func testReading(_ t:Double,_ level:Int=40,_ plugged:Bool=true)->Reading {
            var r=reading(t,plugged ? 1000:-1000,plugged ? 12000:-12000,plugged)
            r.time=baseline3.addingTimeInterval(t);r.percent=level;r.temperature=34+t/3600
            r.design=6000;r.fullCapacity=4800;r.cycles=205;r.heat=["performance":68]
            return r
        }
        journal.record(testReading(0),p,label:"Fixture")
        journal.beginTest(testReading(0),p,label:"Fixture")
        for i in 1...30 {journal.record(testReading(Double(i)*2),p,label:"Fixture")}
        check(journal.test==nil && journal.runs.first?.manual==true,"automatic trial end")
        check(close(journal.runs.first?.stored,12.0/60) && close(journal.runs.first?.avgInput,33),"trial energy and input")
        check(close(journal.runs.first?.share,100*12/33) && close(journal.runs.first?.avgLoad,21),"measured share and load")
        check(journal.runs.first?.points.count==31 && journal.runs.first?.faultCount==0,"sample series")
        check(close(journal.days.first?.ratio,80) && journal.days.first?.cycle==205,"daily battery health")
        let disconnected=testReading(62,50,false)
        journal.record(disconnected,nil,label:nil)
        check(journal.charge==nil && journal.runs.count==2 && journal.runs.first?.reason=="电源断开","auto charge report on disconnect")
        journal.sleep(disconnected,at:baseline3.addingTimeInterval(64))
        journal.wake(at:baseline3.addingTimeInterval(3664))
        journal.record(testReading(3665,46,false),nil,label:nil)
        check(journal.naps.first?.delta==4 && close(journal.naps.first?.perHour,4),"sleep attributed by two endpoints")
        check(store.observations.contains(where:{$0.alarm && $0.text.contains("睡眠掉电")}),"sleep alert")
        let acNap=Nap(start:baseline3,end:baseline3.addingTimeInterval(1800),from:73,to:71,externalBefore:true,externalAfter:false)
        check(acNap.perHour==nil,"mixed power nap")
        let tiny=Nap(start:baseline3,end:baseline3.addingTimeInterval(30),from:73,to:72,externalBefore:false,externalAfter:false)
        check(tiny.perHour==nil,"short nap not annualized")
        check(close(journal.days.first?.active,62),"sleep not integrated")
        var sample=Pulse(time:baseline3.addingTimeInterval(3700))
        sample.dt=2;sample.down=700;sample.up=300;sample.write=3200;sample.read=800
        journal.live(sample,heat:"正常",health:normal,status:"Verified")
        check(journal.days.first?.written==6400 && journal.days.first?.download==1400 && journal.days.first?.wear==3,"disk, traffic and wear")
        sample.perf=1300;sample.maximum=3200;sample.cpu=82
        journal.live(sample,heat:"较高",health:normal,status:"Verified")
        sample.time=sample.time.addingTimeInterval(13)
        journal.live(sample,heat:"较高",health:normal,status:"Verified")
        check(journal.lowClock,"sustained pressure and clock drop")
        journal.live(sample,heat:"正常",health:normal,status:"Verified")
        check(!journal.lowClock,"power saving not mistaken for thermal throttling")
        var alarm=AlarmGate()
        check(!alarm.crossed("t",true,now:baseline3,delay:20),"wait for threshold")
        check(alarm.crossed("t",true,now:baseline3.addingTimeInterval(21),delay:20),"sustained threshold")
        check(!alarm.crossed("t",true,now:baseline3.addingTimeInterval(40),delay:20),"cooldown")
        let csv3=Traffic.parse(",bytes_in,bytes_out,\nMy.App.9000,111,101,\nproc.2212,3,4,\nnegative.1,-30,20,\n")
        check(csv3.count==2 && csv3[9000]?.id=="My.App" && csv3[9000]?.sum==212,"process network snapshot")
        journal.close();store.close()
        let back=Archive(),restored=History()
        back.open(jFolder,history:restored)
        let j2=Journal(back);j2.open(restored)
        check(j2.runs.count==2 && j2.naps.count==1 && j2.days.first?.written==25600 && back.problem==nil,"journal survives restart")
        j2.close();back.close()
        var correlationFixture=[DayLog]()
        for i in 0...8 {
            var day=DayLog(id:Calendar.current.date(byAdding:.day,value:i,to:baseline3)!)
            day.design=5000;day.full=4500-i*i;day.active=3600
            day.thermalSum=Double(28+i);day.thermalCount=1
            correlationFixture.append(day)
        }
        check(close(HeatAssociation(correlationFixture).coefficient,-1),"thermal and capacity association")
        check(HeatAssociation(Array(correlationFixture.prefix(7))).coefficient==nil,"insufficient paired days")
        check(HeatAssociation([correlationFixture[0],correlationFixture[2]]).count==0,"no bridging day gaps")

        // A real second connection and failing triggers. Never use the live store.
        for fault in ["busy","insert","delete","restart"] {
            let folder=root.appendingPathComponent("sqlite-"+fault)
            let ar=Archive()
            ar.open(folder,history:History())
            var writer:OpaquePointer?
            check(sqlite3_open(folder.appendingPathComponent("Readings.sqlite3").path,&writer)==SQLITE_OK,"open fault writer")
            defer {sqlite3_close(writer)}
            func sql(_ text:String)->Int32 {sqlite3_exec(writer,text,nil,nil,nil)}
            func rowCount()->Int {
                var stmt:OpaquePointer?
                defer {sqlite3_finalize(stmt)}
                guard sqlite3_prepare_v2(writer,"SELECT count(*) FROM samples WHERE t>0",-1,&stmt,nil)==0,sqlite3_step(stmt)==SQLITE_ROW else {return -1}
                return Int(sqlite3_column_int(stmt,0))
            }
            if fault=="busy" {
                check(sql("BEGIN IMMEDIATE")==0,"hold second writer")
            } else if fault=="delete" {
                check(sql("INSERT INTO samples VALUES(-10,x'01'); CREATE TRIGGER fault BEFORE DELETE ON samples BEGIN SELECT RAISE(ABORT,'cleanup failed'); END")==0,"deny cleanup")
            } else {
                check(sql("CREATE TRIGGER fault BEFORE INSERT ON samples BEGIN SELECT RAISE(ABORT,'insert failed'); END")==0,"deny inserts")
            }
            let timer=ProcessInfo.processInfo.systemUptime
            for i in 0..<15 {ar.record(reading(Double(i*2),1000,12000))}
            check(ProcessInfo.processInfo.systemUptime-timer<0.2,"nonblocking delivery")
            ar.waitForWrites()
            check(ar.problem != nil && rowCount()==0,"atomic failure "+fault)
            ar.acknowledgeProblem();check(ar.problem==nil,"dismiss failure")
            if fault=="restart" {ar.close()}
            check(sql(fault=="busy" ? "ROLLBACK":"DROP TRIGGER fault")==0,"writer released "+fault)
            if fault=="restart" {
                let second=Archive(),restored=History()
                second.open(folder,history:restored)
                check(restored.rows.count==15,"recover after exit")
                second.close()
            } else {
                ar.flush();ar.waitForWrites()
                check(ar.problem==nil,"error cleared")
                ar.close()
            }
            check(rowCount()==15 && !FileManager.default.fileExists(atPath:folder.appendingPathComponent("Pending-v1.json").path),"retry exactly once "+fault)
        }

        // Recovery must keep the original pending bytes, allow healthy history
        // to open and keep writing to a new buffer without duplicate inserts.
        do {
            let dir=root.appendingPathComponent("damaged")
            let db=Archive()
            db.open(dir,history:History())
            db.record(Reading(time:Date().addingTimeInterval(-3),measured:true,flow:.unknown,load:8))
            db.close()
            let url=dir.appendingPathComponent("Pending-v1.json")
            let damaged=Data("[{\"kind\":1,\"payload\":".utf8)
            try damaged.write(to:url)
            let restored=Archive(),rows=History()
            restored.open(dir,history:rows)
            check(restored.enabled && rows.rows.count==1 && restored.problem != nil,"pending buffer isolation")
            restored.record(Reading(time:Date(),measured:true,flow:.unknown,load:9))
            restored.close()
            let copies=try FileManager.default.contentsOfDirectory(at:dir,includingPropertiesForKeys:nil).filter{$0.lastPathComponent.hasPrefix("Unreadable-")}
            check(copies.count==1 && (try? Data(contentsOf:copies[0]))==damaged,"keep original bytes")
            let final=Archive(),history=History()
            final.open(dir,history:history)
            check(final.problem==nil && history.rows.compactMap(\.load)==[8,9],"durable post-recovery writes")
            final.close()
        }
        do {
            let day=Calendar.current.startOfDay(for:Date())
            var a=Reading(time:day.addingTimeInterval(-1),measured:true,external:true,percent:85,flow:.idle,battery:-12,load:6,temperature:32)
            var b=a;b.time=day.addingTimeInterval(1);b.battery=12;b.load=18;b.temperature=36
            let split=Journal(Archive())
            split.record(a,nil,label:nil);split.record(b,nil,label:nil)
            let pulse=Pulse(time:b.time,up:10,down:5,write:100,read:80,dt:2)
            split.live(pulse,heat:nil,health:nil,status:nil)
            let days=split.days
            check(days.count==2 && days.allSatisfy{$0.active==1 && $0.habits?.valid==1 && $0.thermalCount==1},"midnight time split")
            check(close(days[0].charge,6/3600) && days[0].drain==0 && close(days[1].drain,6/3600) && days[1].charge==0,"split zero crossing")
            check(close(days[0].load,15/3600) && close(days[1].load,9/3600),"split linear load")
            check(days.allSatisfy{$0.upload==10 && $0.download==5 && $0.written==100 && $0.read==80 && $0.diskSeconds==1},"split throughput")
            check(days[0].mean==36 && days[1].mean==32,"no synthetic temperatures")
            b.gapBefore=true
            let gap=Journal(Archive());gap.record(a,nil,label:nil);gap.record(b,nil,label:nil)
            check(gap.days.allSatisfy{$0.active==0 && $0.charge==0 && $0.drain==0},"no midnight bridge")
            a.time=day.addingTimeInterval(-2);b.time=day;b.gapBefore=false
            let boundary=Journal(Archive());boundary.record(a,nil,label:nil);boundary.record(b,nil,label:nil)
            check(boundary.days.first?.active==0 && boundary.days.last?.active==2,"exact midnight boundary")
        }

        let slow=Archive(),slowJournal=Journal(slow)
        func lowRate(_ seconds:Double)->Reading {
            var result=a;result.livePower=nil;result.time=baseline3.addingTimeInterval(seconds)
            return result
        }
        for t in [0.0,30,60] {
            let v=lowRate(t)
            slow.record(v);slowJournal.record(v,p,label:nil)
            if t==0 {slowJournal.beginTest(v,p,label:nil)}
        }
        check(close(slow.current?.incoming,0.2) && close(slowJournal.days.first?.charge,0.2),"slow daily and segment energy")
        check(slowJournal.runs.first?.reason=="60 秒测试完成" && close(slowJournal.runs.first?.stored,0.2),"slow manual test")
        let missingPort=Journal(Archive())
        missingPort.record(a,p,label:nil);missingPort.beginTest(a,p,label:nil)
        missingPort.record(b,nil,label:nil)
        check(missingPort.test != nil && missingPort.charge != nil,"single missing port")
        missingPort.record(reading(4,1000,12000),p,label:nil)
        check(missingPort.test?.railSpan==0,"unattributed gap excluded")
        let future=Archive(),futureJournal=Journal(future)
        for i in [3600.0,0,2,4] {
            let row=reading(i,1000,12000)
            future.record(row,now:row.time);futureJournal.record(row,nil,label:nil,clock:row.time)
        }
        check(future.current?.samples==3 && close(futureJournal.charge?.span,4),"clock rewind resumes history")
        let tinyFlows=Archive()
        for i in 0..<12 {tinyFlows.record(reading(Double(i*2),i%2==0 ? 5:-5,i%2==0 ? 60:-60))}
        check(tinyFlows.usage.count==1 && tinyFlows.observations.isEmpty,"noise near zero")
        var suspect=a
        suspect.heat=["graphics":9.2,"performance":52]
        suspect.screenGPU(model:"MacBookPro18,3")
        check(suspect.suspectGPU==9.2 && suspect.heat?["graphics"]==nil,"preserve suspicious reading separately")
        var quality=a
        quality.heat=["graphics":9.2,"performance":12]
        quality.screenGPU(model:"MacBookPro18,3")
        check(quality.heat?["graphics"]==9.2,"cold environment")
        let cancelled=ToolRun("/usr/bin/touch",[root.appendingPathComponent("should-not-exist").path])
        cancelled.cancel()
        check(cancelled.run(timeout:1)==nil && !FileManager.default.fileExists(atPath:root.appendingPathComponent("should-not-exist").path),"cancel before spawn")
        check(memorySize(17179869184)=="16 GiB" && diskSize(17179869184)=="17.18 GB","memory and disk units")
        let oldAlarm=try JSONDecoder().decode(AlarmSettings.self,from:Data(#"{"cpu":84}"#.utf8))
        check(oldAlarm.cpu==84 && oldAlarm.battery==42,"legacy alarm migration")

        func tableMHz(_ numbers:[UInt32])->[Double] {
            var pairs=numbers.flatMap{[$0,UInt32(900)]}
            var out=[Double](repeating:0,count:48)
            let n=WLDecodeDVFS(&pairs,Int32(numbers.count),&out,48,0)
            return Array(out.prefix(Int(n)))
        }
        check(tableMHz([600000000,2064000000])==[600,2064],"Hz clusters")
        check(tableMHz([1200000,4512000,0])==[1200,4512],"kHz and padding")
        check(tableMHz([1344000,4380000])==[1344,4380] && tableMHz([1308000,4608000])==[1308,4608],"alternate cluster rates")
        check(tableMHz([600000,0,4500000]).isEmpty && tableMHz([1,500000]).isEmpty,"reject ambiguous holes and bad units")
        check(WLStateIndex("V2P4",0)==2 && WLStateIndex("P0",0)==0 && WLStateIndex("P1",1)==0 && WLStateIndex("OFF",1) == -1,"residency names")

        let desktopRail=RailSnapshot(time:Date(),voltsMV:nil,ampsMA:nil,batteryMW:nil,input:42,load:36,volts:20,amps:2.1,temp:nil,full:nil,plugged:nil,fcc:nil)
        var desk=Sensor.systemReading(desktopRail)
        Hardware.collect(&desk,profile:model,read:{fixture[$0]})
        check(desk.systemOnly==true && desk.battery==nil && desk.percent==nil && desk.temperature==nil,"desktop never creates battery values")
        check(desk.heat?["performance"]==65.3 && desk.heat?["F1Ac"]==2400 && desk.load==36 && desk.thermalPressure != nil,"desktop host telemetry")
        let deskFolder=root.appendingPathComponent("desktop")
        let deskStore=Archive()
        deskStore.open(deskFolder,history:History())
        let dj=Journal(deskStore)
        for i in 0..<15 {
            desk.time=baseline3.addingTimeInterval(Double(i*2))
            deskStore.record(desk);dj.record(desk,nil,label:nil)
        }
        dj.flush();deskStore.waitForWrites()
        check(deskStore.usage.isEmpty && close(dj.days.first?.load,0.28),"desktop host energy without battery segments")
        deskStore.close()
        let m5=Hardware.profile(chip:"Apple M5 Max",model:"Mac17,7",discovered:["Tp1a","Tg3E","Ts2L","OTHER"])
        check(m5.contains{$0.id=="graphics" && $0.keys.contains("Tg3E")} && m5.contains{$0.keys.contains("Tp1a")},"discover new chip sensors")
        let sliding=History()
        for i in 0..<2600 {
            var r=a;r.time=now.addingTimeInterval(Double(i-2600)*2)
            sliding.record(r,now:now)
        }
        sliding.record(nil,now:now.addingTimeInterval(86400-4000))
        check(sliding.rows.count==2000 && sliding.plot(seconds:86400).count<1800,"rolling history with nonzero index")

        let oldDir=root.appendingPathComponent("oldcables")
        let writer=Archive()
        writer.open(oldDir,history:History())
        var oldCable=KnownCable(id:"ab120f",name:"保留",note:"")
        for i in 0..<210 {
            let stamp=now.addingTimeInterval(-Double(2*i))
            oldCable.visits.append(CableVisit(start:stamp,end:stamp,port:"test",result:"ok",issues:[],identity:String(i)))
        }
        writer.save(2,oldCable.id,now,oldCable);writer.close()
        let upgraded=Archive();upgraded.open(oldDir,history:History());upgraded.waitForWrites()
        check(upgraded.cables.first?.visits.count==200,"limit active cable history")
        var savedVisits=0
        upgraded.query("SELECT v FROM log WHERE kind=7",CableVisit.self){_ in savedVisits+=1}
        check(savedVisits==210,"migrate full cable timeline")
        upgraded.close()
        let next=Archive();next.open(oldDir,history:History())
        check(next.cables.first?.visits.first?.identity=="0" && next.cables.first?.visits.count==200,"reload normalized visits")
        next.forget(oldCable.id);next.waitForWrites()
        savedVisits=0
        next.query("SELECT v FROM log WHERE kind=7",CableVisit.self){_ in savedVisits+=1}
        check(savedVisits==0,"delete only requested cable visits")
        next.close()
        do {
            let trendDir=root.appendingPathComponent("Trends")
            let first=Archive(),seed=History()
            first.open(trendDir,history:seed)
            var noInput=b;noInput.input=nil;noInput.load=70
            first.record(a);first.record(noInput);first.close()
            for _ in 1...2 {
                let test=Archive(),h=History()
                test.open(trendDir,history:h)
                let journal=Journal(test);journal.open(h)
                for length in [7,30,365] {
                    let plot=TrendStore.plot(test,signal:.load,days:length)
                    check(plot.summary.n==2 && plot.summary.lo==21 && plot.summary.hi==70 && close(plot.summary.average,45.5),"trend backfill extrema and reopen")
                    check(plot.focused.slots.count<=2 && plot.focused.summary.n==2,"fit existing trend")
                    check(plot.slots.contains{$0.average==nil},"trend gaps")
                    let input=TrendStore.plot(test,signal:.input,days:length)
                    check(input.summary.n==1 && input.summary.average==33,"trend missing input excluded")
                }
                journal.close();test.close()
            }
            var high=a,hot=b
            high.percent=100;hot.percent=100;high.temperature=36;hot.temperature=38
            var day=DayLog(id:start)
            day.collect(hot,last:high)
            check(day.habits?.full==2 && day.habits?.warm==2 && day.habits?.high==2,"measured habit time")
            hot.time=hot.time.addingTimeInterval(300)
            day.collect(hot,last:high)
            check(day.habits?.valid==2,"exclude unobserved time")
            hot.heat=["F0Ac":0,"F0Mx":6000,"F0Tg":2300,"F0Mn":2000]
            check(FanInfo.all(hot).first?.percent==0 && FanInfo.all(hot).first?.target==2300,"stopped fan with target")
            hot.heat=["F1Ac":5100,"F1Mx":0]
            check(FanInfo.all(hot).first?.percent==nil,"invalid fan maximum")
            let clues=SleepClues.parse([["Process Name":"A","AssertionTrueType":"PreventUserIdleSystemSleep"],["AssertType":"PreventUserIdleDisplaySleep","Process Name":"B"],["AssertType":"PreventSystemSleep","AssertLevel":0,"Process Name":"C"]])
            check(clues.system==["A"] && clues.display==["B"],"sleep categories")
            let napJournal=Journal(Archive())
            napJournal.sleep(c,at:start,assertions:clues);napJournal.wake(at:start.addingTimeInterval(1),signal:"LidOpen")
            napJournal.record(d,nil,label:nil)
            check(napJournal.naps.first?.assertions==clues && napJournal.naps.first?.wakeSignal=="LidOpen","sleep evidence retained")
            var noCharge=a;noCharge.flow = .idle;noCharge.battery=0;noCharge.percent=80
            let unknown=ChargeSignals(paused:nil,idleCode:512,slowCode:0,thermalCounter:21)
            check(unknown.describe(noCharge).contains("没有给出"),"80 percent and counter not attribution")
            let held=ChargeSignals(paused:true,idleCode:0,slowCode:4,thermalCounter:10)
            check(held.describe(noCharge).contains("暂缓") && held.describe(a).contains("慢充"),"prioritize real flow")
        }
        do {
            let tag="DO_NOT_SHARE-用户名称-938281"
            var external=DriveInfo(id:"disk3",model:tag,location:false,ssd:true,bus:"USB",firmware:tag,size:1e12,registryID:999,usbRegistry:901)
            var usb=PortReport(id:tag,name:tag,active:true,headline:tag,subtitle:tag)
            usb.topology=[LinkNode(tag,0,registry:900,speed:4),LinkNode(tag,1,registry:901,speed:2),LinkNode(tag,1,registry:902,speed:4)]
            usb.cableName=tag;usb.cableKey=tag;usb.cableNote=tag
            let path=DriveLink.resolve(external,in:[usb])
            check(close(path?.theoreticalMB,60) && path?.node.depth==1,"read device speed not upstream speed")
            check(DriveLink.resolve(external,in:[usb,usb])==nil,"ambiguous routes suppressed")
            external.usbRegistry=902
            check(DriveLink.resolve(external,in:[usb])?.theoreticalMB==1250,"two devices one hub")
            external.usbRegistry=nil
            check(DriveLink.resolve(external,in:[usb])==nil,"no guesses for missing ID")
            external.usbRegistry=901;external.location=true
            check(DriveLink.resolve(external,in:[usb])==nil,"no match for internal storage")
            external.location=false
            let h=HardwareReport(ports:[usb],screens:[ScreenReport(id:tag,name:tag,result:tag,detail:tag,warning:true,facts:[],modes:[tag],edid:tag)])
            let visit=CableVisit(start:start,end:start,port:tag,result:tag,issues:[tag],identity:tag)
            let cable=KnownCable(id:tag,name:tag,note:tag,visits:[visit])
            var r=a;r.adapter?.port=tag;r.livePower=tag
            let run=PowerRun(r,usb,manual:true,label:tag)
            for share in [ShareReport.diagnostic(r,h,[external]),ShareReport.links(h,cables:[cable]),ShareReport.compare(run,run)] {
                let raw=try share.render(json:true)
                let obj=try JSONSerialization.jsonObject(with:raw) as? [String:Any]
                check(obj?["format"] as? Int==1 && (obj?["blocks"] as? [Any])?.isEmpty==false,"report schema")
                for text in [raw,try share.render(json:false)] {
                    check(!String(decoding:text,as:UTF8.self).contains(tag),"privacy whitelist")
                }
            }
            let d=root.appendingPathComponent("Profiles")
            let db=Archive(),book=ChargerBook(),externalBook=ExternalBook()
            db.open(d,history:History());book.open(db);externalBook.open(db)
            book.add(a,prior:nil,switched:false,port:nil,errors:0)
            book.add(b,prior:a,switched:false,port:usb,errors:3)
            check(book.rows.count==1 && book.rows.first?.faults==3 && book.rows.first?.seconds==2 && book.rows.first?.mean==33,"charger aggregation")
            var other=b;other.time=other.time.addingTimeInterval(2)
            other.adapter?.options=[PowerOption(5000,3000)!,PowerOption(20000,3250)!]
            book.add(other,prior:b,switched:true,port:nil,errors:0)
            check(book.rows.count==2 && book.rows.first?.seconds==0,"different offer avoids cross-source integration")
            var reordered=other;reordered.adapter?.options.reverse()
            check(ChargerProfile.signature(other)==ChargerProfile.signature(reordered),"ignore offer ordering")
            check(ChargerProfile.signature(c)==nil,"unplugged never profiled")
            func recordDisk(_ time:Double,_ n:UInt64) {
                externalBook.update([external],[DiskCounters(device:999,uptime:time,read:n,written:n*2)],ports:[usb],at:start.addingTimeInterval(time),db:db)
            }
            recordDisk(10,10);recordDisk(20,100);recordDisk(30,40);recordDisk(70,500)
            check(externalBook.rows.first?.bytesRead==90 && externalBook.rows.first?.bytesWritten==180 && externalBook.rows.first?.seconds==10,"counter resets and gaps")
            externalBook.update([],[],ports:[],at:start.addingTimeInterval(71),db:db)
            recordDisk(80,601)
            check(externalBook.rows.count==2 && externalBook.rows.first?.seconds==0,"new disk segment")
            externalBook.flush(db);book.flush(db);db.close()
            let resumed=Archive(),book2=ChargerBook(),external2=ExternalBook()
            resumed.open(d,history:History());book2.open(resumed);external2.open(resumed)
            check(book2.rows.count==2 && book2.rows.last?.faults==3 && book2.active==nil,"charger history restored")
            check(external2.rows.count==2 && external2.rows.last?.bytesWritten==180,"external history restored")
            resumed.close()
        }
        print("\(count) advanced checks passed")
    }
}
