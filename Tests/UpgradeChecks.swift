import AppKit
import SQLite3

// Shared with the previous release. Input is always a disposable snapshot.
// Never run the app's sampler, the updater, or the system preferences writer.
extension AppDelegate {
    func runValidation() {
        let args=CommandLine.arguments
        guard args.count==3 else {exit(2)}
        let folder=URL(fileURLWithPath:args[1],isDirectory:true).resolvingSymlinksInPath()
        guard folder.path.hasPrefix(FileManager.default.temporaryDirectory.resolvingSymlinksInPath().path+"/"),
              folder.lastPathComponent.hasPrefix("wl-upgrade-"),
              FileManager.default.fileExists(atPath:folder.appendingPathComponent("test-copy").path) else {exit(2)}
        do {
            try checkUpgrade(folder:folder,step:args[2])
            fflush(stdout)
            NSApp.terminate(nil)
        } catch {print("Upgrade validation failed");exit(1)}
    }

    private func checkUpgrade(folder:URL,step:String) throws {
        let cfg=folder.appendingPathComponent("panel.json")
        if step=="before" {
            var c=LensConfig()
            c.hideDock=true;c.customDesktop=true;c.layouts.swapAt(0,1);c.bar.swapAt(0,2)
            try JSONEncoder().encode(c).write(to:cfg)
        }
        let c=try JSONDecoder().decode(LensConfig.self,from:Data(contentsOf:cfg))
        precondition(c.valid && c.hideDock && c.customDesktop && c.bar[2]==LensConfig().bar[0])
        precondition(c.layouts[1].slots==LensConfig().layouts[0].slots)
        try JSONEncoder().encode(c).write(to:cfg)
        let history=History(),archive=Archive()
        archive.open(folder,history:history)
        precondition(archive.enabled && archive.problem==nil)
        let journal=Journal(archive)
        journal.open(history)
        var logCount=0
        func count<T:Decodable>(_ kind:Int,_ type:T.Type) {
            archive.query("SELECT v FROM log WHERE kind=\(kind)",type){ _ in logCount+=1 }
        }
        count(1,Usage.self);count(2,KnownCable.self);count(3,Observation.self)
        count(4,DayLog.self);count(5,Nap.self);count(6,PowerRun.self)
        count(7,CableVisit.self);count(8,TrendBucket.self);count(9,TrendBucket.self)
        count(10,ExternalSession.self);count(11,ChargerProfile.self)
        precondition(archive.problem==nil)
        precondition(zip(history.rows,history.rows.dropFirst()).allSatisfy{$0.time<$1.time})
        print(step,"raw",history.rows.count,"decoded-log",logCount,"days",journal.days.count,"runs",journal.runs.count,"events",archive.observations.count)
        let index=folder.appendingPathComponent("probe.json")
        if step=="upgrade" {
            var row=Reading(time:Date(),measured:true,flow:.unknown)
            row.systemOnly=true;row.load=17.625
            try JSONEncoder().encode(row.time).write(to:index)
            archive.record(row)
        } else if step=="reopen" || step=="rollback" {
            let time=try JSONDecoder().decode(Date.self,from:Data(contentsOf:index))
            precondition(history.rows.contains{$0.time==time && $0.systemOnly==true && $0.load==17.625})
        }
        journal.close();archive.close()
        precondition(archive.problem==nil)
    }
}
