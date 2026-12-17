import SwiftUI
import UniformTypeIdentifiers

struct ReportMenu:View {
    @ObservedObject var m:Monitor
    let title:String
    let generate:()->ShareReport
    var body:some View {
        Menu {
            Button(wl("Markdown 文档")){save(false)}
            Button(wl("JSON 数据")){save(true)}
        } label:{Label(wl(title),systemImage:"square.and.arrow.up")}.fixedSize()
         .help(wl("仅保存匿名指标到所选位置，不含设备名称、序列号或个人标注"))
    }
    private func save(_ json:Bool) {
        let report=generate()
        let panel=NSSavePanel()
        panel.title=wl("导出")+" "+wl(report.title)
        panel.message=wl("仅含读数、状态及报告内序号。不会导出自定义命名、卷名、进程、硬件唯一标识和原始描述。")
        panel.allowedContentTypes=[json ? .json:(UTType(filenameExtension:"md") ?? .plainText)]
        panel.nameFieldStringValue="WattLens-"+wl(report.title)+(json ? ".json":".md")
        guard panel.runModal() == .OK,let url=panel.url else {return}
        do {try report.render(json:json).write(to:url,options:.atomic);m.notice="已保存至 "+url.path}
        catch {m.notice="导出失败  "+error.localizedDescription}
    }
}

struct ProfilesView:View {
    @ObservedObject var m:Monitor
    var body:some View {
        let profiles=m.journal.chargers.rows
        Card("充电器档案","powerplug"){
            Note("按额定功率和声明的档位分组。相同规格可能属于不同充电器，切换供电模式也可能产生新分组。只统计运行期间的连续读数，不能确认品牌或原装身份。")
            if profiles.isEmpty {Note("接入充电器并等待读取功率或供电档位。")}
        }
        CompareSupplies(profiles:profiles)
        ForEach(profiles){p in
            Card((p.rated.map{"\($0) W"} ?? "功率未报告")+"   ·   "+String(p.id.prefix(6)).uppercased(),"bolt.circle"){
                HStack{
                    if p.id==m.journal.chargers.active {Pill(text:"当前供电",tint:.jade)}
                    Note("首次 "+wlDate(p.since)+"   ·   最近 "+wlDate(p.last))
                    Spacer()
                    Note("\(p.segments) 段   ·   \(p.cables.count) 种线缆特征")
                }
                HStack{
                    Metric(label:"有效输入时长",value:wlDuration(p.seconds))
                    Metric(label:"平均输入",value:wlW(p.mean))
                    Metric(label:"峰值输入",value:wlW(p.peak),color:.jade)
                    Metric(label:"累计输入",value:p.seconds>0 ? decimal(p.incomingWh,places:2)+" Wh":"—")
                }
                if !p.options.isEmpty {Note(p.options.map(\.label).joined(separator:"    /    "))}
                Note("电池最高温度 "+(p.peakTemp.map{decimal($0)+" °C"} ?? "—")+"    接口异常计数增量 \(p.faults)")
            }
        }
    }
}
