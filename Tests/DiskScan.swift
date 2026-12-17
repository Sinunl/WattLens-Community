import Foundation

// Exercise the real coordinator with synthetic provider responses. Never touch
// live volumes, sleep settings or preferences.
@MainActor
func checkDiskScan() async {
    var count = 0
    func check(_ condition:Bool, _ label:String) {
        precondition(condition, label)
        count += 1
    }
    let internalSSD = DriveInfo(id:"disk0", model:"Test SSD", location:true, ssd:true,
                                bus:"Apple Fabric", size:256e9, registryID:901)
    let ext = DriveInfo(id:"disk9", model:"Test USB", location:false, bus:"USB", size:1e12, registryID:902)
    let stores:[Fields] = [["DeviceIdentifier":"disk0s2"]]
    let container:Fields = ["PhysicalStores":stores,"ContainerReference":"disk3",
                            "CapacityCeiling":250e9,"CapacityFree":75e9]
    let parts:[Fields] = [["DeviceIdentifier":"disk0", "Size":256e9,
                          "Partitions":[["DeviceIdentifier":"disk0s2","Size":250e9]]]]
    let base = DiskScanner(gate:DiskProbeGate(),budget:1,probeLimit:0.15,
                           registry:{[internalSSD]}, query:{ args,_ in
        switch args.first {
        case "list": return ["WholeDisks":["disk0","disk0","disk0s2","bad"],"AllDisksAndPartitions":parts]
        case "info": return ["DeviceIdentifier":args.last!, "SMARTStatus":"Verified"]
        case "apfs": return ["Containers":[container]]
        default: return nil
        }
    },details:{ .present($0) })

    var first:[DriveInfo] = []
    let normal = await base.scan { first = $0 }
    check(first.first?.model == "Test SSD" && first.first?.status == nil,"early inventory")
    check(normal.drives.map(\.id) == ["disk0"] && normal.message == nil,"unique whole disks only")
    check(normal.drives[0].pools.first?.free == 75e9 && normal.drives[0].partitions.count == 1,"APFS and partition")
    var noTool = base
    noTool.query = { _,_ in nil }
    let fallback = await noTool.scan()
    check(fallback.drives.first?.size == 256e9 && fallback.drives.first?.registryID == 901,"no diskutil")
    check(fallback.drives.first?.smart == nil && fallback.drives.first?.pools.isEmpty == true && fallback.message != nil,"no invented SMART or APFS")
    noTool.registry = { [] }
    let empty = await noTool.scan()
    check(empty.drives.isEmpty && empty.message != nil && empty.time != nil,"both providers unavailable")
    var noRegistry = base
    noRegistry.registry = { [] }
    noRegistry.query = { args,_ in args.first == "list" ? ["AllDisksAndPartitions":parts] : nil }
    let partial = await noRegistry.scan()
    check(partial.drives.first?.size == 256e9 && partial.drives.first?.partitions.count == 1,"list without WholeDisks or info")

    var swapped = base
    swapped.registry = { [internalSSD,ext] }
    swapped.details = { $0.id == "disk9" ? .replaced : .present($0) }
    let kept = await swapped.scan()
    check(kept.drives.map(\.id) == ["disk0"] && kept.message?.contains("disk9") == true,"remove replaced media")
    let hold = DispatchSemaphore(value:0)
    var stalled = base
    stalled.registry = { [internalSSD,ext] }
    stalled.details = { d in
        if d.id == "disk9" { _ = hold.wait(timeout:.now()+3) }
        return .present(d)
    }
    let delayed = await stalled.scan()
    check(delayed.drives.count == 2 && delayed.drives.first?.pools.count == 1,"one slow drive preserves others")
    check(delayed.message?.contains("disk9") == true && delayed.drives.last?.smart == nil,"SMART deadline")
    let duplicate = await base.gate.read("health disk9",seconds:0.2){ 10 }
    check(duplicate == nil,"retries cannot accumulate behind a stuck driver")
    hold.signal()
    var recovered:Int?
    for _ in 0..<100 {
        recovered = await base.gate.read("health disk9",seconds:0.2){ 12 }
        if recovered != nil {break}
        try? await Task.sleep(nanoseconds:10_000_000)
    }
    check(recovered == 12,"late result ignored and next probe allowed")

    var blocked = base
    blocked.gate = DiskProbeGate()
    blocked.budget = 0.22
    let resume = DispatchSemaphore(value:0)
    blocked.query = { _,_ in _ = resume.wait(timeout:.now()+3);return nil }
    let t = ProcessInfo.processInfo.systemUptime
    let out = await blocked.scan()
    let elapsed = ProcessInfo.processInfo.systemUptime - t
    for _ in 0..<4 { resume.signal() }
    check(elapsed < 1 && out.drives.first?.id == "disk0" && out.message != nil,"aggregate deadline")
    print("\(count) disk scan checks passed")
}
