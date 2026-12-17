import AppKit
import Foundation
import Darwin

// This entry runs the stock monitor against a private, disposable database.
// Only timing, counts and process-level resource totals leave the test folder.
extension AppDelegate {
    func runValidation() {
        let args=CommandLine.arguments
        guard args.count==3,let length=Int(args[2]),[122,86400,259200].contains(length) else {exit(64)}
        let folder=URL(fileURLWithPath:args[1],isDirectory:true).appendingPathComponent("database",isDirectory:true)
        guard !FileManager.default.fileExists(atPath:folder.path) else {exit(64)}
        monitor.isTest=true
        window.close()
        monitor.start(folder:folder)
        Task { @MainActor in
            try? await Task.sleep(nanoseconds:8_500_000_000)
            guard monitor.archive.enabled,let first=monitor.history.rows.last?.time else {monitor.stop();exit(2)}
            let wall=Date(),cpu=clock()
            var stamps=[first], elapsed=0, errors=0,peakRSS=0.0,rollbacks=0
            let mode=length==122 ? "smoke":(length==86400 ? "24h":"72h")
            let start=ProcessInfo.processInfo.systemUptime
            while elapsed<length {
                elapsed=min(length,elapsed+30)
                let remaining=Double(elapsed)-Date().timeIntervalSince(wall)
                if remaining>0 && remaining<=32 {
                    try? await Task.sleep(nanoseconds:UInt64(remaining*1e9))
                } else if abs(remaining)>32 {errors+=1;break}
                let rows=monitor.history.rows
                if monitor.archive.problem != nil || !monitor.archive.enabled || monitor.windowVisible {errors+=1}
                let cursor=stamps.last!
                if let latest=rows.last?.time,latest<cursor {rollbacks+=1;break}
                let fresh=rows.reversed().prefix(while:{$0.time>cursor})
                stamps.append(contentsOf:fresh.reversed().map(\.time))
                var usage=rusage()
                if getrusage(RUSAGE_SELF,&usage)==0 {peakRSS=max(peakRSS,Double(usage.ru_maxrss)/1048576)}
                if elapsed%1800==0 {
                    print("checkpoint",mode,"seconds",elapsed,"observations",stamps.count,"errors",errors,"peakRSSMiB",peakRSS)
                    fflush(stdout)
                }
            }
            let awake=ProcessInfo.processInfo.systemUptime-start,wallSeconds=Date().timeIntervalSince(wall)
            let cpuSeconds=Double(clock()-cpu)/Double(CLOCKS_PER_SEC)
            let original=monitor.history.rows.map(\.time),dayCount=monitor.journal.days.count
            let snapshot=monitor.journal.days.map{($0.id,$0.active,$0.thermalCount,$0.charge,$0.drain)}
            let fast=monitor.latest?.fastSample==true
            monitor.stop()
            if monitor.archive.problem != nil {errors+=1}
            let before=Date(),archive=Archive(),reloaded=History()
            archive.open(folder,history:reloaded)
            let journal=Journal(archive)
            journal.open(reloaded)
            let after=Date()
            let expected=original.filter{$0>=after.addingTimeInterval(-History.retention)}
            let restored=reloaded.rows.map(\.time)
            let needed=Set(expected)
            let actual=Set(restored)
            let missing=needed.subtracting(actual).count
            let extra=actual.subtracting(Set(original)).count
            let newest=original.last==restored.last && original.last==stamps.last
            let outside=restored.filter{$0<before.addingTimeInterval(-History.retention)}.count
            let sameDays=journal.days.count==dayCount && zip(snapshot,journal.days).allSatisfy{a,b in
                a.0==b.id && a.1==b.active && a.2==b.thermalCount && a.3==b.charge && a.4==b.drain
            }
            if !archive.enabled || archive.problem != nil {errors+=1}
            journal.close();archive.close()
            let intervals=zip(stamps,stamps.dropFirst()).map{$1.timeIntervalSince($0)}
            let diffs=intervals.map{abs(2-$0)}.sorted()
            let p95=diffs.isEmpty ? 999:diffs[Int(ceil(0.95*Double(diffs.count)))-1]
            let maxGap=intervals.max() ?? 999
            let shortfall=max(0,length/2-intervals.count)
            let spansDays=length<86400 || (dayCount>=2 && !Calendar.current.isDate(first,inSameDayAs:stamps.last!))
            let cadence=fast && maxGap<=3 && p95<=0.20 && shortfall<=1
            let valid=elapsed==length && abs(awake-Double(length))<3 && abs(wallSeconds-awake)<3 &&
                errors==0 && rollbacks==0 && sameDays && spansDays && !expected.isEmpty && missing==0 &&
                extra==0 && outside==0 && newest && cadence
            let result:[String:Any]=["mode":mode,"requestedSeconds":length,"awakeSeconds":awake,"wallSeconds":wallSeconds,
                "cpuPercentOneCore":100*cpuSeconds/max(0.001,awake),"peakRSSMiB":peakRSS,"intervals":intervals.count,
                "p95Error":p95,"maxGap":maxGap,"shortfall":shortfall,"retained":restored.count,"missing":missing,
                "unexpected":extra,"expired":outside,"lastMatched":newest,"days":dayCount,"summariesMatched":sameDays,
                "errors":errors,"clockRollback":rollbacks,"fastSource":fast,"passed":valid]
            print(String(decoding:try! JSONSerialization.data(withJSONObject:result,options:.sortedKeys),as:UTF8.self))
            fflush(stdout)
            if !valid {exit(1)}
            NSApp.terminate(nil)
        }
    }
}
