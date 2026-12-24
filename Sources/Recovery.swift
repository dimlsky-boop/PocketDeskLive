import Foundation

struct Beacon:Equatable {
    let name:String
    let address:String
    static func parse(_ raw:String)->[Beacon] {
        raw.split(whereSeparator:{$0.isNewline}).compactMap { row in
            let p=row.split(whereSeparator:{$0.isWhitespace}).map(String.init)
            guard p.count>=3, p[0].hasPrefix("adb-"), p[0].count<160,
                  ["_adb-tls-connect._tcp","_adb-tls-connect._tcp."].contains(p[1]),
                  LAN.endpoint(p[2]) else {return nil}
            return Beacon(name:p[0],address:p[2])
        }
    }
}
struct RetryPlan {
    var attempts=0
    var due:TimeInterval=0
    var delays:[TimeInterval] { [6,12,24,48,90,120] }
    var exhausted:Bool { attempts>=delays.count }
    mutating func take(_ now:TimeInterval)->Bool {
        guard !exhausted,now>=due else{return false}
        due=now+delays[attempts];attempts+=1;return true
    }
    mutating func success(){self=RetryPlan()}
}
extension Kit {
    func beacons()->[Beacon] { Beacon.parse((try? mdnsOutput()) ?? "") }
    func mdnsOutput()throws->String {
        let p=makeProcess(adb,args:["mdns","services"])
        let pipe=Pipe()
        p.standardOutput=pipe
        do {
            try p.run()
            let timer=DispatchWorkItem {if p.isRunning {p.terminate()}}
            DispatchQueue.global().asyncAfter(deadline:.now()+5,execute:timer)
            defer {timer.cancel()}
            let data=try pipe.fileHandleForReading.readToEnd() ?? Data()
            p.waitUntilExit()
            guard p.terminationStatus==0 else{throw Issue("ADB 未能查询局域网广播。")}
            return String(decoding:data,as:UTF8.self)
        }catch {if p.isRunning {p.terminate()};throw Issue("请检查安卓组件和 Mac 的本地网络权限。")}
    }
}
extension Desk {
    func remember(_ addr:String) {
        guard LAN.endpoint(addr) else{return}
        if addr != destination {serviceID=""}
        destination=addr
        plan.success()
        auto=true
        diagnosis="已记录本次会话的连接地址"
    }
    func retryNow(){
        guard !scanning && !recovering && !busy else{return}
        let a=destination.trimmingCharacters(in:.whitespacesAndNewlines)
        guard LAN.endpoint(a) else{diagnosis="请填写无线调试主页的内网 IP 和连接端口";return}
        remember(a)
        scan()
    }
    func reconcile(_ list:[Phone],kit k:Kit) {
        guard auto,!recovering,!busy,!hold,!pairingOpen else{return}
        if !bindings.isEmpty {recoverBindings(list,k);return}
        let now=ProcessInfo.processInfo.systemUptime
        let online=list.filter{$0.ready && LAN.wifi($0.serial)}
        // Legacy manual connections are tracked only after an explicit connect.
        // Do not adopt an arbitrary connected device after a binding is removed.
        guard !destination.isEmpty || !serviceID.isEmpty else{return}
        let named=serviceID.isEmpty ? "" : serviceID+"._adb-tls-connect._tcp"
        let up=online.contains{$0.serial==destination || $0.serial==named}
        if up {
            plan.success()
            diagnosis="已授权 · 等待或查看左侧画面"
            if (!serviceID.isEmpty && !destination.isEmpty) || now<discoveryDue {return}
        }
        guard !destination.isEmpty || !serviceID.isEmpty else{return}
        if !up {
            guard !plan.exhausted else{diagnosis="已停止重试 · 核对当前连接端口";return}
            guard plan.take(now) else{return}
            diagnosis="正在恢复连接 · 第 "+String(plan.attempts)+" 次"
        }
        discoveryDue=now+30
        recovering=true
        let old=destination,service=serviceID
        DispatchQueue.global(qos:.utility).async {
            let entries=k.beacons()
            let matched=entries.filter{service.isEmpty ? $0.address==old : $0.name==service}
            DispatchQueue.main.async {
                self.recovering=false
                guard self.auto,!self.hold,!self.busy,self.destination==old,self.serviceID==service else{return}
                if matched.count==1 {
                    self.destination=matched[0].address
                    self.serviceID=matched[0].name
                }
                guard !up else{return}
                guard service.isEmpty || matched.count==1 else {self.diagnosis="等待原手机的无线调试广播";return}
                let target=self.destination
                guard LAN.endpoint(target) else {self.diagnosis="未发现原手机广播 · 请核对连接地址";return}
                self.recovering=true
                DispatchQueue.global(qos:.utility).async {
                    let r=Result{try k.wireless("connect",target)}
                    DispatchQueue.main.async {
                        self.recovering=false
                        guard self.auto,!self.hold,self.destination==target else{return}
                        switch r {
                        case .success: self.diagnosis="连接已响应，正在核对授权";self.scan()
                        case .failure(let e):
                            self.diagnosis=e.localizedDescription
                            if e.localizedDescription.contains("不可达") && self.plan.attempts==2 {
                                LinkProbe().run(target){ [weak self] result in
                                    guard let self=self, self.destination==target, self.plan.attempts>0 else{return}
                                    if result.contains("端口可达") {self.diagnosis=result}
                                }
                            }
                            if self.plan.exhausted {self.diagnosis="重试已停止 · "+e.localizedDescription}
                        }
                    }
                }
            }
        }
    }
}
