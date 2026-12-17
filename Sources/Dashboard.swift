import SwiftUI
import AppKit

extension Channel {
    var color: Color {
        switch self { case .battery: return .jade; case .input: return .blueInk; case .load: return .lilac }
    }
    var icon: String {
        switch self {
        case .battery: return "battery.100"
        case .input: return "powerplug"
        case .load: return "laptopcomputer"
        }
    }
    var detail: String {
        switch self {
        case .battery: return "正值代表充入，负值代表放出。优先读取 SMC 的有符号电池功率，必要时由电压和电流估算。"
        case .input: return "Mac 从外接电源实际获取的功率。充电器标称功率和协商上限另见下方。"
        case .load: return "独立的系统负载传感器。各传感器更新时间不同，三项数值不一定恰好相加。"
        }
    }
}

extension Reading {
    var subtitle: String {
        if let minutes, flow.chargingNow || external == false {
            let h = minutes / 60, m = minutes % 60
            let value = (h > 0 ? "\(h) 小时" : "") + (m > 0 ? (h > 0 ? " " : "") + "\(m) 分钟" : "")
            return flow.chargingNow ? "预计 \(value)后充满" : "预计可用 \(value)"
        }
        switch flow {
        case .assisting: return "已接入电源，电池仍在放电"
        case .charging, .finishing: return "外接电源正在为电池充电"
        case .idle: return "外接电源正在供电"
        case .full: return "外接电源供电"
        case .onBattery, .discharging: return "正在使用电池供电"
        case .unknown: return "系统暂未报告状态"
        }
    }

    var tint: Color { flow.losing || external == false ? .orangeInk : .jade }
    var adapterTitle: String {
        if external == false { return "未连接电源" }
        guard let adapter else { return "未报告电源信息" }
        let p = adapter.port ?? "外接电源"
        return p + (adapter.rated.map { "   ·   \($0) W 充电器" } ?? "")
    }
}

extension View {
    func panelStyle() -> some View {
        self.background(RoundedRectangle(cornerRadius: 17, style: .continuous).fill(Color.panel))
            .overlay(RoundedRectangle(cornerRadius: 17, style: .continuous).strokeBorder(Color.hairline, lineWidth: 0.8))
            .shadow(color: .black.opacity(0.023), radius: 3, y: 2)
    }
}

/// Keep the same title, description and footprint when no hardware data is available.
struct MissingReadingView: View {
    let title: String
    let systemImage: String
    let detail: String

    var body: some View {
        if #available(macOS 14.0, *) {
            ContentUnavailableView(wl(title), systemImage: systemImage, description: Text(wl(detail)))
        } else {
            venturaContent
        }
    }

    var venturaContent: some View {
        VStack(spacing: 10) {
            Image(systemName: systemImage)
                .font(.system(size: 34, weight: .medium)).foregroundStyle(Color.muted)
                .accessibilityHidden(true)
            Text(wl(title)).font(.title2.bold()).foregroundStyle(Color.ink)
            Text(wl(detail)).font(.body).foregroundStyle(Color.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: 440).padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .combine)
    }
}

struct Dashboard: View {
    @ObservedObject var monitor: Monitor
    var r: Reading? { monitor.latest }
    var body: some View {
        VStack(spacing:0) {
            FusionHeader(m:monitor)
            if monitor.visiblePage != .overview { ContextBar(m:monitor) }
            VStack(spacing:12) {
                switch monitor.visiblePage {
                case .overview: Overview(m:monitor)
                case .battery:
                    if monitor.systemOnly {systemPower} else {BatteryWorkspace(m:monitor)}
                case .performance: PerformanceWorkspace(m:monitor)
                case .network: NetworkWorkspace(m:monitor,network:monitor.network)
                case .heat: HeatWorkspace(m:monitor)
                case .disks: DriveSection(m:monitor)
                case .ports,.negotiate: PortWorkspace(m:monitor)
                case .display: DisplayWorkspace(m:monitor)
                case .cables: CableWorkspace(m:monitor)
                case .records: RecordsWorkspace(m:monitor)
                case .home:
                    if monitor.systemOnly {systemPower} else if let r {
                        summary(r).frame(height: 148).panelStyle()
                        Trends(history: monitor.history, span:powerSpan)
                            .frame(minHeight: 163, maxHeight: .infinity).panelStyle()
                        HStack(spacing: 14) {
                            BatteryInfo(r: r).frame(maxWidth: .infinity, maxHeight: .infinity).panelStyle()
                            AdapterInfo(r:r,signals:monitor.hardware.charging,diagnose:{monitor.batteryTab=0;monitor.navigate(to:.battery)}).frame(maxWidth: .infinity, maxHeight: .infinity).panelStyle()
                        }.frame(height: 217)
                    } else {
                        VStack(spacing: 14) {
                            if monitor.loading {
                                ProgressView().controlSize(.small)
                                Text(wl("正在读取电池数据…"))
                            } else {
                                Image(systemName: "battery.0").font(.system(size: 38)).foregroundStyle(Color.muted)
                                Text(wl("暂时无法读取内置电池")).font(.title3.bold())
                                Text(wl("请在配有内置电池的 Mac 上重试。")).foregroundStyle(Color.muted)
                                Button(wl("重新读取")) { monitor.refresh() }
                            }
                        }.frame(maxWidth: .infinity, maxHeight: .infinity).panelStyle()
                    }
                }
            }.frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.top)
                .id(monitor.language)
                .padding(.horizontal,14).padding(.top,12).padding(.bottom,14)
        }
            .environment(\.locale,Locale(identifier:monitor.language.english ? "en":"zh-Hans"))
            .environment(\.suppressDashboardMotion,monitor.dashboardCovered)
            .transaction { transaction in
                // Keep all mounted view state when a different window completely
                // covers the dashboard. Samplers and other windows stay independent.
                if monitor.dashboardCovered {
                    transaction.animation=nil
                    transaction.disablesAnimations=true
                }
            }
            .frame(minWidth:760,minHeight:670)
            .foregroundStyle(Color.ink).background(Color.page)
            .ignoresSafeArea(.container,edges:.top)
            .sheet(isPresented:$monitor.showRelease) { ReleaseCenter(m:monitor,storage:monitor.storage) }
            .sheet(isPresented:$monitor.finderVisible) { PageFinder(m:monitor) }
            .sheet(isPresented:$monitor.showCheckup) { CheckupPanel(m:monitor,storage:monitor.storage) }
            .sheet(item:$monitor.editor) { p in CableEditor(m:monitor,port:p) }
            .overlay(alignment:.bottom) {
                if let text=monitor.notice ?? monitor.archive.problem {
                    Button {
                        if monitor.notice != nil {monitor.notice=nil}
                        else {monitor.archive.acknowledgeProblem();monitor.objectWillChange.send()}
                    } label: {
                        HStack {Text(wl(text)).lineLimit(2); Image(systemName:"xmark.circle.fill")}
                        .padding(12).background(.regularMaterial,in:RoundedRectangle(cornerRadius:12))
                    }.buttonStyle(.plain).padding(.bottom,18)
                }
            }
    }

    private var systemPower:some View {
        VStack(spacing:14) {
            Card("系统供电","powerplug"){
                HStack {
                    Metric(label:"整机功耗",value:wlW(r?.load),color:.jade)
                    Metric(label:"直流输入",value:wlW(r?.displayedInput))
                    Metric(label:"系统热压力",value:r?.thermalPressure ?? "—")
                }
                Note("当前未检测到内置电池。仅显示系统提供的读数，插座交流功耗需使用外部仪表。")
            }
            Trends(history:monitor.history,systemOnly:true,span:powerSpan).panelStyle()
        }
    }
    private var powerSpan:Span { Span(rawValue:monitor.powerRange) ?? .minute }
    static let clock: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        return f
    }()

    func summary(_ r: Reading) -> some View {
        HStack(spacing: 23) {
            GaugeRing(r: r).frame(width: 116, height: 116)
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .center, spacing: 11) {
                    Text(wl(r.flow.rawValue)).font(.system(size: 21, weight: .bold))
                    Text(wl(r.subtitle)).font(.system(size: 12, weight: .medium)).foregroundStyle(Color.muted)
                    Spacer(minLength: 3)
                    if r.external == true {
                        Label(wl(r.adapterTitle), systemImage: "powerplug.fill")
                            .font(.system(size: 12, weight: .medium)).foregroundStyle(Color.muted)
                    }
                }.lineLimit(1).minimumScaleFactor(0.87)
                Rectangle().fill(Color.hairline).frame(height: 1).padding(.vertical, 13)
                HStack(spacing: 0) {
                    ForEach(Channel.allCases) { channel in
                        if channel != .battery {
                            Rectangle().fill(Color.hairline).frame(width: 1, height: 41).padding(.trailing, 24)
                        }
                        let tone = channel == .battery ? r.tint : channel.color
                        VStack(alignment: .leading, spacing: 5) {
                            HStack(spacing: 6) {
                                Image(systemName: channel.icon).font(.system(size: 12, weight: .semibold)).foregroundStyle(tone)
                                Text(wl(channel.name + (channel == .battery && r.calculated ? " · 估算" : "")))
                                    .font(.system(size: 12, weight: .medium)).foregroundStyle(Color.muted)
                            }
                            HStack(alignment: .firstTextBaseline, spacing: 4) {
                                let value = channel.value(r)
                                Text(wl(value.map(channel.format) ?? "—"))
                                    .font(.system(size: 30, weight: .semibold, design: .rounded).monospacedDigit())
                                    .foregroundStyle(channel == .battery ? tone : Color.ink)
                                if value != nil {
                                    Text(wl("W")).font(.system(size: 15, weight: .medium, design: .rounded)).foregroundStyle(Color.muted)
                                }
                            }.lineLimit(1).minimumScaleFactor(0.85)
                        }.frame(maxWidth: .infinity, alignment: .leading).help(wl(channel.detail))
                    }
                }
            }.padding(.trailing, 1)
        }.padding(.horizontal, 24)
    }
}

struct GaugeRing: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let r: Reading
    var body: some View {
        let tint = r.tint
        let gradient = r.flow.losing || r.external == false ? [Color.orangeInk, Color.orange] : [Color.jade, Color.adaptive(0x35C698, 0x18A685)]
        ZStack {
            Circle().stroke(Color.hairline, lineWidth: 9)
            if let n = r.percent, n > 0 {
                Circle().trim(from: 0, to: CGFloat(n) / 100)
                    .stroke(AngularGradient(colors: gradient + [gradient[0]], center: .center), style: StrokeStyle(lineWidth: 9, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(reduceMotion ? nil : LensMotion.reading, value: n)
            }
            VStack(spacing: 3) {
                Image(systemName: r.flow.chargingNow ? "bolt.fill" : r.flow == .full ? "checkmark" : "battery.50")
                    .font(.system(size: 15, weight: .bold)).foregroundStyle(tint)
                HStack(alignment: .firstTextBaseline, spacing: 1) {
                    Text(wl(r.percent.map(String.init) ?? "—")).font(.system(size: 30, weight: .bold, design: .rounded))
                    if r.percent != nil { Text(wl("%")).font(.system(size: 15, weight: .semibold, design: .rounded)) }
                }
            }
        }.padding(6).accessibilityElement(children: .ignore).accessibilityLabel(wl("电量")).accessibilityValue(wl(r.percent.map { "\($0)%" } ?? "未知"))
    }
}
