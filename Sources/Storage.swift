import Foundation
import IOKit

func memorySize(_ value:Double?,rate:Bool=false)->String {
    guard var n=value,n.isFinite,n>=0 else {return "—"}
    let units=["B","KiB","MiB","GiB","TiB"]
    var i=0
    while n>=1024 && i<units.count-1 {n/=1024;i+=1}
    return decimal(n,places:i==0 || n.rounded()==n ? 0:2)+" "+units[i]+(rate ? "/s":"")
}

func diskSize(_ value: Double?, rate:Bool=false) -> String {
    guard var n=value,n.isFinite,n>=0 else {return "—"}
    let units=["B","KB","MB","GB","TB","PB","EB"]
    var i=0
    while n>=1000 && i<units.count-1 { n/=1000;i+=1 }
    return decimal(n,places:i==0 ? 0 : (n<100 ? 2:1))+" "+units[i]+(rate ? "/s":"")
}

// NVMe health page 02h. Units count thousands of 512-byte blocks,
// regardless of the disk's logical sector size.
struct DriveHealth:Codable {
    let warning:Int, temperatureC:Double?, spare:Int?, threshold:Int?, percentageUsed:Int
    let bytesRead:Double?, bytesWritten:Double?
    let hours:UInt64?, cycles:UInt64?, unsafeShutdowns:UInt64?, mediaErrors:UInt64?, errors:UInt64?
    init?(_ b:[UInt8]) {
        guard b.count==512,b.contains(where:{$0 != 0}),b.contains(where:{$0 != 255}) else {return nil}
        func count(_ n:Int) -> UInt64? {
            // Never truncate a counter with nonzero upper bytes.
            guard b[n+8..<n+16].allSatisfy({$0==0}) else {return nil}
            return b[n..<n+8].reversed().reduce(UInt64(0)) {($0 << 8) | UInt64($1)}
        }
        func units(_ n:Int)->Double? {
            guard let x=count(n),x>0 else {return nil}
            return Double(x)*512_000
        }
        warning=Int(b[0])
        let kelvin=Int(b[1])+256*Int(b[2])
        temperatureC=(200...500).contains(kelvin) ? Double(kelvin)-273.15 : nil
        spare=b[3]<=100 ? Int(b[3]):nil
        threshold=b[4]<=100 ? Int(b[4]):nil
        percentageUsed=Int(b[5])
        bytesRead=units(32); bytesWritten=units(48)
        cycles=count(112);hours=count(128);unsafeShutdowns=count(144)
        mediaErrors=count(160);errors=count(176)
    }
    var issues:[String] {
        var messages=[String]()
        if warning != 0 {messages.append(String(format:"NVMe 关键警告 0x%02X",warning))}
        if let spare,let threshold,spare<threshold {messages.append("备用空间低于阈值")}
        if percentageUsed>=100 {messages.append("已达到厂商预估耐久度")}
        if (mediaErrors ?? 0)>0 {messages.append("有介质或数据完整性错误记录")}
        return messages
    }
}

struct StoragePool: Codable, Identifiable {
    let id:String, size:Double, free:Double, shared:Bool
    var used:Double {size-free}
    static func on(_ drive:String,in rows:[Fields]) -> [StoragePool] {
        rows.compactMap { row -> StoragePool? in
            guard let stores=row["PhysicalStores"] as? [Fields],
                stores.contains(where: { entry in
                    guard let bsd=entry["DeviceIdentifier"] as? String else { return false }
                    return bsd==drive || bsd.hasPrefix(drive+"s")
                }),
                let id=row["ContainerReference"] as? String,
                let size=(row["CapacityCeiling"] as? NSNumber)?.doubleValue,
                let free=(row["CapacityFree"] as? NSNumber)?.doubleValue,
                size>0,free>=0,free<=size else {return nil}
            return StoragePool(id:id,size:size,free:free,shared:stores.count>1)
        }.sorted {$0.size>$1.size}
    }
}
struct DriveInfo:Codable,Identifiable {
    let id:String
    var model:String
    var location:Bool?, ssd:Bool?, bus:String?, firmware:String?, size:Double?, blockSize:Int?
    var registryID:UInt64?,usbRegistry:UInt64?
    var status:String?, smart:DriveHealth?
    var pools=[StoragePool]()
    var partitions=[Fact]()
    // Used only by the local journal. Do not serialize this identifier in drive exports.
    var hardwareDigest:String?
    private enum CodingKeys:String,CodingKey {case id,model,location,ssd,bus,firmware,size,blockSize,registryID,usbRegistry,status,smart,pools,partitions}
    var healthKey:String? {hardwareDigest}
    mutating func setHealthKey(_ serial:String?) {
        guard let s=serial?.trimmingCharacters(in:.whitespacesAndNewlines),s.count>=5,
              Set(s).count>1,s.lowercased() != "unknown" else {return}
        hardwareDigest=fingerprint("WattLens-local-disk|"+s)
    }
    var alerts:[String] {
        var issues=smart?.issues ?? []
        if status?.lowercased()=="failing" {issues.insert("系统报告硬盘故障风险",at:0)}
        return issues
    }
    var statusLabel:String {
        switch status?.lowercased(){
        case "verified":return "已验证"
        case "failing":return "故障预警"
        case "not supported","notsupported":return "不支持"
        default:return status ?? "未报告"
        }
    }
    var locationLabel:String {location.map{$0 ? "内置":"外接"} ?? "位置未知"}
    var media:String {ssd.map{$0 ? "SSD":"非固态介质"} ?? "物理磁盘"}
    var headline:String {
        if !alerts.isEmpty {return "需要关注"}
        if status?.lowercased()=="verified" {return "SMART 已验证"}
        return smart == nil ? "SMART "+statusLabel:"无 NVMe 关键警告"
    }
}

struct DiskCounters:Codable {
    let device:UInt64, uptime:Double, read:UInt64, written:UInt64
    var readErrors:UInt64?, writeErrors:UInt64?
    func rate(after last:Self?)->DiskRate? {
        guard let last,device==last.device,read>=last.read,written>=last.written else {return nil}
        let t=uptime-last.uptime
        guard (0.2...7).contains(t) else {return nil}
        return DiskRate(read:Double(read-last.read)/t,write:Double(written-last.written)/t)
    }
}
struct DiskRate:Codable {
    let read: Double, write: Double
}
struct DiskInventory:Codable {
    var drives=[DriveInfo]()
    var time:Date?
    var message:String?
}
// A driver can block inside SMARTReadData. Cancellation of a Swift task by
// itself cannot interrupt the driver. Only the first completion is delivered.
// Until a late call returns it keeps its slot, so retries cannot pile up.
final class DiskProbeGate: @unchecked Sendable {
    static let shared = DiskProbeGate()
    private let control = DispatchQueue(label:"local.wattlens.disk.probes")
    private var active = Set<String>()
    private final class Reply<T> {
        var continuation: CheckedContinuation<T?, Never>?
        init(_ continuation: CheckedContinuation<T?, Never>) { self.continuation = continuation }
        func finish(_ result:T?) {
            continuation?.resume(returning:result)
            continuation = nil
        }
    }
    func read<T>(_ key:String, seconds:Double, operation:@escaping ()->T?) async -> T? {
        guard seconds > 0 else { return nil }
        return await withCheckedContinuation { continuation in
            control.async { [self] in
                guard active.count < 8, active.insert(key).inserted else {
                    continuation.resume(returning:nil)
                    return
                }
                let reply = Reply(continuation)
                let timeout = DispatchWorkItem { reply.finish(nil) }
                control.asyncAfter(deadline:.now()+seconds, execute:timeout)
                DispatchQueue.global(qos:.utility).async {
                    let value = operation()
                    self.control.async {
                        self.active.remove(key)
                        timeout.cancel()
                        reply.finish(value)
                    }
                }
            }
        }
    }
}

enum DriveProbe {
    case present(DriveInfo)
    case replaced
}

struct DiskScanner {
    var gate = DiskProbeGate.shared
    var budget = 8.0
    var probeLimit = 2.0
    var registry: () -> [DriveInfo] = StorageReader.registryDrives
    var query: ([String], Double) -> Fields? = StorageReader.plist
    var details: (DriveInfo) -> DriveProbe = StorageReader.details

    func scan(progress:@MainActor ([DriveInfo])->Void = { _ in }) async -> DiskInventory {
        let deadline = ProcessInfo.processInfo.systemUptime + budget
        func remaining(_ limit:Double) -> Double {
            min(limit, probeLimit, deadline - ProcessInfo.processInfo.systemUptime)
        }
        func plist(_ args:[String]) async -> Fields? {
            let limit = remaining(2)
            return await gate.read(args.joined(separator:" "), seconds:limit) { query(args,limit) }
        }
        let basic = await gate.read("registry",seconds:remaining(1)) { registry() } ?? []
        if !basic.isEmpty { await progress(basic) }
        let listing = await plist(["list","-plist","physical"])
        let parts = listing?["AllDisksAndPartitions"] as? [Fields] ?? []
        let names = listing?["WholeDisks"] as? [String] ?? []
        var disks = basic
        var notices = [String]()
        if listing == nil || (names.isEmpty && parts.isEmpty && !basic.isEmpty) {
            notices.append("系统未返回磁盘列表，先显示硬件信息。")
        }
        for name in names + parts.compactMap({$0["DeviceIdentifier"] as? String}) {
            guard StorageReader.physicalID(name), !disks.contains(where:{$0.id == name}) else {continue}
            disks.append(DriveInfo(id:name,model:name))
        }
        for i in disks.indices {
            let name = disks[i].id
            if let part = parts.first(where:{$0["DeviceIdentifier"] as? String == name}) {
                if disks[i].size == nil { disks[i].size = (part["Size"] as? NSNumber)?.doubleValue }
                for section in part["Partitions"] as? [Fields] ?? [] {
                    let type = section["Content"] as? String ?? "分区"
                    let size = diskSize((section["Size"] as? NSNumber)?.doubleValue)
                    disks[i].partitions.append(Fact(section["DeviceIdentifier"] as? String ?? "—",type+"   ·   "+size))
                }
            }
        }
        if basic.isEmpty && !disks.isEmpty { await progress(disks) }
        guard !disks.isEmpty else {
            let message = listing == nil ? "物理磁盘列表暂时无法读取，请点「重新检测」。" : "系统未报告可用的物理磁盘，请重新检测。"
            return DiskInventory(time:Date(),message:message)
        }

        var result = [DriveInfo]()
        for var drive in disks {
            let name = drive.id
            if let row = await plist(["info","-plist",name]), row["DeviceIdentifier"] as? String == name {
                drive.model = (row["MediaName"] as? String) ?? drive.model
                drive.location = (row["Internal"] as? Bool) ?? drive.location
                drive.ssd = (row["SolidState"] as? Bool) ?? drive.ssd
                drive.bus = (row["BusProtocol"] as? String) ?? drive.bus
                drive.size = (row["TotalSize"] as? NSNumber)?.doubleValue ?? drive.size
                drive.blockSize = (row["DeviceBlockSize"] as? Int) ?? drive.blockSize
                drive.status = row["SMARTStatus"] as? String
            } else {
                notices.append(name+" 的设备详情暂不可用。")
                if drive.registryID == nil && drive.size == nil { continue }
            }
            let candidate = drive
            let probe = await gate.read("health "+name, seconds:remaining(1.5)) { details(candidate) }
            switch probe {
            case .present(let device):
                result.append(device)
            case .replaced:
                notices.append(name+" 已移除或已更换，请重新检测。")
            case nil:
                notices.append(name+" 的健康数据暂未返回。")
                result.append(drive)
            }
        }
        if !result.isEmpty, let containers = await plist(["apfs","list","-plist"])?["Containers"] as? [Fields] {
            for i in result.indices {
                result[i].pools = StoragePool.on(result[i].id,in:containers)
            }
        } else if !result.isEmpty { notices.append("APFS 空间暂不可用。") }
        let message: String?
        if notices.isEmpty {
            message = nil
        } else if notices.count > 3 && disks.count == 1 && !result.isEmpty {
            message = "已读取硬盘基本信息。分区、APFS 空间和健康数据暂不可用，请稍后重新检测。"
        } else if notices.count > 3 {
            message = notices.prefix(2).joined() + "还有其他读数缺失，请稍后重新检测。"
        } else {
            message = notices.joined()
        }
        return DiskInventory(drives:result,time:Date(),message:message)
    }
}

enum StorageReader {
    static func plist(_ args:[String], _ limit:Double)->Fields? {
        let process=Process(),pipe=Pipe()
        process.executableURL=URL(fileURLWithPath:"/usr/sbin/diskutil")
        process.arguments=args;process.standardOutput=pipe;process.standardError=FileHandle.nullDevice
        do {
            try process.run()
            let timeout=DispatchWorkItem{if process.isRunning {process.terminate()}}
            DispatchQueue.global(qos:.utility).asyncAfter(deadline:.now()+limit,execute:timeout)
            defer {timeout.cancel()}
            let data=try pipe.fileHandleForReading.readToEnd() ?? Data()
            process.waitUntilExit()
            guard process.terminationStatus==0 else {return nil}
            return try PropertyListSerialization.propertyList(from:data,format:nil) as? Fields
        } catch {return nil}
    }
    static func physicalID(_ name:String)->Bool {
        name.hasPrefix("disk") && name.count>4 && name.dropFirst(4).utf8.allSatisfy{(48...57).contains($0)}
    }

    // Walk only the direct IOMedia -> IOBlockStorageDriver -> physical device
    // chain. An APFS container can also claim to be a whole disk.
    static func registryDrives() -> [DriveInfo] {
        var items:io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault,IOServiceMatching("IOMedia"),&items)==KERN_SUCCESS else {return []}
        defer { IOObjectRelease(items) }
        var list = [DriveInfo]()
        while true {
            let media = IOIteratorNext(items)
            guard media != 0 else {break}
            defer { IOObjectRelease(media) }
            guard value(media,"Whole") as? Bool == true,
                  let name = value(media,"BSD Name") as? String,physicalID(name),
                  let size = (value(media,"Size") as? NSNumber)?.doubleValue,size > 0 else {continue}
            var driver:io_registry_entry_t = 0, device:io_registry_entry_t = 0, id:UInt64 = 0
            guard IORegistryEntryGetRegistryEntryID(media,&id)==KERN_SUCCESS,
                  IORegistryEntryGetParentEntry(media,kIOServicePlane,&driver)==KERN_SUCCESS else {continue}
            defer { IOObjectRelease(driver) }
            guard IOObjectConformsTo(driver,"IOBlockStorageDriver") != 0,
                  IORegistryEntryGetParentEntry(driver,kIOServicePlane,&device)==KERN_SUCCESS else {continue}
            defer { IOObjectRelease(device) }
            guard IOObjectConformsTo(device,"IOBlockStorageDevice") != 0,
                  let connection = value(device,"Protocol Characteristics") as? Fields,
                  let bus = connection["Physical Interconnect"] as? String, !bus.isEmpty,
                  !bus.lowercased().contains("virtual"),
                  let location = connection["Physical Interconnect Location"] as? String,
                  ["Internal","External"].contains(location) else {continue}
            let properties = value(device,"Device Characteristics") as? Fields
            var drive = DriveInfo(id:name,model:properties?["Product Name"] as? String ?? name)
            drive.registryID = id
            drive.size = size
            drive.blockSize = value(media,"Preferred Block Size") as? Int
            drive.location = location == "Internal"
            drive.bus = bus
            if properties?["Medium Type"] as? String == "Solid State" { drive.ssd = true }
            list.append(drive)
        }
        return list.sorted { $0.id.localizedStandardCompare($1.id) == .orderedAscending }
    }

    static func details(_ original:DriveInfo) -> DriveProbe {
        var d = original
        var matched = false
        ancestors(d.id) { node,id in
            if let expected = original.registryID, id != expected {return false}
            matched = true
            d.registryID = id
            if let properties=value(node,"Device Characteristics") as? Fields {
                d.setHealthKey(properties["Serial Number"] as? String)
                d.firmware=(properties["Product Revision Level"] as? String)?.trimmingCharacters(in:.whitespaces)
            }
            if value(node,"NVMe SMART Capable") as? Bool == true {
                var bytes=[UInt8](repeating:0,count:512)
                if WLReadSMART(node,&bytes)==0 {d.smart=DriveHealth(bytes)}
                return false
            }
            return IOObjectConformsTo(node,"IOBlockStorageDevice")==0
        }
        guard matched || original.registryID == nil else {return .replaced}
        if d.location==false {
            ancestors(d.id,depth:32) { node,media in
                guard media==d.registryID else {return false}
                if IOObjectConformsTo(node,"IOUSBHostDevice") != 0 {
                    var key:UInt64=0
                    if IORegistryEntryGetRegistryEntryID(node,&key)==KERN_SUCCESS {d.usbRegistry=key}
                    return false
                }
                return true
            }
        }
        // Reject results if an unplug/replug recycled this BSD name during the read.
        if let expected = d.registryID {
            var same = false
            ancestors(d.id,depth:1) { _,id in same = expected == id;return false }
            if !same {return .replaced}
        }
        return .present(d)
    }

    private static func value(_ node:io_registry_entry_t,_ key:String)->Any? {
        IORegistryEntryCreateCFProperty(node,key as CFString,kCFAllocatorDefault,0)?.takeRetainedValue()
    }
    private static func ancestors(_ name:String,depth:Int=8,visit:(io_registry_entry_t,UInt64)->Bool) {
        guard physicalID(name) else {return}
        var node=IOServiceGetMatchingService(kIOMainPortDefault,IOBSDNameMatching(kIOMainPortDefault,0,name))
        var id:UInt64=0
        defer {if node != 0 {IOObjectRelease(node)}}
        guard node != 0,IORegistryEntryGetRegistryEntryID(node,&id)==KERN_SUCCESS else {return}
        for _ in 0..<depth {
            guard visit(node,id) else {return}
            var parent:io_registry_entry_t=0
            guard IORegistryEntryGetParentEntry(node,kIOServicePlane,&parent)==KERN_SUCCESS else {return}
            IOObjectRelease(node);node=parent
        }
    }
    static func counters(_ drive:DriveInfo)->DiskCounters? {
        var result:DiskCounters?
        ancestors(drive.id) { node,id in
            guard id==drive.registryID else {return false}
            guard IOObjectConformsTo(node,"IOBlockStorageDriver") != 0 else {return true}
            guard let stats=value(node,"Statistics") as? Fields else {return false}
            func n(_ key:String)->UInt64? { (stats[key] as? NSNumber)?.uint64Value }
            guard let r=n("Bytes (Read)"),let w=n("Bytes (Write)") else {return false}
            result=DiskCounters(device:id,uptime:ProcessInfo.processInfo.systemUptime,read:r,written:w,
                                readErrors:n("Errors (Read)"),writeErrors:n("Errors (Write)"))
            return false
        }
        return result
    }
}
