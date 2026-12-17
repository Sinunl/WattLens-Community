import AppKit
import Foundation

// Run an isolated close-window workload with the normal status item and samplers.
extension AppDelegate {
    func runValidation() {
        let dir=URL(fileURLWithPath:CommandLine.arguments[1])
        window.close()
        precondition(host==nil && !monitor.windowVisible)
        monitor.start(folder:dir.appendingPathComponent("db"))
        Task { @MainActor in
            try? await Task.sleep(nanoseconds:8_500_000_000)
            let start=ProcessInfo.processInfo.systemUptime
            let first=monitor.history.rows.last?.time ?? Date()
            let cpu=clock()
            let seconds=max(122,min(86400,Int(ProcessInfo.processInfo.environment["WL_BENCH_SECONDS"] ?? "") ?? 122))
            try? await Task.sleep(nanoseconds:UInt64(seconds)*1_000_000_000)
            let duration=ProcessInfo.processInfo.systemUptime-start
            let used=Double(clock()-cpu)/Double(CLOCKS_PER_SEC)
            let rows=monitor.history.rows.filter{$0.time>=first}
            let diffs=zip(rows,rows.dropFirst()).map{$1.time.timeIntervalSince($0.time)}.sorted()
            let errors=diffs.map{abs($0-2)}.sorted()
            precondition(diffs.count>=1)
            let median=diffs[diffs.count/2]
            let p95=errors[Int(ceil(Double(errors.count)*0.95))-1]
            print("elapsed",duration,"cpuSeconds",used,"percentOfCore",100*used/duration)
            print("samples",rows.count,"median",median,"p95error",p95,"max",diffs.last!)
            print("ports",monitor.hardware.ports.count,"maxPortSamples",monitor.portHistory.values.map{$0.count}.max() ?? 0)
            fflush(stdout)
            precondition(!monitor.windowVisible && monitor.archive.problem==nil && rows.count>=Int(Double(seconds)*0.49))
            precondition(abs(median-2)<=0.05 && p95<=0.20 && diffs.last!<=3)
            monitor.stop()
            NSApp.terminate(nil)
        }
    }
}
