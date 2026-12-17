import SwiftUI

func dayName(_ d:Date)->String {d.formatted(.dateTime.year().month(.twoDigits).day(.twoDigits))}
func shortDay(_ d:Date)->String {d.formatted(.dateTime.month(.twoDigits).day(.twoDigits))}
func wh(_ value:Double)->String {decimal(value,places:2)+" Wh"}
func tempText(_ value:Double?)->String {value.map{decimal($0)+" °C"} ?? "—"}

struct NetworkWorkspace:View {
    @ObservedObject var m:Monitor
    @ObservedObject var network:NetworkTools

    var body:some View {
        let today=m.journal.current
        VStack(spacing:10){
            ScrollView {
                VStack(spacing:12) {
                    Card("实时网络","network") {
                        TraceBox(m:m,chart:.network,height:85)
                        Divider()
                        HStack {
                            Metric(label:"今日上传",value:today.trafficSeconds>0 ? diskSize(today.upload):"—",color:.blueInk)
                            Metric(label:"今日下载",value:today.trafficSeconds>0 ? diskSize(today.download):"—",color:.jade)
                            Metric(label:"总流量",value:today.trafficSeconds>0 ? diskSize(today.download+today.upload):"—")
                            Metric(label:"今日已观察",value:wlDuration(today.trafficSeconds))
                        }
                        Note("每 2 秒累计以太网和 Wi-Fi 等活动 en 接口的收发字节，包含局域网流量。跨接口转发可能重复计数。")
                    }
                    if m.netTab==0 {
                        Card("应用流量排行","arrow.up.arrow.down"){
                            Note("打开网络页时约每 6 秒读取系统进程计数。仅累计本次运行中观察到的增量，系统统计范围和网卡总量可能不同。")
                            HStack {
                                Text(wl("应用 / 进程"));Spacer()
                                ForEach(["上传","下载","合计"],id:\.self){s in Text(wl(s)).frame(width:116,alignment:.trailing)}
                            }.font(.caption).foregroundStyle(Color.muted)
                            if network.apps.isEmpty {
                                Note(network.available==false ? "macOS 暂未提供可读取的应用流量。":"等待两次有效读数和应用网络活动…")
                            }
                            ForEach(network.apps.prefix(50)){x in
                                HStack {
                                    Text(x.id).lineLimit(1).truncationMode(.middle);Spacer()
                                    Text(wl(diskSize(x.outgoing))).foregroundStyle(Color.blueInk).frame(width:116,alignment:.trailing)
                                    Text(wl(diskSize(x.incoming))).foregroundStyle(Color.jade).frame(width:116,alignment:.trailing)
                                    Text(wl(diskSize(x.sum))).frame(width:116,alignment:.trailing)
                                }.monospacedDigit()
                            }
                        }
                    } else if m.netTab==1 {
                        Card("最近 30 天","calendar"){
                            FactsView(m.journal.recent(30).filter{$0.trafficSeconds>0}.map{x in
                                Fact(dayName(x.id),"上传 "+diskSize(x.upload)+"   ·   下载 "+diskSize(x.download)+"   ·   "+wlDuration(x.trafficSeconds))
                            },"等待有效网络采样。")
                        }
                    } else {
                        Card("网络测速","speedometer") {
                            Text(wl("使用 macOS 自带的 networkQuality 测量上下行带宽和响应性。"))
                            Note("开始后会连接系统测速服务，约运行 15 秒，可能消耗大量流量。仅在手动开始时联网测速。")
                            if network.testing {
                                HStack {ProgressView().controlSize(.small);Text(wl("测速中…"));Spacer();Button(wl("停止测速")){network.cancel()}}
                            } else {Button(wl("开始测速")){network.test()}.buttonStyle(.borderedProminent).tint(Color.jade)}
                            if let s=network.speed {Text(wl(s)).font(.system(size:12,design:.monospaced)).textSelection(.enabled)}
                        }
                    }
                }.padding(1)
            }.id(m.netTab)
        }
    }
}

extension Journal {
    func recent(_ count:Int,asOf:Date=Date())->[DayLog] {
        let first=Calendar.current.date(byAdding:.day,value:1-count,to:day(asOf)) ?? asOf
        return days.filter{$0.id>=first && $0.id<=asOf}
    }
}
struct DriveSection:View {
    @ObservedObject var m:Monitor
    var body:some View {
        VStack(spacing:10) {
            if m.diskTab==0 {DiskWorkspace(storage:m.storage,clock:m.clock,m:m)}
            else if m.diskTab==1 {
                DiskTrends(m:m)
            }
            else if m.diskTab==3 {ExternalHistory(m:m)}
            else {
                ScrollView {
                    VStack(alignment:.leading,spacing:9) {
                        Note("进程写入 · 所有磁盘")
                        AppRanking(m:m,metric:.totalWrite)
                    }.padding(1)
                }
            }
        }
    }
}
struct DiskTrends:View {
    @ObservedObject var m:Monitor
    var body:some View {
        let recent=m.journal.recent(30).filter{$0.diskSeconds>0}
        let thisMonth=m.journal.recent(31).filter{Calendar.current.isDate($0.id,equalTo:Date(),toGranularity:.month) && $0.diskSeconds>0}
        let today=m.journal.current
        let total=recent.reduce(0){$0+$1.written}
        ScrollView {
            VStack(spacing:12) {
                Card("内置硬盘写入量","internaldrive"){
                    if let model=m.internalDrive?.model {Note(model)}
                    HStack {
                        Metric(label:"今日写入",value:today.diskSeconds>0 ? diskSize(today.written):"—",color:.lilac)
                        Metric(label:"本月累计",value:thisMonth.isEmpty ? "—":diskSize(thisMonth.reduce(0){$0+$1.written}))
                        Metric(label:"近 30 天日均",value:recent.isEmpty ? "—":diskSize(total/Double(recent.count)))
                        Metric(label:"已记录天数",value:"\(recent.count) 天")
                    }
                    TraceBox(m:m,chart:.disk)
                    Note("根据内置硬盘驱动的计数增量累计，仅包括运行期间。日均按有样本的日期计算，第一天可能只有部分时段。")
                }
                Card("闪存耐久度与交换空间","chart.line.uptrend.xyaxis") {
                    HStack {
                        Metric(label:"累计写入 · SMART",value:diskSize(m.internalDrive?.smart?.bytesWritten))
                        Metric(label:"耐久度已用",value:LensValue.wear.show(m))
                        Metric(label:"Swap 已用",value:diskSize(m.pulse.swap))
                        Metric(label:"换出速度",value:diskSize(m.pulse.swapOut,rate:true))
                    }
                    let wear=recent.reversed().map{$0.wear.map(Double.init)}
                    if wear.compactMap({$0}).count>1 {MiniPlot(data:wear,times:recent.reversed().map(\.id),maxGap:36*3600).frame(height:48)}
                    else {Note("累计两个日期的 SMART 样本后显示磨损趋势。Swap 换出与物理写入量的口径不同。")}
                }
                Card("每日明细","calendar") {
                    if recent.isEmpty {Note("等待内置硬盘的增量样本。")}
                    let peak=recent.map(\.written).max() ?? 0
                    ForEach(recent){d in
                        HStack(spacing:12) {
                            Text(wl(shortDay(d.id))).frame(width:68,alignment:.leading)
                            GeometryReader {g in
                                Capsule().fill(Color.lilac.opacity(0.1))
                                Capsule().fill(Color.lilac).frame(width:g.size.width*d.written/max(1,peak))
                            }.frame(height:7)
                            Text(wl("写入 "+diskSize(d.written))).frame(width:126,alignment:.trailing)
                            Text(wl("磨损 "+(d.wear.map{"\($0)%"} ?? "—"))).frame(width:88,alignment:.trailing)
                            Text(wl(wlDuration(d.diskSeconds))).foregroundStyle(Color.muted).frame(width:116,alignment:.trailing)
                        }.monospacedDigit()
                    }
                }
            }.padding(1)
        }
    }
}
