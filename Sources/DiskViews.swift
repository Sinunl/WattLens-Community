import SwiftUI
import AppKit

@MainActor final class DiskMonitor:ObservableObject {
    @Published private(set) var list=DiskInventory()
    @Published private(set) var refreshing=false
    @Published private(set) var selected=""
    @Published private(set) var stats:DiskCounters?
    @Published private(set) var points=[DiskRate]()
    var drive:DriveInfo? {list.drives.first{$0.id==selected}}
    var current:DiskRate? {points.last}
    private let scanner:DiskScanner
    init(scanner:DiskScanner = DiskScanner()) { self.scanner = scanner }
    private var pending=false
    private var repeatScan=false
    private var version=0
    private var nextScan=Date.distantPast

    func choose(_ id:String) {
        selected=id;version+=1;stats=nil;points=[]
        poll()
    }
    private func display(_ snapshot:DiskInventory) {
        let previous = drive
        list = snapshot
        if previous?.registryID == nil || previous?.registryID != drive?.registryID {
            choose(drive?.id ?? snapshot.drives.first?.id ?? "")
        } else { poll() }
    }
    func rescan(afterDeviceChange:Bool = false) {
        guard !refreshing else {
            if afterDeviceChange { repeatScan = true }
            return
        }
        refreshing = true
        Task {
            let fresh = await scanner.scan { [weak self] basic in
                guard let self, self.list.drives.isEmpty else {return}
                self.display(DiskInventory(drives:basic))
            }
            display(fresh)
            nextScan = Date().addingTimeInterval(60)
            refreshing = false
            if repeatScan {repeatScan=false;rescan()}
        }
    }
    func tick(visible:Bool) {
        if !refreshing && Date()>=nextScan {
            if visible || list.time.map({Date().timeIntervalSince($0)>=300}) ?? true {rescan()}
        }
        if visible {poll()}
    }
    private func poll(){
        guard let drive,!pending else {return}
        let key=version
        pending=true
        Task {
            let c=await Task.detached(priority:.utility){StorageReader.counters(drive)}.value
            pending=false
            guard key==version else {poll();return}
            if let now=c?.uptime,let last=stats?.uptime,now-last<0.2 {return}
            let rate=c?.rate(after:stats)
            let disappeared=stats != nil && c==nil
            if rate==nil {points=[]}
            if let rate {points.append(rate)}
            if points.count>90 {points.removeFirst(points.count-90)}
            stats=c
            if disappeared && !refreshing {rescan()}
        }
    }
}

struct DiskWorkspace:View {
    @ObservedObject var storage:DiskMonitor
    let clock:Date
    @ObservedObject var m:Monitor
    var body:some View {
        VStack(spacing:10){
            HStack(spacing:10){
                if !storage.list.drives.isEmpty {
                    Picker(wl("物理磁盘"),selection:Binding(get:{storage.selected},set:{storage.choose($0)})){
                        ForEach(storage.list.drives) { d in
                            Text(wl(d.model+"   ·   "+d.id)).tag(d.id)
                        }
                    }.frame(maxWidth:335)
                }
                Spacer()
                if storage.refreshing {
                    ProgressView().controlSize(.small)
                    Note(storage.drive == nil ? "正在检测" : "正在补充详情")
                } else if let date=storage.list.time {
                    Note("检测于 "+Dashboard.clock.string(from:date))
                }
                Button {storage.rescan()} label:{Label(wl("重新检测"),systemImage:"arrow.clockwise")}.disabled(storage.refreshing)
            }.frame(height:30)
            if let d=storage.drive {
                ScrollView {
                    VStack(spacing:12) {
                        if let notice=storage.list.message {Note(notice)}
                        overview(d)
                        if d.location==false {DriveLinkView(drive:d,m:m)}
                        HStack(alignment:.top,spacing:12) {
                            speed("实时读取","arrow.down.left",.blueInk,read:true)
                            speed("实时写入","arrow.up.right",.lilac,read:false)
                        }
                        DrivePanel(disk:d,summary:DriveDiagnosis(d,days:m.journal.days,settings:m.config.thresholds,now:clock))
                        health(d)
                        details(d)
                    }.padding(1)
                }.id(d.id)
            } else {
                MissingReadingView(title:storage.refreshing ? "正在读取硬盘信息":"暂未读到硬盘信息",systemImage:"internaldrive",
                    detail:storage.refreshing ? "正在获取物理磁盘列表，稍后补充容量与健康数据。":storage.list.message ?? "请重新检测。").panelStyle()
            }
        }
        .onAppear {storage.tick(visible:true)}

        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for:NSWorkspace.didWakeNotification)){_ in
            storage.choose(storage.selected)
            storage.rescan(afterDeviceChange:true)
        }
    }
    func overview(_ d:DriveInfo)->some View {
        VStack(alignment:.leading,spacing:13){
            HStack(spacing:13){
                Image(systemName:d.location==false ? "externaldrive.fill":"internaldrive.fill")
                    .font(.system(size:26)).foregroundStyle(Color.jade)
                    .frame(width:49,height:49).background(Color.jade.opacity(0.09),in:RoundedRectangle(cornerRadius:13))
                VStack(alignment:.leading,spacing:4){
                    Text(d.model).font(.system(size:20,weight:.semibold)).lineLimit(1).truncationMode(.middle)
                    Note([d.locationLabel+" "+d.media,diskSize(d.size),d.bus ?? "接口未知",d.id].joined(separator:"   ·   "))
                }
                Spacer()
                let color:Color = !d.alerts.isEmpty ? .orangeInk : (d.smart != nil || d.status?.lowercased()=="verified" ? .jade:.muted)
                Pill(text:d.headline,tint:color)
            }
            if !d.alerts.isEmpty {
                Label(wl(d.alerts.joined(separator:" · ")),systemImage:"exclamationmark.triangle").foregroundStyle(Color.orangeInk).fixedSize(horizontal:false,vertical:true)
            }
            if let p=d.pools.first {
                VStack(spacing:8) {
                    HStack {
                        Text(wl("APFS "+p.id+(p.shared ? " · 跨盘共享":"")+"   ·   已用 "+diskSize(p.used)))
                        Spacer()
                        Text(wl("可用 "+diskSize(p.free)+"  /  "+diskSize(p.size))).fontWeight(.medium)
                    }.font(.system(size:12.5)).monospacedDigit()
                    LevelBar(fraction:p.used/p.size, tint:.jade, track:Color.muted.opacity(0.12))
                        .frame(height:8).accessibilityLabel(wl("已用 "+decimal(100*p.used/p.size)+"%"))
                }
            } else {Note(storage.refreshing ? "正在读取 APFS 空间…" : "没有可读取的 APFS 容器空间，物理容量见上方。")}
        }.padding(18).panelStyle()
    }
    func speed(_ title:String,_ icon:String,_ color:Color,read:Bool)->some View {
        let data=storage.points.map{read ? $0.read:$0.write}
        let latest=read ? storage.current?.read:storage.current?.write
        let total=read ? storage.stats?.read:storage.stats?.written
        return VStack(alignment:.leading,spacing:8){
            HStack {
                Label(wl(title),systemImage:icon).font(.system(size:13,weight:.semibold)).foregroundStyle(color)
                Spacer()
                Note("每 2 秒")
            }
            HStack(spacing:10){
                Text(wl(diskSize(latest,rate:true))).font(.system(size:23,weight:.semibold,design:.rounded).monospacedDigit())
                    .lineLimit(1).minimumScaleFactor(0.75).frame(maxWidth:.infinity,alignment:.leading)
                MiniPlot(data:data,mode:.magnitude).frame(maxWidth:.infinity).frame(height:33)
            }
            if let total {
                Note("驱动累计 "+diskSize(Double(total))+"   ·   "+(data.isEmpty ? "等待下一次采样":"图中峰值 "+diskSize(data.max(),rate:true)))
            } else {Note("此磁盘暂未报告读写计数。")}
        }.padding(16).frame(maxWidth:.infinity).panelStyle()
    }
    func number(_ n:UInt64?)->String {n.map{String($0)} ?? "—"}
    func health(_ d:DriveInfo)->some View {
        Card(d.smart == nil ? "磁盘健康":"NVMe 健康记录","heart.text.square"){
            if let h=d.smart {
                HStack(spacing:10){
                    Metric(label:"耐久度已用 · 估算",value:"\(h.percentageUsed)%",color:h.percentageUsed>=100 ? .orangeInk:.ink)
                    Metric(label:"累计读取",value:diskSize(h.bytesRead),color:.blueInk)
                    Metric(label:"累计写入",value:diskSize(h.bytesWritten),color:.lilac)
                    Metric(label:"综合温度",value:h.temperatureC.map{decimal($0)+" °C"} ?? "—")
                }
                Divider()
                HStack(spacing:10) {
                    Metric(label:"通电时间",value:h.hours.map{"\($0) 小时"} ?? "—")
                    Metric(label:"通电次数",value:number(h.cycles))
                    Metric(label:"非正常关机次数",value:number(h.unsafeShutdowns))
                    Metric(label:"介质错误",value:number(h.mediaErrors),color:(h.mediaErrors ?? 0)>0 ? .orangeInk:.ink)
                }
                Note("耐久度由厂商估算，可超过 100%。累计读写为主机与控制器之间的数据量。综合温度和「温度」页闪存测点可能不同。")
            } else {
                FactsView([Fact("系统 SMART",d.statusLabel)])
                Note(storage.refreshing ? "正在读取健康记录…" : "未读到 NVMe 健康日志。部分硬盘或转接盒不提供这些数据，无法据此判断磨损程度。")
            }
        }
    }
    @ViewBuilder func details(_ d:DriveInfo)->some View {
        HStack(alignment:.top,spacing:12) {
            Card("设备信息","info.circle") {
                FactsView([Fact("系统 SMART",d.statusLabel),Fact("固件版本",d.firmware ?? "未报告"),
                           Fact("逻辑块大小",d.blockSize.map{"\($0) B"} ?? "未报告"),
                           Fact("驱动读 / 写错误",number(storage.stats?.readErrors)+" / "+number(storage.stats?.writeErrors))])
                Note("驱动累计值会随驱动重载或系统重启重置。")
            }
            if let h=d.smart {
                Card("控制器记录","cpu"){
                    FactsView([Fact("剩余备用空间",h.spare.map{"\($0)%"} ?? "—"),
                               Fact("备用空间阈值",h.threshold.map{"\($0)%"} ?? "—"),
                               Fact("错误日志条目",number(h.errors)),Fact("关键警告",String(format:"0x%02X",h.warning))])
                    Note("备用空间供控制器管理闪存，与文件可用空间独立。")
                }
            }
        }
        if !d.pools.isEmpty {
            Card("APFS 容器","square.stack.3d.up"){
                FactsView(d.pools.map{Fact($0.id+($0.shared ? " · 跨盘共享":""),"已用 "+diskSize($0.used)+"   ·   可用 "+diskSize($0.free)+"   ·   共 "+diskSize($0.size))})
                Note("概览显示最大的 APFS 容器。同一容器中的宗卷共享空间，系统可清理的缓存未计入这里的可用空间。")
            }
        }
        if !d.partitions.isEmpty {Card("物理分区","rectangle.split.3x1"){FactsView(d.partitions)}}
    }
}
