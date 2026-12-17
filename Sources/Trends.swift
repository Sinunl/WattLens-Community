import SwiftUI
import AppKit

enum Span: Int, CaseIterable {
    case minute = 60, quarter = 900, hour = 3600, six = 21600, day = 86400
    var title: String { self == .minute ? "1 分钟" : self == .quarter ? "15 分钟" : "\(rawValue / 3600) 小时" }
}

struct PlotLegendMark:View {
    let column:Bool
    var body:some View {
        if column {
            RoundedRectangle(cornerRadius:1.6).fill(Color.blueInk.opacity(0.78)).frame(width:6,height:10)
        } else {
            Capsule().fill(Color.lilac).frame(width:11,height:2)
                .overlay(Circle().fill(Color.lilac).frame(width:5,height:5))
        }
    }
}

struct Trends:View {
    let history:History
    let revision:UInt64
    let systemOnly:Bool
    let span:Span
    @State private var shown=Set(Channel.allCases)

    init(history:History,systemOnly:Bool=false,span:Span) {
        self.history=history
        // SwiftUI compares Trends before evaluating body. A reference to the
        // mutable History alone doesn't change when the next sample arrives.
        revision=history.revision
        self.systemOnly=systemOnly
        self.span=span
    }

    var body:some View {
        let available=Channel.allCases.filter{!systemOnly || $0 != .battery}
        let visible=shown.intersection(available)
        let selected=visible.isEmpty ? Set(available):visible
        return PowerPlot(history:history, revision:revision, span:span,
                         available:available, selected:selected) { c in
            if selected.contains(c) {
                shown=selected.count==1 ? Set(available):selected.subtracting([c])
            } else {shown=selected.union([c])}
        }
        .equatable()
        .padding(.horizontal,17).padding(.top,10).padding(.bottom,9)
    }
}

/// Only a new sample, size, time range or channel selection rebuilds the plot.
private struct PowerPlot:View,Equatable {
    let history:History
    let revision:UInt64
    let span:Span
    let available:[Channel]
    let selected:Set<Channel>
    let toggle:(Channel)->Void

    static func ==(a:Self,b:Self)->Bool {
        a.history === b.history && a.revision==b.revision && a.span==b.span &&
            a.available==b.available && a.selected==b.selected
    }

    var body:some View {
        GeometryReader { space in
            let size=CGSize(width:space.size.width,height:max(1,space.size.height-52))
            let chart=PowerChart(history:history,span:span,channels:selected,size:size)
            PowerInspection(chart:chart,history:history,available:available,toggle:toggle)
        }
    }
}

private struct ChartBackdrop:View,Equatable {
    let chart:PowerChart
    static func ==(a:Self,b:Self)->Bool {a.chart === b.chart}
    var body:some View {
        Canvas {ctx,size in chart.draw(&ctx,size:size)}
    }
}

// Track only this plot's bounds. No application-wide event monitors, and
// moving the pointer after a click can preview adjacent timestamps.
struct PlotPointer:NSViewRepresentable {
    let preview:(CGFloat?)->Void
    let select:(CGFloat)->Void

    final class Surface:NSView {
        var preview:((CGFloat?)->Void)?
        var select:((CGFloat)->Void)?
        override func acceptsFirstMouse(for event:NSEvent?)->Bool {true}
        override func mouseEntered(with event:NSEvent) {mouseMoved(with:event)}
        override func mouseMoved(with event:NSEvent) {preview?(convert(event.locationInWindow,from:nil).x)}
        override func mouseExited(with event:NSEvent) {preview?(nil)}
        override func mouseDown(with event:NSEvent) {}
        override func mouseDragged(with event:NSEvent) {mouseMoved(with:event)}
        override func mouseUp(with event:NSEvent) {
            let point=convert(event.locationInWindow,from:nil)
            preview?(nil)
            if bounds.contains(point) {select?(point.x)}
        }
    }
    func makeNSView(context:Context)->Surface {
        let view=Surface()
        view.addTrackingArea(NSTrackingArea(rect:.zero,options:[.inVisibleRect,.activeInActiveApp,.mouseEnteredAndExited,.mouseMoved],owner:view,userInfo:nil))
        return view
    }
    func updateNSView(_ view:Surface,context:Context) {
        view.preview=preview
        view.select=select
    }
}

private struct PowerInspection:View {
    let chart:PowerChart
    let history:History
    let available:[Channel]
    let toggle:(Channel)->Void
    @State private var hover:CGFloat?
    @State private var pinned:Date?

    private var pin:Date? {
        guard let pinned,pinned>=chart.start,pinned<=chart.end else {return nil}
        return pinned
    }
    private var position:PowerChart.Cursor? {
        guard chart.count>0 else {return nil}
        guard let time=hover.map(chart.date(at:)) ?? pin else {
            return .init(time:chart.end,row:history.rows.last)
        }
        return chart.cursor(at:time,history:history)
    }
    private func fix(at x:CGFloat) {
        let sample=chart.cursor(at:chart.date(at:x),history:history)
        guard sample.row != nil else {return}
        pinned=pin==sample.time ? nil:sample.time
    }

    var body:some View {
        let cursor=position
        VStack(spacing:0) {
            HStack(spacing:9) {
                heading(cursor).frame(width:175,alignment:.leading)
                ForEach(available){c in
                    metric(c,reading:cursor?.row)
                }
            }.frame(height:43)
            Spacer().frame(height:9)
            ZStack {
                ChartBackdrop(chart:chart).equatable()
                if !chart.hasData {
                    message("系统尚未提供所选功率数据")
                } else {
                    if chart.count==1 {message("已记录首个读数，等待系统更新")}
                    if let cursor,hover != nil || pin != nil {
                        Canvas {ctx,_ in chart.mark(cursor,in:&ctx)}
                            .allowsHitTesting(false)
                    }
                }
            }
            .frame(maxWidth:.infinity,maxHeight:.infinity)
            .overlay(PlotPointer(preview:{hover=$0},select:fix(at:)))
            .accessibilityElement(children:.ignore)
            .accessibilityLabel(wl("功率走势，"+chart.span.title))
            .accessibilityValue(wl(cursor.map{Dashboard.clock.string(from:$0.time)} ?? "尚无读数"))
        }
        .onChange(of:chart.span){_ in pinned=nil;hover=nil}
        .onChange(of:chart.start){_ in if pin==nil {pinned=nil}}
    }

    private func message(_ text:String)->some View {
        Text(wl(text)).font(.system(size:12)).foregroundStyle(Color.muted)
            .padding(.horizontal,12).padding(.vertical,5).background(Color.panel,in:Capsule())
    }

    private func heading(_ cursor:PowerChart.Cursor?)->some View {
        VStack(alignment:.leading,spacing:5) {
            HStack(spacing:7) {
                Text(wl("功率走势")).font(.system(size:15,weight:.semibold))
                Text(wl(chart.span.title)).font(.system(size:11.5)).foregroundStyle(Color.muted)
            }
            HStack(spacing:5) {
                Image(systemName:hover != nil ? "scope":pin != nil ? "pin.fill":"clock")
                Text(wl(cursor.map{Dashboard.clock.string(from:$0.time)} ?? "—")).monospacedDigit()
                if pin != nil {
                    Button(wl("取消固定")){pinned=nil}
                        .buttonStyle(.plain).foregroundStyle(Color.blueInk)
                } else if cursor != nil && cursor?.row == nil {Text(wl("无采样"))}
                else if chart.dense {Text(wl("区间峰值柱"))}
            }.font(.system(size:11.5,weight:.medium)).foregroundStyle(Color.muted)
        }.lineLimit(1).help(wl("移动鼠标查看原始读数，点击固定时刻。密集时每段分别保留输入、充电和放电峰值。"))
    }

    private func metric(_ channel:Channel,reading:Reading?)->some View {
        let on=chart.channels.contains(channel)
        let value=reading.flatMap(channel.value)
        let color:Color=channel == .battery && (value ?? 0)<0 ? .orangeInk:channel.color
        let text=value.map(channel.format) ?? (channel == .input && reading?.external == false ? "已断开":"—")
        return Button {toggle(channel)} label:{
            VStack(alignment:.leading,spacing:3) {
                HStack(spacing:5){
                    Image(systemName:channel.icon).foregroundStyle(on ? color:Color.muted)
                    Text(wl(channel.name)).strikethrough(!on).foregroundStyle(Color.muted)
                }.font(.system(size:11.5,weight:.medium))
                HStack(alignment:.firstTextBaseline,spacing:4) {
                    Text(wl(text)).font(.system(size:value==nil ? 14:18,weight:.semibold,design:.rounded).monospacedDigit())
                        .foregroundStyle(value != nil && on ? Color.ink:Color.muted)
                    if value != nil {Text(wl("W")).font(.system(size:11.5,weight:.medium)).foregroundStyle(Color.muted)}
                }.frame(height:21)
            }.lineLimit(1).frame(maxWidth:.infinity,alignment:.leading).contentShape(Rectangle())
        }.buttonStyle(.plain).help(wl(on ? "点按隐藏"+channel.name+"，只剩一项时恢复全部":"点按显示"+channel.name))
            .accessibilityAddTraits(on ? .isSelected:[])
    }
}

// Shared inspection guide for temperature and history. Labels stay above
// the graph and a gap has no dot or value.
struct PlotGuide:View {
    let x:CGFloat
    let y:CGFloat?
    var body:some View {
        Canvas { ctx,size in
            ctx.fill(Path(roundedRect:CGRect(x:x-7,y:0,width:14,height:size.height),cornerRadius:4),
                     with:.color(.muted.opacity(0.08)))
            var rule=Path()
            rule.move(to:CGPoint(x:x,y:0));rule.addLine(to:CGPoint(x:x,y:size.height))
            ctx.stroke(rule,with:.color(.muted.opacity(0.55)),style:StrokeStyle(lineWidth:1,dash:[3,3]))
            if let y {
                ChartStyle.point(CGPoint(x:x,y:y),in:&ctx,color:.panel,radius:5.5)
                ChartStyle.point(CGPoint(x:x,y:y),in:&ctx,radius:4)
            }
        }.allowsHitTesting(false)
    }
}
