import Foundation
import Darwin
import CryptoKit
import CoreGraphics

private func clockNow()->Double {ProcessInfo.processInfo.systemUptime}

struct PacketHeader {
    let session:Bool
    let length:Int
    let pts:UInt64?
    init(_ data:Data)throws {
        guard data.count==12 else{throw Issue("帧头长度错误")}
        session=data[0]&0x80 != 0
        length=data.suffix(4).reduce(0){$0*256+Int($1)}
        guard length>0,length<=8*1024*1024 else{throw Issue("视频帧长度无效")}
        pts=data[0]&0xc0==0 ? data.prefix(8).reduce(UInt64(0)){$0<<8 | UInt64($1)} & 0x1fffffffffffffff:nil
    }
}

// Loopback only. One thread reads one video socket. Shutdown never reuses a descriptor.
final class VideoLink {
    private let lock=NSLock()
    private var cancelled=false,fd:Int32 = -1
    private var control:Int32 = -1
    static func clipboardPacket(_ text:String)->Data? {
        guard !text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty,text.count<=240,text.utf8.count<=1024,
              text.rangeOfCharacter(from:CharacterSet.controlCharacters.union(.newlines))==nil else{return nil}
        // scrcpy SET_CLIPBOARD. Paste once; never issue a return key.
        var data=Data([9]+[UInt8](repeating:0,count:8)+[1])
        var length=UInt32(text.utf8.count).bigEndian
        withUnsafeBytes(of:&length){data.append(contentsOf:$0)}
        data.append(contentsOf:text.utf8)
        return data
    }
    func paste(_ text:String)->Bool {
        guard let data=Self.clipboardPacket(text) else{return false}
        return lock.withLock {
            guard !cancelled,control>=0 else{return false}
            let n=data.withUnsafeBytes{Darwin.send(control,$0.baseAddress!,data.count,MSG_DONTWAIT)}
            if n != data.count {Darwin.close(control);control = -1;return false}
            return true
        }
    }
    private func openControl(_ port:UInt16)throws {
        let s=Darwin.socket(AF_INET,SOCK_STREAM,0)
        guard s>=0 else{throw Issue("无法建立文字通道")}
        var flag:Int32=1
        var addr=sockaddr_in()
        addr.sin_len=UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family=sa_family_t(AF_INET)
        addr.sin_port=port.bigEndian
        addr.sin_addr.s_addr=inet_addr("127.0.0.1")
        guard setsockopt(s,SOL_SOCKET,SO_NOSIGPIPE,&flag,socklen_t(MemoryLayout<Int32>.size))==0,
              withUnsafePointer(to:&addr,{p in p.withMemoryRebound(to:sockaddr.self,capacity:1){Darwin.connect(s,$0,socklen_t(MemoryLayout<sockaddr_in>.size))}})==0 else{
            Darwin.close(s);throw Issue("文字通道连接失败")
        }
        lock.withLock{control=s}
    }
    private var pending:CGImage?
    private var queued=false
    private var stopped:Bool {lock.withLock{cancelled}}
    func cancel(){
        lock.withLock{
            cancelled=true
            if fd>=0 {_=Darwin.shutdown(fd,SHUT_RDWR)}
            pending=nil
        }
    }
    private func closeSocket(){
        lock.withLock{if control>=0 {Darwin.close(control);control = -1};if fd>=0 {_=Darwin.close(fd);fd = -1}}
    }
    private func take(_ count:Int,timeout:Int32=6000)throws->Data {
        var data=Data(count:count)
        try data.withUnsafeMutableBytes{ (ptr:UnsafeMutableRawBufferPointer) in
            var pos=0
            while pos<count {
                var event=pollfd(fd:fd,events:Int16(POLLIN),revents:0)
                guard !stopped,poll(&event,1,timeout)>0 else{throw Issue("视频读取超时")}
                let n=Darwin.recv(fd,ptr.baseAddress!.advanced(by:pos),count-pos,0)
                guard n>0 else{throw Issue("视频连接已关闭")}
                pos+=n
            }
        }
        return data
    }
    private func connectLocal(_ port:UInt16,_ process:Process)throws {
        for _ in 0..<65 {
            guard !stopped,process.isRunning else{throw Issue("手机视频服务退出")}
            let s=Darwin.socket(AF_INET,SOCK_STREAM,0)
            guard s>=0 else{throw Issue("无法创建本地连接")}
            lock.withLock{fd=s}
            var addr=sockaddr_in()
            addr.sin_len=UInt8(MemoryLayout<sockaddr_in>.size)
            addr.sin_family=sa_family_t(AF_INET)
            addr.sin_port=port.bigEndian
            addr.sin_addr.s_addr=inet_addr("127.0.0.1")
            let r=withUnsafePointer(to:&addr){p in p.withMemoryRebound(to:sockaddr.self,capacity:1){Darwin.connect(s,$0,socklen_t(MemoryLayout<sockaddr_in>.size))}}
            if r==0,(try? take(1,timeout:1800))==Data([0]) {return}
            closeSocket()
            Thread.sleep(forTimeInterval:0.12)
        }
        throw Issue("等待视频握手超时")
    }
    private func show(_ image:CGImage,_ output:@escaping(CGImage)->Void) {
        let schedule=lock.withLock { ()->Bool in
            pending=image
            if queued {return false}
            queued=true;return true
        }
        if schedule {DispatchQueue.main.async { [weak self] in
            guard let me=self else{return}
            let pic=me.lock.withLock { ()->CGImage? in
                defer {me.queued=false;me.pending=nil}
                return me.pending
            }
            if let pic=pic {output(pic)}
        }}
    }
    func run(_ k:Kit,_ serial:String,_ profile:(Int,Int,Int),observeOnly:Bool=false,frame:@escaping(CGImage)->Void,stats:@escaping(Int,Bool,Double)->Void)throws {
        let jar=k.scrcpy.deletingLastPathComponent().appendingPathComponent("scrcpy-server")
        guard let bytes=try? Data(contentsOf:jar),SHA256.hash(data:bytes).map({String(format:"%02x",$0)}).joined()=="7adb82c9634e015df3b34d7eef44a2a0fde4cd2a5d302a886e438e47f15c1739" else{throw Issue("需要随官方 5.1 版提供的服务端")}
        let id=String(format:"%08x",UInt32.random(in:1...0x7fffffff))
        let path="/data/local/tmp/pocketdesk-"+id+".jar"
        func adb(_ args:[String])->String? {
            PhoneFeed.call(k,serial,args).map{String(decoding:$0,as:UTF8.self).trimmingCharacters(in:.whitespacesAndNewlines)}
        }
        guard !stopped,adb(["push",jar.path,path]) != nil else{throw Issue("无法准备手机视频组件")}
        var installed=true
        defer{if installed {_=adb(["shell","rm","-f",path])}}
        guard !stopped,let answer=adb(["forward","tcp:0","localabstract:scrcpy_"+id]),let port=UInt16(answer),port>0 else{throw Issue("ADB 视频通道建立失败")}
        var forwarded=true
        defer {if forwarded {_=adb(["forward","--remove","tcp:"+String(port)])}}
        let args=["-s",serial,"shell","CLASSPATH="+path,"app_process","/","com.genymobile.scrcpy.Server","5.1","scid="+id,"tunnel_forward=true","audio=false",observeOnly ? "control=false":"control=true","clipboard_autosync=false","power_on=false","cleanup=false","send_device_meta=false","video_codec=h264","max_size="+String(profile.0),"max_fps="+String(profile.1),"video_bit_rate="+String(profile.2)]
        let p=k.makeProcess(k.adb,args:args)
        guard !stopped else{return}
        try p.run()
        defer {closeSocket();if p.isRunning {p.terminate()}}
        try connectLocal(port,p)
        if !observeOnly {try openControl(port)}
        let codec=try take(4)
        guard codec==Data("h264".utf8) else {throw Issue("视频编码未匹配")}
        DispatchQueue.global(qos:.utility).async{
            _=PhoneFeed.call(k,serial,["forward","--remove","tcp:"+String(port)])
            _=PhoneFeed.call(k,serial,["shell","rm","-f",path])
        }
        installed=false;forwarded=false
        let decoder=AVCDecoder()
        var seen=false,baseline=Double.infinity,delay=0.0,lagSince:Double?
        while !stopped {
            if seen {
                var event=pollfd(fd:fd,events:Int16(POLLIN),revents:0)
                if poll(&event,1,1000)==0 {
                    if !p.isRunning {throw Issue("手机视频服务停止")}
                    continue
                }
            }
            let h=try PacketHeader(take(12,timeout:10000))
            if h.session {baseline = .infinity;lagSince=nil;continue}
            let packet=try take(h.length)
            let now=clockNow()
            if let t=h.pts {
                let delta=now-Double(t)/1e6
                baseline=min(baseline,delta)
                delay=max(0,delta-baseline)
                if delay>0.65 {
                    if lagSince==nil {lagSince=now}
                    if now-(lagSince ?? now)>2.5 {throw Issue("视频持续积压")}
                } else {lagSince=nil}
            }
            let img=try autoreleasepool{try decoder.decode(packet)}
            if let image=img {
                seen=true
                let hw=decoder.hardware,amount=h.length,extra=delay
                DispatchQueue.main.async {stats(amount,hw,extra)}
                show(image,frame)
            }
        }
    }
}
