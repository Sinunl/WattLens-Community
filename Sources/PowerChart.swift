import SwiftUI

/// Geometry is independent of the pointer. Keep only the reduced load line
/// and screen-sized columns here, never a long-lived copy of the raw buffer.
final class PowerChart {
    struct Column {
        let bucket:Int
        var x:CGFloat
        var input:Double?
        var charge:Double?
        var discharge:Double?
        var hasZero=false

        mutating func add(_ reading:Reading) {
            if let n=reading.displayedInput, n.isFinite, n>=0 {input=max(input ?? 0,n)}
            guard let n=reading.battery, n.isFinite else {return}
            if n>0 {charge=max(charge ?? 0,n)}
            else if n<0 {discharge=min(discharge ?? 0,n)}
            else {hasZero=true}
        }
    }

    struct Scale {
        let high:Double
        let low:Double
        let top:CGFloat
        let bottom:CGFloat
        func y(_ n:Double)->CGFloat {top+(bottom-top)*(high-n)/(high-low)}
        var ticks:[Double] {[high,(high+low)/2,low]}
    }

    struct Cursor {
        let time:Date
        let row:Reading?
    }

    let span:Span
    let channels:Set<Channel>
    let start:Date
    let end:Date
    let left:CGFloat=54
    let right:CGFloat
    let system:Scale?
    let battery:Scale?
    let width:CGFloat
    let dense:Bool
    let columns:[Column]
    let loadSegments:[[CGPoint]]
    let count:Int
    let hasData:Bool

    static func limit(_ peak:Double,minimum:Double)->Double {
        let target=max(minimum,peak)
        let unit=pow(10,floor(log10(target)))
        let steps:[Double]=[1,1.2,1.4,1.6,1.8,2,2.5,3,3.5,4,4.5,5,6,7,8,9,10]
        return (steps.first{$0*unit>=target} ?? 10)*unit
    }

    init(history:History, span:Span, channels:Set<Channel>, size:CGSize) {
        self.span=span
        self.channels=channels
        let window=history.powerWindow(seconds:Double(span.rawValue))
        count=window.count
        let first=window.first?.time ?? .distantPast
        let last=window.last?.time ?? first
        start=first
        end=last
        let length=max(1,size.width-left-26)
        right=left+length
        let duration=last.timeIntervalSince(first)
        let slots=max(1,Int(length/5.4))
        // A handful of readings can be crowded into the two ends of a
        // long sleep interval. Base the bar width on time, not sample count.
        var interval=length
        if window.count<=slots && duration>0 {
            for i in window.indices.dropFirst() {
                interval=min(interval,length*window[i].time.timeIntervalSince(window[i-1].time)/duration)
            }
        }
        let compact=window.count>slots || interval<5.4
        let inputOn=channels.contains(.input), batteryOn=channels.contains(.battery)
        dense=compact && (inputOn || batteryOn)
        width=compact ? 0.76*length/CGFloat(slots):min(17,interval*0.69)
        let x0=left
        func position(_ t:Date)->CGFloat {
            duration>0 ? x0+length*t.timeIntervalSince(first)/duration : x0+length
        }
        // Preserve both directions even when a single column contains
        // charging and discharging samples. Empty buckets remain empty.
        var bars=[Column]()
        bars.reserveCapacity(min(slots,window.count))
        if inputOn || batteryOn {
            for i in window.indices {
                let x=position(window[i].time)
                let bucket=compact ? min(slots-1,Int((x-x0)/length*CGFloat(slots))) : i
                if bars.last?.bucket != bucket {
                    let center=compact ? x0+length*(CGFloat(bucket)+0.5)/CGFloat(slots):x
                    bars.append(Column(bucket:bucket,x:center))
                }
                bars[bars.count-1].add(window[i])
            }
        }
        columns=bars
        let samples=channels.contains(.load) ? history.plot(seconds:Double(span.rawValue)) : []
        let inputPeak=inputOn ? bars.compactMap(\.input).max():nil
        let loadPeak=samples.lazy.compactMap(\.load).filter{$0.isFinite && $0>=0}.max()
        let signedPeak=bars.reduce(0.0){max($0,$1.charge ?? 0,-($1.discharge ?? 0))}
        let hasBattery=batteryOn && (signedPeak>0 || bars.contains{$0.hasZero})
        hasData=inputPeak != nil || loadPeak != nil || hasBattery
        let upper=inputOn || channels.contains(.load)
        let top:CGFloat=8,bottom=max(top+20,size.height-23)
        let split=upper && batteryOn
        let room=max(1,bottom-top-18)
        // Keep the three signed ticks legible even in a 760 × 670 window.
        let divider=top+min(room*0.60,max(room*0.50,room-30))
        let maxW=Self.limit(max(inputPeak ?? 0,loadPeak ?? 0),minimum:2)
        let bound=Self.limit(signedPeak,minimum:5)
        system=upper ? Scale(high:maxW,low:0,top:top,bottom:split ? divider:bottom):nil
        battery=batteryOn ? Scale(high:bound,low:-bound,top:split ? divider+18:top,bottom:bottom):nil

        var paths=[[CGPoint]]()
        if let axis=system {
            var current=[CGPoint]()
            var previous:Reading?
            func finish(){
                if !current.isEmpty {paths.append(current);current=[]}
            }
            for r in samples {
                // A reduced series already marks discontinuities before
                // decimation. Its retained neighbours can be minutes apart.
                if let previous, r.gapBefore ?? !r.continuous(after:previous) {finish()}
                previous=r
                guard let n=r.load, n.isFinite, n>=0 else {finish();continue}
                current.append(CGPoint(x:position(r.time),y:axis.y(n)))
            }
            finish()
        }
        loadSegments=paths
    }

    func x(_ date:Date)->CGFloat {
        let duration=end.timeIntervalSince(start)
        return duration>0 ? left+(right-left)*date.timeIntervalSince(start)/duration:right
    }

    func date(at x:CGFloat)->Date {
        let fraction=min(1,max(0,(x-left)/(right-left)))
        return start.addingTimeInterval(fraction*end.timeIntervalSince(start))
    }

    /// Query the original sample by timestamp, even if it wasn't a plotted
    /// extreme. A cursor in a sleep gap must never borrow a distant reading.
    func cursor(at date:Date, history:History)->Cursor {
        let rows=history.powerWindow(seconds:Double(span.rawValue))
        guard let first=rows.first, let last=rows.last else {return Cursor(time:date,row:nil)}
        if date<=first.time {return Cursor(time:first.time,row:first)}
        if date>=last.time {return Cursor(time:last.time,row:last)}
        var lo=rows.startIndex,hi=rows.endIndex
        while lo<hi {
            let mid=(lo+hi)/2
            if rows[mid].time<date {lo=mid+1} else {hi=mid}
        }
        let a=rows[lo-1],b=rows[lo]
        let row=date.timeIntervalSince(a.time)<b.time.timeIntervalSince(date) ? a:b
        if !b.continuous(after:a), abs(x(date)-x(row.time))>max(2,width*0.5) {
            return Cursor(time:date,row:nil)
        }
        return Cursor(time:row.time,row:row)
    }
}

extension PowerChart {
    private static let hm:DateFormatter = {
        let format=DateFormatter();format.dateFormat="HH:mm";return format
    }()

    private func axis(_ scale:Scale, batteryAxis:Bool, context ctx:inout GraphicsContext) {
        let font=Font.system(size:10.5,design:.rounded).monospacedDigit()
        for tick in scale.ticks {
            let y=scale.y(tick)
            let places=tick.rounded()==tick ? 0:((tick*10).rounded()==tick*10 ? 1:2)
            let label=(batteryAxis ? signedDecimal(tick,places:places):decimal(tick,places:places))+" W"
            ctx.draw(Text(wl(label)).font(font).foregroundColor(.muted),
                     at:CGPoint(x:left-15,y:y),anchor:.trailing)
            var rule=Path()
            rule.move(to:CGPoint(x:left-8,y:y))
            rule.addLine(to:CGPoint(x:right+8,y:y))
            ctx.stroke(rule,with:.color(tick==0 ? .muted.opacity(0.42):.hairline),
                       style:StrokeStyle(lineWidth:0.9,dash:tick==0 ? []:[3,4]))
        }
    }

    func draw(_ ctx:inout GraphicsContext,size:CGSize) {
        if let system {axis(system,batteryAxis:false,context:&ctx)}
        if let battery {axis(battery,batteryAxis:true,context:&ctx)}
        let seconds=end.timeIntervalSince(start)
        let ticks=min(6,Int((right-left)/83),max(1,count-1))
        if count>0 && ticks>0 {
            let font=Font.system(size:10.5,design:.rounded).monospacedDigit()
            for i in 0...(count==1 ? 0:ticks) {
                let time=start.addingTimeInterval(seconds*Double(i)/Double(ticks))
                let stamp=(seconds<360 ? Dashboard.clock:Self.hm).string(from:time)
                ctx.draw(Text(wl(stamp)).font(font).foregroundColor(.muted),
                         at:CGPoint(x:x(time),y:size.height-6))
            }
        }

        var inputs=Path(),positive=Path(),negative=Path()
        for item in columns {
            if let system,channels.contains(.input),let n=item.input {
                ChartStyle.column(&inputs,width:width,x:item.x,y:system.y(n),zero:system.bottom)
            }
            if let battery {
                let zero=battery.y(0)
                if let v=item.charge {ChartStyle.column(&positive,width:width,x:item.x,y:battery.y(v),zero:zero)}
                if let v=item.discharge {ChartStyle.column(&negative,width:width,x:item.x,y:battery.y(v),zero:zero)}
                if item.hasZero && item.charge==nil && item.discharge==nil {
                    ChartStyle.column(&positive,width:width,x:item.x,y:zero,zero:zero)
                }
            }
        }
        ctx.fill(inputs,with:.color(.blueInk.opacity(0.52)))
        ctx.fill(positive,with:.color(.jade.opacity(0.78)))
        ctx.fill(negative,with:.color(.orangeInk.opacity(0.83)))
        for segment in loadSegments {
            ctx.stroke(ChartStyle.trace(segment),with:.color(.lilac),
                       style:StrokeStyle(lineWidth:2.1,lineCap:.round,lineJoin:.round))
            if let last=segment.last {
                ctx.fill(Path(ellipseIn:CGRect(x:last.x-2.8,y:last.y-2.8,width:5.6,height:5.6)),with:.color(.lilac))
            }
        }
    }

    func mark(_ cursor:Cursor,in ctx:inout GraphicsContext) {
        let x=x(cursor.time)
        let top=(system?.top ?? battery?.top ?? 0)-4
        let bottom=(battery?.bottom ?? system?.bottom ?? 0)+4
        let area=CGRect(x:x-7,y:top,width:14,height:bottom-top)
        ctx.fill(Path(roundedRect:area,cornerRadius:4),with:.color(.muted.opacity(0.08)))
        var line=Path()
        line.move(to:CGPoint(x:x,y:top));line.addLine(to:CGPoint(x:x,y:bottom))
        ctx.stroke(line,with:.color(.muted.opacity(0.55)),style:StrokeStyle(lineWidth:1,dash:[3,3]))
        guard let row=cursor.row else {return}
        for c in Channel.allCases where channels.contains(c) {
            guard let v=c.value(row),v.isFinite,let axis=c == .battery ? battery:system else {continue}
            let color:Color=c == .battery && v<0 ? .orangeInk:c.color
            let y=axis.y(v)
            if c != .load && !dense {
                var bar=Path()
                ChartStyle.column(&bar,width:width,x:x,y:y,zero:axis.y(0))
                ctx.fill(bar,with:.color(color))
            }
            let radius:CGFloat=c == .load ? 4:3.3
            let rect=CGRect(x:x-radius,y:y-radius,width:radius*2,height:radius*2)
            ctx.fill(Path(ellipseIn:rect.insetBy(dx:-1.5,dy:-1.5)),with:.color(.panel))
            ctx.fill(Path(ellipseIn:rect),with:.color(color))
        }
    }
}
