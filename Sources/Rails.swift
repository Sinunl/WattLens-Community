import Foundation
import IOKit

/// Serial read-only interface. 80-byte AppleSMC message for key info, index and value reads.
final class RailReader {
    private var handle: io_connect_t = 0
    private var descriptors = [String:(Int,String)]()
    private let lock = NSLock()
    private var retryAt=[String:TimeInterval]()
    deinit { if handle != 0 { IOServiceClose(handle) } }
    private func fetch(_ name:String, count: Int = 0,index:UInt32?=nil) -> [UInt8]? {
        if handle == 0 {
            let s = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
            guard s != 0 else {return nil}
            defer {IOObjectRelease(s)}
            guard IOServiceOpen(s, mach_task_self_, 0, &handle) == KERN_SUCCESS else {handle=0; return nil}
        }
        guard name.utf8.count == 4, (0...32).contains(count) else {return nil}
        var request = [UInt8](repeating:0,count:80)
        var response = request
        request.replaceSubrange(0..<4, with:name.utf8.reversed())
        request[28] = UInt8(count)
        request[42] = count > 0 ? 5 : 9
        if var number=index?.littleEndian {
            request[42]=8
            withUnsafeBytes(of:&number){request.replaceSubrange(44..<48,with:$0)}
        }
        var n=80
        let kr = request.withUnsafeBytes { src in
            response.withUnsafeMutableBytes { dst in
                IOConnectCallStructMethod(handle,2,src.baseAddress,80,dst.baseAddress,&n)
            }
        }
        if kr != KERN_SUCCESS {
            IOServiceClose(handle); handle = 0; descriptors.removeAll()
            return nil
        }
        return n == 80 && response[40] == 0 ? response : nil
    }
    // Read the index only once on profiles that need discovery. No key writes.
    func thermalKeys()->[String] {
        lock.lock();defer {lock.unlock()}
        guard let count=fetch("#KEY",count:4) else {return []}
        let n=count[48..<52].reduce(UInt32(0)){($0<<8)|UInt32($1)}
        guard n>0,n<=8192 else {return []}
        var keys=[String]()
        for i in 0..<n {
            guard let p=fetch("    ",index:i),p[3]==84 else {continue}
            let k=String(decoding:p[0..<4].reversed(),as:UTF8.self)
            if ["Tp","Te","Tg","Ts"].contains(String(k.prefix(2))) {keys.append(k)}
        }
        return keys
    }
    func number(_ name:String) -> Double? {
        lock.lock(); defer {lock.unlock()}
        if descriptors[name] == nil {
            let now=ProcessInfo.processInfo.systemUptime
            if let t=retryAt[name],now<t {return nil}
            guard let info=fetch(name) else {retryAt[name]=now+60;return nil}
            retryAt[name]=nil
            let type = String(decoding: info[32..<36].reversed(), as: UTF8.self).trimmingCharacters(in:.whitespacesAndNewlines)
            descriptors[name] = (Int(info[28]),type)
        }
        guard let (count,kind) = descriptors[name], count > 0, count <= 4, let bytes=fetch(name,count:count) else {return nil}
        let u = bytes[48..<(48+count)].reversed().reduce(UInt32(0)){ ($0 << 8) | UInt32($1) }
        switch kind {
        case "flt" where count == 4:
            let v = Float(bitPattern:u)
            return v.isFinite ? Double(v) : nil
        case "ui16","ui32","ui8","flag": return Double(u)
        case "si16": return Double(Int16(truncatingIfNeeded:u))
        case "si32": return Double(Int32(bitPattern:u))
        case "si8": return Double(Int8(truncatingIfNeeded:u))
        default: return nil
        }
    }
}

struct RailSnapshot {
    var time: Date
    var voltsMV: Int?
    var ampsMA: Int?
    var batteryMW: Int?
    var input: Double?
    var load: Double?
    var volts: Double?
    var amps: Double?
    var temp: Double?
    var full: Bool?
    var plugged: Bool?
    var fcc: Int?

    static func read(_ device: RailReader) -> RailSnapshot {
        func sample(_ key: String, _ valid: ClosedRange<Double>) -> Double? {
            device.number(key).flatMap { valid.contains($0) ? $0 : nil }
        }
        func signed(_ key: String, _ limit: Int) -> Int? {
            guard let v = device.number(key) else {return nil}
            guard var n=Int(exactly:v) else {return nil}
            if (2147483648...4294967295).contains(n) { n=Int(Int32(truncatingIfNeeded:n)) }
            if key == "B0AC" && (32768...65535).contains(n) { n=Int(Int16(truncatingIfNeeded:n)) }
            return (-limit...limit).contains(n) ? n : nil
        }
        let mv = sample("B0AV", 3000...30000).map(Int.init)
        let ma = signed("B0AC",30000)
        let mw = signed("B0AP",300000)
        let dc = sample("PDTR",0...500)
        let system = sample("PSTR",0...500)
        let v = sample("VD0R",0...60), a=sample("ID0R",0...15)
        // Hardware.collect reads the battery temperature keys once.
        return RailSnapshot(time: Date(), voltsMV: mv, ampsMA: ma, batteryMW: mw, input: dc, load: system,
                            volts:v, amps:a, temp:nil,full:sample("BSFC",0...1).map{$0==1},
                            plugged:sample("CHCE",0...1).map{$0==1}, fcc:sample("B0FC",1...40000).map(Int.init))
    }
}

extension Reading {
    mutating func apply(_ s: RailSnapshot) {
        gaugeAt = measured ? time : nil
        temperature = s.temp ?? temperature
        fullCapacity = s.fcc ?? fullCapacity
        let priorExternal=external
        if let p = s.plugged { external = p }
        if external != priorExternal { minutes=nil }
        if external == false {
            adapter=nil; input=nil
        } else if external == true {
            inputVolts=s.volts; inputAmps=s.amps
            if let w=s.input { input=w; smcInput=true }
            else if let v=s.volts, let a=s.amps {input=v*a; smcInput=true}
        }
        if let w=s.load { load=w; smcLoad=true }

        // B0AP is the signed battery reading on this Mac. Check against the
        // independently exposed current and voltage before trusting its sign.
        let vi: Double? = s.voltsMV.flatMap { v in s.ampsMA.map { Double(v) * Double($0)/1_000_000 } }
        let wasCalculated=calculated
        var w = s.batteryMW.map{Double($0)/1000}
        if let vi, w == nil || abs((w ?? 0)-vi) > max(0.06,abs(vi)*0.03) || (w ?? 0)*vi < 0 {
            w=vi; calculated=true; livePower="SMC · V×I"
        } else if w != nil {
            livePower="SMC · B0AP"; calculated=false
        }
        if let w, !(external == false && w > 0.05) {
            battery=w
            voltage=s.voltsMV; current=s.ampsMA
            measured=true; time=s.time
            if w <= -0.05 { flow=external == true ? .assisting : .discharging }
            else if w >= 0.05 { flow=percent == 100 ? .finishing : .charging }
            else if external == false {flow = .onBattery}
            else if s.full == true || (s.full == nil && flow == .full) {flow = .full}
            else {flow = external == true ? .idle : .unknown}
            if !flow.chargingNow && external != false {minutes=nil}
        } else {
            livePower=nil;calculated=wasCalculated
            if external == false {
                if (battery ?? 0)>0 {battery=nil;current=nil;minutes=nil}
                flow = (battery ?? 0) <= -0.05 ? .discharging : .onBattery
            } else if priorExternal == false && external == true {
                flow = .idle; battery=nil; current=nil
            }
        }
    }
}
