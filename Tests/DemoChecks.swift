import AppKit
import AVFoundation

@MainActor func demoFixture(_ url:URL) async throws {
    let w=540,h=960
    let writer=try AVAssetWriter(outputURL:url,fileType:.mov)
    var format:CMVideoFormatDescription?
    guard CMVideoFormatDescriptionCreate(allocator:nil,codecType:kCMVideoCodecType_JPEG,width:Int32(w),height:Int32(h),extensions:nil,formatDescriptionOut:&format)==noErr,let format=format else{throw Issue("视频格式不可用")}
    let input=AVAssetWriterInput(mediaType:.video,outputSettings:nil,sourceFormatHint:format)
    writer.add(input)
    guard writer.startWriting() else{throw writer.error ?? Issue("无法生成合成录屏")}
    writer.startSession(atSourceTime:.zero)
    let pages=[["抽奖助手","互动免费体验"],["转发","收藏","多选"],["选择联系人","最近聊天"],["发送给","取消","发送"]]
    for (i,labels) in pages.enumerated(){
        let canvas=NSImage(size:NSSize(width:w,height:h))
        canvas.lockFocus()
        NSColor.white.setFill();NSRect(x:0,y:0,width:w,height:h).fill()
        NSColor(calibratedRed:0.1,green:0.4,blue:0.45,alpha:1).setFill()
        NSRect(x:0,y:35+45*i,width:w,height:38).fill()
        for (row,word) in (labels+["ExampleSecret"]).enumerated(){
            (word as NSString).draw(at:NSPoint(x:72,y:780-row*100),withAttributes:[.font:NSFont.systemFont(ofSize:44),.foregroundColor:NSColor.black])
        }
        canvas.unlockFocus()
        let picture=canvas.cgImage(forProposedRect:nil,context:nil,hints:nil)!
        guard let data=NSBitmapImageRep(cgImage:picture).representation(using:.jpeg,properties:[.compressionFactor:0.9]) else{throw Issue("合成图片失败")}
        var block:CMBlockBuffer?
        guard CMBlockBufferCreateWithMemoryBlock(allocator:nil,memoryBlock:nil,blockLength:data.count,blockAllocator:nil,customBlockSource:nil,offsetToData:0,dataLength:data.count,flags:0,blockBufferOut:&block)==noErr,let block=block else{throw Issue("视频缓冲区不可用")}
        let status=data.withUnsafeBytes{p in CMBlockBufferReplaceDataBytes(with:p.baseAddress!,blockBuffer:block,offsetIntoDestination:0,dataLength:data.count)}
        guard status==noErr else{throw Issue("填充视频数据失败")}
        for frame in 0..<6 {
            var size=data.count
            var timing=CMSampleTimingInfo(duration:CMTime(value:1,timescale:6),presentationTimeStamp:CMTime(value:Int64(i*6+frame),timescale:6),decodeTimeStamp:.invalid)
            var sample:CMSampleBuffer?
            guard CMSampleBufferCreateReady(allocator:nil,dataBuffer:block,formatDescription:format,sampleCount:1,sampleTimingEntryCount:1,sampleTimingArray:&timing,sampleSizeEntryCount:1,sampleSizeArray:&size,sampleBufferOut:&sample)==noErr,let sample=sample else{throw Issue("封装视频帧失败")}
            for _ in 0..<500 where !input.isReadyForMoreMediaData {try await Task.sleep(nanoseconds:10_000_000)}
            guard input.isReadyForMoreMediaData,input.append(sample) else{throw writer.error ?? Issue("无法写入视频")}
        }
    }
    input.markAsFinished()
    await writer.finishWriting()
    guard writer.status == .completed else{throw Issue("合成视频失败")}
}

@MainActor func checkDemo() async throws {
    let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
    defer{try? FileManager.default.removeItem(at:root)}
    func classify(_ words:[String])->DemoScene {DemoScene.classify(words.map{Line(text:$0,rect:.zero)})}
    precondition(classify(["登录验证码","转发","多选"]) == .blocked)
    precondition(classify(["卡皮巴拉在哪儿"]) == .animal)
    precondition(classify(["今天几点表演"]) == .show)
    precondition(classify(["转发"]) == .unknown)
    precondition(classify(["发送"]) == .unknown)
    let monitor=PhoneFeed(observeOnly:true)
    precondition(!monitor.input(["tap","2","3"]) && !monitor.pasteDraft("demo"))
    let bad=root.appendingPathComponent("invalid.mp4")
    try Data("bad".utf8).write(to:bad)
    do {_=try await DemoBuffer.movie(bad){_ in};throw Issue("错误文件竟被接受")}catch let e as Issue{precondition(e.message.contains("视频轨道"))}
    let url=root.appendingPathComponent("demo.mov")
    try await demoFixture(url)
    let frames=try await DemoBuffer.movie(url){_ in}
    guard frames.frames.count==4 else{throw Issue("关键帧提取不正确")}
    let observed=try frames.review(phone:false){_ in}
    if observed.draft.scenes.allSatisfy({$0 == .unread}){
        print("本机 Vision 不可用，已验证失败提示，以下用模拟文字验证分析逻辑")
        precondition(observed.draft.template==nil)
    }else if observed.draft.scenes != [.card,.menu,.target,.confirm] {
        throw Issue("真实 OCR 结果与合成样本不符 · "+observed.draft.modelInput)
    }else{print("真实 OCR 验证通过")}
    let pages=[["抽奖助手","互动免费体验"],["转发","收藏","多选"],["选择联系人","最近聊天"],["发送给","取消","发送"]]
    var index=0
    func simulated(_ img:CGImage)->[Line]{
        defer{index+=1}
        return (pages[index % 4]+["ExampleSecret"]).map{Line(text:$0,rect:.zero)}
    }
    let result=try frames.review(phone:false,read:simulated){_ in}
    let draft=result.draft
    print(draft.textReport)
    guard draft.scenes == [.card,.menu,.target,.confirm] else{throw Issue("合成录屏未识别出完整转发流程")}
    precondition(draft.template?.enabled==false && draft.template?.demoNotes?.count==4)
    precondition(draft.assessment.contains("发送结果"))
    let exported=try DemoExport.pdf(draft,result.pictures,[draft.steps[1].id,draft.steps[3].id])
    guard let provider=CGDataProvider(data:exported as CFData),let pdf=CGPDFDocument(provider),pdf.numberOfPages==2 else{throw Issue("导出画面数量错误")}
    do{_=try DemoExport.pdf(draft,result.pictures,[]);throw Issue("导出未选择的画面")}catch let e as Issue{precondition(e.message.contains("勾选"))}
    print("PDF 导出通过 · 仅勾选帧，空选拒绝")
    var live=DemoBuffer()
    for f in frames.frames {
        let pic=f.image!
        live.add(pic,at:f.time);live.add(pic,at:f.time+0.33);live.add(pic,at:f.time+0.66)
    }
    live.finish()
    let check=try live.review(phone:true,read:simulated){_ in}
    precondition(check.draft.fromPhone && check.draft.scenes==draft.scenes)
    var partial=draft;partial.steps.remove(at:1)
    precondition(partial.assessment.contains("缺少"))
    partial.warnings.append("中断");precondition(partial.template==nil)
    var mixed=draft;mixed.steps.append(DemoMoment(8,.animal));precondition(mixed.template==nil)
    let dataURL=root.appendingPathComponent("parks.json")
    let db=CareStore(url:dataURL)
    precondition(db.storeDemo(draft))
    let bytes=try Data(contentsOf:dataURL)
    precondition(!String(decoding:bytes,as:UTF8.self).contains("ExampleSecret"))
    let db2=CareStore(url:dataURL)
    precondition(db2.park.observations?.first?.textReport==draft.textReport)
    precondition(db2.storeDemo(draft,delete:true) && db2.park.observations?.count==0)
    let session=DemoSession()
    session.run(url);session.cancel()
    try await Task.sleep(nanoseconds:160_000_000)
    precondition(!session.busy && session.draft.steps.isEmpty)
    print("示范分析测试通过 · 录屏、重复帧、手机采样模拟、顺序缺失、隐私、草稿、取消")
}
