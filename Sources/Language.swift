import Foundation
import MachO

// Localize presentation strings only. Stored enum values, device IDs, user
// labels and structured exports have the same representation in both locales.
enum LensLanguage: String, CaseIterable {
    case system, zh, en
    var english: Bool {
        switch self {
        case .system: return Locale.preferredLanguages.first?.hasPrefix("zh") == false
        case .zh: return false
        case .en: return true
        }
    }
    var title: String {
        switch self {
        case .system: return wl("跟随系统")
        case .zh: return "简体中文"
        case .en: return "English"
        }
    }
}

enum WLStrings {
    private static let lock = NSLock()
    static let key = "WLLanguage"
    // The CLI is a symlink in Contents/Helpers. Resolve the executable, never
    // argv[0] or the caller's working directory, to find the signed resources.
    static let application:Bundle = {
        var size:UInt32=0
        _ = _NSGetExecutablePath(nil,&size)
        var path=[CChar](repeating:0,count:Int(size))
        guard size>0,_NSGetExecutablePath(&path,&size)==0 else {return .main}
        let macos=URL(fileURLWithPath:String(cString:path)).resolvingSymlinksInPath().deletingLastPathComponent()
        guard macos.lastPathComponent=="MacOS" else {return .main}
        return Bundle(url:macos.deletingLastPathComponent().deletingLastPathComponent()) ?? .main
    }()
    static let initial: LensLanguage = {
        if let s=ProcessInfo.processInfo.environment["WATTLENS_LANGUAGE"],let l=LensLanguage(rawValue:s) { return l }
        #if VALIDATION || WIDGET_TEST
        return .zh
        #elseif WATT_WIDGET
        return .system
        #else
        let preferences=application.bundleIdentifier.flatMap{UserDefaults.standard.persistentDomain(forName:$0)}
        return (preferences?[key] as? String).flatMap(LensLanguage.init) ?? .system
        #endif
    }()
    private static var useEnglish=initial.english
    static var english:Bool { lock.lock();defer{lock.unlock()};return useEnglish }
    static func select(_ language:LensLanguage, persist:Bool) {
        let next=language.english
        lock.lock();useEnglish=next;lock.unlock()
        if persist { UserDefaults.standard.set(language.rawValue,forKey:key) }
    }
    static let table:[String:String] = {
        #if VALIDATION || WIDGET_TEST
        let base=URL(fileURLWithPath:FileManager.default.currentDirectoryPath).appendingPathComponent("Resources")
        #else
        guard let base=application.resourceURL else {return [:]}
        #endif
        let file=base.appendingPathComponent("en.lproj/Localizable.strings")
        guard let data=try? Data(contentsOf:file),
              let map=try? PropertyListSerialization.propertyList(from:data,format:nil) as? [String:String] else {return [:]}
        return map
    }()
    // Interpolated values can have several translated labels, with units,
    // timestamps and numbers in between. Longest phrases take precedence.
    private final class Branch {
        var next=[Character:Branch]()
        var value:String?
    }
    private static let root:Branch = {
        let root=Branch()
        for (key,value) in table {
            var n=root
            for ch in key {
                if let child=n.next[ch] {n=child}
                else {let child=Branch();n.next[ch]=child;n=child}
            }
            n.value=value
        }
        return root
    }()
    static func format(_ source:String)->String {
        guard english,source.unicodeScalars.contains(where:{(0x3400...0x9fff).contains($0.value)}) else {return source}
        if let exact=table[source] {return exact}
        var s="",i=source.startIndex,afterWord=false
        while i<source.endIndex {
            var end=i,j=i,n=root
            var match:String?
            while j<source.endIndex,let child=n.next[source[j]] {
                j=source.index(after:j);n=child
                if let value=child.value {end=j;match=value}
            }
            if let word=match {
                if let a=s.last,let b=word.first,(a.isNumber || a.isLetter) && (b.isNumber || b.isLetter) {s+=" "}
                s+=word;i=end
                afterWord=word.last?.isLetter == true
            } else {
                let ch=source[i];i=source.index(after:i)
                if afterWord && (ch.isNumber || ch.isLetter) {s+=" "}
                afterWord=false
                switch ch {
                case "，","、": s+=", "
                case "。": s+=". "
                case "（": s+=" ("
                case "）": s+=")"
                case "：": s+=": "
                case "「","」": s+="\""
                default: s.append(ch)
                }
            }
        }
        return s
    }
}
func wl(_ source:String)->String { WLStrings.format(source) }
