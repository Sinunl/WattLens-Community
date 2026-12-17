import Foundation

enum Edition {
    static let info=WLStrings.application.infoDictionary ?? [:]
    static let version=info["CFBundleShortVersionString"] as? String ?? "4.0.0"
    static let title="WattLens Community"
    static var dataFolder:String {title}
    static func validUpdateSource(_ values:[String:Any])->Bool {
        guard let raw=values["WLOrigin"] as? String,let origin=URL(string:raw),
              origin.scheme=="https",origin.host != nil,origin.user==nil,origin.password==nil,
              origin.query==nil,origin.fragment==nil,origin.path.isEmpty,
              let channel=values["WLChannel"] as? String,channel=="community",
              let id=values["CFBundleIdentifier"] as? String,id.hasSuffix(".community"),
              let key=values["SUPublicEDKey"] as? String,Data(base64Encoded:key)?.count==32,
              values["SUFeedURL"] as? String==raw+"/releases/"+channel+"/appcast.xml" else {return false}
        return ["SURequireSignedFeed","SUVerifyUpdateBeforeExtraction","SURequireFeedBundleIdentifier"].allSatisfy{
            values[$0] as? Bool==true
        } && values["SUSendProfileInfo"] as? Bool==false && values["SUEnableAutomaticChecks"] as? Bool==false
    }
}

// A portable allowlist. No serial, disk names, device identifiers, free text,
// account data, network addresses, file paths or raw readings are included.
struct HardwareCoverage:Codable,Equatable {
    let version:String
    let family:String
    let macOS:Int
    let form:String
    let battery,netPower,thermal,fans,drive,smart,ports:Bool
    init(_ row:Reading?,drives:[DriveInfo],hardware:HardwareReport,chip:String=Hardware.chip,model:String?=nil,product:String=""){
        version=Edition.version
        family=Hardware.family(chip)
        macOS=ProcessInfo.processInfo.operatingSystemVersion.majorVersion
        battery=row != nil && row?.systemOnly != true && (row?.percent != nil || row?.battery != nil || row?.cycles != nil)
        netPower=battery && row?.battery != nil
        let shape=model.map{MacForm.identify(model:$0,product:product)} ?? .current
        form=(battery ? MacForm.laptop:shape).rawValue
        thermal=row?.heatSensors?.isEmpty==false || row?.temperature != nil
        fans=Hardware.fans.contains{row?.heat?[$0] != nil}
        drive=drives.contains{$0.location==true}
        smart=drives.contains{$0.location==true && $0.smart != nil}
        ports = !hardware.ports.isEmpty
    }
    var json:Data? {
        let enc=JSONEncoder()
        enc.outputFormatting=[.prettyPrinted,.sortedKeys]
        return try? enc.encode(self)
    }
}
