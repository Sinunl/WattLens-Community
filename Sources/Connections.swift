import Foundation
import WhatCableCore

struct LinkNode:Codable {
    var label:String,depth:Int,registry:UInt64?,gbps:Double?
    init(_ label:String,_ depth:Int,registry:UInt64?=nil,speed:UInt8?=nil) {
        self.label=label;self.depth=max(0,depth);self.registry=registry
        if let speed,speed<=5 {gbps=[0.0015,0.012,0.480,5,10,20][Int(speed)]}
    }
}
struct DriveLink {
    let port:PortReport,node:LinkNode
    static func resolve(_ d:DriveInfo,in ports:[PortReport])->Self? {
        guard d.location==false,let usb=d.usbRegistry,usb != 0 else {return nil}
        let matches=ports.filter{$0.active}.flatMap {p in
            (p.topology ?? []).filter{$0.registry==usb}.map{Self(port:p,node:$0)}
        }
        return matches.count==1 ? matches.first:nil
    }
    var theoreticalMB:Double? {node.gbps.map{$0*125}}
    var note:String {
        guard let link=node.gbps else {return "未报告此设备的 USB 连接速率。"}
        if link<=0.48 {return "设备运行在 USB 2.0 或更低速率。若硬盘盒支持更高速率，可检查线缆和扩展坞或尝试直连。"}
        if node.depth>0 {return "经过多级设备，上游带宽可能由多台设备共享。"}
        return "读写速率还取决于介质、协议开销和当前任务。"
    }
}

// Per observation session. Never identify a disk from a volume label, model or capacity.
struct ExternalSession:Codable,Identifiable {
    var id=UUID()
    let start:Date
    var end:Date,bus:String,capacity:Double?
    var bytesRead=0.0,bytesWritten=0.0,seconds=0.0,peakTemp:Double?,peakRead=0.0,peakWrite=0.0
    var linkGbps:Double?,port:String?
    mutating func observe(_ c:DiskCounters,last:DiskCounters?,at:Date,temperature:Double?) {
        end=at
        if let t=temperature {peakTemp=max(peakTemp ?? t,t)}
        guard let last,c.device==last.device,c.read>=last.read,c.written>=last.written else {return}
        let dt=c.uptime-last.uptime
        guard (0.2...18).contains(dt) else {return}
        let r=Double(c.read-last.read),w=Double(c.written-last.written)
        seconds+=dt;bytesRead+=r;bytesWritten+=w
        peakRead=max(r/dt,peakRead);peakWrite=max(w/dt,peakWrite)
    }
}
final class ExternalBook {
    private var current=[UInt64:ExternalSession](),previous=[UInt64:DiskCounters]()
    private var past=[ExternalSession]()
    private var dirty=Set<UInt64>()
    var rows:[ExternalSession] {current.values.sorted{$0.start>$1.start}+past}
    func open(_ db:Archive) {
        db.query("SELECT v FROM log WHERE kind=10 ORDER BY t DESC LIMIT 500",ExternalSession.self){past.append($0)}
    }
    func reset(){previous.removeAll()}
    func flush(_ db:Archive) {
        for k in dirty {if let x=current[k] {db.save(10,x.id.uuidString,x.start,x)}}
        dirty.removeAll()
    }
    func update(_ entries:[DriveInfo],_ counters:[DiskCounters],ports:[PortReport],at:Date,db:Archive) {
        let ids=Set(entries.compactMap(\.registryID))
        for k in current.keys.filter({!ids.contains($0)}) {
            if let old=current.removeValue(forKey:k) {
                db.save(10,old.id.uuidString,old.start,old)
                past.insert(old,at:0);if past.count>500 {past.removeLast()}
            }
            previous[k]=nil;dirty.remove(k)
        }
        for d in entries where d.location==false {
            guard let k=d.registryID,let c=counters.first(where:{$0.device==k}) else {continue}
            var session=current[k] ?? ExternalSession(start:at,end:at,bus:d.bus ?? "外置",capacity:d.size)
            if let match=DriveLink.resolve(d,in:ports) {session.linkGbps=match.node.gbps;session.port=match.port.name}
            session.observe(c,last:previous[k],at:at,temperature:d.smart?.temperatureC)
            current[k]=session;previous[k]=c;dirty.insert(k)
        }
    }
}
