import SwiftUI
import AppKit
import UniformTypeIdentifiers
import UserNotifications
import ServiceManagement

enum NavigationHub: String, CaseIterable {
    case overview = "总览", energy = "电力", hardware = "硬件", connections = "接口", records = "历史"

    var pages: [SectionID] {
        switch self {
        case .overview: return [.overview]
        case .energy: return [.home,.battery]
        case .hardware: return [.performance,.heat,.disks,.network]
        case .connections: return [.ports,.negotiate,.display,.cables]
        case .records: return [.records]
        }
    }
}

enum SectionID: String,CaseIterable {
    case overview="总览", battery="电池", performance="性能", network="网络"
    static let menu:[SectionID]=[.overview,.home,.battery,.performance,.heat,.disks,.network,.ports,.records]
    var hub: NavigationHub {
        switch self {
        case .overview: return .overview
        case .home,.battery: return .energy
        case .performance,.heat,.disks,.network: return .hardware
        case .ports,.negotiate,.display,.cables: return .connections
        case .records: return .records
        }
    }
    var tabTitle: String {
        switch self {
        case .ports: return "接口状态"
        case .negotiate: return "供电协商"
        case .cables: return "线缆检测"
        default: return rawValue
        }
    }
    case home="电源", heat="温度", disks="硬盘", ports="接口", negotiate="协商", display="显示器", cables="线缆", records="历史"
    var icon:String {
        switch self {
        case .overview:return "square.grid.2x2"
        case .battery:return "battery.75"
        case .performance:return "cpu"
        case .network:return "network"
        case .home:return "waveform.path.ecg"
        case .heat:return "thermometer.medium"
        case .disks:return "internaldrive"
        case .ports:return "cable.connector"
        case .negotiate:return "arrow.left.arrow.right"
        case .display:return "display"
        case .cables:return "point.3.connected.trianglepath.dotted"
        case .records:return "clock.arrow.circlepath"
        }
    }
}
struct WattPoint {
    let date:Date
    let meter:Meter?
}
// The clock and the actual sensor reads share a serial queue. UI work can
// delay a repaint, but it cannot postpone the next battery timestamp.
private final class TelemetryClock {
    private let queue=DispatchQueue(label:"local.wattlens.live",qos:.userInitiated)
    private var timer:DispatchSourceTimer?
    private var sample:(()->Void)?
    func start(_ delivery:@escaping @MainActor (Reading?)->Void) {
        let action:()->Void = {
            let value=autoreleasepool {Sensor.sample()}
            DispatchQueue.main.async {delivery(value)}
        }
        sample=action
        let source=DispatchSource.makeTimerSource(queue:queue)
        source.schedule(deadline:.now(), repeating:.seconds(2), leeway:.milliseconds(10))
        source.setEventHandler(handler:action)
        timer=source
        source.resume()
    }
    func refresh(){if let sample {queue.async {sample()}}}
    func stop(){timer?.cancel();timer=nil;sample=nil}
    deinit {timer?.cancel()}
}

// This only limits costly connector enumeration, never the 2 s telemetry clock.
enum PortCadence {
    static func due(last:TimeInterval,now:TimeInterval,foreground:Bool,forced:Bool)->Bool {
        foreground || forced || now-last>=5.5
    }
}

@MainActor
final class Monitor: ObservableObject {
    private(set) var fanReported=false
    private(set) var systemInputReported=false
    @Published private(set) var latest: Reading?
    private(set) var history = History()
    private(set) var archive=Archive()
    let engine=PortEngine()
    let storage=DiskMonitor()
    @Published private(set) var clock = Date()
    @Published private(set) var loading = true
    @Published private(set) var hardware=HardwareReport()
    lazy var journal=Journal(archive)
    let network=NetworkTools()
    private let sampler=LiveSampler()
    @Published private(set) var pulse=Pulse()
    private(set) var trend=[Pulse]()
    private(set) var workloads=[Workload]()
    private(set) var writes=[String:Double]()
    private(set) var energy=[String:Double]()
    private var labels=[Int32:String]()
    private var writeDay=Calendar.current.startOfDay(for:Date())
    // Menu commands, shortcuts and deep links all update the same leaf.
    private var lastPage = [NavigationHub:SectionID]()
    @Published var page=SectionID.overview {
        didSet { lastPage[page.hub] = page }
    }
    var visiblePage:SectionID { systemOnly && page == .battery ? .home : page }
    func open(_ hub:NavigationHub) { navigate(to:lastPage[hub] ?? hub.pages[0]) }
    func navigate(to destination:SectionID) {
        let target:SectionID = systemOnly && destination == .battery ? .home : destination
        if page != target {page=target}
    }
    @Published var powerRange=60
    @Published var heatRange=60
    @Published var heatZone="performance"
    @Published var recordDays=1
    @Published var activePortsOnly=false
    @Published var batteryTab=0
    @Published var recordTab=0
    @Published var netTab=0
    @Published var performanceTab=0
    @Published var diskTab=0
    @Published var quickTab=0
    @Published var showRelease=false
    @Published var finderVisible=false
    @Published var showCheckup=false
    @Published var optionsVisible=false
    @Published var optionsTab=0
    @Published var config=LensConfig() {didSet{
        journal.thresholds=config.thresholds
        if running && !isTest,let data=try? JSONEncoder().encode(config) {
            UserDefaults.standard.set(data,forKey:"lensConfig3")
        }
        didRead?()
    }}
    @Published var login=false
    @Published var loginInfo:String?
    @Published var loginBusy=false
    var internalDrive:DriveInfo? {storage.list.drives.first{$0.location==true && $0.ssd==true} ?? storage.list.drives.first{$0.location==true}}
    var inputPort:PortReport? {hardware.ports.first{$0.active && $0.inputRail}}
    var cableLabel:String? {
        guard let p=inputPort else {return nil}
        return archive.cables.first{$0.id==p.cableKey}?.name ?? [p.name,p.cableName].compactMap{$0}.joined(separator:" · ")
    }
    func toggleLogin(_ enable:Bool) {
        guard !isTest,!loginBusy else {return}
        loginBusy=true
        Task {
            defer {loginBusy=false}
            do {
                if enable {try SMAppService.mainApp.register()} else {try await SMAppService.mainApp.unregister()}
                syncLogin()
            } catch {syncLogin();if loginInfo==nil {loginInfo=error.localizedDescription}}
        }
    }
    func syncLogin(){
        let status=SMAppService.mainApp.status
        login=status == .enabled
        loginInfo=status == .requiresApproval ? "需要在系统设置的登录项中允许 WattLens。":nil
    }
    func dock(_ hide:Bool) {
        guard !isTest else {return}
        if NSApp.setActivationPolicy(hide ? .accessory:.regular) {config.hideDock=hide}
        else {notice="暂时无法切换 Dock 图标。"}
    }
    func trialPort(at now:Date)->PortReport? {
        guard hardware.error==nil, (0...7).contains(now.timeIntervalSince(hardware.time)),
              supplySince.map({hardware.time >= $0}) ?? true else {return nil}
        return inputPort
    }
    func beginTrial(_ title:String) {
        guard let r=latest,!stale else {return}
        let name=title.trimmingCharacters(in:.whitespacesAndNewlines)
        let port=trialPort(at:Date())
        if port==nil {requestPortRefresh()}
        journal.beginTest(r,port,label:name.isEmpty ? (port==nil ? nil:cableLabel):String(name.prefix(60)))
        objectWillChange.send()
    }
    func stopTrial(){journal.end(true,"手动结束");objectWillChange.send()}
    var systemOnly:Bool {latest?.systemOnly ?? (latest==nil && MacForm.current == .desktop)}
    @Published private(set) var dashboardCovered=true
    func coverDashboard(_ covered:Bool) {
        if covered != dashboardCovered {dashboardCovered=covered}
    }
    var windowVisible:Bool {NSApp.windows.contains{$0.title=="WattLens" && $0.isVisible && !$0.isMiniaturized}}
    private var externalPending=false
    private func externalTick(){
        guard !externalPending, !storage.refreshing else {return}
        let drives=storage.list.drives.filter{$0.location==false}
        let stamp=storage.list.time
        let token=generation
        if drives.isEmpty {
            if stamp != nil && storage.list.message==nil {journal.externals.update([],[],ports:[],at:Date(),db:archive)}
            return
        }
        externalPending=true
        Task { @MainActor [weak self] in
            let stats=await Task.detached(priority:.utility){drives.compactMap{StorageReader.counters($0)}}.value
            guard let self else {return}
            self.externalPending=false
            guard self.running,self.generation==token,self.storage.list.time==stamp else {return}
            self.journal.externals.update(drives,stats,ports:self.hardware.ports,at:Date(),db:self.archive)
        }
    }
    func collect(){
        storage.tick(visible:page == .disks && windowVisible)
        if ticks%5==1 {externalTick()}
        let detailed=(windowVisible && !dashboardCovered && [.performance,.overview,.network,.disks].contains(page)) ||
            visibleBar.contains(LensValue.cpuW.rawValue) ||
            (widgetKind>0 && config.customDesktop && layout(0).slots.contains(.cpuW)) ||
            NSApp.windows.contains{$0 is QuickPanel && $0.isVisible}
        let epoch=generation
        sampler.tick(drive:internalDrive,detailed:detailed){ [weak self] result in
            guard let self,self.running,self.generation==epoch else {return}
            let x=result.point
            if result.scannedProcesses {self.workloads=result.rows;self.labels=result.labels}
            let day=Calendar.current.startOfDay(for:x.time)
            if self.writeDay != day {self.writeDay=day;self.writes=[:];self.energy=[:]}
            for row in result.rows {
                if let w=row.writes,w>0 {self.writes[row.id,default:0]+=w*result.processInterval}
                if let e=row.watts,e>0 {self.energy[row.id,default:0]+=e*result.processInterval/3600}
            }
            if let last=self.trend.last {
                let interval=x.time.timeIntervalSince(last.time)
                if interval<0 || interval>7 {self.trend=[]}
                else if interval<0.2 {return}
            }
            self.trend.append(x)
            if self.trend.count>300 {self.trend.removeFirst(self.trend.count-300)}
            self.journal.live(x,heat:self.latest?.thermalPressure ?? Hardware.pressure,health:self.internalDrive?.smart,status:self.internalDrive?.status,diskKey:self.internalDrive?.healthKey)
            if self.page == .network && NSApp.windows.contains(where:{$0.title=="WattLens" && $0.isVisible && !$0.isMiniaturized}) {
                self.network.poll(result.labels)
            }
            self.pulse=x;self.didRead?()
        }
    }
    @Published var selected=""
    @Published var detailTab=0
    @Published var cableTab=0
    private(set) var inspections=[String:CableInspection]()
    var inspectedPort:PortReport? { port }
    func choosePort(_ id:String) {
        if activePortsOnly && !hardware.ports.contains(where:{$0.id==id && $0.active}) {
            activePortsOnly=false
        }
        selected=id
    }
    func restartInspection(_ p:PortReport) {
        objectWillChange.send()
        inspections[p.id]=CableInspection()
        choosePort(p.id)
        telemetry.refresh()
    }

    func observeCC() async {
        guard running,page == .cables,cableTab==0,
              NSApp.windows.contains(where:{$0.title=="WattLens" && $0.isVisible && !$0.isMiniaturized}) else {return}
        let at=Date()
        let levels=await Task.detached(priority:.utility){Sensor.ccLevels().states}.value
        guard running,!Task.isCancelled else {return}
        for p in hardware.ports {
            guard let signal=levels[p.id],let old=inspections[p.id],old.signal != signal else {continue}
            objectWillChange.send()
            if let msg=inspections[p.id]?.observe(signal,at:at) {
                archive.log(p.name+" · "+msg,at:at)
            }
        }
    }
    @Published var editor:PortReport?
    @Published var widgetKind=0
    @Published var alerts=false
    @Published var notice:String?
    private(set) var portHistory=[String:[WattPoint]]()
    private var portPending=false
    private var lastPortRead:TimeInterval = -.infinity
    private var forcePortRead=true
    private var consumedPortFrame:Date?
    private(set) var supplySince:Date?
    private var running = false
    private let telemetry=TelemetryClock()
    private var activity:NSObjectProtocol?
    private var generation=0
    private var ticks=0
    var didChangeLanguage: (() -> Void)?
    @Published var language=WLStrings.initial {
        didSet {
            guard oldValue != language else {return}
            WLStrings.select(language,persist:!isTest)
            engine.applyLanguage()
            didChangeLanguage?()
            didRead?()
        }
    }
    var didRead: (() -> Void)?
    var widgetChanged: ((Int)->Void)?
    var stale: Bool { latest.map { clock.timeIntervalSince($0.time) > $0.maxInterval } ?? false }
    var port:PortReport? {
        let ports = hardware.ports
        let id = hardware.portSelection(selected, activeOnly:activePortsOnly)
        if let p = ports.first(where:{$0.id==id}) {return p}
        if activePortsOnly {return nil}
        return inputPort ?? ports.first(where:{$0.active}) ?? ports.first
    }
    var presetStoreURL:URL? {
        FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask).first?.appendingPathComponent(Edition.dataFolder,isDirectory:true)
    }
    var isTest=false
    func start(folder:URL?=nil) {
        guard !running else {return}
        running=true;generation+=1;portPending=false
        isTest=folder != nil
        let home=folder ?? presetStoreURL
        if !isTest {
            if let data=UserDefaults.standard.data(forKey:"lensConfig3"),
               let settings=try? JSONDecoder().decode(LensConfig.self,from:data),settings.valid {config=settings}
            syncLogin()
            if config.hideDock {_=NSApp.setActivationPolicy(.accessory)}
            alerts=UserDefaults.standard.bool(forKey:"alerts")
            widgetKind=UserDefaults.standard.integer(forKey:"widgetKind")
            if widgetKind>0 {widgetChanged?(widgetKind)}
        }
        let epoch=generation
        Task { @MainActor [weak self] in
            let loaded=await Task.detached(priority:.userInitiated) {
                let history=History(),archive=Archive()
                archive.open(home,history:history)
                let journal=Journal(archive);journal.open(history)
                return (history,archive,journal)
            }.value
            guard let self,self.running,self.generation==epoch else {loaded.1.close();return}
            (self.history,self.archive,self.journal)=loaded
            self.journal.thresholds=self.config.thresholds
            self.beginSampling()
        }
    }
    private func beginSampling(){

        archive.onNotification={ [weak self] n in
            Task { @MainActor in self?.notify(n) }
        }
        storage.rescan()
        activity=ProcessInfo.processInfo.beginActivity(options:[.userInitiatedAllowingIdleSystemSleep],reason:"运行时每两秒采集电池遥测")
        telemetry.start { [weak self] value in
            guard let self, self.running else {return}
            let sourceChanged=self.latest?.external != value?.external ||
                self.latest?.adapter?.selected != value?.adapter?.selected ||
                self.latest?.adapter?.port != value?.adapter?.port ||
                self.latest?.adapter?.rated != value?.adapter?.rated
            if sourceChanged {self.forcePortRead=true;self.supplySince=value?.time}
            self.accept(value)
            self.collect()
            let fresh=self.stale ? nil:value
            if let fresh {
                let current=abs(self.clock.timeIntervalSince(self.hardware.time))<=7 && !sourceChanged && self.hardware.error==nil
                var port=current ? self.inputPort:nil
                if self.consumedPortFrame==self.hardware.time {port?.changedSource=false}
                else if current {self.consumedPortFrame=self.hardware.time}
                self.journal.record(fresh,port,label:port==nil ? nil:self.cableLabel)
            }
            if PortCadence.due(last:self.lastPortRead,now:ProcessInfo.processInfo.systemUptime,
                              foreground:!self.config.economicalPorts || (self.windowVisible && !self.dashboardCovered) || self.alerts || self.journal.test != nil,
                              forced:self.forcePortRead) {self.updatePorts(fresh)}
            self.ticks+=1
            if self.ticks%15==0 {self.flush()}
        }
        let nc=NSWorkspace.shared.notificationCenter
        nc.addObserver(self,selector:#selector(didWake),name:NSWorkspace.didWakeNotification,object:nil)
        nc.addObserver(self,selector:#selector(willSleep),name:NSWorkspace.willSleepNotification,object:nil)
        for name in [NSWorkspace.didMountNotification,NSWorkspace.didUnmountNotification] {
            nc.addObserver(self,selector:#selector(volumeChanged),name:name,object:nil)
        }
    }
    @objc func volumeChanged(){forcePortRead=true;storage.rescan(afterDeviceChange:true)}
    @objc func willSleep(){journal.sleep(latest,assertions:SleepClues.collect());archive.breakSession();archive.flush()}
    @objc func didWake(){supplySince=Date();forcePortRead=true;journal.wake(signal:SleepClues.wakeSignal());refresh()}
    @objc func flush(){journal.flush();archive.flush()}
    func stop() {
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        running=false;generation+=1;portPending=false;telemetry.stop();engine.stop();sampler.finish();network.stop();journal.close()
        archive.close()
        if let token=activity {ProcessInfo.processInfo.endActivity(token);activity=nil}
    }
    @objc func refresh() {forcePortRead=true;telemetry.refresh();if page == .disks {storage.rescan()}}
    func accept(_ value: Reading?) {
        clock=Date()
        if !fanReported && !FanInfo.all(value).isEmpty {fanReported=true}
        if value?.systemOnly==true && value?.displayedInput != nil {systemInputReported=true}
        latest=value
        if let value, !stale || value.livePower != nil {archive.record(value)}
        history.record(value,now:clock)
        if loading {loading=false};didRead?()
    }
    func requestPortRefresh() {
        if running && ProcessInfo.processInfo.systemUptime-lastPortRead>=1 {
            updatePorts(stale ? nil:latest)
        }
    }
    func updatePorts(_ value:Reading?) {
        guard !portPending else {return}
        portPending=true;forcePortRead=false;lastPortRead=ProcessInfo.processInfo.systemUptime
        let epoch=generation
        Task { @MainActor [weak self] in
            guard let self,self.running,self.generation==epoch else {return}
            defer {if self.generation==epoch {self.portPending=false}}
            let report=await engine.read(value,detail:windowVisible && page.hub == .connections)
            guard self.running,self.generation==epoch else {return}
            acceptHardware(report)
        }
    }

    func acceptHardware(_ report:HardwareReport) {
        if report.error==nil,let input=report.ports.first(where:{$0.active && $0.inputRail}),
           input.changedSource || inputPort?.id != input.id || inputPort?.cableKey != input.cableKey {
            supplySince=report.time
        }
        hardware=report
        for p in report.ports {
            inspections[p.id,default:CableInspection(at:report.time)].update(p,at:report.time) { message in
                self.archive.log(p.name+" · "+message,at:report.time)
            }
            portHistory[p.id,default:[]].append(WattPoint(date:report.time,meter:p.meter))
            if (portHistory[p.id]?.count ?? 0)>1800 {portHistory[p.id]?.removeFirst(60)}
        }
        archive.ingest(report)
    }

    private func notify(_ n:Observation) {
        guard alerts,!isTest,Bundle.main.bundleIdentifier != nil,abs(Date().timeIntervalSince(n.time))<8 else {return}
        let message=UNMutableNotificationContent()
        message.title=wl("WattLens · 监测提醒");message.body=wl(n.text)
        let request=UNNotificationRequest(identifier:n.id.uuidString,content:message,trigger:nil)
        UNUserNotificationCenter.current().add(request,withCompletionHandler:nil)
    }
    func notifications(_ enabled:Bool) {
        guard Bundle.main.bundleIdentifier != nil else {notice="请从应用程序中打开 WattLens 后启用提醒。";return}
        if !enabled {alerts=false;UserDefaults.standard.set(false,forKey:"alerts");return}
        Task { @MainActor in
            let ok=(try? await UNUserNotificationCenter.current().requestAuthorization(options:[.alert]))==true
            self.alerts=ok;UserDefaults.standard.set(ok,forKey:"alerts")
            if !ok {notice="请在系统设置中允许 WattLens 发送通知。"}
        }
    }
    func desktop(_ kind:Int) {
        widgetKind=kind
        if !isTest {UserDefaults.standard.set(kind,forKey:"widgetKind")}
        widgetChanged?(kind)
    }
    func export() {
        guard !history.rows.isEmpty else {return}
        let dialog=NSSavePanel()
        let stamp=DateFormatter();stamp.locale=Locale(identifier:"en_US_POSIX");stamp.calendar=Calendar(identifier:.gregorian);stamp.dateFormat="yyyyMMdd-HHmmss"
        dialog.title=wl("导出监测记录")
        dialog.nameFieldStringValue="WattLens-\(stamp.string(from:Date())).csv"
        dialog.allowedContentTypes=[.commaSeparatedText]
        dialog.message=wl("导出最近 24 小时的功率、温度和供电记录。电池正值表示充电，负值表示放电。")
        guard dialog.runModal() == .OK,let url=dialog.url else {return}
        let copy=Array(history.rows)
        notice="正在导出 \(copy.count) 条记录…"
        DispatchQueue.global(qos:.utility).async {
            do {
                try History.csv(copy).write(to:url,atomically:true,encoding:.utf8)
                DispatchQueue.main.async {self.notice="已保存至 "+url.path}
            } catch {
                DispatchQueue.main.async {self.notice="导出失败  "+error.localizedDescription}
            }
        }
    }
}
