import Foundation
import VideoToolbox
import CoreImage

struct AVC {
    // Split Annex B, including three-byte delimiters.
    static func units(_ data:Data)->[Data] {
        data.withUnsafeBytes { (p:UnsafeRawBufferPointer) in
            var result=[Data](), start:Int?, i=0
            while i+2<p.count {
                if p[i+2]>1 {i+=3;continue}
                if p[i]==0 && p[i+1]==0 && p[i+2]==1 {
                    if let s=start {
                        let end=i>s && p[i-1]==0 ? i-1:i
                        if end>s {result.append(Data(p[s..<end]))}
                    }
                    i+=3; start=i
                } else {i+=1}
            }
            if let s=start,s<p.count {result.append(Data(p[s..<p.count]))}
            return result
        }
    }
}
final class AVCDecoder {
    private var format:CMVideoFormatDescription?
    private var session:VTDecompressionSession?
    private var sps=Data(),pps=Data()
    private let renderer=CIContext(options:[.cacheIntermediates:false])
    private(set) var hardware=false
    deinit {if let s=session {VTDecompressionSessionInvalidate(s)}}
    private func configure()throws{
        if let old=session {VTDecompressionSessionInvalidate(old)}
        session=nil;format=nil
        guard !sps.isEmpty,!pps.isEmpty else{throw Issue("缺少视频参数")}
        let status=sps.withUnsafeBytes { (a:UnsafeRawBufferPointer) in
            pps.withUnsafeBytes { (b:UnsafeRawBufferPointer) in
                CMVideoFormatDescriptionCreateFromH264ParameterSets(allocator:nil,parameterSetCount:2,parameterSetPointers:[a.bindMemory(to:UInt8.self).baseAddress!,b.bindMemory(to:UInt8.self).baseAddress!],parameterSetSizes:[a.count,b.count],nalUnitHeaderLength:4,formatDescriptionOut:&format)
            }
        }
        guard status==0,let f=format else {throw Issue("视频参数无效")}
        let size=CMVideoFormatDescriptionGetDimensions(f)
        guard size.width>0,size.height>0,size.width<=4096,size.height<=4096 else{throw Issue("视频尺寸超限")}
        let spec=[kVTVideoDecoderSpecification_EnableHardwareAcceleratedVideoDecoder:true] as CFDictionary
        let attrs=[kCVPixelBufferPixelFormatTypeKey:kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange] as CFDictionary
        let code=VTDecompressionSessionCreate(allocator:nil,formatDescription:f,decoderSpecification:spec,imageBufferAttributes:attrs,outputCallback:nil,decompressionSessionOut:&session)
        guard code==0,let s=session else{throw Issue("解码器初始化失败 \(code)")}
        var flag:CFTypeRef?
        _=withUnsafeMutablePointer(to:&flag){ptr in VTSessionCopyProperty(s,key:kVTDecompressionPropertyKey_UsingHardwareAcceleratedVideoDecoder,allocator:nil,valueOut:ptr)}
        hardware=(flag as? Bool) == true
    }
    func decode(_ packet:Data)throws->CGImage? {
        var sample=Data(),changed=false,hasSlice=false
        let units=AVC.units(packet)
        guard !units.isEmpty else{throw Issue("H.264 格式不匹配")}
        for unit in units {
            let type=unit[0] & 31
            if type==7 {changed = changed || sps != unit;sps=unit;continue}
            if type==8 {changed = changed || pps != unit;pps=unit;continue}
            if type==1 || type==5 {hasSlice=true}
            var length=UInt32(unit.count).bigEndian
            withUnsafeBytes(of:&length){sample.append(contentsOf:$0)}
            sample.append(unit)
        }
        if (session==nil || changed) && !sps.isEmpty && !pps.isEmpty {try configure()}
        guard hasSlice else{return nil}
        guard let s=session,let f=format else{throw Issue("等待关键帧")}
        var block:CMBlockBuffer?
        let n=sample.count
        guard CMBlockBufferCreateWithMemoryBlock(allocator:nil,memoryBlock:nil,blockLength:n,blockAllocator:nil,customBlockSource:nil,offsetToData:0,dataLength:n,flags:0,blockBufferOut:&block)==0,let b=block,
              sample.withUnsafeBytes({CMBlockBufferReplaceDataBytes(with:$0.baseAddress!,blockBuffer:b,offsetIntoDestination:0,dataLength:n)})==0 else{throw Issue("视频缓冲失败")}
        var buf:CMSampleBuffer?
        guard CMSampleBufferCreateReady(allocator:nil,dataBuffer:b,formatDescription:f,sampleCount:1,sampleTimingEntryCount:0,sampleTimingArray:nil,sampleSizeEntryCount:1,sampleSizeArray:[n],sampleBufferOut:&buf)==0,let sb=buf else{throw Issue("样本格式错误")}
        final class ResultBox: @unchecked Sendable {var pixel:CVPixelBuffer?}
        let out=ResultBox()
        let code=VTDecompressionSessionDecodeFrame(s,sampleBuffer:sb,flags:[],infoFlagsOut:nil,outputHandler:{code,_,img,_,_ in if code==0{out.pixel=img}})
        guard code==0 else{throw Issue("解码失败 \(code)")}
        guard let pixel=out.pixel else{return nil}
        let image=CIImage(cvPixelBuffer:pixel)
        return renderer.createCGImage(image,from:image.extent)
    }
}

enum Quality:String,CaseIterable {
    case auto="自动", hd="高清", light="流畅", still="截图"
    func profile(active:Bool,degraded:Bool)->(Int,Int,Int) {
        if !active {return (720,10,1000000)}
        if self == .light || (self == .auto && degraded) {return (960,20,2000000)}
        return (1280,30,4000000)
    }
}
struct PhoneSize {
    static func parse(_ text:String)->CGSize? {
        for line in text.split(separator:"\n").reversed() where line.hasPrefix("Physical size:") || line.hasPrefix("Override size:") {
            let values=line.split(separator:" ").last?.split(separator:"x").compactMap{Int($0)} ?? []
            if values.count==2,values.allSatisfy({(100...16384).contains($0)}) {return CGSize(width:values[0],height:values[1])}
        }
        return nil
    }
    static func mapped(_ args:[String],frame:CGSize,phone:CGSize)->[String]? {
        guard let op=args.first,op=="tap" || op=="swipe" else{return args}
        guard args.count==(op=="tap" ? 3:6),frame.width>0,frame.height>0,phone.width>0,phone.height>0 else{return nil}
        let target=(frame.width>frame.height)==(phone.width>phone.height) ? phone:CGSize(width:phone.height,height:phone.width)
        let sx=target.width/frame.width,sy=target.height/frame.height
        guard abs(sx/sy-1)<0.04 else{return nil}
        var converted=args
        for i in 1...(op=="tap" ? 2:4) {
            guard let v=Int(args[i]),v>=0,CGFloat(v)<(i%2==1 ? frame.width:frame.height) else{return nil}
            converted[i]=String(Int(CGFloat(v)*(i%2==1 ? sx:sy)))
        }
        return converted
    }
}
