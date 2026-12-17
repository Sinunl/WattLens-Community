import SwiftUI
import CoreGraphics

func wlDate(_ date:Date)->String {
    date.formatted(.dateTime.month(.twoDigits).day(.twoDigits).hour().minute().second().locale(Locale(identifier:WLStrings.english ? "en_US":"zh_CN")))
}
func wlDuration(_ x:TimeInterval)->String {
    let sec=max(0,Int(x))
    if sec<60 {return "\(sec) 秒"}
    if sec<3600 {return "\(sec/60) 分 \(sec%60) 秒"}
    return "\(sec/3600) 时 \((sec%3600)/60) 分"
}
func wlW(_ w:Double?)->String {w.map{decimal($0,places:2)+" W"} ?? "—"}

struct DisplayWorkspace:View {
    @ObservedObject var m:Monitor
    var body:some View {
        ScrollView {
            VStack(alignment:.leading,spacing:12) {
                if m.hardware.screens.isEmpty {
                    Card("显示器诊断","display"){
                        Label(wl("等待外接显示器"),systemImage:"rectangle.on.rectangle.slash").font(.title3.weight(.semibold))
                        Note("连接支持显示输出的 USB-C、Thunderbolt 或转接器后，这里会对比当前刷新率、显示器声明的最高模式和链路带宽。若设备未公开 EDID 或 DP 数据，将保留空值。")
                    }
                }
                ForEach(m.hardware.screens) {screen in
                    Card(screen.name,"display",verbatim:true){
                        Pill(text:screen.warning ? "建议检查" : "链路诊断",tint:screen.warning ? .orangeInk : .jade)
                        Text(wl(screen.result)).font(.headline)
                        Note(screen.detail)
                        FactsView(screen.facts)
                        DisclosureGroup(wl("EDID 模式 · \(screen.modes.count) 项")) {
                            VStack(alignment:.leading,spacing:6){
                                ForEach(screen.modes.indices,id:\.self){Text(wl(screen.modes[$0])).font(.system(size:12,design:.monospaced))}
                            }.frame(maxWidth:.infinity,alignment:.leading)
                        }
                        if let bytes=screen.edid {
                            DisclosureGroup(wl("EDID 原始字节")) {
                                Text(wl(bytes)).font(.system(size:11,design:.monospaced)).textSelection(.enabled)
                            }
                        }
                    }
                }
                Card("macOS 当前显示模式","rectangle.on.rectangle") {
                    FactsView(NSScreen.screens.compactMap{screen -> Fact? in
                        guard let n=screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber,
                              let mode=CGDisplayCopyDisplayMode(n.uint32Value) else {return nil}
                        let hz=mode.refreshRate>0 ? decimal(mode.refreshRate)+" Hz" : "刷新率未报告"
                        let type=CGDisplayIsBuiltin(n.uint32Value) != 0 ? "内建" : "外接"
                        return Fact(screen.localizedName,"\(type) · \(mode.pixelWidth) × \(mode.pixelHeight) · "+hz)
                    })
                    Note("此处为系统渲染模式，缩放时可能与显示器物理时序不同。")
                }
                Card("Thunderbolt 控制器与传输通道","bolt.horizontal"){FactsView(m.hardware.thunderbolt,"当前没有报告雷雳设备。")}
            }.padding(1)
        }
    }
}

struct CableEditor:View {
    @ObservedObject var m:Monitor
    let port:PortReport
    @State private var name=""
    @Environment(\.dismiss) var dismiss
    var body:some View {
        VStack(alignment:.leading,spacing:16) {
            Text(wl("保存线缆")).font(.title2.bold())
            Note(port.name+"   ·   "+port.headline)
            TextField(wl("线缆名称"),text:$name).textFieldStyle(.roundedBorder)
            Note(port.cableNote ?? "")
            HStack {
                Button(wl("取消")){dismiss()}.keyboardShortcut(.cancelAction)
                Spacer()
                Button(wl("保存")){
                    if m.archive.addCable(port,name:name) {m.cableTab=1;m.page = .cables}
                    dismiss()
                }.keyboardShortcut(.defaultAction).disabled(name.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty || !m.hardware.ports.contains(where:{$0.id == port.id && $0.cableKey == port.cableKey}))
            }
        }.padding(24).frame(width:390).onAppear{name=port.cableName ?? port.name}
    }
}

struct CableEvidence:View {
    let port:PortReport
    let check:CableAssessment
    var body:some View {
        Card(port.name+" · 线缆身份","tag"){
            HStack {
                Text(wl(check.result)).font(.system(size:15,weight:.semibold))
                Spacer()
                Pill(text:"无法确认真伪",tint:.muted)
            }
            HStack(spacing:24) {
                if let ids=check.identifier {
                    Text(wl("VID / PID   "+ids)).monospacedDigit()
                }
                if let status=check.transport {
                    Text(wl("接口认证状态   "+(status=="Idle" ? "空闲（Idle）":status)))
                        .help(wl("该字段只描述当前接口认证流程，无法证明苹果原装。"))
                }
            }.font(.system(size:12.5)).foregroundStyle(Color.muted)
            Note(check.note)
        }
    }
}
struct CableLibrary: View {
    @ObservedObject var m:Monitor
    @State private var days=30
    @State private var editing:KnownCable?
    @State private var newName=""
    @State private var deleting:KnownCable?
    var body:some View {
        ScrollView {
            VStack(alignment:.leading,spacing:12) {
                ForEach(m.hardware.ports){ port in
                    if let check=port.cableAssessment {
                        CableEvidence(port:port,check:check)
                    }
                }
                Card("线缆档案","bookmark"){
                    HStack {
                        Note("保存后按连接和协商变化记录。相同电子标记可能对应多根同型号线缆。")
                        Spacer()
                        ReportMenu(m:m,title:"导出线缆"){ShareReport.links(m.hardware,cables:m.archive.cables)}
                        Picker(wl("时间"),selection:$days){Text(wl("7 天")).tag(7);Text(wl("30 天")).tag(30);Text(wl("全部")).tag(0)}.pickerStyle(.segmented).labelsHidden().frame(width:178)
                    }
                    let unsaved=m.hardware.ports.filter{p in p.active && !m.archive.cables.contains(where:{$0.id==p.cableKey})}
                    ForEach(unsaved){p in
                        HStack {
                            Image(systemName:"cable.connector").foregroundStyle(Color.jade)
                            Text(wl(p.name+"   ·   "+(p.cableName ?? "没有可辨识的电子标记")))
                            Spacer()
                            Button(wl("保存线缆")){m.editor=p}.disabled(p.cableKey==nil)
                        }
                    }
                    if unsaved.isEmpty && m.archive.cables.isEmpty {Note("插入可识别的 USB-C 或 MagSafe 线缆后，可在此建立第一份档案。")}
                }
                ForEach(m.archive.cables){ cable in
                    let cutoff=Date().addingTimeInterval(-Double(days)*86400)
                    let rows=cable.visits.filter{days==0 || $0.end>=cutoff}
                    Card(cable.name,"cable.connector",verbatim:true){
                        HStack {
                            Pill(text:cable.verdict,tint:cable.visits.first?.issues.isEmpty == false ? .orangeInk : .jade)
                            if m.hardware.ports.contains(where:{$0.cableKey==cable.id}) {Pill(text:"已连接",tint:.blueInk)}
                            Spacer()
                            Button(wl("重命名")){newName=cable.name;editing=cable}
                            Button(wl("删除"),role:.destructive){deleting=cable}
                        }
                        Text(cable.note).font(.system(size:12)).foregroundStyle(Color.muted).fixedSize(horizontal:false,vertical:true)
                        HStack(spacing:19) {
                            Metric(label:"连接与变更",value:"\(rows.count) 次")
                            Metric(label:"最高协商",value:wlW(rows.compactMap(\.ceiling).max()))
                            Metric(label:"观测峰值",value:wlW(rows.compactMap(\.measuredPeak).max()))
                            Metric(label:"有提示的记录",value:"\(rows.filter{!$0.issues.isEmpty}.count) 条")
                        }
                        if rows.contains(where:{$0.speed != nil}) {
                            CableSpeedChart(rows:rows)
                        }
                        if let last=rows.first {Note("最后出现于 "+wlDate(last.end)+"    "+last.result)}
                        DisclosureGroup(wl("连接时间线 · 最多显示最近 200 次")) {
                            LazyVStack(alignment:.leading,spacing:10) {
                                ForEach(rows){ v in
                                    Divider()
                                    HStack {
                                        Text(wl(wlDate(v.start))).monospacedDigit()
                                        Text(wl(v.port))
                                        Spacer()
                                        Text(wl("协商 "+wlW(v.ceiling)+"   ·   峰值 "+wlW(v.measuredPeak)))
                                    }
                                    Note(v.result+"   ·   "+wlDuration(v.end.timeIntervalSince(v.start))+(v.speed.map{"   ·   "+decimal($0,places:2)+" Gb/s"} ?? ""))
                                    if !v.issues.isEmpty {Text(wl(v.issues.joined(separator:" · "))).foregroundStyle(Color.orangeInk)}
                                }
                            }.padding(.top,9)
                        }
                    }
                }
            }.padding(1)
        }
        .alert(wl("重命名线缆"),isPresented:Binding(get:{editing != nil},set:{if !$0 {editing=nil}})) {
            TextField(wl("名称"),text:$newName)
            Button(wl("取消"),role:.cancel){}
            Button(wl("保存")){ if let editing {m.archive.rename(editing.id,newName);m.objectWillChange.send()} }
        }
        .alert(wl("删除线缆和它的全部历史？"),isPresented:Binding(get:{deleting != nil},set:{if !$0 {deleting=nil}})) {
            Button(wl("取消"),role:.cancel){}
            Button(wl("删除"),role:.destructive){if let deleting {m.archive.forget(deleting.id);m.objectWillChange.send()}}
        }
    }
}

struct CableSpeedChart:View {
    let rows:[CableVisit]
    var body:some View {
        let cap=rows.compactMap(\.ratedSpeed).max()
        let maxV=max(cap ?? 0,rows.compactMap(\.speed).max() ?? 0,0.001)
        VStack(alignment:.leading) {
            Note("历次协商速率 · Gb/s"+(cap.map{"    虚线为额定上限 "+decimal($0)} ?? ""))
            Canvas {ctx,size in
                let a=Array(rows.reversed())
                func y(_ v:Double)->CGFloat {5+(size.height-10)*(1-v/maxV)}
                if let cap {
                    var ref=Path();ref.move(to:CGPoint(x:0,y:y(cap)));ref.addLine(to:CGPoint(x:size.width,y:y(cap)))
                    ctx.stroke(ref,with:.color(.muted),style:StrokeStyle(lineWidth:1,dash:[4,4]))
                }
                for (idx,item) in a.enumerated() {
                    guard let value=item.speed else {continue}
                    let x=6+(size.width-12)*Double(idx)/Double(max(1,a.count-1))
                    ctx.fill(Path(ellipseIn:CGRect(x:x-3,y:y(value)-3,width:6,height:6)),with:.color(.blueInk))
                }
            }.frame(height:82)
        }
    }
}
struct Metric:View {
    var label:String
    var value:String
    var color: Color = .ink
    var body:some View {
        VStack(alignment:.leading,spacing:6){
            Text(wl(label)).font(.system(size:12)).foregroundStyle(Color.muted)
            Text(wl(value)).font(.system(size:18,weight:.semibold,design:.rounded).monospacedDigit()).foregroundStyle(color)
                .lineLimit(1).minimumScaleFactor(0.75)
        }.frame(maxWidth:.infinity,alignment:.leading)
    }
}
// Fixed geometry prevents the first selected control from receiving the
// system segmented button's selection/zoom effect when a page is mounted.
struct FixedOptions:View {
    let options:[(Int,String)]
    @Binding var value:Int
    var body:some View {
        HStack(spacing:2) {
            ForEach(options,id:\.0) { id,label in
                let active=id==value
                Button {value=id} label:{
                    Text(wl(label)).font(.system(size:12,weight:.medium)).lineLimit(1).minimumScaleFactor(0.78)
                        .foregroundStyle(active ? Color.jade:Color.muted)
                        .frame(maxWidth:.infinity).frame(height:25)
                        .contentShape(Rectangle())
                }.buttonStyle(.plain)
                .accessibilityLabel(Text(wl(label)))
                .accessibilityAddTraits(active ? .isSelected:[])
            }
        }
        .transaction{$0.animation=nil;$0.disablesAnimations=true}
        .background {
            SelectionHighlight(index:options.firstIndex{$0.0==value}, count:options.count,
                               spacing:2, radius:6, tint:.panel)
        }
        .padding(3).frame(height:31).background(Color.muted.opacity(0.10),in:RoundedRectangle(cornerRadius:9))
    }
}
struct RecordsWorkspace:View {
    @ObservedObject var m:Monitor
    var body:some View {
        let days=m.recordDays
        let cutoff=Date().addingTimeInterval(-Double(days)*86400)
        let sessions=m.archive.usage.filter { days==0 || $0.start>=cutoff }
        VStack(spacing:12) {
            if m.recordTab==3 {TrendWorkspace(m:m)} else if m.recordTab==2 {WeeklyView(m:m)} else {
            if m.recordTab==1 {
                FixedOptions(options:[(1,"最近 24 小时"),(7,"7 天"),(30,"30 天"),(0,"最近 200 条")],value:$m.recordDays)
                    .frame(width:414,height:31,alignment:.leading)
            } else {
            Card("分段统计 · 按开始时间归类","chart.bar"){
                FixedOptions(options:[(1,"最近 24 小时"),(7,"7 天"),(30,"30 天"),(0,"最近 2,000 段")],value:$m.recordDays)
                    .frame(width:414,height:31,alignment:.leading)
                HStack(spacing:12) {
                    Metric(label:"充入电池",value:decimal(sessions.reduce(0){$0+$1.incoming},places:3)+" Wh",color:.jade)
                    Metric(label:"电池放出",value:decimal(sessions.reduce(0){$0+$1.outgoing},places:3)+" Wh",color:.orangeInk)
                    Metric(label:"外接输入",value:decimal(sessions.reduce(0){$0+$1.externalWh},places:2)+" Wh",color:.blueInk)
                    Metric(label:"整机消耗",value:decimal(sessions.reduce(0){$0+$1.loadWh},places:2)+" Wh",color:.lilac)
                }
                Note("仅累计同一段内相邻有效采样的能量。停机、休眠和缺测时间不补算。明细保留 24 小时，分段汇总保留在本机。")
            }
            }
            ScrollView {
                LazyVStack(alignment:.leading,spacing:10) {
                    if m.recordTab==0 {
                        ForEach(sessions) { r in
                            VStack(alignment:.leading,spacing:11){
                                HStack {
                                    Pill(text:r.kind,tint:r.kind=="放电" ? .orangeInk : r.kind=="充电" ? .jade : .blueInk)
                                    Text(wl(wlDate(r.start))).monospacedDigit()
                                    Text("·  "+r.name).foregroundStyle(Color.muted)
                                    Spacer()
                                    Text(wl(wlDuration(r.end.timeIntervalSince(r.start))))
                                    if m.archive.current?.id==r.id {Pill(text:"本段")}
                                }
                                HStack {
                                    let pct=(r.initial.map{"\($0)%"} ?? "—")+" → "+(r.final.map{"\($0)%"} ?? "—")
                                    Text(wl(pct));Spacer()
                                    Text(wl("充入 "+decimal(r.incoming,places:3)+" Wh    放出 "+decimal(r.outgoing,places:3)+" Wh    峰值 "+wlW(r.peak)))
                                }.font(.system(size:12).monospacedDigit()).foregroundStyle(Color.muted)
                            }.padding(16).panelStyle()
                        }
                        if sessions.isEmpty {Note("所选时间内暂无充放电记录。")}
                    } else {
                        let notes=m.archive.observations.filter{days==0 || $0.time>=cutoff}
                        if notes.isEmpty {Note("尚未检测到连接变化或异常。")}
                        ForEach(notes){item in
                            HStack {
                                Image(systemName:item.alarm ? "exclamationmark.triangle.fill" : "circle.fill").foregroundStyle(item.alarm ? Color.orangeInk : Color.jade)
                                Text(wl(wlDate(item.time))).monospacedDigit().foregroundStyle(Color.muted)
                                Text(wl(item.text));Spacer()
                            }.padding(14).panelStyle()
                        }
                    }
                }.padding(1)
            }
            }
        }
    }
}
