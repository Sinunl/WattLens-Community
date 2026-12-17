import SwiftUI
import AppKit
import ServiceManagement

struct OptionsView:View {
    @ObservedObject var m:Monitor
    var section:Int {m.optionsTab}
    var body:some View {
        VStack(alignment:.leading,spacing:12) {
            FixedOptions(options:[(0,"通用"),(1,"小组件"),(2,"提醒")],value:$m.optionsTab)
            if section==1 {
                FixedOptions(options:[(0,"系统面板"),(1,"电源面板")],value:$m.quickTab)
                LensEditor(m:m)
            } else if section==2 {
                AlertOptions(m:m)
            } else {
            ScrollView {
            VStack(alignment:.leading,spacing:12) {
            Picker(wl("语言"),selection:$m.language) {
                ForEach(LensLanguage.allCases,id:\.self) { lang in Text(lang.title).tag(lang) }
            }.pickerStyle(.segmented)
            Text(wl("启动与显示")).font(.headline)
            Toggle(wl("登录时启动 WattLens"),isOn:Binding(get:{m.login},set:{m.toggleLogin($0)})).disabled(m.loginBusy)
            if let hint=m.loginInfo {
                Note(hint)
                Button(wl("打开登录项设置")){SMAppService.openSystemSettingsLoginItems()}
            }
            Toggle(wl("隐藏 Dock 图标，仅保留菜单栏"),isOn:Binding(get:{m.config.hideDock},set:{m.dock($0)}))
            Divider()
            Toggle(wl("关窗后降低接口扫描频率"),isOn:$m.config.economicalPorts)
            Note("电池仍每 2 秒采样。后台约每 6 秒扫描接口，可能错过短暂插拔。开启通知或进行供电测试时恢复完整频率。")
            Text(wl("桌面卡片")).font(.headline)
            Picker(wl("尺寸"),selection:Binding(get:{m.widgetKind},set:{m.desktop($0)})){
                Text(wl("关闭")).tag(0);Text(wl("小")).tag(1);Text(wl("中")).tag(2);Text(wl("大")).tag(3)
            }.pickerStyle(.segmented).labelsHidden()
            Toggle(wl("桌面卡片使用系统面板指标"),isOn:$m.config.customDesktop)
            Note("应用运行期间每 2 秒读取。拖动卡片可改变位置，双击可返回主窗口。")
            Divider()
            Toggle(wl("系统通知"),isOn:Binding(get:{m.alerts},set:{m.notifications($0)})).toggleStyle(.switch)
            Note("各项阈值可在提醒页调整，关闭系统通知后仍会记录事件。")
            Divider()
            Text(wl("本地记录")).font(.headline)
            Note(m.archive.enabled ? "SQLite · 最近 24 小时采样、分段汇总及已保存的线缆档案。" : "当前只在内存中运行。")
            if let dir=m.archive.folder {
                Button(wl("在访达中显示记录目录")){NSWorkspace.shared.open(dir)}
            }
            Button(wl("版本、反馈与开源许可…")) {m.optionsVisible=false;m.showRelease=true}
            Text(wl("终端工具")).font(.headline)
            let binary=Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/wattlens").path
            Text(wl("wattlens --dashboard")).font(.system(size:12,design:.monospaced))
            Button(wl("复制完整启动命令")) {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString("'"+binary.replacingOccurrences(of:"'",with:"'\\''")+"' --dashboard",forType:.string)
            }
            }
            .frame(maxWidth:.infinity,alignment:.leading).padding(.trailing,8)
            }.frame(height:505)
            }
        }.toggleStyle(.switch).controlSize(.small).frame(width:WLStrings.english ? 390:354).padding(18)
        .onAppear {if !m.isTest {m.syncLogin()}}
    }
}

@MainActor
final class DesktopCard {
    let panel:NSPanel
    init(monitor:Monitor,kind:Int) {
        let size=Self.size(kind)
        let visible=NSScreen.main?.visibleFrame ?? NSRect(x:0,y:0,width:1200,height:800)
        let frame=NSRect(x:visible.maxX-size.width-28,y:visible.maxY-size.height-25,width:size.width,height:size.height)
        panel=NSPanel(contentRect:frame,styleMask:[.nonactivatingPanel,.borderless],backing:.buffered,defer:false)
        panel.isReleasedWhenClosed=false
        panel.title=wl("WattLens · 桌面功率")
        panel.backgroundColor = .clear;panel.isOpaque=false
        panel.level = NSWindow.Level(rawValue:Int(CGWindowLevelForKey(.desktopIconWindow))+1)
        panel.collectionBehavior=[.canJoinAllSpaces,.stationary,.ignoresCycle]
        panel.hasShadow=true;panel.hidesOnDeactivate=false;panel.isMovableByWindowBackground=true
        panel.contentView=NSHostingView(rootView:DesktopRoot(m:monitor,kind:kind))
        if !monitor.isTest {panel.setFrameAutosaveName("WattLensDesktop\(kind)")}
        panel.setContentSize(size)
        panel.orderFrontRegardless()
    }
    static func size(_ kind:Int)->NSSize {
        switch kind {
        case 1:return NSSize(width:168,height:156)
        case 2:return NSSize(width:314,height:158)
        default:return NSSize(width:364,height:252)
        }
    }
    func close(){panel.close()}
}

struct DesktopContent:View {
    @ObservedObject var m:Monitor
    var kind:Int
    var body:some View {
        let size=DesktopCard.size(kind)
        let r=m.latest
        let tone=r?.tint ?? Color.jade
        let watts=m.stale ? nil : m.systemOnly ? r?.load:r?.battery
        VStack(alignment:.leading,spacing:7) {
            HStack {
                Image(systemName:"waveform.path.ecg").foregroundStyle(tone).fontWeight(.bold)
                Text(wl("WattLens")).font(.system(size:12,weight:.bold))
                Spacer()
                Text(wl(m.systemOnly ? "整机":r?.percent.map{"\($0)%"} ?? "—")).fontWeight(.medium).monospacedDigit()
            }
            HStack {
                Text(wl(watts.map{signedDecimal($0)+" W"} ?? "—")).font(.system(size:25,weight:.semibold,design:.rounded)).foregroundStyle(tone)
                Spacer()
                if kind>1 {Pill(text:m.stale ? "数据待更新" : m.systemOnly ? "整机功耗":r?.flow.rawValue ?? "读取中",tint:tone)}
            }
            let samples=m.history.rows.suffix(60)
            MiniPlot(data:samples.map{m.systemOnly ? $0.load:$0.battery},mode:m.systemOnly ? .magnitude:.battery,
                     times:samples.map(\.time),maxGap:r?.maxInterval ?? 7)
            if kind>1 {
                HStack {
                    Text(wl("输入 "+wlW(r?.displayedInput)));Spacer();Text(wl("负载 "+wlW(r?.load)))
                }.font(.system(size:12).monospacedDigit())
            } else {Text(wl(m.stale ? "数据待更新" : m.systemOnly ? "整机功耗":r?.flow.rawValue ?? "读取中")).font(.caption)}
            if kind>2 {
                Divider()
                HStack {Text(wl(r?.adapterTitle ?? "—"));Spacer();Text(wl(r?.temperature.map{decimal($0)+" °C"} ?? "—"))}
                Note(m.hardware.ports.filter{$0.active}.map(\.name).joined(separator:" · ")+"   "+(r?.livePower ?? "系统遥测"))
            }
        }.padding(16).frame(width:size.width,height:size.height).foregroundStyle(Color.ink)
            .background(Color.panel,in:RoundedRectangle(cornerRadius:19,style:.continuous))
            .contentShape(Rectangle()).onTapGesture(count:2){(NSApp.delegate as? AppDelegate)?.showWindow()}
            .contextMenu{Button(wl("打开 WattLens")){(NSApp.delegate as? AppDelegate)?.showWindow()};Button(wl("关闭桌面卡片")){m.desktop(0)}}
    }
}

struct DesktopRoot:View {
    @ObservedObject var m:Monitor
    let kind:Int
    var body:some View {
        if m.config.customDesktop {
            let preset=m.layout(0),size=DesktopCard.size(kind)
            VStack(spacing:10) {
                HStack {Label(wl("WattLens"),systemImage:"waveform.path.ecg").font(.headline);Spacer()
                    if kind>1 {Text(wl(preset.graph.rawValue)).font(.caption).foregroundStyle(Color.muted)}}
                if kind==1 {
                    ForEach(0..<3,id:\.self){i in
                        let v=preset.slots[i]
                        HStack {Text(wl(v.rawValue)).foregroundStyle(Color.muted);Spacer();Text(wl(v.show(m,compact:true))).fontWeight(.semibold)}
                            .font(.system(size:11)).lineLimit(1).minimumScaleFactor(0.7)
                    }
                } else {
                    HStack(spacing:6){
                        ForEach(0..<3,id:\.self){i in
                            let v=preset.slots[i]
                            Metric(label:v.rawValue,value:v.show(m,compact:true))
                        }
                    }
                }
                TwinPlot(series:preset.graph.series(m)).id(preset.graph).frame(maxHeight:.infinity).help(wl(preset.graph.legend(m.systemOnly)))
                if kind==3 {
                    ForEach(0..<2,id:\.self){row in
                        HStack(spacing:16) {
                            ForEach(0..<2,id:\.self){col in
                                let v=preset.slots[3+row*2+col]
                                HStack {Text(wl(v.rawValue)).foregroundStyle(Color.muted);Spacer();Text(wl(v.show(m))).fontWeight(.medium)}
                                    .font(.caption).lineLimit(1).minimumScaleFactor(0.7)
                            }
                        }
                    }
                }
            }.padding(14).frame(width:size.width,height:size.height).foregroundStyle(Color.ink)
                .background(Color.panel,in:RoundedRectangle(cornerRadius:19))
                .contentShape(Rectangle()).onTapGesture(count:2){(NSApp.delegate as? AppDelegate)?.showWindow()}
                .contextMenu{Button(wl("打开 WattLens")){(NSApp.delegate as? AppDelegate)?.showWindow()};Button(wl("关闭桌面卡片")){m.desktop(0)}}
        } else {DesktopContent(m:m,kind:kind)}
    }
}
struct AlertOptions:View {
    @ObservedObject var m:Monitor
    var body:some View {
        VStack(alignment:.leading,spacing:12) {
            Toggle(wl("发送系统通知"),isOn:Binding(get:{m.alerts},set:{m.notifications($0)}))
            Note("默认仅记录在历史事件中。以下为可调的观察阈值。")
            Divider()
            threshold("CPU 温度 · 20 秒",\.cpu,50...110,"°C")
            threshold("电池温度 · 20 秒",\.battery,30...60,"°C")
            threshold("SSD 综合温度",\.disk,35...100,"°C")
            threshold("持续写入 · 60 秒",\.writeMB,10...2000,"MB/s",10)
            threshold("SSD 耐久度已用",\.wear,1...100,"%")
            threshold("电池容量比下降 · 3 分钟",\.capacityDrop,1...20,"百分点")
            threshold("睡眠掉电 · 至少 30 分钟",\.sleepRate,1...20,"百分点/时")
            Divider()
            Note("同时观察过流、重连、系统热压力、可能的降频、接电持续放电、频繁唤醒和硬盘健康警告。")
            Button(wl("恢复默认阈值")){m.config.thresholds=AlarmSettings()}
        }
    }
    func threshold(_ title:String,_ path:WritableKeyPath<AlarmSettings,Double>,_ range:ClosedRange<Double>,_ unit:String,_ step:Double=1)->some View {
        let binding=Binding(get:{m.config.thresholds[keyPath:path]},set:{m.config.thresholds[keyPath:path]=$0})
        return HStack {
            Text(wl(title));Spacer()
            Text(wl("\(Int(binding.wrappedValue)) "+unit)).monospacedDigit().foregroundStyle(Color.muted)
            Stepper(title,value:binding,in:range,step:step).labelsHidden()
        }.font(.system(size:12))
    }
}
