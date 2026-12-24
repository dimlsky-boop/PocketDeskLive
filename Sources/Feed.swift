import AppKit
import SwiftUI

struct TouchMap {
    let size: CGSize
    let rect: CGRect
    init(_ size:CGSize, in box:CGSize) {
        self.size=size
        let scale=min(box.width/size.width,box.height/size.height)
        rect=CGRect(x:(box.width-size.width*scale)/2,y:(box.height-size.height*scale)/2,width:size.width*scale,height:size.height*scale)
    }
    func point(_ p:CGPoint)->[String]? {
        guard rect.contains(p) else {return nil}
        return [String(Int((p.x-rect.minX)*size.width/rect.width)),String(Int((p.y-rect.minY)*size.height/rect.height))]
    }
}

final class PhoneFeed: ObservableObject {
    let observeOnly:Bool
    init(observeOnly:Bool=false){self.observeOnly=observeOnly}
    @Published var holdNext=false
    @Published private(set) var takeoverReason=""
    private(set) var humanTakeover=false
    var automationAllowed:Bool { !humanTakeover }
    @Published var image:CGImage?
    @Published var status="正在获取画面"
    @Published var busy=false
    @Published private(set) var cooldownMS=0
    private var cooldownID=UUID()
    var cooling:Bool {cooldownMS>0}
    var unavailable:Bool {busy || cooling}
    private func resetCooldown(){cooldownID=UUID();cooldownMS=0}
    func claimHumanControl(_ reason:String="人工接管") {
        humanTakeover=true
        takeoverReason=reason
        onDuty=false
        epoch=UUID()
        status="人工接管 · "+reason
    }
    func clearHumanTakeover() {
        humanTakeover=false
        takeoverReason=""
    }

    // Interactive commands run immediately, exactly once. Only the local
    // availability indicator is updated by the timer, never the phone.
    @discardableResult func interactive(_ scope:ActionScope = .manual,
        timing:ActionTiming = .load(),_ send:() throws->Bool) rethrows ->Bool {
        guard !observeOnly,!unavailable else{return false}
        claimHumanControl("人工触控")
        guard try send() else{return false}
        let ms=timing.interactivePause(scope)
        if ms>0 {
            let marker=UUID()
            cooldownID=marker;cooldownMS=ms
            DispatchQueue.main.asyncAfter(deadline:.now() + .milliseconds(ms)){[weak self] in
                guard let self=self,self.cooldownID==marker else{return}
                self.resetCooldown()
            }
        }
        return true
    }
    @discardableResult func userInput(_ args:[String])->Bool{
        let timing=ActionTiming.load()
        return interactive(timing:timing){
            var command=args
            if command.count==6,command[0]=="swipe",let base=Int(command[5]){
                let kind:MoveKind=(command[1]==command[3] && command[2]==command[4]) ? .hold:.drag
                command[5]=String(timing.duration(kind,base:base,scope:.manual))
            }
            return input(command)
        }
    }
    @discardableResult func userPaste(_ text:String)->Bool{
        interactive{pasteDraft(text)}
    }
    func launchFromPanel(){
        interactive{requestWeCom()}
    }
    @Published var black=false
    static func blank(_ image:CGImage)->Bool {
        let w=48,h=96
        var data=[UInt8](repeating:0,count:w*h)
        return data.withUnsafeMutableBytes { bytes in
            guard let ctx=CGContext(data:bytes.baseAddress,width:w,height:h,bitsPerComponent:8,bytesPerRow:w,space:CGColorSpaceCreateDeviceGray(),bitmapInfo:0) else{return false}
            ctx.interpolationQuality = .high
            ctx.draw(image,in:CGRect(x:0,y:0,width:w,height:h))
            return bytes.allSatisfy{$0<6}
        }
    }
    private var token=UUID()
    private var serial=""
    private var kit:Kit?
    private var lastFrame=Date.distantPast
    @Published var quality:Quality = .auto
    @Published private(set) var detail=""
    @Published private(set) var meter="正在连接"
    @Published private(set) var peak=0
    @Published private(set) var rtt:Int?
    private var video:VideoLink?
    private var target=CGSize.zero
    var onDuty=false
    private var primary=true
    private var degraded=false
    private var attempt=0
    private var lastProbe=Date.distantPast
    private var videoDelay=0.0
    private var frames=0,bytes=0,delivered=0
    private var hw=false
    private var stamp=Date()
    private var started=Date()
    private var ticker:Timer?
    private var checks=0
    private var probing=false
    private var linkOK:Bool {
        Date().timeIntervalSince(lastFrame)<4 || (video != nil && Date().timeIntervalSince(lastProbe)<5)
    }
    var stream:Bool {video != nil}
    var fresh:Bool { !black && image != nil && !suspended && !unavailable && linkOK && videoDelay<0.5 }
    func change(_ q:Quality){
        quality=q
        if !suspended {start(serial,kit,primary)}
    }
    func select(_ value:Bool){
        if !onDuty && value != primary && !suspended && quality != .still {start(serial,kit,value)}
        else {primary=value}
    }
    private func probe(_ id:UUID){
        guard let k=kit,!probing,video != nil else{return}
        let device=serial,t=Date()
        probing=true
        DispatchQueue.global(qos:.utility).async { [weak self] in
            let size=Self.call(k,device,["shell","wm","size"]).flatMap{PhoneSize.parse(String(decoding:$0,as:UTF8.self))}
            let elapsed=Int(Date().timeIntervalSince(t)*1000)
            DispatchQueue.main.async {
                guard let me=self,me.token==id,me.video != nil else{return}
                me.probing=false
                if let size=size {
                    me.target=size;me.lastProbe=Date();me.rtt=elapsed;me.checks=0
                } else {
                    me.checks+=1;me.rtt=nil
                    if me.checks>=2 {me.video?.cancel()}
                }
            }
        }
    }
    private func tick(_ id:UUID) {
        guard token==id,let v=video else{return}
        if Date().timeIntervalSince(lastProbe)>2.8 {probe(id)}
        guard let img=image else {
            if Date().timeIntervalSince(started)>21 {v.cancel()}
            return
        }
        let elapsed=max(Date().timeIntervalSince(stamp),0.01)
        let fps=Int((Double(delivered)/elapsed).rounded())
        peak=max(peak,fps)
        meter=String(format:"%d FPS  ·  %.2f Mbps",fps,Double(bytes)*8/elapsed/1e6)
        status=black ? "黑屏 · 等待唤醒":(frames==0 ? "H.264 · 等待变化":"H.264 · "+meter)
        detail="\(img.width) × \(img.height)  ·  "+(hw ? "硬件解码":"系统解码")+"  ·  峰值 \(peak) FPS"
        if !linkOK {status="连接待确认 · 已停触控"}
        if videoDelay>=0.5 && frames>0 {status="画面积压 · 已停触控"}
        stamp=Date();frames=0;bytes=0;delivered=0
    }
    private func begin(_ k:Kit) {
        let id=token,device=serial
        let profile=quality.profile(active:primary,degraded:degraded)
        let v=VideoLink()
        video=v;status="正在连接 H.264";meter="等待视频帧"
        detail="目标 \(profile.0) px · \(profile.1) FPS"
        stamp=Date();started=stamp;frames=0;bytes=0;delivered=0
        videoDelay=0;checks=0;probing=false
        probe(id)
        ticker=Timer.scheduledTimer(withTimeInterval:1,repeats:true){[weak self] _ in self?.tick(id)}
        if let timer=ticker {RunLoop.main.add(timer,forMode:.common)}
        queue.async { [weak self] in
            var reason="视频已中断"
            do {
                try v.run(k,device,profile,observeOnly:self?.observeOnly ?? true,frame:{ [weak self] img in
                    guard let me=self,me.token==id,me.video===v else{return}
                    let dark=Self.blank(img)
                    if let old=me.image,old.width != img.width || old.height != img.height {me.epoch=UUID()}
                    if me.black != dark {me.black=dark;me.epoch=UUID()}
                    if me.image==nil {me.status="H.264 · 已连接";me.stamp=Date()}
                    me.image=img;me.lastFrame=Date();me.delivered+=1
                },stats:{[weak self] n,hw,lag in
                    guard let me=self,me.token==id,me.video===v else{return}
                    me.frames+=1;me.bytes+=n;me.hw=hw;me.videoDelay=lag
                })
            } catch {reason=error.localizedDescription}
            let failure=reason
            DispatchQueue.main.async {
                guard let me=self,me.token==id,me.video===v else{return}
                me.ticker?.invalidate();me.ticker=nil;me.video=nil;me.epoch=UUID()
                me.image=nil;me.black=false;me.lastFrame = .distantPast;me.lastProbe = .distantPast
                me.busy=false;me.token=UUID()
                let next=me.token
                if Date().timeIntervalSince(me.started)>45 {me.attempt=0}
                if me.attempt<2 && !failure.contains("需要随官方") {
                    me.attempt+=1;me.degraded=true
                    me.status="恢复视频 \(me.attempt)/2";me.detail=failure;me.meter="暂停触控"
                    DispatchQueue.main.asyncAfter(deadline:.now()+Double(me.attempt*2)){
                        if me.token==next && !me.suspended {me.begin(k)}
                    }
                } else {
                    me.detail=failure;me.meter="已回退截图";me.rtt=nil
                    me.pull(next)
                }
            }
        }
    }
    func readingImage(_ completion:@escaping(CGImage?)->Void){
        guard fresh,let frame=image else{completion(nil);return}
        guard stream,let k=kit else{completion(frame);return}
        let device=serial,id=token
        DispatchQueue.global(qos:.userInitiated).async { [weak self] in
            var shot:CGImage?
            if let data=Self.call(k,device,["exec-out","screencap","-j"]),
               let src=CGImageSourceCreateWithData(data as CFData,nil),CGImageSourceGetStatus(src) == .statusComplete {
                shot=CGImageSourceCreateImageAtIndex(src,0,nil)
            }
            let result=shot
            DispatchQueue.main.async {
                guard let me=self,me.token==id,me.fresh else{completion(nil);return}
                completion(result ?? me.image)
            }
        }
    }
    @Published var epoch=UUID()
    private var misses=0
    private var codec=""
    private var queue=DispatchQueue(label:"studio.frames",qos:.userInitiated)
    private var suspended=false
    private var gate=InputGate()
    func start(_ id:String,_ kit:Kit?,_ selected:Bool=true) {
        stop()
        clearHumanTakeover()
        codec=""; serial=id; self.kit=kit; suspended=false
        status="正在获取画面"
        primary=selected;attempt=0;degraded=false;peak=0;detail="";rtt=nil;target = .zero
        if let k=kit,quality != .still {begin(k)}
        else {meter="截图模式";pull(token)}
    }
    func stop() {
        resetCooldown()
        holdNext=false
        ticker?.invalidate();ticker=nil;video?.cancel();video=nil;lastProbe = .distantPast;videoDelay=0
        detail="";meter="已暂停";rtt=nil
        token=UUID(); epoch=UUID(); black=false; image=nil; busy=false; suspended=true
        status="画面已暂停"; lastFrame = .distantPast
    }
    static func safeText(_ s:String)->String? {
        guard (1...80).contains(s.utf8.count),s.utf8.allSatisfy({(65...90).contains($0) || (97...122).contains($0) || (48...57).contains($0) || $0==32}), !s.trimmingCharacters(in:.whitespaces).isEmpty else{return nil}
        return s.replacingOccurrences(of:" ",with:"%s")
    }
    static func call(_ k:Kit,_ serial:String,_ args:[String])->Data? {
        let p=k.makeProcess(k.adb,args:["-s",serial]+args)
        let pipe=Pipe()
        p.standardOutput=pipe
        do {
            try p.run()
            let duration:Double=args.first=="exec-out" ? 22:7
            let timeout=DispatchWorkItem { if p.isRunning { p.terminate() } }
            DispatchQueue.global().asyncAfter(deadline:.now()+duration,execute:timeout)
            defer {timeout.cancel()}
            let data=try pipe.fileHandleForReading.readToEnd() ?? Data()
            p.waitUntilExit()
            return p.terminationStatus==0 ? data:nil
        } catch { if p.isRunning {p.terminate()}; return nil }
    }
    func pull(_ id:UUID) {
        guard token==id, !suspended, let k=kit else{return}
        let device=serial
        let preferred=codec
        queue.async { [weak self] in
            let stamp=ProcessInfo.processInfo.systemUptime
            let captured:(CGImage?,String)=autoreleasepool {
                let methods=preferred.isEmpty ? ["-j","--jpeg","-p"]:[preferred]
                for option in methods {
                    guard let data=Self.call(k,device,["exec-out","screencap",option]),data.count>40,
                          let src=CGImageSourceCreateWithData(data as CFData,nil),CGImageSourceGetStatus(src) == .statusComplete,
                          let img=CGImageSourceCreateImageAtIndex(src,0,[kCGImageSourceShouldCacheImmediately:true] as CFDictionary) else{
                        if ProcessInfo.processInfo.systemUptime-stamp>6 {break}
                        continue
                    }
                    return (img,option)
                }
                return (nil,preferred)
            }
            let picture=captured.0
            let elapsed=ProcessInfo.processInfo.systemUptime-stamp
            DispatchQueue.main.async {
                guard let me=self,me.token==id else{return}
                me.codec=captured.1
                let dark=picture.map(Self.blank) ?? false
                if (picture==nil && me.image != nil) || (dark && !me.black) {me.epoch=UUID()}
                if dark != me.black {me.black=dark}
                me.misses=picture==nil ? min(me.misses+1,5):0
                me.image=picture
                me.lastFrame=picture == nil ? .distantPast:Date()
                me.status=dark ? "黑屏 · 等待唤醒" : picture == nil ? "未收到画面 · 重连中":String(format:"%@ · %.1f 秒",me.codec=="-p" ? "PNG":"JPEG",elapsed)
                me.busy=false
                DispatchQueue.main.asyncAfter(deadline:.now()+(picture == nil ? min(12,Double(me.misses*2)):(dark ? 2:0.55))){[weak me] in me?.pull(id)}
            }
        }
    }
    func pasteDraft(_ text:String)->Bool {
        guard !observeOnly else{return false}
        guard fresh,(primary || onDuty),let link=video,VideoLink.clipboardPacket(text) != nil,
              gate.accept(["paste",text],now:ProcessInfo.processInfo.systemUptime) else{return false}
        epoch=UUID()
        return link.paste(text)
    }
    func openWeCom(){_ = requestWeCom()}
    private func requestWeCom()->Bool{
        guard !observeOnly,let k=kit,!unavailable,!suspended,!black else{return false}
        let isVideo=stream,device=serial
        let id=isVideo ? token:UUID()
        token=id;busy=true;if !isVideo {image=nil};epoch=UUID();status="正在打开手机企业微信"
        DispatchQueue.global(qos:.userInitiated).async {
            let intent=["-a","android.intent.action.MAIN","-c","android.intent.category.LAUNCHER"]
            let pkg="com.tencent.wework"
            let resolved=Self.call(k,device,["shell","cmd","package","resolve-activity","--brief"]+intent+[pkg])
            let component=resolved.flatMap{String(data:$0,encoding:.utf8)}?.split(separator:"\n").last.map(String.init)
            var target=["-p",pkg]
            if let c=component,c.hasPrefix(pkg+"/"),c.range(of:"^com[.]tencent[.]wework/[a-zA-Z0-9_.]+$",options:.regularExpression) != nil {
                target=["-n",c]
            }
            let result=Self.call(k,device,["shell","am","start","-f","0x10200000"]+intent+target)
            DispatchQueue.main.asyncAfter(deadline:.now()+0.9){[weak self] in
                guard let me=self,me.token==id else{return}
                if result==nil {me.status="未确认启动，正在检查画面"}
                if isVideo {me.busy=false}else{me.pull(id)}
            }
        }
        return true
    }
    @discardableResult func input(_ args:[String])->Bool {
        guard !observeOnly else{return false}
        guard !black || args==["keyevent","224"] else{return false}
        guard let k=kit,let pic=image,!unavailable,!suspended,linkOK,videoDelay<0.5 else{return false}
        let isVideo=stream
        var action=args
        if isVideo {
            guard let mapped=PhoneSize.mapped(args,frame:CGSize(width:pic.width,height:pic.height),phone:target) else{status="尺寸待核对 · 已停触控";return false}
            action=mapped
        }
        guard gate.accept(action,now:ProcessInfo.processInfo.systemUptime) else{return false}
        let command=action
        epoch=UUID()
        let id=isVideo ? token:UUID(), device=serial
        token=id; busy=true; status="等待手机响应"
        DispatchQueue.global(qos:.userInitiated).async {
            let ok=Self.call(k,device,["shell","input"]+command) != nil
            DispatchQueue.main.asyncAfter(deadline:.now()+0.2) { [weak self] in
                guard let me=self, me.token==id else{return}
                if !ok {me.stop(); me.status="操作失败 · 暂停后恢复"; return}
                if isVideo {me.busy=false}else{me.pull(id)}
            }
        }
        return true
    }
}

struct InputGate {
    static let minimumMS=1000
    private var next:TimeInterval=0
    private var previous=[String]()
    private var repeatAfter:TimeInterval=0
    mutating func accept(_ args:[String],now:TimeInterval)->Bool {
        // Different durations must not bypass the duplicate-gesture cooldown.
        let key=args.first=="swipe" && args.count==6 ? Array(args.prefix(5)):args
        guard now >= next, key != previous || now >= repeatAfter else {return false}
        previous=key
        next=now+Double(Self.minimumMS)/1000
        repeatAfter=now+2.0
        return true
    }
}

extension Kit {
    static func unique(_ list:[Phone],identify:(Phone)->String)->[Phone] {
        let ready=list.filter(\.ready)
        guard ready.count>1 else{return list}
        var seen=Set<String>()
        return list.filter{ p in
            guard p.ready,!Phone.virtual(p.serial),ready.contains(where:{$0.model==p.model && $0.serial != p.serial}) else{return true}
            let key=identify(p).trimmingCharacters(in:.whitespacesAndNewlines)
            guard key.range(of:"^[A-Za-z0-9_-]{6,80}$",options:.regularExpression) != nil,
                  !["unknown","0123456789abcdef","1234567890abcdef"].contains(key.lowercased()),Set(key).count>1 else{return true}
            return seen.insert(p.model+"|"+key).inserted
        }
    }
    func studioPhones() throws -> [Phone] {
        try Self.unique(phones()){ phone in
            guard let data=PhoneFeed.call(self,phone.serial,["shell","getprop","ro.serialno"]) else{return ""}
            return String(decoding:data,as:UTF8.self)
        }
    }
}

extension PhoneFeed {
    var taskKit:Kit? {(primary || onDuty) && stream ? kit:nil}
    var taskDevice:String {serial}
    var taskSize:CGSize? {
        guard let pic=image,pic.width<pic.height,target.width>0,target.height>target.width,
              abs((CGFloat(pic.width)/CGFloat(pic.height))/(target.width/target.height)-1)<0.03 else{return nil}
        return target
    }
}
