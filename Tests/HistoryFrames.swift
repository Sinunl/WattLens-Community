import AppKit
import SwiftUI
extension AppDelegate {
    func runValidation() {
        let dir=URL(fileURLWithPath: CommandLine.arguments[1])
        try! FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
        window.appearance=NSAppearance(named:.aqua)
        window.orderBack(nil)
        monitor.start(folder:dir.appendingPathComponent("db"))
        Task { @MainActor in
            func wait(_ n:Int) async {try? await Task.sleep(nanoseconds:UInt64(n)*1000000)}
            await wait(850)
            for trial in 0...1 {
                monitor.page = trial==0 ? .home:.cables
                await wait(420)
                let tick=Date()
                monitor.page = .records
                for ms in [8,25,45,75,105,150,230,360,520,750] {
                    await wait(max(1,ms-Int(Date().timeIntervalSince(tick)*1000)))
                    host.layoutSubtreeIfNeeded();host.displayIfNeeded()
                    // Capture the actual 24-hour range selector below the card
                    // heading, including both ends of the 414-pt control.
                    let zone=NSRect(x:30,y:host.isFlipped ? 133 : host.bounds.height-178,width:432,height:45)
                    let rect=host.bitmapImageRepForCachingDisplay(in:zone)!
                    host.cacheDisplay(in:zone,to:rect)
                    try! rect.representation(using:.png,properties:[:])!.write(to:dir.appendingPathComponent("frame-\(trial)-\(ms).png"))
                    print(trial,ms,Int(Date().timeIntervalSince(tick)*1000),host.bounds.width,window.frame.width)
                }
            }
            NSApp.terminate(nil)
        }
    }
}
