import AppKit
import SwiftUI

final class DeviceCard: ObservableObject, Identifiable {
    let id: String
    let feed=PhoneFeed()
    @Published var instruction=""
    @Published var lastBrief="" 
    let label: String
    var url: URL?
    @Published var group="A"
    @Published var viewer: Viewer?
    var key:String {url != nil ? id : label.components(separatedBy:" ").last ?? label}
    @Published var phone: Phone?
    @Published var kind: TaskKind = .inspect
    @Published var note = ""
    @Published var include = false
    @Published var process: Process?
    @Published var stopping = false
    @Published var message = ""
    var slot: Int?
    var apple: Bool { id=="apple-mirror" }
    var active: Bool { viewer != nil || (process != nil && !stopping) }
    var task: Assignment { Assignment(name:label,kind:kind,note:String(note.prefix(140)),readOnly:url != nil) }
    init(id: String, label: String, phone: Phone? = nil) {
        self.id = id; self.label = label; self.phone = phone
    }
}

final class Desk: ObservableObject {
    @Published var apple = DeviceCard(id:"apple-mirror",label:"iPhone 镜像")
    @Published var cards: [DeviceCard] = []
    @Published var streams:[DeviceCard]=[]
    @Published var pairingOpen=false
    @Published var busy=false
    @Published var selected="A"
    var iosSequence=0
    let mailbox=Mailbox()
    @Published var kit = Kit.detect()
    @Published var scanning = false
    @Published var installing = false
    @Published var compact = true
    @Published var banner = "先接入设备，再按组打开各自的窗口。"
    @Published var error: String?
    @Published var preview = ""
    @Published var showing = false
    @Published var help = false
    @Published var destination=""
    @Published var diagnosis="首次用手机扫码，已绑定设备自动重连"
    @Published var recovering=false
    @Published var auto = SavedPhone.store.object(forKey:"auto") as? Bool ?? true
    @Published var bindings=SavedPhone.load()
    var retryByID=[String:RetryPlan]()
    var hold=false
    var discoveryDue:TimeInterval=0
    var serviceID=""
    var plan=RetryPlan()
    var seq = 0
    var known:[String:DeviceCard]=[:]
    var appleRunning: Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier:"com.apple.ScreenContinuity").isEmpty
    }
    var layout: [Slot] {
        guard let s = NSScreen.screens.first else {return []}
        let area = s.visibleFrame
        return Slot.grid(left:Int(area.minX)+346,top:Int(s.frame.maxY-area.maxY)+10,
                         right:Int(area.maxX)-6,bottom:Int(s.frame.maxY-area.minY)-6,rows:compact ? 2:1)
    }
    func openApple() {
        guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier:"com.apple.ScreenContinuity") else {
            error = "未找到系统的 iPhone 镜像应用。"; return
        }
        NSWorkspace.shared.openApplication(at:app,configuration:.init()) { _,err in
            DispatchQueue.main.async {
                if let e = err {self.error = e.localizedDescription; return}
                self.apple.message = "请核对当前 iPhone，手动移到空位。"
                self.banner = "系统一次只能镜像一部 iPhone。"
            }
        }
    }
    func scan() {
        guard !scanning, let k = kit else {return}
        scanning = true
        DispatchQueue.global(qos:.userInitiated).async {
            let result = Result {try k.studioPhones()}
            DispatchQueue.main.async {
                self.scanning = false
                switch result {
                case .failure(let e):
                    self.diagnosis="ADB 查询失败 · "+e.localizedDescription
                    self.banner="等待下一次检查"
                case .success(let list):
                    self.reconcile(list,kit:k)
                    for c in self.cards {
                        let match=list.first(where: {$0.serial==c.id})
                        if match==nil, self.known[c.id] != nil, let old=c.phone {
                            c.phone=Phone(serial:old.serial,model:old.model,state:"offline")
                        } else {c.phone=match}
                        if c.phone?.ready != true {
                            c.feed.stop()
                            c.include = false
                            if c.active {self.stop(c)}
                        }
                    }
                    for d in list where !self.cards.contains(where: {$0.id==d.serial}) {
                        if let saved=self.known[d.serial],saved.phone?.model==d.model {
                            saved.phone=d
                            self.cards.append(saved)
                            continue
                        }
                        self.seq += 1
                        let card = DeviceCard(id:d.serial,label:String(format:"Android A%02d", self.seq),phone:d)
                        card.group=self.selected; self.cards.append(card)
                        if LAN.wifi(d.serial) {self.known[d.serial]=card}
                    }
                    self.cards.removeAll(where: { c in c.process==nil && c.note.isEmpty && !list.contains(where:{$0.serial==c.id}) })
                    self.banner = list.isEmpty ? "未发现已连接的安卓设备，请核对无线调试和配对信息。" :
                        "检测到 \(list.count) 台安卓设备，\(list.filter(\.ready).count) 台已授权。"
                }
            }
        }
    }
    func install(file: URL? = nil) {
        if installing { return }
        installing = true
        banner = "正在读取并校验官方安装包…"
        DispatchQueue.global(qos:.userInitiated).async {
            let result: Result<Kit,Error> = Result {
                let data: Data
                if let file = file {
                    data = try Data(contentsOf:file,options:.mappedIfSafe)
                } else {
                    do {data = try Data(contentsOf:Kit.download)}
                    catch {throw Kit.Failure.network}
                }
                return try Kit.install(data)
            }
            DispatchQueue.main.async {
                self.installing = false
                switch result {
                case .success(let kit):
                    self.kit = kit
                    self.banner = "安卓组件已就绪。可通过 Wi-Fi 配对。"
                case .failure(let e):
                    self.error = e.localizedDescription
                    self.banner = "安装未完成。可改用官方原始压缩包。"
                }
            }
        }
    }
    func importFile() {
        let picker = NSOpenPanel()
        picker.canChooseFiles = true
        picker.allowsMultipleSelection = false
        picker.prompt = "校验并导入"
        picker.message = "选择 "+Kit.archiveName+".tar.gz，程序会先核验 SHA-256。"
        if picker.runModal() == .OK, let file = picker.url {install(file:file)}
    }
    func start(_ c:DeviceCard) {
        guard c.slot==nil else{return}
        let cells = layout
        let taken = Set(all.compactMap(\.slot))
        guard let slot = cells.indices.first(where: {!taken.contains($0)}) else {
            error = "当前屏幕已没有空位。先关闭一个窗口，或关闭所有工作台镜像后切换双排布局。"
            return
        }
        if let addr=c.url {
            c.slot=slot
            let v=Viewer(addr,slot:cells[slot],card:c,desk:self)
            c.viewer=v;v.show();objectWillChange.send()
            return
        }
        guard let k=kit,let phone=c.phone,phone.ready,c.process==nil else{return}
        let p = k.makeProcess(k.scrcpy,args:cells[slot].arguments(for:phone,title:c.label))
        p.terminationHandler = { [weak self, weak c] proc in
            DispatchQueue.main.async {
                guard let self = self,let c = c,c.process===proc else {return}
                let failed = !c.stopping && proc.terminationStatus != 0
                c.message = failed ? "镜像未启动或已断开，请核对局域网和授权后刷新。" : ""
                c.process = nil; c.slot = nil; c.stopping = false; c.include = false
                self.objectWillChange.send()
            }
        }
        c.process = p; c.slot = slot; c.message = ""
        do {
            try p.run()
            banner = "\(c.label) 正在打开。请核对窗口内容和设备。"
            objectWillChange.send()
        } catch {
            c.process = nil; c.slot = nil; self.error = error.localizedDescription
        }
    }
    func focus(_ c:DeviceCard) {
        if c.apple {openApple();return}
        if let v=c.viewer {v.window.makeKeyAndOrderFront(nil);return}
        guard let p = c.process,p.isRunning,
              let target = NSRunningApplication(processIdentifier:p.processIdentifier),
              target.activate(options:[]) else {
            banner = "暂时无法置前，请点选目标镜像窗口。"
            return
        }
    }
    func stop(_ c:DeviceCard) {
        if let v=c.viewer {v.window.close();return}
        guard let p = c.process, p.isRunning else {return}
        c.stopping = true
        c.include = false
        p.terminate()
    }
    func stopAll() {all.forEach(stop)}
    func review() {
        let items = ([apple]+all).filter(\.include)
        guard !items.isEmpty else {error = "请先核对镜像窗口，再勾选至少一台。";return}
        for c in items {
            if c.apple ? !appleRunning : (c.url != nil ? c.viewer==nil : (!c.active || c.process?.isRunning != true)) {
                error = c.label+" 未打开，请先打开或取消勾选。";return
            }
        }
        preview = Assignment.brief(items.map(\.task))
        showing = true
    }
    func copy() {
        let board = NSPasteboard.general
        board.clearContents()
        board.setString(preview,forType:.string)
        showing = false
        banner = "已复制。请切到 Skydive，粘贴并核对后执行。"
    }
}

struct CardView: View {
    @ObservedObject var c: DeviceCard
    @ObservedObject var desk: Desk
    var body: some View {
        VStack(alignment:.leading,spacing:10) {
            HStack(spacing:8) {
                Image(systemName:c.apple || c.url != nil ? "iphone" : "smartphone")
                    .font(.system(size:20)).foregroundStyle(c.apple || c.url != nil ? Color.blue:Color.teal)
                    .frame(width:32,height:36).background((c.apple || c.url != nil ? Color.blue:Color.teal).opacity(0.10),in:RoundedRectangle(cornerRadius:9))
                VStack(alignment:.leading,spacing:3) {
                    Text(c.label).font(.system(size:14,weight:.semibold))
                    Text(c.apple ? "系统镜像 · 单台控制" : c.url != nil ? "只读 · "+(c.url?.host ?? "") : ((c.phone?.model ?? "设备离线")+" · "+String(c.id.suffix(4))))
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                if c.apple {
                    Button("打开") {desk.openApple()}
                } else if c.active {
                    Button("置前") {desk.focus(c)}
                    Button(action:{desk.stop(c)}) {Image(systemName:"stop.fill")}.help("结束此镜像")
                } else {
                    Button(c.stopping ? "停止中" : "开窗"){desk.start(c)}.disabled((c.url==nil && c.phone?.ready != true) || c.stopping)
                }
            }
            if !c.apple {
                HStack(spacing:5) {
                    Circle().fill(c.active ? Color.green:Color.secondary).frame(width:6,height:6)
                    Text(c.url != nil ? "局域网投屏" : c.active ? "镜像进程已启动" : c.phone?.status ?? "已断开").font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    if c.url != nil {Button("移除"){desk.remove(c)}.font(.caption)}
                    Picker("组",selection:$c.group) {
                        ForEach(["A","B","C","D"],id:\.self){ g in Text(g+" 组").tag(g) }
                    }.labelsHidden().frame(width:68).controlSize(.small)
                }
            }
            if !c.message.isEmpty {Text(c.message).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)}
            Picker("任务",selection:$c.kind) {
                ForEach(TaskKind.allCases,id:\.rawValue) { kind in Text(kind.title).tag(kind) }
            }
            .accessibilityLabel(c.label+" 任务类型")
            TextField(c.kind == .draft ? "仅填脱敏摘要，草稿不发送" : "参考内容（可选，限 140 字）",
                      text:Binding(get:{c.note},set:{c.note=String($0.prefix(140))}))
                .textFieldStyle(.roundedBorder).accessibilityLabel(c.label+" 参考内容")
            HStack {
                Toggle("已核对，加入分工",isOn:$c.include).toggleStyle(.checkbox).disabled(!c.apple && !c.active)
                Spacer()
                Button("清空"){c.note="";c.include=false;c.kind = .inspect}.buttonStyle(.plain).foregroundStyle(.secondary)
            }.font(.caption)
        }
        .padding(13).background(.background,in:RoundedRectangle(cornerRadius:14))
        .overlay(RoundedRectangle(cornerRadius:14).stroke(c.include ? Color.accentColor:Color.secondary.opacity(0.16),lineWidth:1))
    }
}

struct DeskView: View {
    @ObservedObject var desk: Desk
    @State private var installing = false
    var body: some View {
        VStack(alignment:.leading,spacing:0) {
            HStack(spacing:10) {
                Image(systemName:"rectangle.on.rectangle.angled").font(.system(size:19,weight:.semibold))
                    .foregroundStyle(.white).frame(width:38,height:38).background(.indigo,in:RoundedRectangle(cornerRadius:11))
                VStack(alignment:.leading,spacing:2) {
                    Text("分屏台").font(.title2.bold())
                    Text("PocketDesk  /  Live  5.14.0").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button(action:{desk.help=true}) {Image(systemName:"questionmark.circle").font(.title3)}.buttonStyle(.plain).help("使用说明")
            }.padding(16)
            Divider()
            ScrollView {
                VStack(alignment:.leading,spacing:13) {
                    VStack(alignment:.leading,spacing:9){
                        HStack {
                            Image(systemName:"wifi").foregroundStyle(Color.indigo)
                            Text("局域网接入").font(.headline)
                            Spacer()
                        }
                        JoinView(desk:desk)
                    }.padding(12).background(.background,in:RoundedRectangle(cornerRadius:14))
                    HStack {
                        Picker("组",selection:$desk.selected){
                            ForEach(["A","B","C","D"],id:\.self){g in Text(g+" 组").tag(g)}
                        }.labelsHidden().frame(width:74)
                        Spacer()
                        Button("整组开窗"){desk.groupAction("wall")}.buttonStyle(.borderedProminent)
                        Button("整组关闭"){desk.groupAction("stop")}
                    }
                    HStack {
                        Picker("布局",selection:$desk.compact) {
                            Text("单排").tag(false)
                            Text("双排").tag(true)
                        }.pickerStyle(.segmented).disabled(desk.opened)
                        Text("\(desk.layout.count) 个位置").font(.caption).foregroundStyle(.secondary)
                    }
                    if !desk.streams.isEmpty {
                        Text("iPhone  ·  多路查看").font(.headline)
                        ForEach(desk.streams){card in CardView(c:card,desk:desk)}
                    }
                    DisclosureGroup("iPhone 镜像  ·  单机控制") {
                        CardView(c:desk.apple,desk:desk)
                    }
                    HStack {
                        Text("安卓设备").font(.headline)
                        Spacer()
                        if desk.kit != nil {
                            if desk.scanning { ProgressView().controlSize(.small) }
                            Button("刷新"){desk.scan()}.disabled(desk.scanning).keyboardShortcut("r")
                        }
                    }.padding(.top,5)
                    if desk.kit==nil {
                        VStack(alignment:.leading,spacing:10) {
                            Text("准备安卓镜像").fontWeight(.semibold)
                            Text("使用 scrcpy 5.1 和 ADB。可直接导入官方原始压缩包，导入前自动核验 SHA-256。").font(.callout).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                            HStack {
                                Button("导入压缩包"){desk.importFile()}.buttonStyle(.borderedProminent)
                                Button("从 GitHub 获取"){installing=true}
                                if desk.installing {ProgressView().controlSize(.small)}
                            }.disabled(desk.installing)
                            Link("官方说明 ↗",destination:URL(string:"https://github.com/Genymobile/scrcpy/blob/v5.1/doc/macos.md")!).font(.caption)
                        }.padding(14).frame(maxWidth:.infinity,alignment:.leading)
                        .background(Color.indigo.opacity(0.07),in:RoundedRectangle(cornerRadius:14))
                    } else {
                        if desk.cards.isEmpty {
                            Text("完成配对或无线连接后点刷新。新设备默认加入当前组。")
                                .foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true).padding(12)
                                .frame(maxWidth:.infinity,alignment:.leading)
                                .background(.background,in:RoundedRectangle(cornerRadius:12))
                        }
                        ForEach(desk.cards) { card in CardView(c:card,desk:desk) }
                        if desk.cards.contains(where:{$0.process != nil}) {
                            Button("停止所有安卓镜像"){desk.cards.forEach(desk.stop)}
                        }
                    }
                }.padding(14)
            }
            Divider()
            VStack(alignment:.leading,spacing:10) {
                Text(desk.banner).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                Button(action:desk.review) {
                    Label("预览 Skydive 分工",systemImage:"text.badge.checkmark")
                        .frame(maxWidth:.infinity).padding(.vertical,4)
                }.controlSize(.large).buttonStyle(.borderedProminent)
                Text("复制后手动交给 Skydive，逐窗执行。").font(.caption).foregroundStyle(.secondary)
            }.padding(14)
        }
        .frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topLeading)
        .background(Color(nsColor:.windowBackgroundColor))
        .alert("请检查",isPresented:Binding(get:{desk.error != nil},set:{if !$0 {desk.error=nil}})) {
            Button("知道了"){desk.error=nil}
        } message:{ Text(desk.error ?? "") }
        .alert("下载官方安卓组件？",isPresented:$installing) {
            Button("取消",role:.cancel){}
            Button("下载并校验"){desk.install()}
        } message:{Text("从 GitHub 下载 "+Kit.archiveName+".tar.gz，校验后解压到当前用户的 Application Support/PocketDesk。不会修改系统安全设置。")}
        .sheet(isPresented:$desk.showing) {
            VStack(alignment:.leading,spacing:16) {
                Text("核对各窗口的任务").font(.title2.bold())
                ScrollView {
                    Text(desk.preview).textSelection(.enabled).lineSpacing(5).frame(maxWidth:.infinity,alignment:.leading).padding(14)
                }.background(.background,in:RoundedRectangle(cornerRadius:12))
                Text("请勿包含私人聊天、账号或验证码。复制后会写入系统剪贴板。").font(.callout).foregroundStyle(.secondary)
                HStack{Button("返回"){desk.showing=false};Spacer();Button("复制分工"){desk.copy()}.buttonStyle(.borderedProminent)}
            }.padding(20).frame(width:450,height:430)
        }
        .sheet(isPresented:$desk.help) {
            VStack(alignment:.leading,spacing:13) {
                Text("先看清窗口，再分配任务").font(.title2.bold())
                Text("1. 安卓在同一 Wi-Fi 下通过无线调试配对。多台 iPhone 分别提供局域网页面地址，只读。苹果单机控制仍限一台。")
                Text("2. 选择 A 至 D 组后点整组开窗，按编号逐一核对。切换苹果系统镜像的目标后先清空旧卡片。")
                Text("3. 点预览并复制分工，打开 Skydive 的文字模式，粘贴后核对并提交。分屏台不会调用 Skydive 或代发消息。")
                Text("4. 如果看不到内容或操作错窗，请在 Skydive 点停止。停止镜像不会停止 Skydive 或手机广播。")
                Text("只连接自己的授权设备。任务卡保存在本次会话，退出即清空。").foregroundStyle(.secondary)
                HStack {Spacer();Button("完成"){desk.help=false}.keyboardShortcut(.defaultAction)}
            }.fixedSize(horizontal:false,vertical:true).padding(22).frame(width:390)
        }
    }
}

final class Delegate: NSObject, NSApplicationDelegate {
    var window: NSWindow!
    let desk = Desk()
    func applicationDidFinishLaunching(_ notification: Notification) {
        let screen = NSScreen.screens.first?.visibleFrame ?? NSRect(x:0,y:0,width:1200,height:820)
        let frame = screen.insetBy(dx:24,dy:24)
        window = NSWindow(contentRect:frame,styleMask:[.titled,.closable,.miniaturizable,.resizable],backing:.buffered,defer:false)
        window.title = "PocketDesk 5.14.0  ·  园区客服工作台"
        window.isReleasedWhenClosed = false
        let previous = ["local.pocketdesk.care571","local.pocketdesk.care58","local.pocketdesk.care59","local.pocketdesk.care510","local.pocketdesk.care511","local.pocketdesk.care512"].contains{!NSRunningApplication.runningApplications(withBundleIdentifier:$0).isEmpty}
        let standalone = previous || CommandLine.arguments.contains("--patrol")
        if standalone {
            window.title="PocketDesk 5.14.0  ·  手机巡查"
            window.contentView=NSHostingView(rootView:PatrolWindow(desk:desk))
            window.setContentSize(NSSize(width:875,height:620))
            window.contentMinSize=NSSize(width:820,height:565)
            window.center()
        } else {
            window.contentView = NSHostingView(rootView: Studio(desk:desk))
            window.setFrame(frame,display:false)
            window.minSize = NSSize(width:1100,height:690)
        }
        let menu = NSMenu()
        let main = NSMenuItem()
        menu.addItem(main)
        let appMenu = NSMenu()
        main.submenu = appMenu
        appMenu.addItem(withTitle:"退出分屏台",action:#selector(NSApplication.terminate(_:)),keyEquivalent:"q")
        let edit = NSMenuItem()
        menu.addItem(edit)
        edit.submenu=NSMenu(title:"编辑")
        for (t,s,k) in [("撤销","undo:","z"),("剪切","cut:","x"),("复制","copy:","c"),("粘贴","paste:","v"),("全选","selectAll:","a")] {
            edit.submenu?.addItem(withTitle:t,action:NSSelectorFromString(s),keyEquivalent:k)
        }
        NSApp.mainMenu=menu
        window.makeKeyAndOrderFront(nil)
        if standalone {NSApp.activate(ignoringOtherApps:true);return}
        do {
            try desk.mailbox.serve { [weak self] args in
                guard let self=self else{throw Issue("应用已退出")}
                return try self.desk.handleCommand(args)
            }
        } catch {desk.banner="终端功能不可用："+error.localizedDescription}
        NSApp.activate(ignoringOtherApps:true)
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {true}
    func applicationWillTerminate(_ notification: Notification) {desk.all.forEach{$0.feed.stop()};desk.stopAll()}
}

#if !STUDIO_TESTS
@main
struct Main {
    static func main() {
        let args=Array(CommandLine.arguments.dropFirst())
        if args.first=="--terminal" {
            do {print(try Terminal.run(Array(args.dropFirst())))} catch {
                FileHandle.standardError.write(Data((error.localizedDescription+"\n").utf8));exit(1)
            }
            return
        }
        let app = NSApplication.shared
        let delegate = Delegate()
        app.setActivationPolicy(.regular)
        app.delegate = delegate
        withExtendedLifetime(delegate) {app.run()}
    }
}
#endif
