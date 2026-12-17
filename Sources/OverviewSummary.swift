import SwiftUI

struct PowerSummary:View {
    @Environment(\.suppressDashboardMotion) private var covered
    @ObservedObject var m:Monitor
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var reading:Reading? {m.stale ? nil:m.latest}
    private var tone:Color {reading == nil ? .muted : m.systemOnly ? .blueInk : reading?.tint ?? .jade}
    private var state:String {
        if m.stale {return "数据待更新"}
        if m.systemOnly {return "整机功耗"}
        return reading?.flow.rawValue ?? (m.loading ? "正在读取":"等待系统读数")
    }
    private var subtitle:String {
        guard let r=reading else {return "点按查看电源详情"}
        if m.systemOnly {return "直流输入  "+LensValue.input.show(m)}
        if r.minutes != nil || r.flow == .assisting {return r.subtitle}
        if let a=r.adapter, r.external==true {
            let adapter=[a.port,a.rated.map{"\($0) W 充电器"}].compactMap{$0}.joined(separator:" · ")
            if !adapter.isEmpty {return adapter}
        }
        return r.subtitle
    }
    private var watts:String {
        if m.systemOnly {return reading?.load.map{decimal($0)} ?? "—"}
        return reading?.battery.map{signedDecimal($0)} ?? "—"
    }
    var body:some View {
        Button {m.navigate(to:.home)} label:{
            HStack(spacing:14) {
                symbol.frame(width:81,height:81)
                VStack(alignment:.leading,spacing:5) {
                    HStack(spacing:6) {
                        Text(wl(state)).font(.system(size:13,weight:.semibold))
                        if !m.systemOnly {
                            Text(wl(reading?.calculated == true ? "净功率 · 估算":"电池净功率"))
                                .font(.system(size:11)).foregroundStyle(Color.muted)
                        }
                    }
                    HStack(alignment:.firstTextBaseline,spacing:4) {
                        Text(wl(watts)).font(.system(size:34,weight:.bold,design:.rounded).monospacedDigit())
                            .foregroundStyle(tone)
                        if watts != "—" {Text(wl("W")).font(.system(size:15,weight:.medium)).foregroundStyle(Color.muted)}
                    }
                    Text(wl(subtitle)).font(.system(size:12)).foregroundStyle(Color.muted)
                }.lineLimit(1).minimumScaleFactor(0.82).frame(maxWidth:.infinity,alignment:.leading)
            }.padding(.horizontal,15).frame(maxWidth:.infinity,maxHeight:.infinity)
                .background(LinearGradient(colors:[tone.opacity(0.085),tone.opacity(0)],
                                           startPoint:.leading,endPoint:.trailing),in:RoundedRectangle(cornerRadius:16))
                .panelStyle().contentShape(Rectangle())
        }.buttonStyle(.plain).help(wl(m.systemOnly ? "查看系统供电与功率走势":Channel.battery.detail))
    }
    private var symbol:some View {
        ZStack {
            if m.systemOnly {
                Circle().fill(tone.opacity(0.1))
                Image(systemName:"desktopcomputer").font(.system(size:34,weight:.medium)).foregroundStyle(tone)
                    .accessibilityLabel(wl("系统供电"))
            } else {
                Circle().stroke(tone.opacity(0.13),lineWidth:7)
                if let n=reading?.percent {
                    Circle().trim(from:0,to:min(1,max(0,Double(n)/100)))
                        .stroke(tone,style:StrokeStyle(lineWidth:7,lineCap:.round))
                        .rotationEffect(.degrees(-90))
                        .animation(reduceMotion || covered ? nil:LensMotion.reading,value:n)
                }
                VStack(spacing:3) {
                    Text(wl(reading?.percent.map{"\($0)%"} ?? "—"))
                        .font(.system(size:20,weight:.bold,design:.rounded).monospacedDigit())
                        .lineLimit(1).minimumScaleFactor(0.80)
                    Image(systemName:reading?.flow.chargingNow == true ? "bolt.fill" : reading?.flow == .full ? "checkmark":"battery.75")
                        .font(.system(size:12,weight:.bold)).foregroundStyle(tone)
                }
            }
        }.padding(4)
    }
}

struct MachineSummary:View {
    @ObservedObject var m:Monitor
    private static let specs=String(ProcessInfo.processInfo.processorCount)+" 核 · "+memorySize(Double(ProcessInfo.processInfo.physicalMemory))
    private var pressure:String {m.journal.lowClock ? "可能热降频":"热压力 "+(m.latest?.thermalPressure ?? "—")}
    private var warning:Bool {m.journal.lowClock || (m.latest?.thermalPressure.map{$0 != "正常"} ?? false)}
    var body:some View {
        VStack(spacing:14) {
            HStack(spacing:7) {
                Text(wl(Hardware.chip)).font(.system(size:15,weight:.semibold))
                ViewThatFits(in:.horizontal) {
                    Text(wl(Hardware.model+" · "+Self.specs)).fixedSize()
                    Text(wl(Self.specs)).fixedSize()
                    Text(wl(memorySize(Double(ProcessInfo.processInfo.physicalMemory)))).fixedSize()
                }.font(.system(size:11.5)).foregroundStyle(Color.muted)
                    .help(wl(Hardware.model+" · "+Self.specs))
                Spacer(minLength:0)
                Button {m.showCheckup=true} label:{
                    Label(wl("体检"),systemImage:"stethoscope").font(.system(size:12,weight:.medium))
                        .fixedSize().foregroundStyle(Color.blueInk)
                }.buttonStyle(.plain).help(wl("硬件体检")).accessibilityLabel(wl("硬件体检"))
                Button {m.navigate(to:.heat)} label:{
                    Pill(text:pressure,tint:warning ? .orangeInk : m.latest?.thermalPressure == nil ? .muted:.jade)
                }.buttonStyle(.plain)
            }.lineLimit(1)
            HStack(spacing:12){
                level("CPU",.cpu,.blueInk,m.pulse.cpu,.cpuTemp)
                level("GPU",.gpu,.lilac,m.pulse.gpu,.gpuTemp)
                level("内存",.memory,.jade,m.pulse.memoryPercent,.memoryGB)
                level("内置盘",.disk,.orangeInk,m.internalDrive?.pools.first.map{$0.used*100/$0.size},.free)
            }
        }.padding(.horizontal,15).frame(maxWidth:.infinity,maxHeight:.infinity).panelStyle()
    }

    private func level(_ title:String,_ field:LensValue,_ tint:Color,_ percent:Double?,_ detail:LensValue)->some View {
        Button {
            m.prepareDetail(for:field)
            m.navigate(to:field.page)
        } label:{
            VStack(alignment:.leading,spacing:6){
                HStack(spacing:2){
                    Text(field == .disk && WLStrings.english ? "Drive":wl(title)).foregroundStyle(Color.muted)
                    Spacer(minLength:1)
                    Text(wl(field.show(m))).font(.system(size:13,weight:.semibold,design:.rounded).monospacedDigit())
                }.font(.system(size:12,weight:.medium))
                LevelBar(fraction:percent.map{$0/100},tint:tint).frame(height:5)
                Text(wl((field == .disk ? "余 ":"")+detail.show(m)))
                    .font(.system(size:11.5).monospacedDigit()).foregroundStyle(Color.muted)
            }.lineLimit(1).minimumScaleFactor(0.84).frame(maxWidth:.infinity).contentShape(Rectangle())
        }.buttonStyle(.plain).help(wl(field.rawValue+" · "+detail.rawValue))
    }
}

extension Monitor {
    func openInternalDrive() {
        prepareDetail(for:.disk)
        navigate(to:.disks)
    }
}
