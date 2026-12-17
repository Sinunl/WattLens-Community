import SwiftUI
import AppKit

struct CableWorkspace:View {
    @ObservedObject var m:Monitor
    var body:some View {
        VStack(spacing:10){
            if m.cableTab==0 && m.activePortsOnly && m.inspectedPort==nil {
                Button(wl("显示空闲接口")){m.activePortsOnly=false}
            }
            if m.cableTab==0, let p=m.inspectedPort {
                HStack {
                    Label(wl("选择检测接口"),systemImage:"cable.connector").foregroundStyle(Color.muted)
                    Spacer()
                    Picker(wl("接口"),selection:Binding(get:{p.id},set:{m.choosePort($0)})){
                        ForEach(m.hardware.ports) {port in
                            Text(wl(port.name+(port.active ? " · 已连接":" · 空闲"))).tag(port.id)
                        }
                    }.frame(width:210)
                    Button {m.restartInspection(p)} label:{Label(wl("重新检测"),systemImage:"arrow.clockwise")}
                        .help(wl("重新统计此接口的样本和事件，不会断电或要求配件认证。"))
                }.frame(height:31)
            }
            if m.cableTab==1 {CableLibrary(m:m)}
            else if let p=m.inspectedPort,let s=m.inspections[p.id] {
                CableDeepView(port:p,session:s,now:m.clock,book:m.archive.cables).id(p.id)
                    .task {
                        while !Task.isCancelled {
                            await m.observeCC()
                            try? await Task.sleep(nanoseconds:250_000_000)
                        }
                    }
            } else {
                MissingReadingView(title:"等待接口信息",systemImage:"cable.connector",
                    detail:"连接 USB-C 或 MagSafe 线缆后可查看检测数据。").panelStyle()
            }
        }
    }
}

struct CableDeepView:View {
    let port:PortReport
    let session:CableInspection
    let now:Date
    let book:[KnownCable]
    private func value(_ x:Double?,_ suffix:String,_ n:Int=1)->String {
        x.map{decimal($0,places:n)+" "+suffix} ?? "—"
    }
    var body:some View {
        let stats=session.stats
        ScrollView {
            VStack(spacing:12){
                identity
                if port.active {
                    let diagnosis=CableDiagnosis(port,session:session,book:book,now:now)
                    Card("供电与连接分析","waveform.path.ecg") {
                        FindingView(diagnosis.result)
                        HStack {
                            Metric(label:"当前协商上限",value:wlW(port.limit))
                            Metric(label:"线缆标记",value:port.ratedCable.map{"\($0) W"} ?? "—")
                            Metric(label:"历史协商峰值",value:wlW(diagnosis.reference))
                            Metric(label:"同接口历史",value:"\(diagnosis.relatedVisits) 次")
                        }
                        Note("历史对照使用已保存的线缆特征和接口。相同标记可能对应不同实物，供电档位也受充电器和设备影响。")
                    }
                    quality(stats)
                }
                stability
                if port.active && port.inputRail {load(stats)}
                trace
                if !port.identities.isEmpty {Card("电子标记详情","tag"){FactsView(port.identities)}}
            }.padding(1)
        }
    }
    var identity:some View {
        VStack(alignment:.leading,spacing:12) {
            HStack(spacing:10){
                Image(systemName:"cable.connector").font(.system(size:19)).foregroundStyle(Color.jade)
                Text(port.name).font(.system(size:17,weight:.semibold))
                Pill(text:port.active ? "已连接":"未连接",tint:port.active ? .jade:.muted)
                Spacer()
                Note("已观察 "+wlDuration(now.timeIntervalSince(session.start)))
                Pill(text:"原装身份未证实",tint:.muted)
            }
            if port.active {
                HStack(alignment:.top,spacing:16){
                    VStack(alignment:.leading,spacing:6){
                        Text(wl("线缆身份   ·   VID / PID")).foregroundStyle(Color.muted).font(.system(size:12))
                        Text(wl(port.cableAssessment?.identifier ?? "未读到完整编号")).font(.system(size:16,weight:.medium,design:.monospaced))
                        Text(wl(port.cableAssessment?.result ?? "无可核对的身份信息")).font(.system(size:12.5))
                    }.frame(maxWidth:.infinity,alignment:.leading)
                    Divider()
                    VStack(alignment:.leading,spacing:6){
                        Text(wl("接口认证   ·   "+(session.signal?.requirement ?? "未报告要求"))).foregroundStyle(Color.muted).font(.system(size:12))
                        HStack {
                            Text(wl(session.signal?.text ?? "未报告")).font(.system(size:16,weight:.semibold))
                            Spacer()
                            Text(wl("状态变化 \(session.signalChanges) 次")).font(.system(size:12)).foregroundStyle(Color.muted)
                        }
                        Text(wl("仅观察系统事件，无法强制发起苹果认证。")).font(.system(size:12.5))
                    }.frame(maxWidth:.infinity,alignment:.leading)
                }.fixedSize(horizontal:false,vertical:true)
                Note("编号来自线缆自报，可能被复用。"+(session.signal?.status=="Idle" ? "当前认证流程空闲，无法据此判断真伪。":"接口认证状态无法单独证明生产来源。"))
            } else {
                Note("连接线缆即可开始采集。断开后保留本次观察到的事件，重新接入会重新计算供电质量。")
            }
        }.padding(18).panelStyle()
    }
    func quality(_ stats:InputStats)->some View {
        let meter=port.meter
        return VStack(alignment:.leading,spacing:12) {
            HStack {
                Label(wl("供电质量"),systemImage:"waveform.path.ecg").font(.system(size:15,weight:.semibold))
                if let limit=port.limit {Pill(text:"协商上限 "+decimal(limit)+" W",tint:.blueInk)}
                Spacer()
                Note(meter?.origin ?? "接口未报告实际功率")
            }
            HStack(spacing:10) {
                Metric(label:port.inputRail ? "输入功率":"端口功率",value:meter?.label ?? "—",color:.jade)
                Metric(label:"当前电压",value:value(meter?.v,"V",3))
                Metric(label:"当前电流",value:value(meter?.a,"A",3))
                Metric(label:"电压峰峰值",value:value(stats.spreadMV,"mV"),color:.blueInk)
            }
            if port.inputRail && !session.points.isEmpty {
                HStack(spacing:18) {
                    VStack(alignment:.leading,spacing:6){
                        Text(wl("输入电压   ·   \(session.points.count) 组样本")).font(.system(size:12,weight:.medium))
                        Note("均值 "+value(stats.mean,"V",3)+"   ·   标准差 "+value(stats.deviationMV,"mV"))
                    }
                    MiniPlot(data:session.points.map{Optional($0.volts)},times:session.points.map(\.time)).frame(maxWidth:.infinity).frame(height:35)
                }
            } else {Note("仅在唯一供电输入、协商电压和实测电压电流均可用时比较负载变化。")}
        }.padding(18).panelStyle()
    }
    var stability:some View {
        Card("连接稳定性","point.3.connected.trianglepath.dotted") {
            HStack(spacing:10){
                Metric(label:"接口断开",value:"\(session.disconnects) 次")
                Metric(label:"15 秒内重连",value:"\(session.reconnects) 次")
                Metric(label:"协商档位变化",value:"\(session.negotiations) 次")
                Metric(label:"新增错误计数",value:session.hasCounters ? "\(session.faultCount) 次":"—",
                       color:session.faultCount>0 ? .orangeInk:.ink)
            }
            if !session.faultDeltas.isEmpty {FactsView(session.faultDeltas.sorted(by:{$0.key<$1.key}).map{Fact($0.key,"+\($0.value)")})}
            Note((session.signal != nil ? "CC 通道失活 \(session.ccDrops) 次。":"系统未报告 CC 状态。")+"接口每 2 秒采样，此页约每 0.25 秒检查一次认证状态，可能漏掉短暂变化。")
        }
    }
    func load(_ stats:InputStats)->some View {
        Card("负载变化与压降","bolt.horizontal"){
            HStack(spacing:10){
                Metric(label:"轻负载均值",value:value(stats.low,"A",2))
                Metric(label:"重负载均值",value:value(stats.high,"A",2))
                Metric(label:"相对压降",value:stats.dropMV.map{signedDecimal($0)+" mV"} ?? "—")
                Metric(label:"路径电阻 · 估算",value:value(stats.pathMO,"mΩ"),color:.blueInk)
            }
            Note(stats.note+(stats.fit.map{"   R² "+decimal($0,places:3)} ?? ""))
            Note("按电流排序，取两端各四分之一的样本。压降为轻负载电压减重负载电压，负值表示电压升高。仅统计同次连接、同一档位最近 300 组样本。")
        }
    }
    var trace:some View {
        VStack(spacing:12){
            Card("检测时间线","clock.arrow.circlepath"){
                FactsView(session.events.map{Fact(Dashboard.clock.string(from:$0.time),$0.text)},"等待连接或状态变化。")
                Note("这里显示本次观察的最近 80 条记录。时间为本机读取时间，重新检测不会删除历史页的事件。")
            }
            Card("USB-PD 协商记录","list.number"){
                FactsView(session.pd,"控制器没有提供 PD 消息。")
                Note("按最后一次可读的缓冲区顺序列出。控制器未提供每条消息的时间戳，内容可能包含之前的连接。")
            }
        }
    }
}
