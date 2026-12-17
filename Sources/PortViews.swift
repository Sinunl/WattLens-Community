import SwiftUI

struct Card<Content:View>:View {
    var title:String
    var icon:String
    let content:Content
    let verbatim:Bool
    init(_ title:String,_ icon:String,verbatim:Bool=false,@ViewBuilder content:()->Content) {
        self.title=title;self.icon=icon;self.verbatim=verbatim;self.content=content()
    }
    var body:some View {
        VStack(alignment:.leading,spacing:13) {
            HStack(spacing:8) {
                Image(systemName:icon).font(.system(size:14,weight:.semibold)).foregroundStyle(Color.jade)
                Text(verbatim ? title:wl(title)).font(.system(size:15,weight:.semibold))
            }
            content
        }.frame(maxWidth:.infinity,alignment:.leading).padding(18).panelStyle()
    }
}

struct FactsView:View {
    let facts:[Fact]
    var missing:String
    init(_ facts:[Fact],_ missing:String="当前接口未报告这项数据") {self.facts=facts;self.missing=missing}
    var body:some View {
        if facts.isEmpty {Note(missing)}
        else {
            VStack(alignment:.leading,spacing:10) {
                ForEach(facts.indices,id:\.self) { i in
                    let f=facts[i]
                    HStack(alignment:.top,spacing:14) {
                        Text(wl(f.title)).foregroundStyle(Color.muted).frame(minWidth:95,idealWidth:145,maxWidth:162,alignment:.leading)
                        Spacer(minLength:1)
                        Text(wl(f.text.isEmpty ? "—" : f.text)).fontWeight(.medium).monospacedDigit()
                            .multilineTextAlignment(.trailing).lineLimit(nil).fixedSize(horizontal:false,vertical:true)
                            .frame(maxWidth:.infinity,alignment:.trailing).textSelection(.enabled)
                            .foregroundStyle(f.title.contains("✓") ? Color.jade : Color.ink)
                    }.font(.system(size:13)).fixedSize(horizontal:false,vertical:true)
                    if i+1 < facts.count {Rectangle().fill(Color.hairline).frame(height:0.7)}
                }
            }
        }
    }
}
struct Note:View {
    let text:String
    init(_ text:String){self.text=text}
    var body:some View { Text(wl(text)).font(.system(size:12)).foregroundStyle(Color.muted).lineSpacing(3).fixedSize(horizontal:false,vertical:true) }
}
struct Pill:View {
    let text:String
    var tint:Color = .jade
    var body:some View {
        Text(wl(text)).font(.system(size:11.5,weight:.medium)).lineLimit(1).minimumScaleFactor(0.8)
            .foregroundStyle(tint).padding(.horizontal,9).padding(.vertical,4).background(tint.opacity(0.1),in:Capsule())
    }
}

struct PortWorkspace:View {
    @ObservedObject var m:Monitor
    @State private var range=60
    private var activeOnly:Binding<Bool> {
        Binding(get:{m.activePortsOnly},set:{ enabled in
            let current=m.port?.id ?? m.selected
            m.selected=m.hardware.portSelection(current,activeOnly:enabled)
            m.activePortsOnly=enabled
        })
    }

    private func portButton(_ p:PortReport, active:Bool)->some View {
        let tint:Color=p.warning ? .orangeInk:.jade
        let detail=p.active ? p.meter?.label ?? p.headline : "未连接"
        return Button {m.choosePort(p.id)} label:{
            VStack(alignment:.leading,spacing:5){
                HStack(spacing:6){
                    Circle().fill(p.active ? tint:Color.muted.opacity(0.30)).frame(width:7,height:7)
                    Text(p.name).font(.system(size:13,weight:.semibold))
                    Spacer(minLength:0)
                    Image(systemName:p.name.hasPrefix("MagSafe") ? "powerplug":"cable.connector")
                        .font(.system(size:12))
                }.foregroundStyle(active ? tint:Color.ink)
                Text(wl(detail)).font(.system(size:12).monospacedDigit()).foregroundStyle(Color.muted)
            }.lineLimit(1).minimumScaleFactor(0.86).padding(.horizontal,12)
                .frame(maxWidth:.infinity,alignment:.leading).frame(height:58)
                .background(active ? tint.opacity(0.09):Color.panel,in:RoundedRectangle(cornerRadius:11))
                .overlay(RoundedRectangle(cornerRadius:11).strokeBorder(active ? tint:Color.hairline,lineWidth:1))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(active ? .isSelected:[])
            .help(wl(p.name+" · "+detail))
    }

    private func portStrip(_ ports:[PortReport], selected:String)->some View {
        GeometryReader { region in
            let count=CGFloat(max(1,ports.count))
            let width=max(154,min(238,(region.size.width+9)/count-9))
            ScrollViewReader { proxy in
                ScrollView(.horizontal,showsIndicators:false) {
                    HStack(spacing:9) {
                        ForEach(ports) { p in
                            portButton(p,active:p.id==selected).frame(width:width).id(p.id)
                        }
                    }
                }
                .onAppear {proxy.scrollTo(selected,anchor:.center)}
                .onChange(of:selected){ id in proxy.scrollTo(id,anchor:.center) }
            }
        }.frame(height:58)
    }

    var body:some View {
        let show=m.hardware.ports.filter {!m.activePortsOnly || $0.active}
        VStack(spacing:10) {
            HStack {
                Text(wl("物理接口")).font(.system(size:13,weight:.semibold))
                Note("已连接 \(m.hardware.ports.filter{$0.active}.count) / \(m.hardware.ports.count)")
                Spacer()
                if show.count>4 {
                    Picker(wl("选择接口"),selection:Binding(get:{m.port?.id ?? ""},set:{m.choosePort($0)})) {
                        ForEach(show) { p in Text(p.name).tag(p.id) }
                    }.frame(width:202)
                }
                Toggle(wl("隐藏空闲接口"),isOn:activeOnly).toggleStyle(.switch).controlSize(.small)
            }.frame(height:22)
            if let p=m.port {
                portStrip(show,selected:p.id)
                ScrollView {
                    VStack(alignment:.leading,spacing:12) {
                        portTitle(p)
                        if m.page == .negotiate {
                            Card("供电能力与限制","bolt.fill") {
                                FactsView(p.power,"此接口没有正在使用的外接供电协议。")
                                if let max=p.limit { Note("当前协议上限为 "+decimal(max,places:2)+" W。实际功率随负载而变。") }
                            }
                            Card("链路协商","arrow.left.arrow.right") {
                                FactsView(p.transfer,"未检测到可比较的数据链路。可接入带数据传输的设备。")
                            }
                            Card("USB-PD · 请求与供电档位","list.bullet.rectangle") {
                                FactsView(p.contract,"未报告 PDO 或 RDO。无有效请求的残留记录不代表当前供电。")
                            }
                            if !p.cc.isEmpty {
                                Card("CC 电流广播","waveform.path") {
                                    FactsView(p.cc)
                                    Note("Rp 表示 Type-C 接入时的供电声明。推算采用 5 V 标准分压模型，独立于 PD 合约。")
                                }
                            }
                            if let check=p.cableAssessment {CableEvidence(port:p,check:check)}
                            Card("设备与线缆身份 · VDO","tag") {FactsView(p.identities,"未读取到设备或线缆的身份应答。")}
                        } else if m.detailTab==0 {
                            chart(p)
                            Card("供电路径电阻 · 实验性","waveform.path.ecg") {
                                FactsView(p.resistance,"需要唯一且稳定的供电输入，并支持电压与电流采样。")
                                Note("对同一供电档位下的多组电压和电流做回归估算。结果包含充电器、接头与线缆的共同影响，无法单独判断线缆损耗。")
                            }
                            if p.active {
                                Button(wl("查看协商详情")){m.page = .negotiate}
                            }
                        } else if m.detailTab==1 {
                            TopologyView(m:m,port:p,storage:m.storage)
                            Card("接口与协议信息","cable.connector"){FactsView(p.details)}
                            if !p.pinRows.isEmpty {pins(p)}
                            Card("Thunderbolt · 全机控制器","bolt.horizontal") {FactsView(m.hardware.thunderbolt,"未报告雷雳链路。")}
                            Card("电子标记和设备身份","tag"){FactsView(p.identities)}
                        } else if m.detailTab==2 {
                            Card("接口计数与进液状态","stethoscope"){
                                FactsView(p.health)
                                Note("计数来自控制器，可因重启或固件变化而清零。未报告传感器状态时无法判断有无液体。")
                            }
                            Card("最近提醒","bell"){FactsView(m.archive.observations.filter{$0.text.contains(p.name)}.prefix(15).map{Fact(Dashboard.clock.string(from:$0.time),$0.text)},"暂未发现此接口的新事件。")}
                        } else {
                            Card("PD 事件 · 控制器缓冲区","list.number") {
                                Note("按系统提供的缓冲区顺序显示。原始事件没有单独时间戳，可能包含上一次连接的记录。")
                                FactsView(p.events,"控制器未报告 PD 事件。")
                            }
                            Card("当前供电协议","bolt.fill"){FactsView(p.contract)}
                        }
                    }.padding(1)
                }.id(p.id+"-"+String(m.detailTab)+"-"+m.page.rawValue)
            } else {
                MissingReadingView(title:"未发现接口",systemImage:"cable.connector",
                    detail:m.hardware.error ?? (m.activePortsOnly ? "关闭隐藏空闲接口后可查看全部。" : "等待端口控制器报告。")).panelStyle()
            }
        }
    }
    func portTitle(_ p:PortReport)->some View {
        HStack(spacing:10) {
            VStack(alignment:.leading,spacing:5) {
                HStack {
                    Text(p.name).font(.system(size:17,weight:.bold))
                    Pill(text:p.active ? p.warning ? "需关注" : "已连接" : "空闲",tint:p.active ? p.warning ? .orangeInk : .jade : .muted)
                }
                Note(p.headline+(p.subtitle.isEmpty || p.subtitle==p.headline ? "" : "   ·   "+p.subtitle))
            }
            Spacer()
            if let k=p.cableKey {
                if let cable=m.archive.cables.first(where:{$0.id==k}) {
                    Button {m.cableTab=1;m.page = .cables} label:{Label(cable.name,systemImage:"bookmark.fill").lineLimit(1)}.frame(maxWidth:182)
                } else {Button {m.editor=p} label:{Label(wl("保存线缆"),systemImage:"plus")}}
            }
        }.padding(16).panelStyle()
    }
    func chart(_ p:PortReport)->some View {
        let history=m.portHistory[p.id] ?? []
        let last=history.last?.date ?? Date()
        let slice=history.filter {last.timeIntervalSince($0.date) <= Double(range)}
        return Card("实时功率、电压与电流","chart.xyaxis.line") {
            HStack{
                Note(p.meter?.origin ?? (p.limit == nil ? "未报告实时功率" : "只读到协商上限"))
                Spacer()
                Picker(wl("时间"),selection:$range){Text(wl("1 分钟")).tag(60); Text(wl("15 分钟")).tag(900); Text(wl("1 小时")).tag(3600)}.pickerStyle(.segmented).labelsHidden().frame(width:182)
            }
            ForEach(0..<3,id:\.self) { i in
                let colors:[Color]=[.jade,.blueInk,.lilac]
                let points:[Double?]=slice.map{i==0 ? $0.meter?.w : i==1 ? $0.meter?.v : $0.meter?.a}
                HStack(spacing:14) {
                    Text(wl(["功率","电压","电流"][i])).foregroundStyle(Color.muted)
                    Text(wl((points.last ?? nil).map{decimal($0,places:i==2 ? 3 : 2)+" "+["W","V","A"][i]} ?? "—"))
                        .font(.system(size:17,weight:.semibold,design:.rounded)).monospacedDigit().foregroundStyle(colors[i]).frame(width:105,alignment:.leading)
                    MiniPlot(data:points,mode:i==1 ? .detail:.magnitude,times:slice.map(\.date)).frame(height:38).padding(5)
                        .background(Color.page.opacity(0.76),in:RoundedRectangle(cornerRadius:7))
                }
            }
            HStack {
                Note("整机输入  "+(m.latest?.displayedInput.map{decimal($0,places:2)+" W"} ?? "—"))
                Spacer()
                Note("协议上限  "+(p.limit.map{decimal($0,places:2)+" W"} ?? "—"))
            }
            if p.meter?.origin.contains("系统遥测")==true {Note("此端口的输出读数由系统定期发布，变化可能慢于采样时钟。")}
            if p.meter?.origin.hasPrefix("整机") == true {Note("此接口是唯一供电口，图中展示 Mac 的直流总输入。系统未提供此端口独立的输入电表。")}
        }
    }
    func pins(_ p:PortReport)->some View {
        Card("USB-C · 引脚分配","rectangle.connected.to.line.below"){
            ForEach(p.pinRows.indices,id:\.self){ row in
                HStack(spacing:3) {
                    ForEach(p.pinRows[row],id:\.title){pin in
                        let off=pin.text=="Inactive" || pin.text=="—"
                        let tone:Color=off ? .muted : pin.text=="VBUS" ? .orangeInk : pin.text.hasPrefix("DP") ? .lilac : .jade
                        VStack(spacing:6){
                            Text(wl(pin.title)).font(.system(size:10,weight:.medium,design:.monospaced))
                            Text(wl(off ? "—" : pin.text.replacingOccurrences(of:" Lane ",with:""))).font(.system(size:10,weight:.semibold))
                                .lineLimit(1).minimumScaleFactor(0.72)
                        }.foregroundStyle(tone).frame(maxWidth:.infinity).padding(.vertical,10)
                            .background(tone.opacity(0.09),in:RoundedRectangle(cornerRadius:5)).help(wl(pin.text))
                    }
                }
            }
            Note("按母座正面标注。固定引脚代表标准功能，动态引脚显示控制器报告的信号。")
        }
    }
}
