import SwiftUI

private struct PairRow: View {
    let name: String
    let value: String
    init(_ name: String, _ value: String) { self.name = name; self.value = value }
    var body: some View {
        HStack {
            Text(wl(name)).foregroundStyle(Color.muted)
            Spacer()
            Text(wl(value)).fontWeight(.medium).monospacedDigit()
        }.font(.system(size: 13)).lineLimit(1).minimumScaleFactor(0.88)
    }
}

struct BatteryInfo: View {
    let r: Reading
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(wl("电池详情")).font(.system(size: 15, weight: .semibold))
                Spacer()
                if let cycles = r.cycles {
                    Label(wl("循环 \(cycles) 次"), systemImage: "arrow.triangle.2.circlepath")
                        .font(.system(size: 12)).foregroundStyle(Color.muted)
                }
            }
            Rectangle().fill(Color.hairline).frame(height: 1).padding(.vertical, 12)
            Group {
                PairRow("电池电压", r.voltage.map { decimal(Double($0) / 1000, places: 3) + " V" } ?? "—")
                Spacer()
                PairRow("电池电流", r.current.map { ($0 > 0 ? "+" : "") + String($0) + " mA" } ?? "—")
                Spacer()
                PairRow("剩余容量", r.capacity.map { "\($0) mAh" } ?? "—")
                Spacer()
                PairRow("满充容量", r.fullCapacity.map { "\($0) mAh" } ?? "—")
                Spacer()
                PairRow("设计容量", r.design.map { "\($0) mAh" } ?? "—")
                Spacer()
                PairRow("满充 / 设计容量", r.capacityRatio.map {decimal($0)+"%"} ?? "—")
                    .help(wl("按当前满充容量除以设计容量估算，可能与系统电池健康度不同。"))
            }
        }.padding(.horizontal, 19).padding(.vertical, 18)
    }
}

struct AdapterInfo: View {
    let r: Reading
    var signals:ChargeSignals?
    var diagnose:(()->Void)?
    @State private var explain=false
    @State private var details = false
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(wl((r.adapter?.source.map { $0 + " " } ?? "") + "供电档位"))
                    .font(.system(size: 15, weight: .semibold))
                Spacer()
                if let diagnose {
                    Button(wl("为什么充电慢？"),action:diagnose).buttonStyle(.plain).foregroundStyle(Color.blueInk)
                }
                if let signals {
                    Button {explain.toggle()} label:{Image(systemName:"info.circle")}.buttonStyle(.plain).help(wl("查看供电状态"))
                        .popover(isPresented:$explain){ChargeInsight(r:r,signals:signals).frame(width:390)}
                }
                if let a = r.adapter {
                    Button { details.toggle() } label: {
                        HStack(spacing: 3) {
                            Text(wl("协商详情"))
                            Image(systemName: "chevron.right").font(.system(size: 10, weight: .medium))
                        }.font(.system(size: 12)).foregroundStyle(Color.blueInk)
                    }.buttonStyle(.plain)
                        .popover(isPresented: $details, arrowEdge: .top) { AdapterDetails(a: a) }
                }
            }
            Rectangle().fill(Color.hairline).frame(height: 1).padding(.vertical, 12)
            if let a = r.adapter, !a.options.isEmpty {
                let options = displayOptions(a)
                let largest = a.options.map(\.watts).max() ?? 1
                ForEach(Array(options.enumerated()), id: \.offset) { index, offer in
                    if index != 0 { Spacer(minLength: 1) }
                    let selected = offer == a.selected
                    HStack(spacing: 0) {
                        Text(wl(offer.volts + " V")).frame(width: 52, alignment: .leading)
                        Text(wl(offer.amps + " A")).foregroundStyle(selected ? Color.jade : Color.muted)
                            .frame(width: 59, alignment: .leading)
                        GeometryReader { g in
                            ZStack(alignment: .leading) {
                                Capsule().fill(Color.hairline.opacity(0.65))
                                Capsule().fill(selected ? Color.jade : Color.adaptive(0xB5C6DA, 0x637488))
                                    .frame(width: max(3, g.size.width * CGFloat(offer.watts / largest)))
                            }
                        }.frame(height: 5).padding(.horizontal, 7)
                        Text(wl(decimal(offer.watts) + " W")).frame(width: 67, alignment: .trailing)
                        Group {
                            if selected {
                                Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.jade)
                                    .accessibilityLabel(wl("当前档位"))
                            } else { Color.clear.frame(width: 12, height: 12) }
                        }.frame(width: 22, alignment: .trailing)
                    }.font(.system(size: 12.5, weight: selected ? .semibold : .regular, design: .rounded).monospacedDigit())
                        .foregroundStyle(selected ? Color.jade : Color.ink)
                        .lineLimit(1).fixedSize(horizontal: false, vertical: true)
                        .help(wl((selected ? "当前档位   " : "") + offer.label + " = " + decimal(offer.watts, places: 2) + " W"))
                }
                if options.count < 5 { Spacer(minLength: 0) }
            } else if let a = r.adapter, let offer = a.selected {
                PairRow("当前协商", offer.label)
                PairRow("协商上限", decimal(offer.watts) + " W").padding(.top, 12)
                Spacer()
                Text(wl("系统未提供其他供电档位。")).font(.caption).foregroundStyle(Color.muted)
            } else {
                VStack(spacing: 8) {
                    Image(systemName: "powerplug").font(.system(size: 24))
                    Text(wl(r.external == false ? "当前使用电池供电" : "系统暂未提供协商数据")).font(.system(size: 14, weight: .medium))
                    if r.external == false { Text(wl("接入充电器后可查看可用档位。")).font(.system(size: 12)) }
                }.foregroundStyle(Color.muted).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }.padding(.horizontal, 19).padding(.vertical, 18)
    }

    private func displayOptions(_ a: Adapter) -> [PowerOption] {
        guard a.options.count > 5 else { return a.options }
        var visible = Array(a.options.suffix(5))
        if let active = a.selected, a.options.contains(active), !visible.contains(active) { visible[0] = active }
        return visible
    }
}

private struct AdapterDetails: View {
    let a: Adapter
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(wl("电源协商详情")).font(.headline)
            PairRow("输入接口", a.port ?? "—")
            PairRow("充电器标称", a.rated.map { "\($0) W" } ?? "—")
            PairRow("当前协商", a.selected?.label ?? "—")
            PairRow("协商上限", a.selected.map { decimal($0.watts, places: 2) + " W" } ?? "—")
            if !a.options.isEmpty {
                Divider()
                Text(wl((a.source ?? "可用") + " 档位")).font(.headline)
                ForEach(Array(a.options.enumerated()), id: \.offset) { _, offer in
                    PairRow(offer.label, (offer == a.selected ? "当前   " : "") + decimal(offer.watts, places: 2) + " W")
                }
            }
            if !a.brick.isEmpty {
                Text(wl("Brick ID 备用档位")).font(.headline)
                ForEach(Array(a.brick.enumerated()), id: \.offset) { _, o in PairRow(o.label, decimal(o.watts) + " W") }
            }
            Text(wl("协商上限是这个供电档位支持的最大功率。实际取电请看「外接输入」。"))
                .font(.callout).foregroundStyle(Color.muted).fixedSize(horizontal: false, vertical: true)
        }.frame(width: 298).padding(20)
    }
}

struct HelpView: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(wl("WattLens  ·  数据说明")).font(.headline)
            ForEach(Channel.allCases) { c in
                VStack(alignment: .leading, spacing: 3) {
                    Text(wl(c.name)).fontWeight(.semibold).foregroundStyle(c.color)
                    Text(wl(c.detail))
                }
            }
            Divider()
            Text(wl("双指标图按图例区分蓝柱和紫线。单指标图用曲线显示读数。温度详情标出所选时段的最高温度。电池净功率绿柱向上表示充电，橙柱向下表示放电。"))
            Text(wl("每 2 秒读取 SMC。若设备未提供快速电池读数，会使用系统遥测和系统时间戳，同一时间戳合并。横线代表未提供，长时间缺测时曲线会断开。"))
            Text(wl("菜单栏默认显示上下行网速。点开「自定义」可改成带符号的电池净功率或其他指标。关闭窗口后继续监测，可在菜单栏重新打开。按 ⌘Q 完全退出。"))
            Text(wl("原始数据保留最近 24 小时。分段汇总和手动保存的线缆档案保留在本机，可在历史页查看。"))
        }.font(.system(size: 13)).fixedSize(horizontal: false, vertical: true).frame(width: 310).padding(20)
    }
}
