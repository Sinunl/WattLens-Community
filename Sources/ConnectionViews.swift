import SwiftUI

struct TopologyView:View {
    @ObservedObject var m:Monitor
    let port:PortReport
    @ObservedObject var storage:DiskMonitor
    var body:some View {
        let nodes=port.topology ?? []
        Card("设备拓扑","point.3.connected.trianglepath.dotted"){
            HStack {
                Label(wl("Mac   ›   "+port.name),systemImage:"laptopcomputer").fontWeight(.semibold)
                Spacer()
                if let speed=port.speed {Pill(text:decimal(speed)+" Gb/s",tint:.blueInk)}
                Button(wl("协商详情")){m.page = .negotiate}
            }
            if nodes.isEmpty {Note(port.active ? "当前连接没有可归属的数据设备。":"尚未发现关联设备。")}
            ForEach(Array(nodes.enumerated()),id:\.offset){i,node in
                HStack(alignment:.center,spacing:8){
                    Image(systemName:node.depth>0 ? "arrow.turn.down.right":"circle.fill").font(.caption2).foregroundStyle(Color.jade)
                    Text(node.label).lineLimit(3).textSelection(.enabled)
                    Spacer()
                    if let gb=node.gbps {Text(wl(decimal(gb,places:gb<1 ? 3:1)+" Gb/s")).monospacedDigit().foregroundStyle(Color.muted)}
                }.padding(.leading,CGFloat(min(7,node.depth)+1)*15)
                ForEach(storage.list.drives.filter{d in
                    guard let match=DriveLink.resolve(d,in:m.hardware.ports) else {return false}
                    return match.port.id==port.id && match.node.registry==node.registry
                }){d in
                    Button {storage.choose(d.id);m.diskTab=0;m.page = .disks} label:{
                        Label(d.model+"  ·  "+diskSize(d.size)+"    "+wl("查看硬盘"),systemImage:"externaldrive")
                    }.buttonStyle(.link).padding(.leading,CGFloat(min(7,node.depth)+2)*15)
                }
            }
            if !nodes.isEmpty {Note("层级来自系统报告的设备树。链路速率为协议值，实际文件吞吐量取决于介质和上游链路。")}
        }
    }
}
struct DriveLinkView:View {
    let drive:DriveInfo
    @ObservedObject var m:Monitor
    var body:some View {
        Card("外置盘链路","cable.connector"){
            if let link=DriveLink.resolve(drive,in:m.hardware.ports) {
                HStack{
                    Metric(label:"物理接口",value:link.port.name,color:.jade)
                    Metric(label:"设备链路",value:link.node.gbps.map{decimal($0,places:$0<1 ? 3:1)+" Gb/s"} ?? "—")
                    Metric(label:"理论换算 · 未扣除开销",value:link.theoreticalMB.map{decimal($0)+" MB/s"} ?? "—")
                    Button(wl("设备拓扑")){m.choosePort(link.port.id);m.detailTab=1;m.page = .ports}
                }
                Note(link.note)
            } else {
                Note("没有找到唯一对应的 USB 设备。桥接器、雷雳直连或多级扩展坞可能不提供映射，暂不推定接口和速率。")
            }
        }
    }
}
struct ExternalHistory:View {
    @ObservedObject var m:Monitor
    var body:some View {
        let rows=m.journal.externals.rows
        ScrollView {
            LazyVStack(spacing:12){
                Card("外置盘记录","externaldrive"){
                    HStack{
                        Metric(label:"监测段",value:"\(rows.count) 段")
                        Metric(label:"累计读取",value:rows.contains{$0.seconds>0} ? diskSize(rows.reduce(0){$0+$1.bytesRead}):"—")
                        Metric(label:"累计写入",value:rows.contains{$0.seconds>0} ? diskSize(rows.reduce(0){$0+$1.bytesWritten}):"—")
                    }
                    Note("每 10 秒读取外置物理盘计数，跳过休眠、重置和中断。按本次连接记录，重启后另起一段。仅显示最近 500 段及当前连接。")
                    if rows.isEmpty {Note("尚无支持读写计数的外置盘。")}
                }
                ForEach(rows){s in
                    Card(s.bus+"  ·  "+diskSize(s.capacity)+"  ·  "+wlDate(s.start),"clock"){
                        HStack{
                            Metric(label:"有效时长",value:wlDuration(s.seconds))
                            Metric(label:"读取",value:s.seconds>0 ? diskSize(s.bytesRead):"—")
                            Metric(label:"写入",value:s.seconds>0 ? diskSize(s.bytesWritten):"—")
                            Metric(label:"峰值温度",value:s.peakTemp.map{decimal($0)+" °C"} ?? "—")
                        }
                        if s.seconds>0 {Note("峰值读取 "+diskSize(s.peakRead,rate:true)+"    峰值写入 "+diskSize(s.peakWrite,rate:true))}
                        Note((s.port ?? "接口未确认")+"    "+(s.linkGbps.map{decimal($0,places:3)+" Gb/s"} ?? "速率未报告")+"    最近采样 "+wlDate(s.end))
                    }
                }
            }.padding(1)
        }
    }
}
