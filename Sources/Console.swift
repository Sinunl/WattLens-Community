import Foundation
import Darwin

struct ConsoleFrame: Codable {
    var index:Int
    var time:Date
    var energy:Reading?
    var hardware:HardwareReport
}

@MainActor
enum Console {
    static let modes=["--json","--monitor","--monitor-json","--dashboard","--watch","--help","--compatibility","--version","--diagnostic","--ports","--temperatures","--disks"]
    static func requested(_ args:[String]) -> Bool {
        args.contains(where:{modes.contains($0)}) || CommandLine.arguments.first.map{($0 as NSString).lastPathComponent=="wattlens"}==true
    }
    private static var restoreTerminal:(()->Void)?
    static func write(_ raw:String,verbatim:Bool=false) {
        let text=verbatim ? raw : wl(raw)
        do {try FileHandle.standardOutput.write(contentsOf:Data(text.utf8))}
        catch {restoreTerminal?();exit(74)}
    }
    static func plain(_ raw:String)->String {
        String(raw.unicodeScalars.filter{!CharacterSet.controlCharacters.contains($0)})
    }
    static func meter(_ x:Double?,_ unit:String)->String {
        x.map{decimal($0,places:2)+" "+unit} ?? "—"
    }
    static func energy(_ r:Reading?)->String {
        guard let r else {return "无电池读数"}
        if r.systemOnly==true {return "系统供电   输入 "+meter(r.input,"W")+"  负载 "+meter(r.load,"W")}
        return "\(r.percent.map(String.init) ?? "—")%  \(r.flow.rawValue)   电池 "+(r.battery.map{signedDecimal($0,places:2)+" W"} ?? "—")+"  输入 "+meter(r.input,"W")+"  负载 "+meter(r.load,"W")+"  "+(r.livePower ?? "系统")
    }
    static func stream(_ ports:[PortReport])->String {
        ports.filter{$0.active}.map { p in
            let value=p.meter.map{$0.label+" ("+$0.origin+")"} ?? "未上报实测"
            return "\(p.name)  \(value) · 上限 "+meter(p.limit,"W")
        }.joined(separator:"   ")
    }
    static func graph(_ values:[Double])->String {
        guard let low=values.min(),let high=values.max() else {return "—"}
        let blocks=Array("▁▂▃▄▅▆▇█")
        return String(values.map{blocks[min(7,max(0,Int((($0-low)*7/max(0.01,high-low)).rounded())))]})
    }
    static func run(_ args:[String]) async -> Int32 {
        signal(SIGPIPE,SIG_IGN)
        var valueExpected=false
        for arg in args {
            if valueExpected {
                guard let count=Int(arg),count>0 else {return 64}
                valueExpected=false
            } else if arg=="--samples" {valueExpected=true}
            else if !modes.contains(arg) {
                try? FileHandle.standardError.write(contentsOf:Data("未知参数，请使用 --help 查看用法。\n".utf8))
                return 64
            }
        }
        if valueExpected {return 64}
        if args.contains("--help") {
            write("""
            WattLens \(Edition.version) · macOS
              --ports           接口和功率摘要
              --compatibility   导出兼容性摘要 JSON，不含原始读数
              --diagnostic      脱敏硬件诊断，默认 Markdown，可加 --json
              --disks           物理磁盘、APFS 空间及 SMART，可加 --json
              --temperatures    硬件温度、风扇与系统热压力
              --json            一次 JSON 快照
              --watch           只在连接或协商状态变化时输出
              --monitor         每 2 秒读取电池、输入、负载及各端口
              --monitor-json    每条记录一行 JSON
              --dashboard       交互面板，Tab 切换页面，↑ ↓ 选接口，q 退出
              --samples N       限制采样次数，可与连续模式合用
              --version         显示版本
            所有功率均为 W。电池正值充电、负值放电。limit 只表示协商上限。
            端口的 meter.origin 标明实测来源，meter 缺失表示系统未上报。

            """);return 0
        }
        if args.contains("--version") {write("WattLens \(Edition.version)\n");return 0}
        let tui=args.contains("--dashboard"), json=args.contains("--json") || args.contains("--monitor-json")
        let continuous=tui || args.contains("--monitor") || args.contains("--monitor-json") || args.contains("--watch")
        var limit=continuous ? Int.max : 1
        if let i=args.firstIndex(of:"--samples") {
            guard i+1<args.count,let v=Int(args[i+1]),v>0 else {return 64}
            limit=v
        }
        if args.contains("--diagnostic") || args.contains("--compatibility") {
            let row=Sensor.sample()
            let engine=PortEngine()
            let hw=await engine.read(row)
            engine.stop()
            let disks=await DiskScanner().scan()
            if args.contains("--compatibility") {
                guard let bytes=HardwareCoverage(row,drives:disks.drives,hardware:hw).json else {return 65}
                write(String(decoding:bytes,as:UTF8.self)+"\n",verbatim:true)
                return 0
            }
            let report=ShareReport.diagnostic(row,hw,disks.drives)
            guard let bytes=try? report.render(json:json) else {return 65}
            write(String(decoding:bytes,as:UTF8.self)+"\n",verbatim:true);return 0
        }
        if args.contains("--disks") {
            let snapshot=await DiskScanner().scan()
            if json {
                let out=JSONEncoder()
                out.dateEncodingStrategy = .secondsSince1970
                out.outputFormatting=[.sortedKeys,.withoutEscapingSlashes]
                guard let data=try? out.encode(snapshot) else {return 1}
                write(String(decoding:data,as:UTF8.self)+"\n",verbatim:true)
            } else {
                if let message=snapshot.message {write(message+"\n")}
                for disk in snapshot.drives {
                    write(plain(disk.id+"  "+disk.model+"  "+diskSize(disk.size)+"  "+disk.headline)+"\n")
                    if let h=disk.smart {
                        write("  耐久度已用 \(h.percentageUsed)%  累计读取 "+diskSize(h.bytesRead)+"  累计写入 "+diskSize(h.bytesWritten)+"  温度 "+meter(h.temperatureC,"°C")+"\n")
                        write("  通电 "+(h.hours.map{"\($0) 小时"} ?? "—")+"  介质错误 "+(h.mediaErrors.map{String($0)} ?? "—")+"\n")
                    }
                    for issue in disk.alerts {write("  "+issue+"\n")}
                    for pool in disk.pools {write("  APFS "+plain(pool.id)+"  可用 "+diskSize(pool.free)+" / "+diskSize(pool.size)+"\n")}
                }
            }
            return snapshot.drives.isEmpty ? 1:0
        }
        if args.contains("--temperatures") {
            guard let row=Sensor.sample() else {write("未读取到硬件数据\n");return 1}
            write(Hardware.chip+"  ·  系统热压力 "+(row.thermalPressure ?? "未知")+"\n")
            for z in Hardware.zones {
                if let value=z.value(row) {
                    write(z.name+"  "+decimal(value)+" °C"+(z.estimated ? "  （位置推断）":"")+"\n")
                }
            }
            for f in FanInfo.all(row) {
                func rpm(_ v:Double?)->String {v.map{String(Int($0))} ?? "—"}
                write("风扇 \(f.id+1)  \(Int(f.speed)) rpm  最低 \(rpm(f.minimum))  目标 \(rpm(f.target))  最高 \(rpm(f.maximum)) rpm\n")
            }
            return 0
        }
        let engine=PortEngine()
        var prior="", history=[Double](), portHistory=[String:[Double]](), screen=0, selected=0, interrupted=false
        let clock=DateFormatter(); clock.dateFormat="HH:mm:ss.SSS"
        let encoder=JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        encoder.outputFormatting=[.sortedKeys,.withoutEscapingSlashes]
        let terminal=tui && isatty(STDIN_FILENO)==1 && isatty(STDOUT_FILENO)==1
        var old=termios()
        let io=terminal && tcgetattr(STDIN_FILENO,&old)==0
        var signals=[DispatchSourceSignal]()
        if io {
            var raw=old; raw.c_lflag &= ~tcflag_t(ICANON|ECHO)
            _=tcsetattr(STDIN_FILENO,TCSANOW,&raw)
            let saved=old,active=raw
            restoreTerminal={
                var value=saved
                _=tcsetattr(STDIN_FILENO,TCSANOW,&value)
                try? FileHandle.standardOutput.write(contentsOf:Data("\u{1b}[?25h\u{1b}[?1049l".utf8))
            }
            for sig in [SIGINT,SIGTERM,SIGHUP,SIGTSTP,SIGCONT] {
                signal(sig,SIG_IGN)
                let source=DispatchSource.makeSignalSource(signal:sig,queue:.main)
                source.setEventHandler{
                    if sig==SIGTSTP {restoreTerminal?();raise(SIGSTOP)}
                    else if sig==SIGCONT {
                        var value=active
                        _=tcsetattr(STDIN_FILENO,TCSANOW,&value)
                        write("\u{1b}[?1049h\u{1b}[?25l")
                    } else {interrupted=true}
                }
                source.resume();signals.append(source)
            }
            write("\u{1b}[?1049h\u{1b}[?25l")
        }
        defer {
            if io {
                restoreTerminal?();restoreTerminal=nil
                signals.forEach{$0.cancel()}
            }
            engine.stop()
        }
        var last:ConsoleFrame?
        var tick=ProcessInfo.processInfo.systemUptime
        var i=0
        while !interrupted {
            var redraw=false
            if io {
                var buf=[UInt8](repeating:0,count:48)
                // PTYs can share the file description for stdin and stdout.
                // Poll only stdin. Changing O_NONBLOCK also breaks large writes.
                var input=pollfd(fd:STDIN_FILENO,events:Int16(POLLIN),revents:0)
                let ready=Darwin.poll(&input,1,0)
                if ready>0 && input.revents & Int16(POLLHUP|POLLERR|POLLNVAL) != 0 {break}
                if ready>0 && input.revents & Int16(POLLIN) != 0 {
                    let len=Darwin.read(STDIN_FILENO,&buf,buf.count)
                    guard len>0 else { break }
                    let str=String(decoding:buf.prefix(len),as:UTF8.self)
                    if str.contains("q") || str.contains("Q") { break }
                    if str.contains("\t") {screen=(screen+1)%3}
                    if str.contains("[A") || str.contains("k") {selected-=1}
                    if str.contains("[B") || str.contains("j") {selected+=1}
                    redraw=true
                }
            }
            if ProcessInfo.processInfo.systemUptime>=tick {
                i+=1
                let r=Sensor.sample()
                let h=await engine.read(r)
                let frame=ConsoleFrame(index:i,time:r?.time ?? Date(),energy:r,hardware:h)
                last=frame
                let time=clock.string(from:frame.time)
                if let w=r?.battery {history=Array((history+[w]).suffix(58))}
                for p in h.ports {
                    if let w=p.meter?.w {portHistory[p.id]=Array(((portHistory[p.id] ?? [])+[w]).suffix(58))}
                    else {portHistory[p.id]=nil}
                }
                if json {
                    do {write(String(decoding:try encoder.encode(frame),as:UTF8.self)+"\n")} catch {return 65}
                } else if !tui {
                    let digest=h.ports.map{"\($0.id) \($0.active) \($0.limit ?? 0) \($0.headline) \($0.speed ?? 0) \($0.cableKey ?? "")"}.joined()
                    if !args.contains("--watch") || digest != prior || i == 1 {
                        write(time+"  "+energy(r)+"\n")
                        if args.contains("--monitor") {write("  "+plain(stream(h.ports))+"\n")}
                        else {for p in h.ports { write("  "+plain(p.name+"   "+p.headline+"   "+(p.meter?.label ?? ""))+"\n") }}
                    }
                    prior=digest
                }
                redraw=true
                tick+=2
                if tick<ProcessInfo.processInfo.systemUptime {tick=ProcessInfo.processInfo.systemUptime+2}
            }
            if tui && redraw,let f=last {
                let h=f.hardware
                var lines=["WattLens   /   "+["概览","协商","功率"][screen]+"     "+clock.string(from:f.time)+"    Tab 切页  ↑↓ 选口  q 退出","",energy(f.energy),""]
                if !h.ports.isEmpty {
                    selected=(selected%h.ports.count+h.ports.count)%h.ports.count
                    for (idx,p) in h.ports.enumerated() {
                        lines.append((idx==selected ? "▶ " : "  ")+p.name+"   "+p.headline+"    "+(p.meter?.label ?? ""))
                    }
                    let p=h.ports[selected]
                    lines.append("")
                    switch screen {
                    case 1:
                        lines += (p.power+p.transfer+p.contract).prefix(19).map{$0.title+"   "+$0.text}
                    case 2:
                        lines.append("电池净功率   "+graph(history))
                        lines.append("接口功率     "+graph(portHistory[p.id] ?? []))
                        lines.append((p.meter?.origin ?? "无实测")+"   "+meter(p.meter?.v,"V")+"  "+meter(p.meter?.a,"A")+"   上限 "+meter(p.limit,"W"))
                        lines += p.resistance.map{$0.title+"   "+$0.text}
                    default:
                        lines += (p.details+p.devices+Array(h.thunderbolt.prefix(6))).map{$0.title+"   "+$0.text}
                    }
                } else {lines.append(h.error ?? "系统未提供接口")}
                write((io ? "\u{1b}[H\u{1b}[2J" : "")+lines.map{plain($0)}.joined(separator:"\n")+"\n")
            }
            if i>=limit {break}
            let remaining=max(0,tick-ProcessInfo.processInfo.systemUptime)
            // Keep the clock on a fixed schedule and avoid Task.sleep's
            // default tolerance when the main run loop is otherwise idle.
            await withCheckedContinuation { (c:CheckedContinuation<Void,Never>) in
                DispatchQueue.main.asyncAfter(deadline:.now()+min(io ? 0.1 : 2,remaining)) { c.resume() }
            }
        }
        return 0
    }
}
