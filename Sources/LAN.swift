import Foundation

struct Issue: LocalizedError {
    let message: String
    init(_ s: String) { message=s }
    var errorDescription: String? { message }
}

enum LAN {
    static func ip(_ text:String) -> Bool {
        let parts=text.split(separator:".",omittingEmptySubsequences:false)
        let a=parts.compactMap{UInt8($0)}
        guard parts.count==4, a.count==4, a.map({String($0)}).joined(separator:".")==text else{return false}
        return a[0]==10 || (a[0]==172 && (16...31).contains(a[1])) || (a[0]==192 && a[1]==168)
    }
    static func endpoint(_ text:String) -> Bool {
        let p=text.split(separator:":",omittingEmptySubsequences:false)
        return p.count==2 && ip(String(p[0])) && UInt16(p[1]).map{$0>0 && String($0)==p[1]} == true
    }
    static func wifi(_ text:String) -> Bool {
        endpoint(text) || (text.hasPrefix("adb-") && text.hasSuffix("._adb-tls-connect._tcp") && !text.contains("/"))
    }
    static func stream(_ raw:String) throws -> URL {
        let t=raw.trimmingCharacters(in:.whitespacesAndNewlines)
        let s=t.contains("://") ? t : "http://"+t
        guard s.count<512, let u=URLComponents(string:s),
              ["http","https"].contains(u.scheme), u.user==nil, u.password==nil,
              let host=u.host, ip(host), let url=u.url, url.host==host,
              (1...65535).contains(u.port ?? 80), !s.contains("\\") else {
            throw Issue("只接收局域网 IPv4 投屏地址，例如 http://192.168.1.21:8080/")
        }
        return url
    }
    static func same(_ a:URL,_ b:URL)->Bool {
        a.scheme==b.scheme && a.host==b.host && a.port==b.port
    }
}

extension Kit {
    func wireless(_ action:String, _ endpoint:String, code:String="") throws -> String {
        _=try performWireless(action,endpoint,code:code,qr:false)
        if action=="pair" {return "已配对，正在查找手机。"}
        return action=="connect" ? "无线连接成功，请刷新列表。" : "已断开指定地址。"
    }
    func performWireless(_ action:String,_ endpoint:String,code:String,qr:Bool)throws->String{
        guard ["pair","connect","disconnect"].contains(action), LAN.endpoint(endpoint) else {
            throw Issue("请填写手机上显示的局域网 IP 和端口，例如 192.168.1.20:37001。")
        }
        if action=="pair" && code.range(of:qr ? "^[A-Za-z0-9]{18}$":"^[0-9]{6}$",options:.regularExpression)==nil {
            throw Issue("配对码应为六位数字。")
        }
        let process=makeProcess(adb,args:[action,endpoint])
        let pipe=Pipe(), input=Pipe(), done=DispatchSemaphore(value:0)
        process.standardOutput=pipe
        process.standardError=pipe
        if action=="pair" { process.standardInput=input }
        process.terminationHandler={_ in done.signal()}
        try process.run()
        if action=="pair" {
            try input.fileHandleForWriting.write(contentsOf:Data((code+"\n").utf8))
            try input.fileHandleForWriting.close()
        }
        guard done.wait(timeout:.now()+18) == .success else {
            if process.isRunning { process.terminate() }
            throw Issue("连接超时，请确认同一 Wi-Fi、无线调试已开启且端口有效。")
        }
        let result=String(decoding:pipe.fileHandleForReading.readDataToEndOfFile(),as:UTF8.self)
        let lower=result.lowercased()
        let success=["pair":"successfully paired", "connect":"connected to ","disconnect":"disconnected"]
        guard process.terminationStatus==0, lower.contains(success[action]!),
              !lower.contains("failed"), !lower.contains("cannot"), !lower.contains("unable") else {
            if qr {throw Issue("扫码配对未完成。请检查同一 Wi-Fi 和手机授权，刷新二维码后重试。")}
            if lower.contains("no route to host") {throw Issue("手机地址不可达。请核对当前 IP、本地网络权限与 Wi-Fi 隔离设置。")}
            if lower.contains("refused") {throw Issue("端口拒绝连接，请重新查看当前配对或连接端口。")}
            throw Issue(action=="pair" ? "配对失败。请重新打开「使用配对码配对设备」，核对配对端口和新码。" : "连接操作失败。请检查无线调试主页的连接端口、网络隔离和配对状态。")
        }
        return result
    }
}

enum TaskTarget {
    static func kind(_ s:String) throws -> TaskKind {
        guard let k=["draft":TaskKind.draft,"deals":.compare,"video":.video,"check":.inspect][s] else {
            throw Issue("请选择 draft、deals、video 或 check。")
        }
        return k
    }
    static func info(_ kind:TaskKind, readOnly:Bool) -> String {
        if !readOnly { return kind.detail }
        let body=["只根据已提供的脱敏摘要拟一条草稿。","记录可见的团购价格、门店限制和有效期。","读取画面上可见的标题和时长。","检查有无遮挡或错误提示。"][kind.rawValue]
        return "仅观察画面，不要点击、滚动或输入。"+body
    }
}

// Requests use a private per-user temporary directory, never a TCP listener.
// Only the fixed verbs in Desk.handleCommand may be dispatched by the GUI.
struct Command: Codable {
    let args:[String]
    let expires:Date
}
struct Reply: Codable {
    let ok:Bool
    let message:String
}
final class Mailbox {
    let path:URL
    let fm=FileManager.default
    var source:DispatchSourceFileSystemObject?
    init(directory:URL=FileManager.default.temporaryDirectory) {
        path=directory.appendingPathComponent("PocketDesk-Care58-\(getuid())",isDirectory:true)
    }
    func prepare() throws {
        if !fm.fileExists(atPath:path.path) {
            try fm.createDirectory(at:path,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
        }
        let f=try fm.attributesOfItem(atPath:path.path)
        guard (f[.type] as? FileAttributeType) == .typeDirectory, (f[.ownerAccountID] as? NSNumber)?.uint32Value==getuid(),
              let mode=f[.posixPermissions] as? NSNumber, mode.intValue & 0o077 == 0 else {throw Issue("终端通信目录不是本机用户专用，已停止。")}
    }
    func serve(_ perform:@escaping ([String]) throws -> String) throws {
        try prepare()
        let fd=open(path.path,O_EVTONLY)
        guard fd>=0 else { throw Issue("无法打开本机终端通信目录。") }
        let q=DispatchSource.makeFileSystemObjectSource(fileDescriptor:fd,eventMask:[.write],queue:.main)
        q.setEventHandler { [weak self] in self?.read(perform) }
        q.setCancelHandler {close(fd)}
        source=q
        q.resume()
        read(perform)
    }
    func read(_ perform:([String]) throws -> String) {
        for file in (try? fm.contentsOfDirectory(atPath:path.path)) ?? [] {
            let url=path.appendingPathComponent(file)
            let id=url.deletingPathExtension().lastPathComponent
            guard UUID(uuidString:id) != nil else{continue}
            if file.hasSuffix(".reply"),let t=try? url.resourceValues(forKeys:[.contentModificationDateKey]).contentModificationDate,t.timeIntervalSinceNow < -45 {
                try? fm.removeItem(at:url)
            }
            guard file.hasSuffix(".ask"),let size=try? url.resourceValues(forKeys:[.fileSizeKey]).fileSize, size<=8192,
                  let data=try? Data(contentsOf:url),let req=try? JSONDecoder().decode(Command.self,from:data),
                  (try? fm.removeItem(at:url)) != nil,req.expires>Date() else {continue}
            let reply:Reply
            do { reply=Reply(ok:true,message:try perform(req.args)) }
            catch { reply=Reply(ok:false,message:error.localizedDescription) }
            try? JSONEncoder().encode(reply).write(to:path.appendingPathComponent(id+".reply"),options:.atomic)
        }
    }
    func request(_ args:[String]) throws ->String {
        try prepare()
        let id=UUID().uuidString
        let ask=path.appendingPathComponent(id+".ask")
        let response=path.appendingPathComponent(id+".reply")
        let expiry=Date().addingTimeInterval(6)
        let data=try JSONEncoder().encode(Command(args:args,expires:expiry))
        guard data.count<=8192 else {throw Issue("指令过长。")}
        try data.write(to:ask,options:.atomic)
        defer {try? fm.removeItem(at:ask);try? fm.removeItem(at:response)}
        while Date()<expiry {
            if let data=try? Data(contentsOf:response),let reply=try? JSONDecoder().decode(Reply.self,from:data) {
                if reply.ok {return reply.message}
                throw Issue(reply.message)
            }
            Thread.sleep(forTimeInterval:0.05)
        }
        throw Issue("未收到响应。请打开随包的 PocketDesk514.app，在同一个 Mac 用户下运行终端。")
    }
    deinit {source?.cancel()}
}

enum Terminal {
    static let help="""
    PocketDesk Live 5.14.0    ·    ./pocketdesk <命令>
    doctor                      查看本机组件
    pair IP:配对端口              在终端隐式输入六位配对码
    connect IP:连接端口           已配对设备的无线调试主页端口
    disconnect IP:连接端口        仅断开指定的无线地址
    devices                     直接列出 ADB 设备，不依赖桌面应用

    以下命令与运行中的 PocketDesk514.app 同步
    list                        当前设备编号、分组和窗口状态
    refresh                     请求刷新 ADB，完成后用 list 查看
    ios http://内网IP:端口/      登记一部 iPhone 的网页投屏（只读），每台执行一次
    apple                       打开系统 iPhone 镜像（一次一台）
    group B A01 I01             将指定设备移到 A / B / C / D 组
    layout 2                    设置单排或双排（1 或 2）
    wall @B                     打开该组的独立窗口，也可用 A01 I01
    stop @B                     关闭指定镜像窗口，不会停止手机端广播
    focus I01                   置前指定窗口
    remove I01                  移除投屏登记
    task I01 check              分配任务类型 check / deals / video / draft
    brief @B                    查看任务文本，不提交给 Skydive
    """
    static func run(_ args:[String]) throws ->String {
        guard let op=args.first, !["help","-h","--help"].contains(op) else{return help}
        if op=="doctor" {
            return "PocketDesk Live 5.14.0 · " + (Kit.detect().map{"ADB + scrcpy 已找到\n"+$0.scrcpy.path} ?? "请先在桌面应用安装安卓组件")
        }
        if ["pair","connect","disconnect","devices"].contains(op) {
            guard let k=Kit.detect() else{throw Issue("未找到安卓组件。")}
            if op=="devices" {
                let devices=try k.phones()
                return devices.isEmpty ? "ADB 未列出设备" : devices.map{"\($0.model)\t\($0.status)\t\($0.serial)"}.joined(separator:"\n")
            }
            guard args.count==2,LAN.endpoint(args[1]) else {throw Issue("需要内网 IP:端口。配对码请勿写在命令行。")}
            var code=""
            if op=="pair" {
                guard isatty(STDIN_FILENO)==1,let ptr=getpass("六位配对码（不回显）：") else {throw Issue("请在交互式终端输入配对码。")}
                code=String(cString:ptr)
                memset(ptr,0,strlen(ptr))
            }
            let message=try k.wireless(op,args[1],code:code)
            return message
        }
        guard ["list","refresh","ios","apple","group","layout","wall","stop","focus","remove","task","brief"].contains(op) else{throw Issue(help)}
        return try Mailbox().request(args)
    }
}
