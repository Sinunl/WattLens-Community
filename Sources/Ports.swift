import Foundation
import CryptoKit
import CoreGraphics
import WhatCableCore
import WhatCableDarwinBackend

struct Fact: Codable, Hashable {
    let title: String
    let text: String
    init(_ title:String,_ text:String) {self.title=title; self.text=text}
}

struct Meter: Codable, Equatable {
    let w: Double?
    let v: Double?
    let a: Double?
    let origin: String
    static func perPort(_ m:PortPowerSample) -> Meter? {
        guard !m.isContractedFallback else {return nil}
        // For DxJV the adapter field is always zero. Only PowerOutDetails
        // stores the rail voltage there. Keep its configured ceiling separate.
        let voltage=m.isSMCMeasured ? m.configuredVoltage : m.adapterVoltage
        return Meter(w:Double(m.watts)/1000,v:voltage>0 ? Double(voltage)/1000 : nil,
                     a:Double(m.current)/1000,origin:m.isSMCMeasured ? "端口输出 · SMC" : "端口输出 · 系统遥测")
    }
    var label: String {w.map{decimal($0,places:2)+" W"} ?? "—"}
}

struct ScreenReport: Codable, Identifiable {
    var id:String
    var name:String
    var result:String
    var detail:String
    var warning:Bool
    var facts:[Fact]
    var modes:[String]
    var edid:String?
}

struct PortReport: Codable, Identifiable {
    let id:String
    let name:String
    let active:Bool
    var headline:String
    var subtitle:String
    var meter:Meter?
    var limit:Double?
    var powerSource:String?
    var speed:Double?
    var topSpeed:Double?
    var ratedCable: Int?
    var warning=false
    var ccState:CCState?
    var inputRail=false
    var canCompareLoads=false
    var changedSource=false
    var contractMV:Int?
    var cableAssessment:CableAssessment?
    var cableKey:String?
    // Distinguish a cable identity from the port + adapter fallback used by the journal.
    var independentMarker:Bool?
    var cableName:String?
    var cableNote:String?
    var details=[Fact]()
    var identities=[Fact]()
    var power=[Fact]()
    var transfer=[Fact]()
    var devices=[Fact]()
    var topology:[LinkNode]?
    var pinRows=[[Fact]]()
    var contract=[Fact]()
    var events=[Fact]()
    var health=[Fact]()
    var faults=[String:Int]()
    var liquid:Bool?
    var cc=[Fact]()
    var resistance=[Fact]()
    var resistanceMO:Double?
    var connections: Int?
    var pluggedCount: Int?
    var overcurrent: Int?
    var hasMeter:Bool {meter?.w != nil}
}
struct HardwareReport: Codable {
    var time=Date()
    var ports=[PortReport]()
    var charging:ChargeSignals?
    var screens=[ScreenReport]()
    var thunderbolt=[Fact]()
    var error:String?

    func portSelection(_ current:String, activeOnly:Bool) -> String {
        guard activeOnly, !ports.contains(where:{$0.id==current && $0.active}) else {return current}
        return ports.first(where:{$0.active})?.id ?? ""
    }
}

private func gb(_ n:Double?) -> String {n.map{decimal($0,places:$0 < 1 ? 3 : 1)+" Gb/s"} ?? "未报告"}
private func watts(_ n:Int?)->String {n.map{"\($0) W"} ?? "未报告"}
private func hex32(_ n:UInt32)->String {String(format:"0x%08X",n)}
private func hexID(_ n:Int)->String {String(format:"%04X",n)}
private func vi(_ v:Int,_ i:Int)->String {decimal(Double(v)/1000,places:2)+" V × "+decimal(Double(i)/1000,places:2)+" A"}
func fingerprint(_ s:String)->String {
    SHA256.hash(data:Data(s.utf8)).prefix(12).map{String(format:"%02x",$0)}.joined()
}
private func describe(_ p: PDO)->String {
    func v(_ n:Int)->String {decimal(Double(n)/1000,places:2)}
    switch p {
    case .fixed(let m,let i): return "固定   "+vi(m,i)+"   ·   "+decimal(Double(m*i)/1e6,places:2)+" W"
    case .battery(let lo,let hi,let mw):return "电池   \(v(lo))–\(v(hi)) V   ·   \(v(mw)) W"
    case .variable(let lo,let hi,let ma):return "可变   \(v(lo))–\(v(hi)) V   ·   \(v(ma)) A"
    case .pps(let lo,let hi,let ma):return "PPS   \(v(lo))–\(v(hi)) V   ·   \(v(ma)) A"
    case .eprAvs(let lo,let hi,let w):return "EPR AVS   \(v(lo))–\(v(hi)) V   ·   \(w) W"
    case .sprAvs(let a,let b):return "SPR AVS   15 V / \(v(a)) A   ·   20 V / \(v(b)) A"
    }
}
private func decodeEvent(_ e:PDEventRecord)->Fact {
    let text: String
    switch e.event {
    case .plugEvent: text=e.isAttach ? "连接" : e.isDetach ? "断开" : "连接状态变化"
    case .requestSent: text="已发送电源请求"
    case .sourceReady: text=e.isSourceReadyRejected ? "电源拒绝请求" : e.argument == 1 ? "电源就绪" : "电源状态"
    case .sourceCapsReceived: text="收到供电能力"+(e.pdoCount.map{" · \($0) 个对象"} ?? "")
    case .identityReceived: text="收到设备身份"
    case .uvdmEnum: text="厂商消息枚举"
    case .uvdmStatusUpdate: text="厂商状态更新"
    case .becameSource: text="Mac 变为供电端"
    case .unknown: text="未解码事件"
    }
    let code=String(format:"%02X",e.event.rawValue)+(e.argument.map {String(format:" %02X",$0)} ?? "")
    return Fact(code,text+(e.isSeamAffected ? " · 缓冲区边界" : ""))
}

/// Merchant and product identifiers are self-reported. Neither a successful
/// PD exchange nor a transport authentication state proves retail origin.
struct CableAssessment:Codable {
    let identifier:String?
    let result:String
    let note:String
    let transport:String?
    let matchesReference:Bool
    init(magSafe:Bool,vid:Int?,pid:Int?,transport:String?){
        self.transport=transport
        if let vid,let pid,vid>0,pid>0 {
            identifier="0x"+hexID(vid)+"  /  0x"+hexID(pid)
        } else {identifier=nil}
        matchesReference=magSafe && vid==0x05ac && pid==0x7800
        if matchesReference {
            result="与常见 Apple MagSafe 3 标识一致"
            note="线缆报告的厂商与产品编号与公开样本一致。编号可以复用，充电档位也无法证明生产来源。"
        } else if identifier==nil {
            result="没有可核对的线缆编号"
            note="当前连接未提供完整的线缆身份，缺少标记本身无法判断真伪。"
        } else {
            result="已读取线缆编号"
            note="这些编号来自线缆电子标记。不同型号可能使用不同编号，仅凭编号无法确认来源。"
        }
    }
}

struct CCReport {
    // Print an Rp inference only for an explicit CC-level reading. A PD request
    // or a maximum supported power mode cannot determine the active CC level.
    static func describe(levelMA:Int?, active:Bool, raw:[Int]) -> [Fact] {
        var result=[Fact]()
        guard active else {return [Fact("CC 状态","未连接")]}
        if let levelMA, let rp = [500:56.0,900:56.0,1500:22.0,3000:10.0][levelMA] {
            let desc = levelMA < 1000 ? "USB 默认" : decimal(Double(levelMA)/1000)+" A"
            result.append(Fact("Rp 电流广播",desc))
            result.append(Fact("等效 Rp · 推算","\(Int(rp)) kΩ"))
            result.append(Fact("CC 电压 · 推算","≈ "+decimal(5.0*5.1/(5.1+rp),places:2)+" V（5 V / Rd 5.1 kΩ）"))
        } else { result.append(Fact("Rp 电流广播","控制器未报告，无法推算 CC 电压")) }
        if raw.contains(where: {$0 > 0}) {result.append(Fact("电流限制列表 · 原始值",raw.map(String.init).joined(separator:" / ")))}
        return result
    }
}

@MainActor
final class PortEngine {
    private let provider=DarwinSnapshotProvider()
    private var worker:PortSampler?
    func stop(){
        if worker != nil {provider.wattLensStop()}
        worker=nil
    }
    func applyLanguage(){setCoreLocale(WLStrings.english ? "en":"zh-Hans")}
    func read(_ reading:Reading?,detail:Bool=true) async -> HardwareReport {
        if worker == nil {
            applyLanguage()
            provider.wattLensPrepare()
            worker=PortSampler()
        }
        guard let worker else {return HardwareReport()}
        let bits=detail ? DisplayModeReader.currentBitsPerComponent():[:]
        return await worker.read(reading,detail:detail,bits:bits,provider:provider)
    }
}

// Serial execution for IOKit, SMC, EDID and the diagnostic builders.
// Only AppKit screen access, USB notifications and watcher publication require MainActor.
private actor PortSampler {
    private let reader=SMCPowerReader()
    private var meter=WattLensMeter()
    private var cached:HubReading?
    private var lastFull:TimeInterval = -60
    private var keys=[String]()
    private var feed:PowerMonitorSnapshot?
    private var diag:PortDiagnosticsWatcher.PortDiagnosticsSnapshot?
    private var liquid=[LiquidDetectionWatcher.LiquidDetectionUpdate]()
    private var lastSource=[String:UInt64]()

    func read(_ reading:Reading?,detail:Bool,bits:[CGDirectDisplayID:Int],provider:DarwinSnapshotProvider) async -> HardwareReport {
        var report=HardwareReport()
        do {
            let uptime=ProcessInfo.processInfo.systemUptime
            let full=detail || uptime-lastFull>=10 || cached==nil
            let request=HubReadRequest(readsChargerWatts:false,displayBitsPerComponent:bits,includesPhy:true)
            let raw=HubRead.readAll(request,smcReader:reader,reusing:full ? nil:cached)
            if full {lastFull=uptime}
            cached=raw
            if keys.isEmpty {keys=PowerService.hpmPortKeysRIDOrdered()}
            diag=PortDiagnosticsWatcher.wattLensSnapshot(keys:keys,sources:raw.power.sources)
            liquid=LiquidDetectionWatcher.wattLensStatuses()
            let battery=AppleSmartBatteryReader.read()
            let adapter=SystemPower.currentAdapter()
            feed=meter.sample(raw,reader:reader)
            let snap=await provider.wattLensApply(raw,battery:battery,adapter:adapter)
            let ctx=CableSnapshotContext(snapshot:snap)
            let flags=battery.battery?.chargerData
            report.charging=ChargeSignals(paused:ctx.chargerHeldOffSignal,idleCode:flags?.notChargingReason,
                slowCode:flags?.slowChargingReason,thermalCounter:flags?.timeChargingThermallyLimited)
            let inputs=ctx.portContexts.filter{PowerSource.hasLiveChargingContract(in:$0.portSources)}
            let comparable=ChargingInputResolver.fingerprint(
                sources:ctx.portContexts.flatMap{$0.portSources},batteryInstalled:reading != nil && reading?.systemOnly != true,
                externalConnected:reading?.external==true,chargerAttached:ctx.adapter != nil || feed?.chargerAttached==true)
            let signals=Sensor.ccLevels()
            let cc=signals.values
            for c in ctx.portContexts {
                let p=c.port
                guard let key=p.portKey else {continue}
                let only=inputs.count == 1 && inputs.first?.port.portKey == key
                var port=makePort(c,ctx,key:key,system:reading,onlyInput:only)
                port.ccState=signals.states[key]
                if let route=comparable,route.portKey==key,port.inputRail {
                    port.canCompareLoads=true
                    port.changedSource=lastSource[key].map{$0 != route.sourceID} ?? false
                    lastSource[key]=route.sourceID
                } else {lastSource.removeValue(forKey:key)}
                if port.active {
                    let marker=c.cableEmarker ?? c.portIdentities.first(where:{$0.endpoint == .sopPrime})
                    port.cableAssessment=CableAssessment(magSafe:p.identity?.isMagSafe==true,vid:marker?.vendorID,pid:marker?.productID,transport:port.ccState?.status)
                }
                if p.identity?.isMagSafe != true {
                    port.cc=CCReport.describe(levelMA:cc[key],active:port.active,raw:p.powerCurrentLimits)
                    if cc[key]==nil && port.active, let m=feed?.portSamples.first(where:{$0.portKey==key}),
                       !m.isSMCMeasured && !m.isContractedFallback && m.configuredVoltage==5000 && m.pdPowerMW==0 &&
                       [500,900,1500,3000].contains(m.configuredCurrent) {
                        port.cc.append(Fact("5 V 输出配置",String(m.configuredCurrent)+" mA · 仅作参考，未确认 Rp"))
                    }
                }
                for dp in c.portDisplayPorts where dp.link.active || dp.monitor != nil {
                    if let panel=screen(dp,port:p,cable:c.cableEmarker,hasBillboard:p.hasBillboardDevice(among:c.attributedDevices)) {
                        report.screens.append(panel)
                    }
                }
                report.ports.append(port)
            }
            for dp in snap.displayPorts where dp.link.active && !report.screens.contains(where:{$0.id=="\(dp.portKey)-\(dp.index)"}) {
                if let panel=screen(dp,port:nil,cable:nil,hasBillboard:false) {report.screens.append(panel)}
            }
            for sw in snap.thunderboltSwitches {
                let name=sw.isHostRoot ? "主控制器 \(sw.routerID)" : [sw.vendorName,sw.modelName].filter{!$0.isEmpty}.joined(separator:" ")
                let generation="Thunderbolt · "
                report.thunderbolt.append(Fact(name,generation+"上限 "+gb(sw.supportedSpeed.maxTotalGbps)))
                for lane in sw.ports where lane.adapterType.isLane && ThunderboltTopology.isLinked(port:lane,on:sw,in:snap.thunderboltSwitches) {
                    let generation:String
                    switch lane.currentSpeed {
                    case .tb3: generation="TB3"
                    case .usb4Tb4: generation="USB4 / TB4"
                    case .tb5: generation="USB4 v2 / TB5"
                    default:generation="代际未知"
                    }
                    let s=generation+" · 发送 "+gb(lane.txGbps)+" / 接收 "+gb(lane.rxGbps)
                    report.thunderbolt.append(Fact("链路 \(lane.portNumber)",s+" · \(lane.txLanes ?? 0) / \(lane.rxLanes ?? 0) 通道"))
                }
            }
        }
        return report
    }

    private func makePort(_ c:CableSnapshotContext.PortContext,_ ctx:CableSnapshotContext,key:String,system:Reading?,onlyInput:Bool)->PortReport {
        let p=c.port
        let mag=p.identity?.isMagSafe == true
        let name=mag ? (p.portTypeDescription ?? "MagSafe") : (p.portTypeDescription ?? "接口")+" "+String(p.portNumber ?? 0)
        let s=PortSummary(port:p,sources:c.portSources,identities:c.portIdentities,devices:c.attributedDevices,
                          thunderboltSwitches:ctx.thunderboltSwitches,federatedIdentities:ctx.federatedIdentities,
                          usb3Transports:c.portUSB3,trmTransports:c.portTRM,cioCapability:c.portCIO,accessoryIdentity:c.portAccessory,
                          chargerWattageSource:c.chargerWattageSource,batteryFullyCharged:ctx.batteryFullyCharged,batteryIsCharging:ctx.batteryIsCharging,
                          batteryChargeState:ctx.batteryChargeState,adapter:ctx.adapter,chargerHeldOffSignal:ctx.chargerHeldOffSignal,
                          anotherPortActivelyCharging:c.anotherPortActivelyCharging)
        let active=s.status != .empty || p.connectionActive == true || onlyInput
        var q=PortReport(id:key,name:name,active:active,headline:s.headline,subtitle:s.subtitle)
        q.details=[Fact("控制器",p.className), Fact("当前协议",p.transportsActive.isEmpty ? "无" : p.transportsActive.joined(separator:" · ")),
                   Fact("支持协议",p.transportsSupported.isEmpty ? "未报告" : p.transportsSupported.joined(separator:" · "))]
        if !mag && active {
            if let v=p.opticalCable {q.details.append(Fact("光纤线缆",v ? "是" : "否"))}
            if let v=p.activeCable {q.details.append(Fact("有源电子组件",v ? "是" : "否"))}
            if let v=p.usbConnectString, !v.isEmpty && v != "None" {q.details.append(Fact("USB 状态",v))}
            if let n=p.displayPortPinAssignment {q.details.append(Fact("DP 引脚分配代码",String(n)))}
        }
        if let f=p.firmwareVersion { q.details.append(Fact("固件",f)) }
        if !mag,let pin=USBCPinMap.from(pinConfiguration:p.pinConfiguration,plugOrientation:p.plugOrientation) {
            q.pinRows=[pin.topRow,pin.bottomRow].map{$0.map{Fact($0.id,$0.signal.label)}}
            if active { q.details.append(Fact("插头方向",pin.orientationLabel)); q.details.append(Fact("信号路由",pin.signalSummary)) }
        }
        if let socket=ThunderboltTopology.socketID(for:p) {
            for root in ctx.thunderboltSwitches.filter({$0.isHostRoot}) {
                if let lane=root.ports.first(where:{$0.socketID==socket && $0.adapterType.isLane && ThunderboltTopology.isLinked(port:$0,on:root,in:ctx.thunderboltSwitches)}) {
                    q.transfer.append(Fact("雷雳发送 / 接收",gb(lane.txGbps)+" / "+gb(lane.rxGbps)))
                }
            }
        }
        if let link=s.linkSpeed {q.transfer.append(Fact("当前链路",link.badge))}
        if let d=DataLinkDiagnostic(port:p,identities:c.portIdentities,devices:c.attributedDevices,usb3Transports:c.portUSB3,
                                    cio:c.portCIO,thunderboltSwitches:ctx.thunderboltSwitches) {
            let f=d.facts
            q.speed=f.activeGbps; q.topSpeed=f.cableGbps
            q.warning=d.isWarning || d.cableSignalConflict
            q.transfer += [Fact("分析",d.summary),Fact("说明",d.detail),Fact("Mac 接口上限",gb(f.hostGbps)),Fact("线缆标记",gb(f.cableEmarkerGbps)),
                           Fact("控制器识别",gb(f.cableControllerGbps)),Fact(f.deviceName ?? "设备上限",gb(f.deviceGbps)),Fact("实际协商",gb(f.activeGbps))]
            if d.cableSignalConflict {q.transfer.append(Fact("交叉核对","电子标记与控制器报告的速率不同"))}
        }
        if let d=ChargingDiagnostic(port:p,sources:c.portSources,identities:c.portIdentities,adapter:ctx.adapter,wattageSource:c.chargerWattageSource,
                                     batteryFullyCharged:ctx.batteryFullyCharged,batteryIsCharging:ctx.batteryIsCharging,batteryChargeState:ctx.batteryChargeState,
                                     anotherPortActivelyCharging:c.anotherPortActivelyCharging,federatedIdentities:ctx.federatedIdentities,accessoryIdentity:c.portAccessory) {
            q.power += [Fact("分析",d.summary),Fact("说明",d.detail),Fact("电源能力",watts(d.chargerW)),Fact("线缆声明",watts(d.cableW))]
            q.warning = q.warning || d.isWarning
        }
        let tree=ConnectedDeviceTree.rows(devices:c.matchedDevices,tunnelledDevices:c.structurallyScopedTunnelledDevices,port:p,thunderboltSwitches:ctx.thunderboltSwitches,displayPorts:c.portDisplayPorts,cioCapability:c.portCIO)
        q.topology=tree.map {LinkNode($0.label,$0.depth,registry:$0.device?.device.id,speed:$0.device?.device.speedRaw)}
        if tree.isEmpty {
            q.topology=c.attributedDevices.map{LinkNode($0.displayName,0,registry:$0.id,speed:$0.speedRaw)}
        }
        q.devices=tree.map{Fact($0.depth>0 ? "下游 · \($0.depth)" : "设备",$0.label)}
        if q.devices.isEmpty {q.devices=c.attributedDevices.map{Fact($0.displayName,$0.speedLabel)}}
        let feed=self.feed
        let meter=feed?.portSamples.first{$0.portKey==key}
        if let m=meter, !m.isContractedFallback, active {
            q.meter=Meter.perPort(m)
            if !m.isSMCMeasured {
                if m.configuredVoltage > 0, m.configuredCurrent > 0 {
                    q.details.append(Fact("输出配置",vi(m.configuredVoltage,m.configuredCurrent)))
                }
                if m.pdPowerMW > 0 {q.details.append(Fact("输出 PD 上限",decimal(Double(m.pdPowerMW)/1000,places:2)+" W"))}
                if m.vconnPower>0 {q.details.append(Fact("VCONN 功率",String(m.vconnPower)+" mW"))}
                if m.accumulatorCount>0 {q.details.append(Fact("功率采样 / 出错",String(m.accumulatorCount)+" / "+String(m.accumulatorErrorCount)))}
            }
        }
        let representative=PowerSource.preferredChargingSource(in:c.portSources)
        for source in c.portSources.sorted(by:{$0.name > $1.name}) {
            if let o=source.winning, o.maxPowerMW>0 {
                if source.id==representative?.id || q.limit==nil {
                    q.limit=Double(o.maxPowerMW)/1000
                    q.powerSource=source.name
                    q.contractMV=o.voltageMV
                }
                q.power.append(Fact("当前协商",vi(o.voltageMV,o.maxCurrentMA)+" · "+decimal(Double(o.maxPowerMW)/1000)+" W"))
            }
            for item in source.options.sorted(by:{$0.voltageMV < $1.voltageMV}) {
                q.contract.append(Fact(source.name+(source.winning==item ? " ✓" : ""),vi(item.voltageMV,item.maxCurrentMA)+" · "+decimal(Double(item.maxPowerMW)/1000,places:2)+" W"))
            }
        }
        if onlyInput, let s=system,s.external == true,let w=s.input {
            // Do not relabel system-wide DC-in as a port sample.
            q.inputRail=true
            q.meter=Meter(w:w,v:s.inputVolts,a:s.inputAmps,origin:"整机输入 · 唯一供电口")
        }
        if let m=meter,active,q.limit==nil {
            if m.isContractedFallback && m.watts>0 {q.limit=Double(m.watts)/1000}
            else if m.pdPowerMW>0 {q.limit=Double(m.pdPowerMW)/1000}
        }
        if let estimate=feed?.resistanceEstimate, feed?.resistancePortKey==key,onlyInput {
            let ready=estimate.status == .stable && estimate.milliohms.isFinite && estimate.milliohms > 0
            let message:String
            switch estimate.status {
            case .insufficient: message="等待更多有效样本"
            case .unreliable: message="电压与电流相关性不足"
            case .converging: message="继续观察负载变化"
            case .stable: message=ready ? "拟合稳定" : "暂不可信"
            }
            if ready {q.resistanceMO=estimate.milliohms}
            q.resistance=[Fact("估算状态",message),Fact("供电路径电阻",ready ? decimal(estimate.milliohms,places:1)+" mΩ" : "暂不显示"),
                          Fact("有效样本",String(estimate.sampleCount)),Fact("电流跨度","\(estimate.currentSpanMilliamps) mA"),
                          Fact("拟合度 R²",estimate.sampleCount<2 ? "—" : decimal(estimate.rSquared,places:3))]
        }
        populateIdentity(&q,c,ctx)
        health(&q,p)
        return q
    }

    private func populateIdentity(_ q:inout PortReport,_ c:CableSnapshotContext.PortContext,_ ctx:CableSnapshotContext) {
        guard q.active else {return}
        for i in c.portIdentities {
            let root=i.endpoint.rawValue
            let title=i.endpoint == .sop ? "设备" : i.endpoint == .sopPrime ? "线缆近端" : i.endpoint == .sopDoublePrime ? "线缆远端" : "端点"
            let vendor=CableDB.vendorName(vid:i.vendorID).map{$0+" (usb.ids)"} ?? "厂商名称未知"
            q.identities.append(Fact(title+" · "+root, vendor+"   "+hexID(i.vendorID)+":"+hexID(i.productID)))
            if let rev=i.pdRevisionLabel {q.identities.append(Fact("协议版本",rev))}
            if let h=i.idHeader {q.identities.append(Fact("产品类型",h.ufpProductType.label))}
            if let v=i.cableVDO {
                q.ratedCable=v.maxWatts
                q.identities.append(Fact("线缆规格",(v.cableType == .passive ? "无源" : "有源")+" · "+v.reportSpeedLabel+" · \(v.maxWatts) W"))
                q.identities.append(Fact("电流及耐压",v.current.label+" · \(v.maxVolts) V"))
                q.identities.append(Fact("插头 / 扩展功率",v.plugType.label+(v.eprCapable ? " · EPR" : " · SPR")))
                if let latency=v.latencyNanoseconds {q.identities.append(Fact("标记时延","\(latency) ns"))}
                if let av=i.activeCableVDO2 {
                    q.identities.append(Fact("传输介质",av.physicalConnection.label+" · "+av.activeElement.label))
                    q.identities.append(Fact("有源线支持",[av.usb4Supported ? "USB4" : nil,av.usb32Supported ? "USB 3.2" : nil,av.usb2Supported ? "USB 2" : nil].compactMap{$0}.joined(separator:" / ")))
                }
            }
            if i.vdos.count > 1, i.endpoint != .sop, i.vdos[1] != 0 {
                let xid=i.vdos[1]
                q.identities.append(Fact("XID \(xid)","设备自报，未核验认证状态"))
            }
            for (offset,v) in i.vdos.enumerated() {q.identities.append(Fact(root+"  VDO \(offset)",hex32(v)))}
        }
        if let marker=c.cableEmarker ?? c.portIdentities.first(where:{$0.endpoint == .sopPrime}) {
            let id="\(marker.vendorID)/\(marker.productID)/\(marker.bcdDevice)/\(marker.vdos)"
            q.cableKey=fingerprint(id)
            q.independentMarker=(1..<65535).contains(marker.vendorID) && marker.vdos.contains(where:{$0 != 0})
            q.cableName=CableDB.vendorName(vid:marker.vendorID).map{"VID · "+$0} ?? (q.name+" 线缆")
            q.cableNote="厂商名来自社区 VID 名录，可能属于芯片供应商。同型号线缆可能共享标记，无法据此确认品牌或真伪。"
        } else if c.port.identity?.isMagSafe == true {
            q.independentMarker=false
            q.cableKey=fingerprint("magsafe-\(q.id)-\(ctx.adapter?.watts ?? 0)-\(ctx.adapter?.name ?? "")")
            q.cableName="MagSafe 供电组合"
            q.cableNote="未读到独立线缆标记。按接口和适配器组合记录，同规格组合可能合并。"
        } else if q.active {
            let signature=c.portIdentities.map{String($0.vendorID)+"-"+String($0.productID)}.sorted().joined(separator:"/")
            let devices=c.attributedDevices.map{$0.displayName}.sorted().joined(separator:"/")
            q.independentMarker=false
            q.cableKey=fingerprint("unmarked|"+q.id+"|"+signature+"|"+devices+"|"+(q.powerSource ?? ""))
            q.cableName=q.name+" 连接组合"
            q.cableNote="此线缆没有独立标记。仅按接口和设备组合匹配，更换同类线缆后需手动区分。"
        }
    }

    private func health(_ q:inout PortReport,_ p:AppleHPMInterface) {
        let key=q.id
        let data=diag
        q.connections=p.connectionCount; q.pluggedCount=p.plugEventCount; q.overcurrent=p.overcurrentCount
        if let b=data?.healthCounters[key] {
            q.faults=["硬复位":b.hardResetCount,"短路检测":b.shortDetectCount,"I²C 错误":b.i2cErrCount,
                      "数据角色切换失败":b.dataRoleSwapFailCount,"供电角色切换失败":b.pwrRoleSwapFailCount,
                      "VDO 失败":b.vdoFailCount,"FET 启用失败":b.fetEnableFailCount]
            q.health=[Fact("接入 / 断开","\(b.attachCount) / \(b.detachCount)"),Fact("供电 / 数据角色切换","\(b.pwrRoleSwapCount) / \(b.dataRoleSwapCount)"),
                      Fact("PD / FET 状态",String(format:"0x%02X / 0x%02X",b.pdState,b.fetStatus))]
        }
        if let n=p.overcurrentCount {q.faults["过流"]=n}
        for (k,v) in q.faults.sorted(by:{$0.key<$1.key}) {q.health.append(Fact(k,String(v)))}
        if let l=liquid.first(where: {$0.portIndex==p.portNumber && $0.portType==p.portTypeDescription})?.status {
            q.liquid=l.liquidDetected
            q.health.insert(Fact("进液传感器",l.state+" · "+(l.liquidDetected ? "报告液体" : "未报告液体")),at:0)
            q.health.insert(Fact("保护状态",l.mitigationsEnabled ? "已启用" : "未启用"),at:1)
        } else {
            q.health.insert(Fact("进液传感器",p.ldcmStateDescription ?? "此接口未报告"),at:0)
        }
        if let contract=data?.contracts[key],contract.pdoCount>0 || contract.activeRdo != 0 {
            let position=PDContract.objectPosition(of:contract.activeRdo)
            let matched=q.active && contract.maxPower>0 && contract.selectedPDO(for:contract.activeRdo) != nil
            q.contract.append(Fact("请求 RDO",hex32(contract.activeRdo)+(matched ? " · 档位 \(position)" : " · 无当前选中证据")))
            q.contract.append(Fact("能力不匹配",contract.capMismatch ? "是" : "否"))
            q.contract.append(Fact("PDO / EPR 数量","\(contract.pdoCount) / \(contract.eprPdoCount)"))
            for slot in contract.displayedSlots {
                q.contract.append(Fact("PDO \(slot.position)"+(matched && slot.position==position ? " ✓" : ""), describe(slot.pdo)))
            }
            if matched && contract.capMismatch {q.warning=true}
        }
        if let trace=data?.eventTraces[key] { q.events=trace.events.map(decodeEvent) }
    }

    private func screen(_ dp:IOPortTransportStateDisplayPort,port:AppleHPMInterface?,cable:USBPDSOP?,hasBillboard:Bool)->ScreenReport? {
        let d=DisplayDiagnostic(dp:dp,cable:cable,billboardPresent:hasBillboard,port:port)
        guard let d else {return nil}
        let f=d.facts
        var facts=[Fact("连接接口",port?.serviceName ?? dp.transportDescription ?? dp.portKey),
                   Fact("当前输出",dp.currentMode?.label ?? "未报告"),
                   Fact("最高声明模式",d.topMode.map{"\($0.width) × \($0.height) · "+decimal($0.refreshHz)+" Hz"} ?? "未报告"),
                   Fact("当前 / 最大通道","\(f.lanes) / \(f.maxLanes)"),
                   Fact("DP 速率",f.rateDescription ?? "未报告"),Fact("链路带宽",gb(f.deliveredGbps)),
                   Fact("最高模式带宽需求",gb(f.neededGbps)),Fact("当前带宽需求",gb(f.liveNeededGbps)),
                   Fact("DSC",f.dscReading?.rawValue ?? "未报告")]
        facts.append(Fact("传输方式",dp.link.tunneled ? "Thunderbolt / USB4 隧道" : "DisplayPort 直连"))
        if let v=dp.link.hpdStateDescription {facts.append(Fact("热插拔状态",v))}
        if let v=dp.monitor?.manufacturerName {facts.append(Fact("制造商",v))}
        if let v=dp.monitor?.productName {facts.append(Fact("型号",v))}
        if let v=dp.monitor?.yearOfManufacture {facts.append(Fact("生产年份",String(v)))}
        if let v=dp.driverStatusDescription {facts.append(Fact("显示驱动",v))}
        if let v=f.branchDevice {facts.append(Fact("转接设备",v))}
        if let v=f.sinkType {facts.append(Fact("接收端",v))}
        let modes=(d.edid?.modes ?? []).sorted{$0.activePixelRate>$1.activePixelRate}.map{m in "\(m.width) × \(m.height) · "+decimal(m.refreshHz,places:2)+" Hz · "+m.sourceDescription}
        let data=dp.monitor?.edid.map{$0.map{String(format:"%02X",$0)}.joined(separator:" ")}
        return ScreenReport(id:"\(dp.portKey)-\(dp.index)",name:f.monitorName ?? dp.monitor?.productName ?? "外接显示器",result:d.summary,detail:d.detail,warning:d.isWarning,facts:facts,modes:modes,edid:data)
    }
}
