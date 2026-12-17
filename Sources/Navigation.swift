import SwiftUI
import AppKit

// Only the unused header surface drags the window. Buttons and plots keep
// their own mouse events, including when the window is not the key window.
private struct TitleDragArea: NSViewRepresentable {
    final class Surface: NSView {
        override func mouseDown(with event:NSEvent) {
            if event.clickCount == 2 { window?.performZoom(nil) }
            else { window?.performDrag(with:event) }
        }
        override func acceptsFirstMouse(for event:NSEvent?) -> Bool { true }
    }
    func makeNSView(context:Context) -> Surface { Surface() }
    func updateNSView(_ view:Surface,context:Context) {}
}

struct FusionHeader:View {
    @ObservedObject var m:Monitor
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var about=false
    @State private var turn=0.0
    private var hubs:[NavigationHub] {NavigationHub.allCases}
    private var active:NavigationHub {m.visiblePage.hub}

    var body:some View {
        GeometryReader { geo in
            ZStack {
                TitleDragArea()
                HStack(spacing:7) {
                    Image(systemName:"waveform.path.ecg").foregroundStyle(Color.jade)
                        .font(.system(size:15,weight:.semibold))
                    Button {m.showRelease=true} label: {
                        Text("WattLens").font(.system(size:14,weight:.bold))
                            .lineLimit(1).minimumScaleFactor(0.86).frame(width:62,alignment:.leading)
                    }.buttonStyle(.plain).help(wl("版本、反馈与开源许可…"))
                    Button {m.finderVisible=true} label:{icon("magnifyingglass")}
                        .buttonStyle(.plain).help(wl("快速跳转 (⌘F)")).accessibilityLabel(wl("快速跳转"))
                    if geo.size.width >= (WLStrings.english ? 1000 : 928),let reading=m.latest {
                        Text(wl(reading.livePower != nil ? "SMC · 2 秒" : reading.measured ? "系统更新":"读取时间"))
                            .font(.system(size:11.5,weight:.medium)).foregroundStyle(Color.muted)
                            .help(wl("每 2 秒读取一次。SMC 表示电池功率来自快速传感器。"))
                    }
                    Spacer(minLength:0)
                    status
                    if geo.size.width >= (WLStrings.english ? 878 : 844),let t=m.latest?.temperature,!m.stale,!m.systemOnly {
                        Button {m.heatZone="battery";m.page = .heat} label:{
                            Text(wl(decimal(t)+" °C")).font(.system(size:11.5).monospacedDigit())
                                .foregroundStyle(Color.muted).frame(height:25).contentShape(Rectangle())
                        }.buttonStyle(.plain).help(wl("电池温度 · 查看热区")).accessibilityLabel(wl("查看电池温度"))
                    }
                    actions
                }.padding(.leading,88).padding(.trailing,13)
                .frame(height:geo.size.height)
                selector
            }
        }
        .frame(height:40)
        .background(Color.panel)
        .overlay(alignment:.bottom){Divider()}
    }

    private var selector:some View {
        HStack(spacing:2) {
            ForEach(hubs,id:\.self) { hub in
                let current=active == hub
                Button { m.open(hub) } label:{
                    Text(wl(hub.rawValue)).font(.system(size:13,weight:.semibold))
                        .lineLimit(1).minimumScaleFactor(0.8).frame(width:WLStrings.english ? 62:52,height:26).contentShape(Rectangle())
                        .foregroundStyle(current ? Color.jade:Color.muted)
                }.buttonStyle(.plain)
                .accessibilityAddTraits(current ? .isSelected:[])
                .accessibilityIdentifier("hub."+hub.rawValue)
                .help(wl(hub.pages.map(\.tabTitle).joined(separator:" · ")))
            }
        }
        .background {
            SelectionHighlight(index:hubs.firstIndex(of:active),count:hubs.count,spacing:2,radius:7,tint:.panel)
                .shadow(color:.black.opacity(0.075),radius:1,y:1)
        }
        .padding(3)
        .background(Color.muted.opacity(0.11),in:RoundedRectangle(cornerRadius:10))
    }

    @ViewBuilder private var status:some View {
        if let alarm=m.archive.observations.first(where:{$0.alarm}),m.clock.timeIntervalSince(alarm.time)<30 {
            Button {m.recordTab=1;m.page = .records} label:{
                Label(wl("查看异常"),systemImage:"exclamationmark.triangle.fill")
                    .font(.system(size:12,weight:.medium)).foregroundStyle(Color.orangeInk)
            }.buttonStyle(.plain).help(wl(alarm.text))
        } else if let r=m.latest {
            liveStatus(r)
        }
    }

    private func liveStatus(_ r:Reading)->some View {
        let clock=Dashboard.clock.string(from:r.time)
        let source:String=r.livePower != nil ? "SMC · 2 秒" : (r.measured ? "系统更新":"读取时间")
        let power:LensValue=m.systemOnly ? .power:.battery
        let tone:Color=m.stale ? .orangeInk : (m.systemOnly ? .jade : r.tint)
        let label:String=m.stale ? "数据待更新" : (active == .overview ? clock : power.show(m))
        let ink:Color=active == .overview && !m.stale ? .muted : tone
        let hint=source+"   "+clock+"\n"+power.rawValue+"  "+power.show(m)+" · 打开电源"
        let accessibility=(active == .overview ? "采样时间":power.rawValue)+" "+label
        return Button {m.navigate(to:.home)} label:{
            HStack(spacing:5) {
                Circle().fill(tone).frame(width:6,height:6)
                Text(wl(label)).font(Font.system(size:12,weight:.semibold,design:.rounded).monospacedDigit())
                    .foregroundStyle(ink)
            }.padding(.horizontal,7).frame(height:22)
                .background(tone.opacity(0.075),in:RoundedRectangle(cornerRadius:6))
        }.buttonStyle(.plain).help(wl(hint)).accessibilityLabel(wl(accessibility))
    }

    private var actions:some View {
        HStack(spacing:2) {
            Button {m.export()} label:{icon("square.and.arrow.up")}
                .disabled(m.history.rows.isEmpty).accessibilityLabel(wl("导出 CSV"))
                .help(wl("导出最近 24 小时的读数 (⌘E)"))
            Button {
                m.refresh()
                if !reduceMotion {withAnimation(LensMotion.refresh){turn+=360}}
            } label:{icon("arrow.clockwise").rotationEffect(.degrees(turn))}
                .help(wl("立即重新读取系统数据 (⌘R)")).accessibilityLabel(wl("刷新"))
            Button {m.optionsTab=0;m.optionsVisible.toggle()} label:{icon("slider.horizontal.3")}
                .help(wl("菜单栏、桌面卡片与提醒 (⌘,)")).accessibilityLabel(wl("显示设置"))
                .popover(isPresented:$m.optionsVisible,arrowEdge:.bottom){OptionsView(m:m)}
            Button {about.toggle()} label:{icon("info.circle")}
                .accessibilityLabel(wl("数据说明")).help(wl("数据说明"))
                .popover(isPresented:$about,arrowEdge:.bottom){HelpView()}
        }.buttonStyle(.plain)
    }

    private func icon(_ name:String)->some View {
        Image(systemName:name).font(.system(size:13,weight:.medium))
            .foregroundStyle(Color.muted).frame(width:26,height:28).contentShape(Rectangle())
    }
}

private struct PageTabs:View {
    let labels:[String]
    let width:CGFloat
    let current:Int
    let select:(Int)->Void
    var body:some View {
        HStack(spacing:2) {
            ForEach(labels.indices,id:\.self) { index in
                let on=index==current
                Button {select(index)} label:{
                    Text(wl(labels[index])).font(.system(size:12.5,weight:.semibold))
                        .foregroundStyle(on ? Color.jade : Color.muted)
                        .lineLimit(1).minimumScaleFactor(0.78).frame(width:width,height:36).contentShape(Rectangle())
                }.buttonStyle(.plain)
                    .accessibilityIdentifier("page."+labels[index])
                    .accessibilityAddTraits(on ? .isSelected:[])
            }
        }.overlay(alignment:.bottom) {
            SelectionHighlight(index:current,count:labels.count,spacing:2,radius:1,tint:.jade).frame(height:2)
        }
    }
}

struct ContextBar:View {
    @ObservedObject var m:Monitor
    private var page:SectionID {m.visiblePage}
    private var pages:[SectionID] {page.hub.pages.filter{!m.systemOnly || $0 != .battery}}
    private let ranges=Span.allCases.map {($0.rawValue,$0.title)}

    var body:some View {
        HStack(spacing:8) {
            if page == .records {
                PageTabs(labels:["充放电记录","事件与提醒","硬件周报","长期趋势"],
                         width:94,current:m.recordTab){m.recordTab=$0}
            } else if page == .home && m.systemOnly {
                Label(wl("系统供电"),systemImage:"powerplug").foregroundStyle(Color.jade)
                    .font(.system(size:13,weight:.semibold))
            } else {
                let options=pages
                PageTabs(labels:options.map(\.tabTitle),width:page.hub == .connections ? 78:55,
                         current:options.firstIndex(of:page) ?? 0){m.navigate(to:options[$0])}
            }
            Spacer(minLength:2)
            tools
        }
        .lineLimit(1)
        .padding(.horizontal,14).frame(height:37)
        .background(Color.panel.opacity(0.65))
        .overlay(alignment:.bottom){Rectangle().fill(Color.hairline).frame(height:0.5)}
    }

    @ViewBuilder private var tools:some View {
        switch page {
        case .overview: EmptyView()
        case .home:
            FixedOptions(options:ranges,value:$m.powerRange).frame(width:368).accessibilityLabel(wl("功率范围"))
        case .battery:
            if let run=m.journal.test {
                Button(wl("测试中 · "+wlDuration(run.elapsed))){m.batteryTab=3}.controlSize(.small)
            } else {Note("累计记录 \(m.journal.days.count) 天")}
            FixedOptions(options:[(0,"电池健康"),(1,"睡眠耗电"),(2,"充电报告"),(3,"供电对比"),(4,"充电器档案")],value:$m.batteryTab).frame(width:456)
        case .performance:
            FixedOptions(options:[(0,"应用排行"),(1,"功耗与频率"),(2,"内存")],value:$m.performanceTab).frame(width:283)
        case .heat:
            FixedOptions(options:ranges,value:$m.heatRange).frame(width:368).accessibilityLabel(wl("温度范围"))
        case .disks:
            FixedOptions(options:[(0,"硬盘信息"),(1,"写入与磨损"),(2,"应用写入"),(3,"外置盘记录")],value:$m.diskTab).frame(width:380)
        case .network:
            FixedOptions(options:[(0,"应用流量"),(1,"每日用量"),(2,"网络测速")],value:$m.netTab).frame(width:276)
        case .ports:
            FixedOptions(options:[(0,"功率监控"),(1,"设备与引脚"),(2,"控制器状态"),(3,"PD 事件")],value:$m.detailTab).frame(width:376)
        case .negotiate:
            if let port=m.port {Note(port.name+" · "+(port.active ? port.meter?.label ?? "已连接":"未连接"))}
        case .display:
            Note("外接显示器 \(m.hardware.screens.count) 台")
        case .cables:
            FixedOptions(options:[(0,"深度检测"),(1,"线缆档案")],value:$m.cableTab).frame(width:205)
                .accessibilityLabel(wl("线缆功能"))
        case .records:
            ReportMenu(m:m,title:"导出脱敏诊断"){ShareReport.diagnostic(m.stale ? nil:m.latest,m.hardware,m.storage.list.drives,alarms:m.journal.current.alarms)}
        }
    }
}
