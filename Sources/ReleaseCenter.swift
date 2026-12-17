import AppKit
import SwiftUI
import UniformTypeIdentifiers
#if WL_UPDATES
import Sparkle
#endif

@MainActor final class Updates {
    static let shared=Updates()
    #if WL_UPDATES
    private var controller:SPUStandardUpdaterController?
    var available:Bool {controller != nil}
    func start() {
        guard controller==nil,Edition.validUpdateSource(Edition.info) else {return}
        let updates=SPUStandardUpdaterController(startingUpdater:false,updaterDelegate:nil,userDriverDelegate:nil)
        do {try updates.updater.start();controller=updates}
        catch {NSLog("WattLens could not start the signed updater.")}
    }
    var automatic:Bool {
        get {controller?.updater.automaticallyChecksForUpdates ?? false}
        set {controller?.updater.automaticallyChecksForUpdates=newValue}
    }
    func check(){controller?.checkForUpdates(nil)}
    #else
    let available=false
    var automatic=false
    func start(){}
    func check(){}
    #endif
}

struct ReleaseCenter:View {
    @ObservedObject var m:Monitor
    @ObservedObject var storage:DiskMonitor
    @State private var alert:String?
    @State private var automatic=false
    private var coverage:HardwareCoverage {
        HardwareCoverage(m.stale ? nil:m.latest,drives:storage.list.drives,hardware:m.hardware)
    }
    private func export() {
        guard let data=coverage.json else {return}
        let panel=NSSavePanel()
        panel.allowedContentTypes=[.json]
        panel.nameFieldStringValue="WattLens-Compatibility.json"
        if panel.runModal() == .OK,let url=panel.url {
            do {try data.write(to:url,options:.atomic);alert="兼容性摘要已保存，仅保存在本机。"}
            catch {alert="无法保存文件。"}
        }
    }
    var body:some View {
        VStack(spacing:0) {
            HStack {
                Image(systemName:"waveform.path.ecg").font(.title2).foregroundStyle(Color.jade)
                Text(Edition.title+"  "+Edition.version).font(.title3.bold())
                Spacer()
                Button(wl("完成")){m.showRelease=false}.keyboardShortcut(.defaultAction)
            }.padding(18).background(Color.panel)
            Divider()
            ScrollView {
                VStack(alignment:.leading,spacing:10){
                    Card("版本与更新","arrow.triangle.2.circlepath"){
                        Note("社区版独立保存设置与历史。")
                        if Updates.shared.available {
                            HStack {
                                Toggle(wl("自动检查更新"),isOn:$automatic).toggleStyle(.switch)
                                    .onChange(of:automatic){v in Updates.shared.automatic=v}
                                Spacer()
                                Button(wl("检查更新…")) {Updates.shared.check()}
                            }
                        } else {Note("此构建未接入更新源。可用本地安装包手动升级。")}
                    }
                    Card("兼容性与反馈","macwindow"){
                        let report=coverage
                        Text("macOS \(report.macOS)   ·   \(report.family)   ·   "+wl(report.form=="desktop" ? "台式机":report.form=="laptop" ? "笔记本":"机型未确认"))
                            .fontWeight(.semibold)
                        LazyVGrid(columns:[GridItem(.adaptive(minimum:115),alignment:.leading)],alignment:.leading,spacing:9) {
                            ForEach(flags(report),id:\.0) {label,ok in
                                Label(wl(label),systemImage:ok ? "checkmark.circle.fill":"minus.circle")
                                    .foregroundStyle(ok ? Color.jade:.muted).font(.callout)
                                    .accessibilityValue(wl(ok ? "已读取":"未报告"))
                            }
                        }
                        Note("勾号表示本次读到了数据。摘要只包含上列可用性、应用版本、芯片代际、设备类别和系统大版本。文件保存在本机，由你决定是否分享。")
                        HStack {
                            Button(wl("保存兼容性摘要…")){export()}
                            if let alert {Text(wl(alert)).font(.callout).foregroundStyle(Color.orangeInk)}
                        }
                    }
                    Card("开源许可","doc.text") {
                        Note("WattLens 社区版采用 Apache 2.0 许可。第三方代码和数据保留各自的许可。")
                        Button(wl("查看许可文件…")) {
                            guard let folder=WLStrings.application.resourceURL?.appendingPathComponent("Licenses"),
                                  NSWorkspace.shared.open(folder) else {alert="无法打开许可目录。";return}
                        }
                    }
                }.padding(12)
            }
        }.frame(width:666,height:604).background(Color.page).foregroundStyle(Color.ink)
        .onAppear {automatic=Updates.shared.automatic}
    }
    private func flags(_ r:HardwareCoverage)->[(String,Bool)] {
        [("电池",r.battery),("电池净功率",r.netPower),("温度",r.thermal),("风扇转速",r.fans),
         ("内置盘",r.drive),("SMART",r.smart),("接口",r.ports)]
    }
}
