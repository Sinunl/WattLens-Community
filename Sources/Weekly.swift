import SwiftUI
import AppKit

struct WeekSummary {
    let from:Date,until:Date
    let days:[DayLog]
    let naps:[Nap]
    var alarms:Int {days.reduce(0){$0+$1.alarms}}
    var label:String {dayName(from)+" – "+shortDay(Calendar.current.date(byAdding:.day,value:-1,to:until) ?? until)}
    init(_ journal:Journal,offset:Int,now:Date=Date()){
        var cal=Calendar.current;cal.firstWeekday=2
        let first=cal.dateInterval(of:.weekOfYear,for:now)?.start ?? cal.startOfDay(for:now)
        let a=cal.date(byAdding:.day,value:offset*7,to:first) ?? first
        let b=cal.date(byAdding:.day,value:7,to:a) ?? now
        from=a;until=b
        days=journal.days.filter{$0.id>=a && $0.id<b}
        naps=journal.naps.filter{$0.end>=a && $0.end<b}
    }
    func sum(_ path:KeyPath<DayLog,Double>)->Double {days.reduce(0){$0+$1[keyPath:path]}}
    var facts:[Fact] {
        let io=sum(\.diskSeconds)>0,net=sum(\.trafficSeconds)>0
        let count=days.filter{$0.thermalCount>0}.reduce(0){$0+$1.thermalCount}
        let mean=count>0 ? sum(\.thermalSum)/Double(count):nil
        let delta=capacityDelta(days).map{signedDecimal($0)+" 个百分点"} ?? "等待跨日样本"
        let cell=naps.filter{$0.perHour != nil}
        let wake=String(naps.count)+" 次唤醒"
        let sleep=cell.isEmpty ? "暂无电池样本":"掉电 \(cell.reduce(0){$0+($1.delta ?? 0)}) 个百分点"
        return [Fact("记录覆盖","\(days.count) 天   ·   有效时长 "+wlDuration(sum(\.active))),
                Fact("整机能耗",wh(sum(\.load))),
                Fact("电池能量","充入 "+wh(sum(\.charge))+"   ·   放出 "+wh(sum(\.drain))),
                Fact("容量比变化",delta),
                Fact("电池温度","平均 "+tempText(mean)+"   ·   最高 "+tempText(days.compactMap(\.peakBattery).max())),
                Fact("芯片最高温度","CPU "+tempText(days.compactMap(\.peakCPU).max())+"   ·   GPU "+tempText(days.compactMap(\.peakGPU).max())),
                Fact("睡眠与唤醒",wake+"   ·   "+sleep),
                Fact("硬盘读写",io ? "读取 "+diskSize(sum(\.read))+"   ·   写入 "+diskSize(sum(\.written)):"—"),
                Fact("网络用量",net ? "上传 "+diskSize(sum(\.upload))+"   ·   下载 "+diskSize(sum(\.download)):"—"),
                Fact("异常提醒","\(alarms) 次")]
    }
    var text:String {
        var lines=["# WattLens 硬件周报",label,""]
        lines+=facts.map{"- "+$0.title+"    "+$0.text}
        lines+=["","## 每日摘要",""]
        for day in days.reversed() {
            lines.append("- "+dayName(day.id)+"    整机 "+wh(day.load)+"    充入 "+wh(day.charge)+"    放出 "+wh(day.drain)+"    提醒 \(day.alarms) 次")
        }
        lines+=["","仅包含应用实际观察到的数据。未运行、休眠和缺测期间不补算能量。"]
        return lines.map(wl).joined(separator:"\n")
    }
}

struct WeeklyView:View {
    @ObservedObject var m:Monitor
    @State private var offset=0
    var body:some View {
        let week=WeekSummary(m.journal,offset:offset)
        ScrollView {
            VStack(spacing:12) {
                Card("硬件周报","calendar"){
                    HStack{
                        Button(wl("上一周")){offset-=1}.disabled(offset < -156)
                        Text(wl(week.label)).monospacedDigit().fontWeight(.medium)
                        Button(wl("下一周")){offset+=1}.disabled(offset==0)
                        Button(wl("本周")){offset=0}.disabled(offset==0)
                        Spacer()
                        Button(wl("导出周报")){export(week)}.disabled(week.days.isEmpty)
                    }
                    if week.days.isEmpty {Note("这周还没有可读取的记录。")}
                    else {FactsView(week.facts)}
                    Note("按周一到周日自动汇总，每次打开显示最新数据。未运行、休眠和缺测期间不补算能量。")
                }
                if !week.days.isEmpty {
                    Card("每日用量","chart.bar"){
                        ForEach(week.days){d in
                            HStack {
                                Text(wl(shortDay(d.id)));Spacer()
                                Text(wl("整机 "+wh(d.load)));Spacer()
                                Text(wl("充入 "+wh(d.charge)));Spacer()
                                Text(wl("放出 "+wh(d.drain)));Spacer()
                                Text(wl("提醒 \(d.alarms) 次"))
                            }.monospacedDigit()
                        }
                    }
                }
            }.padding(1)
        }
    }
    func export(_ report:WeekSummary){
        let panel=NSSavePanel()
        let stamp=DateFormatter();stamp.locale=Locale(identifier:"en_US_POSIX");stamp.calendar=Calendar(identifier:.gregorian);stamp.dateFormat="yyyyMMdd"
        panel.nameFieldStringValue="WattLens-周报-"+stamp.string(from:report.from)+".md"
        guard panel.runModal() == .OK,let path=panel.url else {return}
        do {try report.text.write(to:path,atomically:true,encoding:.utf8);m.notice="周报已保存至 "+path.path}
        catch {m.notice=error.localizedDescription}
    }
}
