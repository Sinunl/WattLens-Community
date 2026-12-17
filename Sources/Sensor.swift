import Foundation
import IOKit
import IOKit.ps

// Recent Macs often expose only "MacN,M" through hw.model. A missing
// battery alone cannot tell an unavailable laptop reading from a desktop.
// Read only the product family locally and never persist the registry string.
enum MacForm:String {
    case desktop,laptop,unknown
    static func identify(model:String,product:String="",battery:Bool=false)->Self {
        if battery || model.hasPrefix("MacBook") {return .laptop}
        if ["Macmini","MacPro","iMac","MacStudio"].contains(where:model.hasPrefix) {return .desktop}
        if product.hasPrefix("MacBook") {return .laptop}
        if ["Mac mini","Mac Studio","Mac Pro","iMac"].contains(where:product.hasPrefix) {return .desktop}
        return .unknown
    }
    static let current:Self = {
        var size=0
        var model=""
        if sysctlbyname("hw.model",nil,&size,nil,0)==0,size>0,size<256 {
            var buffer=[CChar](repeating:0,count:size)
            if sysctlbyname("hw.model",&buffer,&size,nil,0)==0 {model=String(cString:buffer)}
        }
        let form=identify(model:model)
        if form != .unknown {return form}
        let entry=IORegistryEntryFromPath(kIOMainPortDefault,"IODeviceTree:/product")
        guard entry != 0 else {return .unknown}
        defer {IOObjectRelease(entry)}
        guard let value=IORegistryEntryCreateCFProperty(entry,"product-name" as CFString,kCFAllocatorDefault,0)?.takeRetainedValue() else {return .unknown}
        if let name=value as? String {return identify(model:model,product:name)}
        guard let bytes=value as? Data else {return .unknown}
        let name=String(decoding:bytes.prefix(96).prefix{$0 != 0},as:UTF8.self)
        return identify(model:model,product:name)
    }()
}

enum Sensor {
    private static func services(_ name: String) -> [Fields] {
        var cursor: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching(name), &cursor) == KERN_SUCCESS else { return [] }
        defer { IOObjectRelease(cursor) }
        var result = [Fields]()
        while true {
            let entry = IOIteratorNext(cursor)
            if entry == 0 { break }
            defer { IOObjectRelease(entry) }
            var values: Unmanaged<CFMutableDictionary>?
            if IORegistryEntryCreateCFProperties(entry, &values, kCFAllocatorDefault, 0) == KERN_SUCCESS,
               let bag = values?.takeRetainedValue() as? Fields {
                result.append(bag)
            }
        }
        return result
    }

    private static func status() -> Fields {
        guard let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef] else { return [:] }
        for power in list {
            if let d = IOPSGetPowerSourceDescription(blob, power)?.takeUnretainedValue() as? Fields,
               d["Type"] as? String == "InternalBattery" { return d }
        }
        return [:]
    }

    #if !WATT_WIDGET
    private static let discovery:Void = {
        if Hardware.model != "MacBookPro18,3" {Hardware.discover(rail.thermalKeys())}
    }()
    static func systemReading(_ rails:RailSnapshot)->Reading {
        var row=Reading(time:rails.time,measured:true,flow:.unknown)
        row.systemOnly=true
        row.load=rails.load;row.smcLoad=rails.load != nil
        row.input=rails.input ?? rails.volts.flatMap{v in rails.amps.map{v*$0}}
        row.inputVolts=rails.volts;row.inputAmps=rails.amps
        row.smcInput=row.input != nil
        return row
    }
    static let rail = RailReader()
    #endif
    static func sample() -> Reading? {
        let battery = services("AppleSmartBattery").first ?? [:]
        let s = status()
        let unplugged = (battery["ExternalConnected"] as? NSNumber)?.boolValue == false
        let batteryRow=Reading.read(battery:battery,status:s,ports:unplugged ? [] : services("IOPortFeaturePowerSource"))
        #if WATT_WIDGET
        return batteryRow
        #else
        _=discovery
        let rails=RailSnapshot.read(rail)
        var result=batteryRow ?? systemReading(rails)
        if batteryRow != nil {result.apply(rails)}
        Hardware.collect(&result,read:rail.number)
        return result
        #endif
    }
}

struct CCState:Codable,Equatable {
    var active:Bool
    var status:String?
    var required:Bool?
}
extension Sensor {
    static func ccLevels()->(values:[String:Int],states:[String:CCState]) {
        var states=[String:CCState]()
        var result=[String:Int]()
        for row in services("IOPortTransportStateCC") {
            guard let type=row["ParentPortType"] as? Int,let n=row["ParentPortNumber"] as? Int,let active=row["Active"] as? Bool else {continue}
            let id="\(type)/\(n)"
            if active || states[id]==nil {
                states[id]=CCState(active:active,status:active ? row["AuthenticationStatusDescription"] as? String:nil,
                                   required:active ? row["AuthenticationRequired"] as? Bool:nil)
            }
            guard active else {continue}
            let meta=row["Metadata"] as? Fields ?? [:]
            for key in ["RpCurrent","CCCurrent","AdvertisedCurrent","Advertised Current (mA)","Rp Current (mA)","CC Current (mA)"] {
                if let a=(meta[key] ?? row[key]) as? NSNumber, [500,900,1500,3000].contains(a.intValue) {
                    result["\(type)/\(n)"]=a.intValue; break
                }
            }
        }
        return (result,states)
    }
}
