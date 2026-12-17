import SwiftUI
import AppKit

// Commands are keyed by the destination and tab. A translated label must
// never select a different page or mutate stored hardware identities.
struct PageCommand:Identifiable {
    let page:SectionID
    let tab:Int
    let title:String
    let aliases:String
    var id:String {page.rawValue+"."+String(tab)}
    var group:String {
        let hub=wl(page.hub.rawValue),leaf=wl(page.rawValue)
        if hub==wl(title) && hub==leaf {return "WattLens"}
        return hub==leaf ? hub:hub+"  /  "+leaf
    }
    private init(_ page:SectionID,_ tab:Int,_ title:String,_ aliases:String) {
        self.page=page;self.tab=tab;self.title=title;self.aliases=aliases
    }
    static let catalog:[Self]=[
        .init(.overview,0,"总览","dashboard 监测"),
        .init(.home,0,"功率走势","功耗 充放电 实时 输入 power usage battery load watts"),
        .init(.battery,0,"电池健康","充电诊断 慢充 循环 diagnosis health charging capacity cycles"),
        .init(.battery,1,"睡眠耗电","待机 overnight sleep drain"),
        .init(.battery,2,"充电报告","charge report"),
        .init(.battery,3,"供电对比","充电器对比 线缆对比 重测 charger compare a/b retest"),
        .init(.battery,4,"充电器档案","brick charger adapter"),
        .init(.performance,0,"应用排行","耗电 进程 cpu apps process processes energy"),
        .init(.performance,1,"功耗与频率","cpu gpu clocks frequency"),
        .init(.performance,2,"内存","swap ram memory"),
        .init(.heat,0,"温度","风扇 温控 cpu gpu fan rpm temperature sensors"),
        .init(.disks,0,"硬盘信息","磁盘 空间 健康 硬盘诊断 nvme smart ssd drive disk storage health"),
        .init(.disks,1,"写入与磨损","寿命 耐久 ssd wear tbw writes"),
        .init(.disks,2,"应用写入","读写 ssd disk apps"),
        .init(.disks,3,"外置盘记录","移动硬盘 usb external drives"),
        .init(.network,0,"应用流量","下载 上传 网速 network bandwidth download upload"),
        .init(.network,1,"每日用量","traffic data usage"),
        .init(.network,2,"网络测速","speed test"),
        .init(.ports,0,"功率监控","magsafe usb-c power"),
        .init(.ports,1,"设备与引脚","拓扑 usb thunderbolt pins devices"),
        .init(.ports,2,"控制器状态","controller"),
        .init(.ports,3,"PD 事件","usb pd events"),
        .init(.negotiate,0,"供电协商","档位 usb pd contract"),
        .init(.display,0,"显示器","hdmi monitor screen"),
        .init(.cables,0,"深度检测","线缆 认证 原装 magsafe authentication cable"),
        .init(.cables,1,"线缆档案","cable history"),
        .init(.records,0,"充放电记录","sessions charge history"),
        .init(.records,1,"事件与提醒","alerts events"),
        .init(.records,2,"硬件周报","report weekly"),
        .init(.records,3,"长期趋势","trends")
    ]
    static func search(_ query:String,desktop:Bool)->[Self] {
        let words=query.lowercased().split(whereSeparator:{$0.isWhitespace})
        return catalog.filter { c in
            if desktop && c.page == .battery {return false}
            if words.isEmpty {return true}
            let keys=[c.title,c.page.rawValue,c.page.hub.rawValue]
            let text=(keys+keys.map{WLStrings.table[$0] ?? ""}+[c.aliases]).joined(separator:" ").lowercased()
            return words.allSatisfy{text.contains($0)}
        }
    }
    @MainActor func open(_ m:Monitor) {
        m.finderVisible=false
        switch page {
        case .battery:m.batteryTab=tab
        case .performance:m.performanceTab=tab
        case .disks:m.diskTab=tab
        case .network:m.netTab=tab
        case .ports:m.detailTab=tab
        case .cables:m.cableTab=tab
        case .records:m.recordTab=tab
        default:break
        }
        m.navigate(to:page)
    }
}

private struct JumpField:NSViewRepresentable {
    @Binding var value:String
    var move:(Int)->Void
    var submit:()->Void
    var close:()->Void
    final class Delegate:NSObject,NSTextFieldDelegate {
        var parent:JumpField
        init(_ parent:JumpField){self.parent=parent}
        func controlTextDidChange(_ note:Notification) {
            if let field=note.object as? NSTextField {parent.value=field.stringValue}
        }
        func control(_ control:NSControl,textView:NSTextView,doCommandBy selector:Selector)->Bool {
            guard !textView.hasMarkedText() else {return false}
            switch selector {
            case #selector(NSResponder.moveUp(_:)):parent.move(-1)
            case #selector(NSResponder.moveDown(_:)):parent.move(1)
            case #selector(NSResponder.insertNewline(_:)):parent.submit()
            case #selector(NSResponder.cancelOperation(_:)):parent.close()
            default:return false
            }
            return true
        }
    }
    func makeCoordinator()->Delegate {Delegate(self)}
    func makeNSView(context:Context)->NSTextField {
        let f=NSTextField()
        f.drawsBackground=false;f.isBordered=false;f.focusRingType = .none
        f.font = .systemFont(ofSize:16);f.delegate=context.coordinator
        f.placeholderString=wl("搜索功能、指标或页面")
        f.setAccessibilityLabel(wl("快速跳转"))
        DispatchQueue.main.async { [weak f] in if let f {f.window?.makeFirstResponder(f)} }
        return f
    }
    func updateNSView(_ nsView:NSTextField,context:Context) {
        context.coordinator.parent=self
        if nsView.stringValue != value && nsView.currentEditor()==nil {nsView.stringValue=value}
    }
}

struct PageFinder:View {
    @ObservedObject var m:Monitor
    @State private var query=""
    @State private var index=0
    var body:some View {
        let items=PageCommand.search(query,desktop:m.systemOnly)
        VStack(spacing:0) {
            HStack(spacing:12) {
                Image(systemName:"magnifyingglass").foregroundStyle(Color.jade)
                JumpField(value:$query,move:{delta in
                    if !items.isEmpty {index=(index+delta+items.count)%items.count}
                },submit:{if items.indices.contains(index) {items[index].open(m)}},close:{m.finderVisible=false})
                .onChange(of:query){_ in index=0}
                Button("Esc"){m.finderVisible=false}.controlSize(.small)
            }.padding(17)
            Divider()
            if items.isEmpty {
                VStack(spacing:12) {
                    Image(systemName:"magnifyingglass").font(.title)
                    Text(wl("没有符合条件的功能")).font(.headline)
                    Text(wl("试试“温度”、“SSD”或“睡眠”")).font(.callout)
                }.foregroundStyle(Color.muted).frame(maxWidth:.infinity,maxHeight:.infinity)
            } else {
                ScrollViewReader { scroll in
                    ScrollView {
                        VStack(spacing:3) {
                            ForEach(Array(items.enumerated()),id:\.element.id) { i,item in
                                Button {item.open(m)} label:{
                                    HStack(spacing:10) {
                                        Image(systemName:item.page.icon).frame(width:22).foregroundStyle(Color.jade)
                                        Text(wl(item.title)).fontWeight(.medium)
                                        Spacer()
                                        Text(item.group).font(.caption).foregroundStyle(Color.muted)
                                        Image(systemName:"return").font(.caption).opacity(i==index ? 1:0).frame(width:14)
                                    }.padding(.horizontal,12).frame(height:36).contentShape(Rectangle())
                                        .background(i==index ? Color.jade.opacity(0.11):Color.clear,in:RoundedRectangle(cornerRadius:7))
                                }.buttonStyle(.plain).id(item.id).accessibilityAddTraits(i==index ? .isSelected:[])
                            }
                        }.padding(9)
                    }.onChange(of:index){i in if items.indices.contains(i){scroll.scrollTo(items[i].id)}}
                     .onChange(of:query){_ in if let first=items.first {scroll.scrollTo(first.id,anchor:.top)}}
                }
            }
            Divider()
            HStack {
                Text(wl("快速跳转")).fontWeight(.medium)
                Spacer()
                Text(wl("↑ ↓ 选择     ↩ 打开     Esc 关闭"))
            }.font(.caption).foregroundStyle(Color.muted).padding(13)
        }.frame(width:482,height:405).foregroundStyle(Color.ink).background(Color.panel)
    }
}
