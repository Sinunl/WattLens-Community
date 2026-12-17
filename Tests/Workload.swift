import AppKit
import Foundation
import Darwin

private func counters()->rusage_info_v2 {
    var x=rusage_info_v2()
    let ok=withUnsafeMutablePointer(to:&x) { ptr in
        ptr.withMemoryRebound(to:rusage_info_t?.self,capacity:1) {
            proc_pid_rusage(getpid(),RUSAGE_INFO_V2,$0)
        }
    }
    precondition(ok==0)
    return x
}
private func uptime()->Double { ProcessInfo.processInfo.systemUptime }
private func quantile(_ values:[Double],_ q:Double)->Double? {
    guard !values.isEmpty else {return nil}
    return values.sorted()[max(0,Int(ceil(Double(values.count)*q))-1)]
}

// Build the same test entry against both application source trees. Do not
// change their timers or the normal menu, storage, rendering and sampling code.
extension AppDelegate {
    func runValidation() {
        let args=CommandLine.arguments
        guard args.count==4,let warm=Int(args[2]),let duration=Int(args[3]),
              (4...1800).contains(warm),(10...86400).contains(duration),duration%2==0 else {exit(2)}
        let mode=args[1]
        let entry:[String:SectionID]=["overview":.overview,"menu":.overview,"disk-closed":.disks,"temperature":.heat,"ports":.ports]
        guard let page=entry[mode] else {exit(2)}
        let temp=FileManager.default.temporaryDirectory.appendingPathComponent("wl-workload-"+UUID().uuidString)
        monitor.isTest=true
        monitor.page=page
        let hidden=mode=="menu" || mode=="disk-closed"
        if mode=="menu" {window.close()}
        else {window.setContentSize(NSSize(width:894,height:728));window.orderBack(nil)}
        monitor.start(folder:temp)
        Task { @MainActor in
            if mode=="disk-closed" {
                try? await Task.sleep(nanoseconds:4_200_000_000)
                precondition(monitor.windowVisible)
                window.close()
            }
            try? await Task.sleep(nanoseconds:UInt64(warm)*1_000_000_000)
            precondition(monitor.windowVisible != hidden && monitor.archive.enabled)
            #if WL_COVER_CHECK
            precondition(monitor.dashboardCovered != window.occlusionState.contains(.visible))
            #endif
            let previous=monitor.history.rows.last?.time
            let base=counters(),cpu=clock(),start=uptime()
            var delays=[Double](),rss=[Double](),footprint=[Double]()
            // One dispatch to the main actor every 2 seconds, identical for both
            // versions. This samples scheduling delay, not total render latency.
            let count=duration/2
            for i in 1...count {
                let target=start+Double(i*2)
                let left=target-uptime()
                if left>0 {try? await Task.sleep(nanoseconds:UInt64(left*1e9))}
                delays.append(max(0,uptime()-target)*1000)
                let snapshot=counters()
                rss.append(Double(snapshot.ri_resident_size)/1048576)
                footprint.append(Double(snapshot.ri_phys_footprint)/1048576)
            }
            let elapsed=uptime()-start,used=Double(clock()-cpu)/Double(CLOCKS_PER_SEC)
            let end=counters()
            let rows=monitor.history.rows.filter{$0.time >= (previous ?? .distantPast)}
            let diffs=zip(rows,rows.dropFirst()).map{$1.time.timeIntervalSince($0.time)}
            let err=diffs.map{abs($0-2)}
            let gap=max(0,count-diffs.count)
            let result:[String:Any]=[
                "scene":mode,"warmSeconds":warm,"elapsed":elapsed,"cpuPercentOneCore":100*used/elapsed,
                "interruptWakeupsPerSecond":Double(end.ri_interrupt_wkups-base.ri_interrupt_wkups)/elapsed,
                "packageIdleWakeupsPerSecond":Double(end.ri_pkg_idle_wkups-base.ri_pkg_idle_wkups)/elapsed,
                "diskBytesWritten":end.ri_diskio_byteswritten-base.ri_diskio_byteswritten,
                "diskBytesRead":end.ri_diskio_bytesread-base.ri_diskio_bytesread,
                "peakRSSMiB":rss.max()!,"peakFootprintMiB":footprint.max()!,
                "mainActorP95ms":quantile(delays,0.95)!,"mainActorMaxMs":delays.max()!,
                "occlusionVisible":window.occlusionState.contains(.visible),"intervals":diffs.count,"nominalIntervals":count,"shortfall":gap,
                "maxGap":diffs.max() as Any,"p95IntervalError":quantile(err,0.95) as Any,
                "medianInterval":quantile(diffs,0.5) as Any,"visible":monitor.windowVisible,
                "errors":monitor.archive.problem != nil,"fastSource":monitor.latest?.fastSample==true
            ]
            monitor.stop()
            let valid=monitor.archive.problem==nil
            try? FileManager.default.removeItem(at:temp)
            print(String(decoding:try! JSONSerialization.data(withJSONObject:result,options:.sortedKeys),as:UTF8.self))
            fflush(stdout)
            precondition(valid && monitor.windowVisible != hidden)
            NSApp.terminate(nil)
        }
    }
}
