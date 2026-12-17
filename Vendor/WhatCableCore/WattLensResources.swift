// SPDX-License-Identifier: Apache-2.0
// WattLens resource bridge for direct swiftc builds.
import Foundation
import MachO
extension Bundle {
    static let module: Bundle = {
        // argv[0] can be a bare name or an external link. Use dyld's image path.
        var count:UInt32=0
        _ = _NSGetExecutablePath(nil,&count)
        var path=[CChar](repeating:0,count:Int(count))
        var roots=[URL]()
        if count>0,_NSGetExecutablePath(&path,&count)==0 {
            let folder=URL(fileURLWithPath:String(cString:path)).resolvingSymlinksInPath().deletingLastPathComponent()
            roots.append(folder.deletingLastPathComponent().appendingPathComponent("Resources"))
            roots.append(folder)
        }
        if let r=Bundle.main.resourceURL {roots.append(r)}
        roots.append(Bundle.main.bundleURL)
        for folder in roots {
            if let b=Bundle(url:folder.appendingPathComponent("PortData.bundle")) {return b}
        }
        return .main
    }()
}
