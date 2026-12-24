import AppKit
import WebKit
import SwiftUI

final class Viewer:NSObject,NSWindowDelegate,WKNavigationDelegate {
    let url:URL
    let window:NSWindow
    let web:WKWebView
    weak var card:DeviceCard?
    weak var desk:Desk?
    init(_ url:URL, slot:Slot, card:DeviceCard, desk:Desk) {
        self.url=url; self.card=card; self.desk=desk
        let cfg=WKWebViewConfiguration()
        cfg.websiteDataStore=WKWebsiteDataStore.nonPersistent()
        cfg.preferences.javaScriptCanOpenWindowsAutomatically=false
        cfg.mediaTypesRequiringUserActionForPlayback=[]
        web=WKWebView(frame:.zero,configuration:cfg)
        window=NSWindow(contentRect:NSRect(x:0,y:0,width:slot.width,height:slot.height),
                        styleMask:[.titled,.closable,.miniaturizable,.resizable],backing:.buffered,defer:false)
        super.init()
        window.isReleasedWhenClosed=false
        window.title=card.label+" · 仅查看"
        window.delegate=self
        web.navigationDelegate=self
        window.contentView=web
        window.setFrameTopLeftPoint(NSPoint(x:CGFloat(slot.x),y:(NSScreen.screens.first?.frame.maxY ?? 900)-CGFloat(slot.y)+27))
    }
    func show() {
        card?.message="正在打开局域网投屏…"
        window.makeKeyAndOrderFront(nil)
        web.load(URLRequest(url:url,cachePolicy:.reloadIgnoringLocalCacheData,timeoutInterval:12))
    }
    func windowWillClose(_ notification:Notification) {
        web.stopLoading();web.navigationDelegate=nil
        window.contentView=nil
        card?.include=false; card?.slot=nil;card?.message="";card?.viewer=nil
        desk?.objectWillChange.send()
    }
    func webView(_ w:WKWebView,decidePolicyFor action:WKNavigationAction,decisionHandler:@escaping(WKNavigationActionPolicy)->Void){
        guard let next=action.request.url,LAN.same(next,url),action.targetFrame != nil else {decisionHandler(.cancel);return}
        decisionHandler(.allow)
    }
    func webView(_ w:WKWebView,didFinish navigation:WKNavigation!) {
        card?.message="网页已载入，请目视确认实时画面。"
    }
    func webView(_ w:WKWebView,didFailProvisionalNavigation navigation:WKNavigation!,withError error:Error){
        failed(error)
    }
    func webView(_ w:WKWebView,didFail navigation:WKNavigation!,withError error:Error){
        failed(error)
    }
    func failed(_ e:Error){
        if (e as NSError).code != NSURLErrorCancelled {
            card?.message="无法载入，请核对 Wi-Fi 和广播地址后重开。"
            card?.include=false
        }
    }
}

extension Desk {
    var all:[DeviceCard] { cards + streams }
    var opened:Bool {all.contains{$0.slot != nil}}
    func add(_ value:String) throws -> DeviceCard {
        let url=try LAN.stream(value)
        guard !streams.contains(where:{$0.url == url}) else{throw Issue("该地址已登记。")}
        iosSequence += 1
        let id=String(format:"I%02d",iosSequence)
        let c=DeviceCard(id:id,label:"iPhone "+id)
        c.url=url;c.group=selected
        streams.append(c)
        return c
    }
    func remove(_ c:DeviceCard) {
        guard c.url != nil else{return}
        stop(c); streams.removeAll{$0.id==c.id}
    }
    func targets(_ args:[String]) throws -> [DeviceCard] {
        guard !args.isEmpty else{throw Issue("请指定设备编号或 @A 等组名。")}
        var result=[DeviceCard]()
        for id in args {
            let items=all.filter{ $0.key==id || "@"+$0.group==id }
            guard !items.isEmpty else {throw Issue("未找到 "+id+"，请用 list 核对。")}
            for c in items where !result.contains(where:{$0===c}) {result.append(c)}
        }
        return result
    }
    func runGroup(_ op:String,_ items:[DeviceCard]) throws -> String {
        if op=="wall" {
            let needed=items.filter{$0.slot==nil && ($0.url != nil || $0.phone?.ready==true)}
            let free=layout.count-all.compactMap(\.slot).count
            guard needed.count<=free else{throw Issue("需要 \(needed.count) 个位置，目前还有 \(free) 个。请先关闭部分窗口或分组。")}
            var states=[String]()
            for c in items {
                if c.slot != nil {states.append(c.key+" 已占用窗口");continue}
                if c.url==nil && c.phone?.ready != true {states.append(c.key+" 未授权或离线");continue}
                start(c)
                states.append(c.key+(c.slot==nil ? " 启动失败" : " 已请求打开"))
            }
            return states.joined(separator:" · ")
        } else if op=="stop" {
            items.forEach(stop)
            return "已请求关闭 \(items.count) 个目标的窗口。"
        }
        return Assignment.brief(items.map(\.task))
    }
    func handleCommand(_ args:[String]) throws -> String {
        let op=args.first ?? "", a=Array(args.dropFirst())
        switch op {
        case "list" where a.isEmpty:
            let rows=all.map{c in
                let status=c.url != nil ? (c.viewer==nil ? "已登记，未开窗" : c.message) : (c.phone?.status ?? "离线")
                return [c.key,"@"+c.group,c.phone?.model ?? "iPhone 只读",c.url == nil ? c.feed.status : (c.active ? "窗口已请求" : "未打开"),c.kind.title,status,c.feed.meter,c.feed.detail].joined(separator:"\t")
            }
            return "PocketDesk Live 5.14.0 · \(all.count) 张设备卡 · \(layout.count) 个位置\n"+rows.joined(separator:"\n")
        case "refresh" where a.isEmpty:
            guard kit != nil else{throw Issue("缺少安卓组件。")}
            scan();return "已请求刷新。稍后用 list 查看。"
        case "ios" where a.count==1:
            return "已登记 "+(try add(a[0])).key+"。使用 wall 打开投屏，登记不代表已连接。"
        case "apple" where a.isEmpty:
            openApple();return "已请求打开系统镜像。"
        case "group" where a.count>1 && ["A","B","C","D"].contains(a[0]):
            let items=try targets(Array(a.dropFirst()))
            for c in items {c.group=a[0]}
            objectWillChange.send()
            return "已将 \(items.count) 台移至 "+a[0]+" 组。"
        case "layout" where a.count==1 && ["1","2"].contains(a[0]):
            guard !opened else{throw Issue("请先关闭工作台的镜像窗口。")}
            compact=a[0]=="2";return "当前有 \(layout.count) 个位置。"
        case "wall","stop","brief":return try runGroup(op,targets(a))
        case "remove" where a.count==1 && a[0].hasPrefix("I"):
            let items=try targets(a);items.forEach(remove);return "已移除投屏登记。"
        case "focus" where a.count==1 && !a[0].hasPrefix("@"):
            guard let c=try targets(a).first,c.active else{throw Issue("该窗口未启动。")}
            focus(c);return "已请求置前。"
        case "task" where a.count==2:
            let k=try TaskTarget.kind(a[1])
            for c in try targets([a[0]]) {c.kind=k;c.include=false}
            return "已设为"+k.title+"，请先核对画面。"
        default:throw Issue("参数不正确，请用 ./pocketdesk help 查看。")
        }
    }
    func groupAction(_ action:String) {
        do {banner=try handleCommand([action,"@"+selected])} catch {self.error=error.localizedDescription}
    }
    func radio(_ action:String, address:String, code:String) {
        guard !busy,let k=kit else{return}
        busy=true
        DispatchQueue.global(qos:.userInitiated).async {
            let r=Result {try k.wireless(action,address,code:code)}
            DispatchQueue.main.async {
                self.busy=false
                switch r {
                case .success(let text):
                    if action=="connect" {self.remember(address)}
                    self.banner=text;self.scan()
                case .failure(let failure): self.error=failure.localizedDescription
                }
            }
        }
    }
}

struct JoinView:View {
    @ObservedObject var desk:Desk
    @State private var address=""
    @State private var pairAddr=""
    @State private var digits=""
    @State private var endpoint=""
    @State private var ios=false
    var body:some View {
        VStack(alignment:.leading,spacing:12){
            Picker("接入",selection:$ios) {
                Text("安卓无线调试").tag(false)
                Text("多部 iPhone").tag(true)
            }.pickerStyle(.segmented).labelsHidden()
            if ios {
                Text("在每台 iPhone 启动局域网网页投屏，逐台添加手机显示的网址。只能查看，需在手机上操作。")
                Link("查看 Http Screen Mirror ↗",destination:URL(string:"https://apps.apple.com/app/id1581565640")!)
                TextField("http://192.168.1.21:8080/",text:$address).textFieldStyle(.roundedBorder)
                HStack {
                    Button("添加到 "+desk.selected+" 组"){
                        do {
                            let c=try desk.add(address)
                            desk.banner="已登记 "+c.key+"，点击开窗查看。";address=""
                        }catch{desk.error=error.localizedDescription}
                    }.disabled(address.isEmpty)
                    Spacer()
                    Button("苹果单机控制"){desk.openApple()}
                }
                Text("仅在可信私网使用。不要展示私聊或验证码，结束后在手机上停止广播。").font(.caption).foregroundStyle(.secondary)
            } else if desk.kit != nil {
                Text("同一 Wi-Fi 下，在安卓 11 或更新系统的开发者选项打开「无线调试」。").foregroundStyle(.secondary)
                BindButton(desk:desk)
                DisclosureGroup("备用方式 · 配对码或手动连接"){
                VStack(alignment:.leading,spacing:10){
                Text("1   使用配对码配对设备").fontWeight(.medium)
                TextField("配对 IP:端口",text:$pairAddr).textFieldStyle(.roundedBorder)
                HStack{
                    SecureField("六位配对码",text:$digits).textFieldStyle(.roundedBorder)
                    Button("配对"){desk.radio("pair",address:pairAddr,code:digits);digits=""}
                       .disabled(desk.busy || digits.count != 6 || pairAddr.isEmpty)
                }
                Text("2   返回无线调试主页，填写连接端口").fontWeight(.medium)
                HStack{
                    TextField("连接 IP:端口",text:$endpoint).textFieldStyle(.roundedBorder)
                    Button("连接"){desk.radio("connect",address:endpoint,code:"")}.disabled(desk.busy || endpoint.isEmpty)
                }
                if desk.busy {ProgressView().controlSize(.small)}
                Text("两个端口通常不同。已自动连接的设备只需刷新。").font(.caption).foregroundStyle(.secondary)
                }.padding(.top,8)
                }
                Button("重启空闲 ADB 服务"){desk.recoverIdleServer()}.disabled(desk.busy || desk.scanning).help("仅在无设备时重启本机调试服务，保留配对。")
            } else {Text("请先安装下方安卓组件。")}
        }.font(.callout).fixedSize(horizontal:false,vertical:true)
    }
}

extension Desk {
    func recoverIdleServer() {
        guard !busy,!scanning,let kit=kit else{return}
        busy=true
        banner="正在检查本机调试服务…"
        DispatchQueue.global(qos:.userInitiated).async {
            let result=Result { () throws -> String in
                let list=kit.makeProcess(kit.adb,args:["devices"])
                let out=Pipe()
                list.standardOutput=out
                try list.run()
                let lines=String(decoding:out.fileHandleForReading.readDataToEndOfFile(),as:UTF8.self)
                    .split(whereSeparator:{$0.isNewline})
                list.waitUntilExit()
                guard list.terminationStatus==0,lines.count==1,lines.first?.hasPrefix("List of devices attached")==true else {
                    throw Issue("有设备登记或无法核实状态。为避免中断，未重启服务。")
                }
                for verb in ["kill-server","start-server"] {
                    let p=kit.makeProcess(kit.adb,args:[verb])
                    let done=DispatchSemaphore(value:0)
                    p.terminationHandler={_ in done.signal()}
                    try p.run()
                    guard done.wait(timeout:.now()+12) == .success,p.terminationStatus==0 else {
                        if p.isRunning {p.terminate()}
                        throw Issue("调试服务启动异常。请刷新并检查网络权限。")
                    }
                }
                return "已重启调试服务，正在发现设备。"
            }
            DispatchQueue.main.async {
                self.busy=false
                switch result {
                case .success(let msg): self.banner=msg;self.scan()
                case .failure(let e):self.error=e.localizedDescription
                }
            }
        }
    }
}
