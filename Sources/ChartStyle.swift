import SwiftUI
import AppKit

extension Color {
    static func adaptive(_ light: Int, _ dark: Int) -> Color {
        func color(_ value: Int) -> NSColor {
            NSColor(srgbRed: CGFloat(value >> 16 & 255)/255, green: CGFloat(value >> 8 & 255)/255,
                    blue: CGFloat(value & 255)/255, alpha: 1)
        }
        let l = color(light), d = color(dark)
        return Color(nsColor: NSColor(name: nil) { $0.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? d : l })
    }
    static let page = adaptive(0xF2F4F7, 0x16181B)
    static let panel = adaptive(0xFFFFFF, 0x23262B)
    static let ink = adaptive(0x1E2732, 0xF1F4F7)
    static let muted = adaptive(0x637080, 0xA9B3BF)
    static let hairline = adaptive(0xE3E8ED, 0x393E45)
    static let jade = adaptive(0x008761, 0x4BDBAB)
    static let orangeInk = adaptive(0xC56010, 0xFFB05F)
    static let blueInk = adaptive(0x3572E1, 0x74A9FF)
    static let lilac = adaptive(0x8B62CC, 0xBA9BFF)
}

// Shared by the app and the WidgetKit target. All coordinates are in points.
enum ChartStyle {
    // Cubic segments with horizontal tangents at extrema. Never smooth across a gap.
    static func trace(_ points:[CGPoint])->Path {
        var path=Path()
        guard let first=points.first else {return path}
        path.move(to:first)
        var slope:CGFloat=0
        for i in points.indices.dropFirst() {
            let a=points[i-1], b=points[i]
            let dx=b.x-a.x
            guard dx>0 else {path.move(to:b);slope=0;continue}
            var next:CGFloat=0
            if i+1<points.count {
                let c=points[i+1]
                if c.x>b.x {
                    let u=(b.y-a.y)/dx, v=(c.y-b.y)/(c.x-b.x)
                    if u*v>0 {next=2*u*v/(u+v)}
                }
            }
            let d=dx/3
            path.addCurve(to:b,control1:CGPoint(x:a.x+d,y:a.y+slope*d),
                          control2:CGPoint(x:b.x-d,y:b.y-next*d))
            slope=next
        }
        return path
    }

    static func column(_ path:inout Path, width:CGFloat, x:CGFloat, y:CGFloat, zero:CGFloat) {
        let h=abs(zero-y)
        let thickness=h==0 ? 2.2:max(0.75,h)
        let top=h==0 ? zero-thickness/2:(y<zero ? zero-thickness:zero)
        let rect=CGRect(x:x-width/2,y:top,width:width,height:thickness)
        let r=min(width/2,thickness/2,3.2)
        path.addRoundedRect(in:rect,cornerSize:CGSize(width:r,height:r))
    }

    static func guide(_ ctx:inout GraphicsContext, from a:CGPoint, to b:CGPoint, baseline:Bool=false) {
        var path=Path()
        path.move(to:a);path.addLine(to:b)
        ctx.stroke(path,with:.color(baseline ? .muted.opacity(0.42):.hairline),
                   style:StrokeStyle(lineWidth:0.9,dash:baseline ? []:[3,4]))
    }

    static func point(_ p:CGPoint, in ctx:inout GraphicsContext, color:Color = .lilac, radius:CGFloat=2.6) {
        let r=CGRect(x:p.x-radius,y:p.y-radius,width:radius*2,height:radius*2)
        ctx.fill(Path(ellipseIn:r),with:.color(color))
    }

    static func curve(_ points:[CGPoint?], in ctx:inout GraphicsContext,
                      breaks:IndexSet=[], weight:CGFloat=1.8, shadeTo:CGFloat?=nil) {
        var run=[CGPoint]()
        func finish(_ ctx:inout GraphicsContext) {
            guard let last=run.last else {return}
            let line=trace(run)
            // Close each continuous run separately so the fill also stops at missing samples.
            if let bottom=shadeTo,run.count>1,let first=run.first {
                var area=line
                area.addLine(to:CGPoint(x:last.x,y:bottom))
                area.addLine(to:CGPoint(x:first.x,y:bottom))
                area.closeSubpath()
                ctx.fill(area,with:.linearGradient(
                    Gradient(colors:[Color.lilac.opacity(0.22),Color.lilac.opacity(0.02)]),
                    startPoint:.zero,endPoint:CGPoint(x:0,y:bottom)))
            }
            ctx.stroke(line,with:.color(.lilac),style:StrokeStyle(lineWidth:weight,lineCap:.round,lineJoin:.round))
            point(last,in:&ctx,radius:weight+0.7)
            run.removeAll(keepingCapacity:true)
        }
        for (i,point) in points.enumerated() {
            if breaks.contains(i) {finish(&ctx)}
            guard let point else {finish(&ctx);continue}
            run.append(point)
        }
        finish(&ctx)
    }

    static func signed(_ ctx:inout GraphicsContext, columns:[Bucket], width:CGFloat,
                       zero:CGFloat, scale:CGFloat) {
        var positive=Path(),negative=Path()
        for b in columns {
            if b.hi>0 || (b.hi==0 && b.lo==0) {
                column(&positive,width:width,x:b.x,y:zero-b.hi*scale,zero:zero)
            }
            if b.lo<0 {column(&negative,width:width,x:b.x,y:zero-b.lo*scale,zero:zero)}
        }
        ctx.fill(positive,with:.color(.jade.opacity(0.80)))
        ctx.fill(negative,with:.color(.orangeInk.opacity(0.86)))
    }

    struct Bucket {
        var x:CGFloat
        var lo:Double
        var hi:Double
    }

    // Group only when the bars would overlap. A pixel interval may contain
    // both signs. Keep each direction and never generate a zero for a nil.
    struct Columns {
        let width:CGFloat
        var bars=[Bucket]()
        init(values:[Double?],xs:[CGFloat],bounds:ClosedRange<CGFloat>,pitch:CGFloat=4.6) {
            let span=max(1,bounds.upperBound-bounds.lowerBound)
            var spacing=span
            for i in xs.indices.dropFirst() {spacing=min(spacing,xs[i]-xs[i-1])}
            let grouped=spacing<pitch
            let slots=max(1,Int(span/pitch))
            let stride=span/CGFloat(slots)
            width=min(17,(grouped ? stride:spacing)*0.70)
            var previous:Int?
            for (x,v) in zip(xs,values) {
                guard let v, v.isFinite else {continue}
                if grouped {
                    let index=max(0,min(slots-1,Int((x-bounds.lowerBound)/stride)))
                    if previous==index {
                        let last=bars.count-1
                        bars[last].lo=min(bars[last].lo,v)
                        bars[last].hi=max(bars[last].hi,v)
                    } else {
                        bars.append(Bucket(x:bounds.lowerBound+(CGFloat(index)+0.5)*stride,lo:v,hi:v))
                        previous=index
                    }
                } else {bars.append(Bucket(x:x,lo:v,hi:v))}
            }
        }
    }

}

// A single measured series uses a shaded curve. Battery flow keeps signed bars.
struct MiniPlot:View {
    enum Mode { case detail, magnitude, battery }
    let data:[Double?]
    var mode:Mode = .detail
    var times:[Date]=[]
    var maxGap:TimeInterval=7

    var body:some View {
        Canvas {ctx,size in
            let valid=data.compactMap{$0}.filter{$0.isFinite}
            guard let lo=valid.min(),let hi=valid.max(),size.width>2,size.height>3 else {return}
            let pitch=size.width/CGFloat(max(1,data.count))
            let left=min(size.width/2,max(3,min(9,pitch*0.45)))
            let right=max(left,size.width-left)
            let bottom=size.height-3, mid=size.height/2
            let timed=times.count==data.count
            let duration=timed ? times.last!.timeIntervalSince(times.first!):0
            let xs=data.indices.map { i -> CGFloat in
                if data.count==1 {return size.width/2}
                let t=duration>0 ? times[i].timeIntervalSince(times[0])/duration:Double(i)/Double(data.count-1)
                return left+(right-left)*t
            }
            if mode == .battery {
                let columns=ChartStyle.Columns(values:data,xs:xs,bounds:left...right,pitch:size.width<210 ? 3:4.6)
                let bound=max(abs(lo),abs(hi),1)
                ChartStyle.guide(&ctx,from:CGPoint(x:0,y:mid),to:CGPoint(x:size.width,y:mid),baseline:true)
                ChartStyle.signed(&ctx,columns:columns.bars,width:columns.width,zero:mid,scale:max(1,mid-2)/bound)
                return
            }
            let margin=max(0.001,(hi-lo)*0.12)
            let low=mode == .magnitude ? min(0,lo):max(min(0,lo),lo-margin)
            let high=mode == .magnitude ? max(0.01,hi):hi+margin
            let y:(Double)->CGFloat={bottom-max(1,bottom-3)*($0-low)/max(0.0001,high-low)}
            ChartStyle.guide(&ctx,from:CGPoint(x:0,y:mid),to:CGPoint(x:size.width,y:mid))
            var breaks=IndexSet()
            if timed {
                for i in times.indices.dropFirst() {
                    let dt=times[i].timeIntervalSince(times[i-1])
                    if dt<=0 || dt>maxGap {breaks.insert(i)}
                }
            }
            let points=data.indices.map { i -> CGPoint? in
                guard let n=data[i], n.isFinite else {return nil}
                return CGPoint(x:xs[i],y:y(n))
            }
            ChartStyle.curve(points,in:&ctx,breaks:breaks,weight:1.65,shadeTo:bottom)
        }
    }
}
