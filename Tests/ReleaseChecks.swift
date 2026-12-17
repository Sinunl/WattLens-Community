import Foundation
import WhatCableCore

func releaseChecks() throws {
    var n=0
    func check(_ condition:Bool,_ reason:String) {
        if !condition {fatalError(reason)}
        n+=1
    }
    for (chip,model,generation) in [
        ("Apple M1","Macmini9,1","M1"),("Apple M1 Pro","MacBookPro18,3","M1"),
        ("Apple M2","test","M2"),("Apple M3 Max","test","M3"),("Apple M4 Pro","test","M4"),
        ("Apple M5 Max","test","M5"),("Apple M10","test","other"),("unknown","unknown","other")
    ] {
        let types=Hardware.profile(chip:chip,model:model,discovered:["Tp05","Tp05","Te04","Ts01","Tg0D","xxxx"])
        check(Hardware.family(chip)==generation,"family \(chip)")
        check(Set(types.map(\.id)).count==types.count,"distinct groups")
        let processor=types.filter{["performance","efficiency"].contains($0.id)}.flatMap{$0.keys}
        check(!processor.isEmpty && Set(processor).count==processor.count,"CPU keys may not overlap")
        var row=Reading(time:Date(),measured:true,flow:.unknown,systemOnly:true)
        Hardware.collect(&row,profile:types){key in
            switch key {case "Tp05":return 55;case "Tg0D":return 250;case "TB0T":return 33;case "F0Ac":return 0;default:return nil}
        }
        let machine=HardwareCoverage(row,drives:[],hardware:HardwareReport(),chip:chip,model:model)
        check(!machine.battery && !machine.netPower && !machine.smart && !machine.ports,"unavailable")
        check(machine.fans && machine.thermal && row.temperature==nil && row.heat?["graphics"]==nil,"sensor filters")
        if generation=="M1" && model.hasPrefix("Macmini"){check(machine.form=="desktop","mini")}
    }
    for (product,expected) in [("Mac mini (2024)","desktop"),("Mac Studio","desktop"),("iMac","desktop"),
        ("Mac Pro","desktop"),("MacBook Air","laptop"),("MacBook Pro (14-inch, 2025)","laptop"),("","unknown")] {
        let shape=HardwareCoverage(nil,drives:[],hardware:HardwareReport(),chip:"Apple M4",model:"Mac16,x",product:product)
        check(shape.form==expected && !shape.netPower && !shape.battery,"recognize machine without battery")
    }
    check(MacForm.identify(model:"Mac16,x",product:"Mac mini",battery:true) == .laptop,"present internal battery")
    let absent=HardwareCoverage(nil,drives:[],hardware:HardwareReport(),chip:"some hidden id",model:"hidden")
    check(absent.form=="unknown" && !absent.thermal && !absent.fans,"unknown Mac")
    let d=DriveInfo(id:"PRIVATE_ID",model:"PRIVATE_MODEL",location:true,ssd:true)
    let port=PortReport(id:"PRIVATE",name:"PRIVATE",active:true,headline:"PRIVATE",subtitle:"PRIVATE")
    let coverage=HardwareCoverage(Reading(time:Date(),measured:true,percent:68,flow:.charging,battery:12.56),
        drives:[d],hardware:HardwareReport(ports:[port]),chip:"Apple M2",model:"private")
    check(coverage.drive && !coverage.smart && coverage.netPower && coverage.battery && coverage.ports,"drive vs smart")
    let fields=try JSONSerialization.jsonObject(with:coverage.json!) as! [String:Any]
    check(Set(fields.keys)==Set(["version","macOS","form","family","thermal","battery","netPower","smart","drive","ports","fans"]),"field allowlist")
    check(!String(decoding:coverage.json!,as:UTF8.self).contains("PRIVATE"),"redaction")
    let settings:[String:Any]=["WLOrigin":"https://qa.invalid","WLChannel":"community","CFBundleIdentifier":"local.fixture.community",
        "SUFeedURL":"https://qa.invalid/releases/community/appcast.xml","SUPublicEDKey":Data(repeating:7,count:32).base64EncodedString(),
        "SURequireSignedFeed":true,"SUVerifyUpdateBeforeExtraction":true,"SURequireFeedBundleIdentifier":true,"SUSendProfileInfo":false,"SUEnableAutomaticChecks":false]
    check(Edition.validUpdateSource(settings),"qualified source")
    for (field,value) in ["WLChannel":"beta","SURequireSignedFeed":false,"SUVerifyUpdateBeforeExtraction":false,"SURequireFeedBundleIdentifier":false,
            "SUSendProfileInfo":true,"SUEnableAutomaticChecks":true,"CFBundleIdentifier":"local.fixture","WLOrigin":"http://qa.invalid",
            "SUFeedURL":"https://qa.invalid/releases/stable/appcast.xml","SUPublicEDKey":"bad"] as [String:Any] {
        var wrong=settings;wrong[field]=value
        check(!Edition.validUpdateSource(wrong),"reject updater "+field)
    }
    check(CableDB.vendorCount == 3423,"reviewed USB ID resource")
    check(CableDB.vendorName(vid:0x05ac) == "Apple, Inc.","known VID")
    for id in [-1,0,65535,65536] {check(CableDB.vendorName(vid:id)==nil,"unknown VID")}
    func markerFlags(_ id:Int) -> [TrustFlag] {
        let marker=USBPDSOP(id:1,endpoint:.sopPrime,parentPortType:0,parentPortNumber:1,
            vendorID:id,productID:1,bcdDevice:0,vdos:[0x18000000 | UInt32(id), 77, 0x00010000, 0x00082022],specRevision:3)
        check(marker.idHeader?.isCable==true,"fixture is a cable")
        return CableTrustReport(identity:marker).flags
    }
    let unknown=(1..<65535).first {CableDB.vendorName(vid:$0)==nil}!
    check(markerFlags(unknown)==markerFlags(0x05ac),"unknown maker adds no trust flag")
    check(markerFlags(0).contains { $0.code=="zeroVendorID" },"blank VID still identified")
    check(EDIDTimingTables.dmt.count==88 && EDIDTimingTables.vic.count==154,"display data")
    check(EDIDTimingTables.vic[16]?.width==1920 && EDIDTimingTables.vic[97]?.height==2160,"HD and UHD")
    check(Edition.dataFolder=="WattLens Community","isolated settings")
    print(n,"release and model coverage checks passed")
}
