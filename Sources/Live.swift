import Foundation
import IOKit
import AppKit

struct Pulse {
    var time=Date()
    var cpu:Double?, gpu:Double?, memory:Double?, total:Double?, wired:Double?, compressed:Double?
    var swap:Double?, swapTotal:Double?, swapOut:Double?
    var pressure=0
    var gpuMHz:Double?,perf:Double?, efficiency:Double?, maximum:Double?
    var cpuW:Double?, appW:Double?, gpuW:Double?, memoryW:Double?, displayW:Double?, aneW:Double?
    var up:Double?, down:Double?, write:Double?, read:Double?
    var n=0
    var dt=0.0
    var memoryPercent:Double? {
        guard let memory,let total,total>0 else {return nil}
        return memory/total*100
    }
    var pressureLabel:String {
        switch pressure {case 1:return "正常";case 2:return "偏高";case 4:return "很高";default:return "未报告"}
    }
    var busySlow:Bool {
        guard let cpu,let perf,let maximum else {return false}
        return cpu>65 && perf<maximum*0.75
    }
}
struct ProcessLine:Identifiable {
    let id:Int32,parent:Int32,label:String,memory:Double,start:Date?
    var cpu:Double?,watts:Double?,wakeups:Double?
}
struct Workload:Identifiable {
    var id:String
    var processes=0, memory=0.0
    var members=[ProcessLine]()
    var cpu:Double?, watts:Double?, gpu:Double?, writes:Double?, reads:Double?
}
struct LiveResult {
    var point:Pulse
    var rows:[Workload]
    var labels:[Int32:String]
    var processInterval:Double=0
    var scannedProcesses=true
}

extension Sensor {
    static func gpuActivity(clients:Bool=true)->(Double?,[Int32:Double]) {
        let accelerator=IOServiceGetMatchingService(kIOMainPortDefault,IOServiceMatching("IOAccelerator"))
        guard accelerator != 0 else {return (nil,[:])}
        defer {IOObjectRelease(accelerator)}
        func prop(_ h:io_object_t,_ key:String)->Any? {
            IORegistryEntryCreateCFProperty(h,key as CFString,nil,0)?.takeRetainedValue()
        }
        let fields=prop(accelerator,"PerformanceStatistics") as? Fields
        let busy=(fields?["Device Utilization %"] as? NSNumber)?.doubleValue
        guard clients else {return (busy,[:])}
        var table=[Int32:Double](),it:io_iterator_t=0
        if IORegistryEntryGetChildIterator(accelerator,kIOServicePlane,&it)==KERN_SUCCESS {
            defer {IOObjectRelease(it)}
            while true {
                let h=IOIteratorNext(it)
                guard h != 0 else {break}
                defer {IOObjectRelease(h)}
                var all:Unmanaged<CFMutableDictionary>?
                guard IOObjectConformsTo(h,"IOGPUDeviceUserClient") != 0,
                      IORegistryEntryCreateCFProperties(h,&all,nil,0)==KERN_SUCCESS,
                      let props=all?.takeRetainedValue() as? Fields,
                      let s=props["IOUserClientCreator"] as? String,s.hasPrefix("pid "),
                      let pid=Int32(s.dropFirst(4).prefix(while:{$0.isNumber})),
                      let usage=props["AppUsage"] as? [Fields] else {continue}
                for item in usage {
                    if let ns=item["accumulatedGPUTime"] as? NSNumber {table[pid,default:0]+=ns.doubleValue}
                }
            }
        }
        return (busy.flatMap{(0...100).contains($0) ? $0:nil},table)
    }
}

// Confine host counters, process baselines and IOReport subscriptions to one queue.
final class LiveSampler: @unchecked Sendable {
    private let queue=DispatchQueue(label:"local.wattlens.metrics",qos:.utility)
    private var host=WLHost()
    private var old=[Int32:WLProc](), oldGPU=[Int32:Double]()
    private var previous:Date?
    private var diskLast:DiskCounters?
    private var busy=false
    @MainActor private var lastRequest:TimeInterval = -1
    @MainActor private var lastProcessScan:TimeInterval = -20
    private var processTime:Date?
    @MainActor func tick(drive:DriveInfo?,detailed:Bool=true,_ receive:@escaping @MainActor(LiveResult)->Void) {
        let uptime=ProcessInfo.processInfo.systemUptime
        guard !busy,uptime-lastRequest>=0.2 else {return}
        lastRequest=uptime
        busy=true
        var apps=[Int32:String]()
        let scan=detailed || uptime-lastProcessScan>=9
        if scan {lastProcessScan=uptime}
        for app in (scan ? NSWorkspace.shared.runningApplications:[]) where app.activationPolicy == .regular {
            if let s=app.localizedName {apps[app.processIdentifier]=s}
        }
        let frozen=apps
        queue.async {
            let result=autoreleasepool {self.read(frozen,drive,scan:scan)}
            DispatchQueue.main.async {self.busy=false;receive(result)}
        }
    }
    func finish(){queue.async {WLStopReports()}}
    private func read(_ apps:[Int32:String],_ drive:DriveInfo?,scan:Bool)->LiveResult {
        let now=Date()
        let elapsed=previous.map{now.timeIntervalSince($0)} ?? 0
        let valid=(0.2...7).contains(elapsed)
        var h=WLHost()
        WLReadHost(&h,elapsed)
        let (util,gpus)=Sensor.gpuActivity(clients:scan)
        var frame=Pulse(time:now)
        frame.dt=valid ? elapsed:0
        if valid,h.busy>=host.busy,h.idle>=host.idle {
            let used=Double(h.busy-host.busy), idle=Double(h.idle-host.idle)
            if used+idle>0 {frame.cpu=100*used/(used+idle)}
        }
        if valid, h.links>0,h.linkMask==host.linkMask,h.rx>=host.rx,h.tx>=host.tx {
            frame.up=Double(h.tx-host.tx)/elapsed;frame.down=Double(h.rx-host.rx)/elapsed
        }
        let io=drive.flatMap{StorageReader.counters($0)}
        if valid,let rate=io?.rate(after:diskLast) {frame.write=rate.write;frame.read=rate.read}
        diskLast=io
        frame.gpu=util
        if h.total>0 && h.mem>0 {
            frame.total=Double(h.total);frame.memory=Double(min(h.mem,h.total))
            frame.wired=Double(h.wired);frame.compressed=Double(h.compressed)
            frame.pressure=Int(h.pressure)
            frame.swap=Double(h.swapUsed);frame.swapTotal=Double(h.swapTotal)
            if valid,h.swapOut>=host.swapOut {frame.swapOut=Double(h.swapOut-host.swapOut)/elapsed}
        }
        func positive(_ n:Double)->Double? {n.isFinite && n>0 ? n:nil}
        frame.gpuMHz=positive(h.gpuMHz);frame.perf=positive(h.perfMHz);frame.efficiency=positive(h.effMHz);frame.maximum=positive(h.maxMHz)
        frame.cpuW=positive(h.wattsCPU);frame.gpuW=positive(h.wattsGPU)
        frame.memoryW=positive(h.wattsRAM);frame.aneW=positive(h.wattsANE)
        if Hardware.chip.hasPrefix("Apple M1") || Hardware.chip.hasPrefix("Apple M4") {
            frame.displayW=Sensor.rail.number("PDBR").flatMap{(0...60).contains($0) ? $0:nil}
        }
        host=h;previous=now
        guard scan else {return LiveResult(point:frame,rows:[],labels:[:],scannedProcesses:false)}
        let interval=processTime.map{now.timeIntervalSince($0)} ?? 0
        let comparable=valid && (0.2...14).contains(interval)
        processTime=now
        var buf=[WLProc](repeating:WLProc(),count:4096)
        let n=Int(WLProcesses(&buf,4096))
        var current=[Int32:WLProc](),names=[Int32:String]()
        for proc in buf.prefix(n) {
            current[proc.pid]=proc
            var c=proc.name
            let label=withUnsafeBytes(of:&c){String(decoding:$0.prefix(while:{$0 != 0}),as:UTF8.self)}
            names[proc.pid]=label.isEmpty ? "PID \(proc.pid)":label
        }
        var grouped=[String:Workload](), labels=[Int32:String](),gpuTotal=0.0
        for (pid,p) in current {
            var key=names[pid] ?? "PID \(pid)",parent=pid
            for _ in 0..<8 {
                if let app=apps[parent] {key=app;break}
                guard let next=current[parent]?.parent,next>1,next != parent else {break}
                parent=next
            }
            labels[pid]=key
            var line=grouped[key] ?? Workload(id:key)
            line.processes+=1;line.memory+=Double(p.mem)
            var child=ProcessLine(id:pid,parent:p.parent,label:names[pid] ?? key,memory:Double(p.mem),
                start:p.started>0 ? Date(timeIntervalSince1970:Double(p.started)):nil)
            if comparable,let prior=old[pid],prior.birth==p.birth {
                if p.cpu>=prior.cpu {child.cpu=Double(p.cpu-prior.cpu)*h.tickNS/1e7/interval}
                if p.energy>=prior.energy,p.energy>0 {child.watts=Double(p.energy-prior.energy)/1e9/interval}
                if p.wakeups>=prior.wakeups {child.wakeups=Double(p.wakeups-prior.wakeups)/interval}
                if p.cpu>=prior.cpu {line.cpu=(line.cpu ?? 0)+Double(p.cpu-prior.cpu)*h.tickNS/1e7/interval}
                if p.energy>=prior.energy,p.energy>0 {line.watts=(line.watts ?? 0)+Double(p.energy-prior.energy)/1e9/interval}
                if p.written>=prior.written {line.writes=(line.writes ?? 0)+Double(p.written-prior.written)/interval}
                if p.read>=prior.read {line.reads=(line.reads ?? 0)+Double(p.read-prior.read)/interval}
                if let current=gpus[pid],let prev=oldGPU[pid],current>=prev {
                    gpuTotal+=current-prev;line.gpu=(line.gpu ?? 0)+(current-prev)
                }
            }
            line.members.append(child)
            grouped[key]=line
        }
        let rows=grouped.values.map{value -> Workload in
            var row=value
            row.gpu=gpuTotal>0 ? value.gpu.map{$0*100/gpuTotal}:nil
            return row
        }
        let power=rows.compactMap(\.watts)
        if !power.isEmpty {frame.appW=positive(power.reduce(0,+))}
        frame.n=n
        old=current;oldGPU=gpus
        return LiveResult(point:frame,rows:rows,labels:labels,processInterval:comparable ? interval:0)
    }
}

struct Traffic:Identifiable {
    var id:String
    var incoming=0.0,outgoing=0.0,seconds=0.0
    var sum:Double {incoming+outgoing}
    static func parse(_ text:String)->[Int32:Traffic] {
        var result=[Int32:Traffic]()
        for line in text.split(whereSeparator:\.isNewline) {
            var fields=line.split(separator:",",omittingEmptySubsequences:false)
            if fields.last=="" {fields.removeLast()}
            guard fields.count>=3,let out=Double(fields.removeLast()),let inc=Double(fields.removeLast()),
                  out.isFinite,inc.isFinite,out>=0,inc>=0 else {continue}
            let token=fields.joined(separator:",").trimmingCharacters(in:CharacterSet(charactersIn:"\""))
            guard let dot=token.lastIndex(of:"."),let pid=Int32(token[token.index(after:dot)...]) else {continue}
            result[pid]=Traffic(id:String(token[..<dot]),incoming:inc,outgoing:out)
        }
        return result
    }
}

// Configure and launch under the same lock used for cancellation. Reading
// stdout must happen without holding it so cancel can stop an active job.
final class ToolRun:@unchecked Sendable {
    private let lock=NSLock()
    private let process=Process()
    private var cancelled=false
    init(_ path:String,_ arguments:[String]){
        process.executableURL=URL(fileURLWithPath:path)
        process.arguments=arguments
    }
    private func launch(_ pipe:Pipe)throws->Bool {
        lock.lock();defer {lock.unlock()}
        guard !cancelled else {return false}
        process.standardError=FileHandle.nullDevice
        process.standardOutput=pipe
        try process.run()
        return true
    }
    func cancel(){
        lock.lock();defer {lock.unlock()}
        cancelled=true
        if process.isRunning {process.terminate()}
    }
    func run(timeout:Double)->String? {
        let pipe=Pipe()
        do {
            guard try launch(pipe) else {return nil}
            let killer=DispatchWorkItem{[weak self] in self?.cancel()}
            DispatchQueue.global().asyncAfter(deadline:.now()+timeout,execute:killer)
            defer {killer.cancel()}
            let data=try pipe.fileHandleForReading.readToEnd() ?? Data()
            process.waitUntilExit()
            lock.lock();defer {lock.unlock()}
            return !cancelled && process.terminationStatus==0 ? String(decoding:data,as:UTF8.self):nil
        } catch {cancel();return nil}
    }
}

@MainActor final class NetworkTools:ObservableObject {
    @Published var apps=[Traffic]()
    @Published var available:Bool?
    @Published var speed:String?
    @Published var testing=false
    private var busy=false
    private var last=[Int32:Traffic]()
    private var totals=[String:Traffic]()
    private var at:Date?
    private var task:ToolRun?
    private var process:ToolRun?
    // Only a local, process-level CSV. Never collect remote addresses.
    func poll(_ labels:[Int32:String]) {
        guard !busy,at.map({Date().timeIntervalSince($0)>5}) ?? true else {return}
        busy=true
        let p=ToolRun("/usr/bin/nettop",["-n","-P","-L","1","-x","-s","1","-J","bytes_in,bytes_out"])
        process=p
        Task {
            let text=await Task.detached(priority:.utility){p.run(timeout:8)}.value
            guard p===process else {return}
            busy=false;process=nil
            let rows=Traffic.parse(text ?? "")
            available = !rows.isEmpty
            let now=Date(),dt=at.map{Date().timeIntervalSince($0)} ?? 0
            if dt>0 && dt<18 {
                for (pid,t) in rows {
                    guard let old=last[pid],old.id==t.id,t.incoming>=old.incoming,t.outgoing>=old.outgoing else {continue}
                    let key=labels[pid] ?? t.id
                    totals[key,default:Traffic(id:key)].incoming+=t.incoming-old.incoming
                    totals[key,default:Traffic(id:key)].outgoing+=t.outgoing-old.outgoing
                }
            }
            at=now;last=rows
            apps=totals.values.filter{$0.sum>0}.sorted{$0.sum>$1.sum}
        }
    }
    func test() {
        guard !testing else {return}
        let p=ToolRun("/usr/bin/networkQuality",["-M","15"])
        testing=true;task=p;speed=nil
        Task {
            let text=await Task.detached(priority:.utility){p.run(timeout:25)}.value
            guard p===task else {return}
            testing=false;task=nil
            speed=text?.trimmingCharacters(in:.whitespacesAndNewlines) ?? "系统测速失败，请检查网络后重试。"
        }
    }
    func cancel() {
        task?.cancel()
        task=nil;testing=false
    }
    func stop(){cancel();process?.cancel();process=nil;busy=false}
}
