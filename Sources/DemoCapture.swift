import AVFoundation
import AppKit
import ImageIO
import UniformTypeIdentifiers

struct DemoFrame {
    let time:Double
    let data:Data
    var image:CGImage? {
        guard let source=CGImageSourceCreateWithData(data as CFData,nil) else{return nil}
        return CGImageSourceCreateImageAtIndex(source,0,nil)
    }
    static func jpeg(_ image:CGImage)->Data?{
        let bytes=NSMutableData()
        guard let target=CGImageDestinationCreateWithData(bytes,UTType.jpeg.identifier as CFString,1,nil) else{return nil}
        let options=[kCGImageDestinationLossyCompressionQuality:0.83,kCGImageDestinationImageMaxPixelSize:1440] as CFDictionary
        CGImageDestinationAddImage(target,image,options)
        return CGImageDestinationFinalize(target) ? bytes as Data:nil
    }
}

// Consecutive similar frames vote for a settled screen. Keep one pending transition.
struct DemoBuffer {
    static let limit=300.0
    private(set) var frames=[DemoFrame]()
    private var signature=[UInt8]()
    private var pending:(at:Double,image:CGImage,values:[UInt8])?
    private var bytes=0
    private(set) var warnings=[String]()
    private(set) var full=false
    mutating func warn(_ message:String){if !warnings.contains(message){warnings.append(message)}}
    static func fingerprint(_ image:CGImage)->[UInt8] {
        let w=72,h=112
        var result=[UInt8](repeating:0,count:w*h)
        result.withUnsafeMutableBytes{ ptr in
            guard let ctx=CGContext(data:ptr.baseAddress,width:w,height:h,bitsPerComponent:8,bytesPerRow:w,space:CGColorSpaceCreateDeviceGray(),bitmapInfo:0) else{return}
            ctx.interpolationQuality = .medium
            ctx.draw(image,in:CGRect(x:0,y:0,width:w,height:h))
        }
        return result
    }
    static func differs(_ a:[UInt8],_ b:[UInt8])->Bool {
        if a.count != b.count {return true}
        var hits=0
        for i in a.indices where abs(Int(a[i])-Int(b[i]))>19 {
            hits+=1
            if hits>=70{return true}
        }
        return false
    }
    private mutating func commit(_ pic:CGImage,_ time:Double,_ sig:[UInt8]){
        pending=nil
        guard !full else{return}
        guard let data=DemoFrame.jpeg(pic) else{warn("部分关键帧未能编码");return}
        guard frames.count<100,bytes+data.count<=40*1024*1024 else{full=true;warn("已到关键帧上限，请分段示范");return}
        bytes+=data.count;signature=sig
        frames.append(DemoFrame(time:time,data:data))
    }
    mutating func add(_ pic:CGImage,at time:Double){
        guard !full else{return}
        if PhoneFeed.blank(pic){warn("出现黑屏，画面可能缺失");pending=nil;return}
        let sig=Self.fingerprint(pic)
        guard !frames.isEmpty else {commit(pic,time,sig);return}
        if !Self.differs(sig,signature){pending=nil;return}
        if let prior=pending,!Self.differs(prior.values,sig){
            commit(pic,prior.at,sig)
        }else{pending=(time,pic,sig)}
    }
    mutating func finish(){
        if let p=pending {commit(p.image,p.at,p.values)}
    }
    // Some Macs lack the Motion JPEG video decoder. Read individual JPEG samples there.
    static func jpegMovie(_ asset:AVAsset,track:AVAssetTrack,duration:Double,progress:(Double)->Void)throws->DemoBuffer {
        let reader=try AVAssetReader(asset:asset)
        let out=AVAssetReaderTrackOutput(track:track,outputSettings:nil)
        guard reader.canAdd(out) else{throw Issue("无法读取视频轨道")}
        reader.add(out)
        guard reader.startReading() else{throw Issue("视频无法解码")}
        defer{reader.cancelReading()}
        var buffer=DemoBuffer(),next=0.0
        while !buffer.full,let sample=out.copyNextSampleBuffer(){
            try Task.checkCancellation()
            let time=sample.presentationTimeStamp.seconds
            guard time.isFinite,time>=next-0.001,time<=duration,let block=sample.dataBuffer else{continue}
            next=time+1.0/3
            autoreleasepool{
                let count=CMBlockBufferGetDataLength(block)
                guard count>0,count<=32*1024*1024 else{buffer.warn("视频帧过大");return}
                var data=Data(count:count)
                let status=data.withUnsafeMutableBytes{p in CMBlockBufferCopyDataBytes(block,atOffset:0,dataLength:count,destination:p.baseAddress!)}
                let opts=[kCGImageSourceCreateThumbnailFromImageAlways:true,kCGImageSourceThumbnailMaxPixelSize:1440,kCGImageSourceCreateThumbnailWithTransform:true] as CFDictionary
                guard status==noErr,let src=CGImageSourceCreateWithData(data as CFData,nil),let img=CGImageSourceCreateThumbnailAtIndex(src,0,opts) else{buffer.warn("部分视频帧无法读取");return}
                buffer.add(img,at:time)
            }
            progress(time/duration)
        }
        if reader.status == .failed {buffer.warn("视频轨道提前中断")}
        buffer.finish()
        return buffer
    }
    static func movie(_ url:URL,progress:@escaping (Double)->Void)async throws->DemoBuffer {
        guard url.isFileURL,["mov","mp4","m4v"].contains(url.pathExtension.lowercased()) else{throw Issue("请选择本地 MP4、MOV 或 M4V 视频。")}
        let asset=AVURLAsset(url:url)
        guard let duration=try? await asset.load(.duration).seconds,duration.isFinite,duration>0,
              let tracks=try? await asset.loadTracks(withMediaType:.video),!tracks.isEmpty else{throw Issue("没有可读取的视频轨道，请检查格式或重新导出。")}
        guard duration<=limit else{throw Issue("单段最多 5 分钟，请裁剪为单个任务后导入。")}
        if let track=tracks.first,let formats=try? await track.load(.formatDescriptions),
           formats.first?.mediaSubType.rawValue==kCMVideoCodecType_JPEG,
           (try? await track.load(.preferredTransform)) == .identity {
            return try jpegMovie(asset,track:track,duration:duration,progress:progress)
        }
        let gen=AVAssetImageGenerator(asset:asset)
        gen.appliesPreferredTrackTransform=true
        gen.maximumSize=CGSize(width:1440,height:1440)
        gen.requestedTimeToleranceAfter=CMTime(seconds:0.12,preferredTimescale:600)
        gen.requestedTimeToleranceBefore=CMTime(seconds:0.32,preferredTimescale:600)
        var times=Array(stride(from:0.0,to:duration,by:1.0/3))
        if duration-(times.last ?? 0)>0.18 {times.append(duration-0.05)}
        var buffer=DemoBuffer()
        for (i,t) in times.enumerated(){
            try Task.checkCancellation()
            if let result=try? await gen.image(at:CMTime(seconds:t,preferredTimescale:600)){
                autoreleasepool{buffer.add(result.image,at:t)}
            }else{buffer.warn("部分视频帧无法读取")}
            if i>=12 && buffer.frames.isEmpty && buffer.warnings.contains("部分视频帧无法读取"){
                throw Issue("系统未能解码视频，请重新导出为兼容的 MP4 或 MOV。")
            }
            if i%5==0 {progress(t/duration)}
            if buffer.full {break}
        }
        buffer.finish()
        return buffer
    }
    static func read(_ image:CGImage)throws->[Line]{
        try Reading.scan(image,region:CGRect(x:0,y:0,width:1,height:1))
    }
    func review(phone:Bool,read:(CGImage)throws->[Line]=DemoBuffer.read,progress:@escaping (Double)->Void)throws->DemoResult {
        guard !frames.isEmpty else{throw Issue("没有收到可用画面。请检查视频或手机连接并重试。")}
        var report=DemoReview(fromPhone:phone,warnings:warnings)
        var pics=[UUID:Data]()
        for (i,f) in frames.enumerated(){
            try Task.checkCancellation()
            let scene:DemoScene=autoreleasepool {
                guard let image=f.image,let lines=try? read(image) else{return .unread}
                return DemoScene.classify(lines)
            }
            let step=DemoMoment(f.time,scene,report.steps.last?.scene)
            report.steps.append(step)
            if scene == .blocked {report.warnings.append("检测到安全提示，未保留该帧及后续画面");break}
            pics[step.id]=f.data
            progress(Double(i+1)/Double(frames.count))
        }
        report.name=(report.outcome?.rawValue ?? "操作示范")+" "+Date().formatted(date:.omitted,time:.shortened)
        return DemoResult(draft:report,pictures:pics)
    }
}
struct DemoResult {
    var draft:DemoReview
    var pictures:[UUID:Data]
}

@MainActor final class DemoSession:ObservableObject {
    @Published var draft=DemoReview()
    @Published var pictures=[UUID:Data]()
    @Published var selected:UUID?
    @Published var recording=false
    @Published var analyzing=false
    @Published var message=""
    @Published var fraction=0.0
    @Published var dirty=false
    @Published var device=""
    var busy:Bool {recording || analyzing}
    let feed=PhoneFeed(observeOnly:true)
    private var buffer=DemoBuffer()
    private var start=0.0
    private var last=0.0
    private var task:Task<Void,Never>?
    private var generation=UUID()
    func cancel(){
        generation=UUID();task?.cancel();task=nil
        if recording {feed.stop()}
        buffer=DemoBuffer();recording=false;analyzing=false;message="已停止"
    }
    func load(_ item:DemoReview=DemoReview()){
        cancel();pictures=[:];draft=item;selected=item.steps.first?.id;dirty=false
        message=item.steps.isEmpty ? "":"已载入文字记录，历史画面未保存"
    }
    func begin(_ serial:String,_ kit:Kit){
        guard !busy,!serial.isEmpty else{return}
        load();device=serial;recording=true
        start=ProcessInfo.processInfo.systemUptime;last=start
        message="正在连接，看到首帧后请在手机操作"
        feed.start(serial,kit)
    }
    func tick(online:Bool){
        guard recording else{return}
        let now=ProcessInfo.processInfo.systemUptime
        let t=now-start
        if !online {finish("设备离线，已提前停止");return}
        if t>=DemoBuffer.limit {finish("达到 5 分钟上限，已停止");return}
        if feed.black {finish("手机黑屏，已提前停止");return}
        if feed.fresh,let frame=feed.image {
            if !buffer.frames.isEmpty && now-last>2 {buffer.warn("画面曾中断，请核对步骤")}
            last=now
            buffer.add(frame,at:t)
            message="观察中 · \(Int(t)) 秒 · 已提取 \(buffer.frames.count) 个关键画面"
            if buffer.full {finish()}
        }else if now-last>(buffer.frames.isEmpty ? 25:5){finish("未收到有效画面，已停止")}
        else {message="等待画面 · "+feed.status}
    }
    func finish(_ reason:String?=nil){
        guard recording else{return}
        if let reason=reason {buffer.warn(reason)}
        feed.stop();recording=false;buffer.finish()
        let copy=buffer;buffer=DemoBuffer()
        guard !copy.frames.isEmpty else{message=(reason ?? "没有采集到画面")+"，请检查连接后重试。";return}
        run(nil,copy)
    }
    func run(_ url:URL?,_ live:DemoBuffer=DemoBuffer()){
        guard !busy else{return}
        let key=UUID();generation=key;analyzing=true;fraction=0
        message=url==nil ? "正在分析手机示范":"正在读取视频"
        let progress:(Double)->Void={ [weak self] n in
            DispatchQueue.main.async {
                guard let self=self,self.generation==key,self.analyzing else{return}
                self.fraction=n
                self.message=(n<0.5 ? "提取关键画面":"本机识别与复盘")+" · \(Int(n*100))%"
            }
        }
        task=Task{[weak self] in
            let work=Task.detached(priority:.userInitiated){ () throws ->DemoResult in
                var batch=live
                if let url=url {batch=try await DemoBuffer.movie(url){progress($0*0.5)}}
                return try batch.review(phone:url==nil){progress(0.5+$0*0.5)}
            }
            let result=await withTaskCancellationHandler(operation:{await work.result},onCancel:{work.cancel()})
            guard let self=self,self.generation==key else{return}
            self.analyzing=false;self.task=nil
            switch result {
            case .success(let value):
                self.draft=value.draft;self.pictures=value.pictures;self.selected=value.draft.steps.first?.id
                self.dirty=true;self.message="复盘完成 · \(value.draft.steps.count) 个关键画面"
            case .failure(let error):self.message=error.localizedDescription
            }
        }
    }
    func summarize(){
        guard !busy else{return}
        let item=draft,key=UUID();generation=key;analyzing=true;fraction=0;message="本机模型正在复盘…"
        task=Task{[weak self] in
            let result=try? await item.analyze()
            guard let self=self,self.generation==key else{return}
            self.analyzing=false;self.task=nil
            if let text=result {self.draft.insight=text;self.dirty=true;self.message="已生成复盘建议，请人工核实"}
            else {self.message="本机模型暂不可用，已保留规则分析"}
        }
    }
}
