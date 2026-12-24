import SwiftUI
import AppKit
import Foundation
@main struct Checks {
    @MainActor static func main() async throws {
        if let url=ProcessInfo.processInfo.environment["TIMING_RENDER"]{try renderTiming(URL(fileURLWithPath:url))}
        try await checkTiming()
        if CommandLine.arguments.contains("--timing"){return}
        try await checkBindings()
        if CommandLine.arguments.contains("--binding") { return }
        if CommandLine.arguments.contains("--demo"){try await checkDemo()}
        try checkPatrol()
        try await checkDuty()
        if CommandLine.arguments.contains("--duty") {return}
        if CommandLine.arguments.contains("--patrol") {return}
        if CommandLine.arguments.contains("--layout") {try renderDesk();return}
        try verifyCRM()
        if CommandLine.arguments.contains("--crm") {return}
        if CommandLine.arguments.contains("--vision") {
            let size=NSSize(width:1080,height:2340)
            let canvas=NSImage(size:size)
            canvas.lockFocus()
            NSColor.black.setFill()
            NSRect(origin:.zero,size:size).fill()
            for (s,x,y) in [("本人自聊",440,180),("PING A01",660,1030),("PONG A01",640,1210)] {
                (s as NSString).draw(at:NSPoint(x:x,y:2340-y),withAttributes:[.font:NSFont.systemFont(ofSize:48),.foregroundColor:NSColor.white])
            }
            canvas.unlockFocus()
            guard let image=canvas.cgImage(forProposedRect:nil,context:nil,hints:nil) else{throw Issue("无法绘制本机识别样本")}
            let samplePage=try Reading.recognize(image)
            print("本地识别",samplePage.title,samplePage.lines.map(\.text))
            guard samplePage.hasReply(title:"本人自聊",trigger:"PING A01",draft:"PONG A01") else {throw Issue("合成样本验证未通过")}
        }
        let zoo=Park.demo
        func match(_ text:String)->MatchPlan{MatchEngine.search(text,park:zoo)}
        precondition(match("下雨还有表演吗？").ok)
        precondition(match("卡皮巴拉在哪儿？").item?.kind == .animal)
        precondition(match("水豚在哪里？").item?.kind == .animal)
        precondition(match("卡皮巴拉馆在哪里，10块钱可以做什么").why.contains("复合"))
        precondition(match("森林课堂几点表演？").item?.kind == .show)
        precondition(!match("明天森林课堂几点表演？").ok)
        precondition(!match("今天下雨还有表演吗？").ok)
        precondition(!match("卡皮巴拉今天可以互动吗？").ok)
        precondition(!match("大熊猫在哪里？").ok)
        precondition(match("表演几点？").why.contains("补充"))
        precondition(match("抽").why.hasPrefix("抽奖卡片"))
        for q in ["好","不想抽奖","抽中找谁","抽奖规则","我不抽了","中奖怎么核销","退票","表演几点","我想投诉","这个优惠怎么抵扣"]{
            precondition(!match(q).ok && !match(q).why.hasPrefix("抽奖卡片"),q)
        }
        precondition(Zoo.card(zoo) != nil && Zoo.card(Zoo.pending)==nil)
        precondition(!MatchEngine.search("水豚在哪里",park:Zoo.pending).ok)
        var stale=zoo
        for i in stale.facts.indices {stale.facts[i].until=Date.distantPast}
        precondition(!MatchEngine.search("森林课堂几点表演",park:stale).ok && Zoo.card(stale)==nil)
        var conflict=zoo
        conflict.facts.append(Fact(question:"婴儿车在哪里租",answer:"别的地点",enabled:true))
        precondition(!MatchEngine.search("婴儿车在哪里租",park:conflict).ok)
        var sim=zoo
        sim.mode = .auto
        precondition(MatchEngine.make("水豚在哪里",alias:"甲",park:sim).mock)
        precondition(!MatchEngine.make("水豚在哪里",alias:"甲",park:sim,phone:true).mock)
        sim.sandbox=false
        precondition(MatchEngine.make("水豚在哪里",alias:"甲",park:sim).stage == .review)
        let source=Reading(title:"测试单聊",lines:[Line(text:"抽",rect:CGRect(x:0.12,y:0.50,width:0.11,height:0.03))])
        precondition(VisitorGate.candidate(source)=="抽")
        precondition(VisitorGate.candidate(Reading(title:"测试群(24)",lines:source.lines))==nil)
        precondition(VisitorGate.candidate(DraftHelper.sample("A01"))==nil)
        print("通过园区隔离、问路、演出日期、互动、复合问题、抽奖卡片、核销分流与单聊判定")
        let tempStore=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer {try? FileManager.default.removeItem(at:tempStore)}
        let storeURL=tempStore.appendingPathComponent("case.json")
        let db=CareStore(url:storeURL)
        db.change{$0.procedures=[]} // Legacy QA only
        let id=db.receive("森林课堂几点表演？",alias:"游客一")
        precondition(id != nil && db.receive("森林课堂几点表演？",alias:"游客一")==nil)
        precondition(db.receive("那下午几点？",alias:"游客一") != nil && db.park.items.first?.fact?.kind == .show)
        precondition(db.receive("那下午几点？",alias:"游客二") != nil && db.park.items.first?.stage == .human)
        let saved=db.park.items.last!
        precondition(db.stillValid(saved))
        db.change{park in park.facts.removeAll{$0.id==saved.fact?.id}}
        precondition(!db.stillValid(saved))
        db.add("测试园")
        let questions=try Intake.read(URL(fileURLWithPath:"Samples/园区知识模板.csv"))
        let chat=try Intake.read(URL(fileURLWithPath:"Samples/模拟问答.txt"))
        precondition(questions.count==5 && questions[1].kind == .show && chat.count==2)
        precondition(db.insert(chat)==2 && db.insert(chat)==0 && db.park.facts.allSatisfy{!$0.active})
        let csvRows=Intake.split("问题,答案\n\"熊猫,在哪\",\"A,B\"\n",separator:",")
        precondition(csvRows[1]==["熊猫,在哪","A,B"])
        let bad=try? Intake.table([["测试","内容","词","无效日期"]],"测试")
        precondition(bad==nil)
        let coach=Coach()
        coach.begin("TEST",db.park.id)
        precondition(!coach.mark(.target,0.5,0.5))
        for move in SkillMove.allCases {precondition(coach.mark(move,0.3,0.25))}
        coach.save(db)
        let reload=CareStore(url:storeURL)
        precondition(reload.park.name=="测试园" && reload.park.lessons.count==1 && reload.park.items.isEmpty)
        let l=reload.park.lessons.first!
        var drift=l
        drift.steps[1].x=0.8
        precondition(Lesson.align([l,l]) != nil && Lesson.align([l,drift])==nil)
        let mark=Line(text:"转发",rect:CGRect(x:0.3,y:0.6,width:0.1,height:0.04))
        precondition(Coach.locate([mark],for:.forward) != nil && Coach.locate([mark,mark],for:.forward)==nil)
        precondition(Coach.locate([mark,Line(text:"安全验证",rect:mark.rect)],for:.forward)==nil)
        coach.guide(l,device:"TEST",park:db.park.id)
        precondition(coach.helpText==nil)
        coach.needsHelp=true
        precondition(coach.helpText != nil && !coach.helpText!.contains("TEST"))
        for _ in 1...4 {coach.advance();precondition(coach.helpText==nil)}
        precondition(coach.liveID==nil && coach.replay==nil)
        print("通过问答导入、去重、上下文、失效拦截、示范存取、位置差异检测、文字定位及回放结束")
        let paste=VideoLink.clipboardPacket("测试A")!
        precondition(paste.count==21 && paste[0]==9 && paste[9]==1 && paste[13]==7 && String(decoding:paste.dropFirst(14),as:UTF8.self)=="测试A")
        for bad in ["", "  ","发\n送","a\rb","a\tb",String(repeating:"中",count:241)] {precondition(VideoLink.clipboardPacket(bad)==nil)}
        print("通过中文粘贴协议、长度校验、控制字符拒绝")
        let annex=Data([0,0,0,1,103,3,4,0,0,1,104,6,7,0,0,0,1,101,55,2])
        precondition(AVC.units(annex)==[Data([103,3,4]),Data([104,6,7]),Data([101,55,2])])
        precondition(AVC.units(Data([0,0,1])).isEmpty)
        let head4=try PacketHeader(Data([0x20,0,0,0,0,0,0,42,0,0,2,3]))
        precondition(!head4.session && head4.length==515 && head4.pts==42)
        let session4=try PacketHeader(Data([0x80,0,0,0,0,0,2,96,0,0,5,0]))
        precondition(session4.session && session4.pts==nil)
        precondition((try? PacketHeader(Data(repeating:255,count:12)))==nil)
        precondition((try? PacketHeader(Data(repeating:0,count:8)))==nil)
        let physical=PhoneSize.parse("Physical size: 1080x2400\nOverride size: 900x2000\n")!
        precondition(physical==CGSize(width:900,height:2000))
        let portrait=CGSize(width:576,height:1280)
        precondition(PhoneSize.mapped(["tap","288","640"],frame:portrait,phone:physical)==["tap","450","1000"])
        precondition(PhoneSize.mapped(["swipe","640","288","320","144","350"],frame:CGSize(width:1280,height:576),phone:physical)==["swipe","1000","450","500","225","350"])
        precondition(PhoneSize.mapped(["tap","576","15"],frame:portrait,phone:physical)==nil)
        precondition(PhoneSize.mapped(["tap","70","90"],frame:portrait,phone:CGSize(width:900,height:900))==nil)
        precondition(Quality.auto.profile(active:true,degraded:true).1==20 && Quality.hd.profile(active:false,degraded:false).1==10)
        print("通过 H.264 分包、越界帧拒绝、分辨率与横竖屏触控换算、自动降档")
        let entries=Beacon.parse("""
        List of discovered mdns services
        adb-phone-id _adb-tls-connect._tcp. 192.168.1.31:33611
        adb-phone-id _adb-tls-pairing._tcp. 192.168.1.31:45021
        adb-phone-id _adb-tls-connect._tcp. 1.2.3.4:5566
        """)
        precondition(entries == [Beacon(name:"adb-phone-id",address:"192.168.1.31:33611")])
        var retry=RetryPlan()
        for moment:TimeInterval in [0,6,18,42,90,180] {
            precondition(retry.take(moment))
            precondition(!retry.take(moment+1))
        }
        precondition(retry.exhausted && !retry.take(500))
        retry.success()
        precondition(retry.take(501))
        var reading=DraftHelper.sample("A01")
        let right=CGRect(x:0.65,y:0.5,width:0.23,height:0.04)
        let head=Line(text:"本人",rect:CGRect(x:0.45,y:0.065,width:0.1,height:0.04))
        precondition((try? Reading.parse([head,Line(text:"风险提示",rect:right)]))==nil)
        precondition((try? Reading.parse([Line(text:"PONG A01",rect:right)]))==nil)
        let title=reading.title
        precondition(DraftHelper.answer("PING A01",key:"A02")==nil)
        precondition(DraftHelper.answer("PING A01",key:"A01")=="PONG A01")
        precondition(!reading.hasReply(title:title,trigger:"PING A01",draft:"PONG A01"))
        reading.lines.append(Line(text:"PONG A01",rect:right))
        precondition(reading.hasReply(title:title,trigger:"PING A01",draft:"PONG A01"))
        precondition(!reading.hasReply(title:"其他会话",trigger:"PING A01",draft:"PONG A01"))
        reading.lines.append(Line(text:"PONG A01",rect:CGRect(x:0.1,y:0.75,width:0.21,height:0.04)))
        precondition(!reading.hasReply(title:title,trigger:"PING A01",draft:"PONG A01"))
        print("通过：广播过滤、退避封顶、断线恢复状态、风险提示中止、错会话与错误方向拒绝、模拟回执。")
        var gate=InputGate()
        precondition(gate.accept(["tap","1","2"],now:1))
        precondition(!gate.accept(["tap","3","4"],now:1.2))
        precondition(!gate.accept(["tap","1","2"],now:2.1))
        precondition(gate.accept(["tap","1","2"],now:3.2))
        let sample=["addr1","addr2"].map{Phone(serial:$0,model:"Phone",state:"device")}
        precondition(Kit.unique(sample){ _ in "abc12345" }.count==1)
        precondition(Kit.unique(sample){ _ in "unknown" }.count==2)
        precondition(Kit.unique(sample){ "serial"+$0.serial }.count==2)
        print("通过：冷却、重复输入拦截、双连接合并、同型号独立设备保留。")
        precondition(PhoneFeed.safeText("ACK A01")=="ACK%sA01")
        for invalid in ["","   ","a;b","a\nb","$(id)","a%sb","-x",String(repeating:"a",count:81)] { precondition(PhoneFeed.safeText(invalid)==nil) }
        for size in [CGSize(width:1080,height:2400), CGSize(width:2400,height:1080)] {
            let m=TouchMap(size,in:CGSize(width:500,height:500))
            precondition(m.point(CGPoint(x:250,y:250))==[String(Int(size.width/2)),String(Int(size.height/2))])
            precondition(m.point(.zero)==nil)
            precondition(m.point(CGPoint(x:m.rect.minX,y:m.rect.minY))==["0","0"])
        }
        print("通过：横竖屏坐标换算、留白拒绝。")
        let phones = Phone.parse("""
        List of devices attached
        a38    device usb:33554432X product:panther model:Pixel_7 device:panther transport_id:1
        a38    device usb:33 model:Pixel_7
        b41    device usb:44 model:Pixel_8 transport_id:2
        c72    unauthorized usb:111 transport_id:3
        dev4   offline usb:222
        10.0.0.71:38001 device model:Remote
        adb-sample-XM24._adb-tls-connect._tcp device model:Android_WiFi
        8.8.8.8:4444 device model:NotLocal
        127.0.0.1:5555 device model:Local
        192.168.1.5:65536 device model:Invalid
        emulator-5554 device model:Virtual
        """)
        precondition(phones.count==8 && phones.map(\.ready)==[true,true,false,false,true,true,true,true])
        precondition(phones[0].model=="Pixel 7")
        precondition(phones[4].status.contains("Wi-Fi") && phones[5].status.contains("Wi-Fi"))
        for ep in ["10.1.2.3:1","172.16.1.12:65535","172.31.23.128:55000","192.168.1.2:42000"] {
            precondition(LAN.endpoint(ep))
            let addr=try LAN.stream(ep)
            precondition(addr.host != nil && addr.port != nil)
        }
        for ep in ["172.32.0.1:80","10.1.0.1:0","192.168.15.0:99999","@","10.0.0.01:23","255.1.2.3:34","192.168.0.1:4200 \\nrm","8.8.8.8:1234"] {
            precondition(!LAN.endpoint(ep))
        }
        for s in ["javascript:alert(1)","file:///tmp/","https://localhost/","https://test:pwd@192.168.1.2","http://127.0.0.1","http://192.168.0.1@example.com","http://192.168.0.1:77777/"] {
            precondition((try? LAN.stream(s))==nil)
        }
        let u=try LAN.stream("http://192.168.1.21:8080/stream")
        let v=try LAN.stream("http://192.168.1.22:8080/stream")
        precondition(!LAN.same(u,v))
        precondition(TaskKind.allCases.allSatisfy{TaskTarget.info($0,readOnly:true).hasPrefix("仅观察")})
        let dir=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
        defer {try? FileManager.default.removeItem(at:dir)}
        let fake=dir.appendingPathComponent("fake")
        let script="""
        #!/bin/sh
        if [ "$1" = pair ]; then
            read code
            if [ "$code" = '123456' ] && [ "$#" -eq 2 ]; then
                echo 'Successfully paired to device'
                exit 0
            fi
        elif [ "$1" = connect ]; then
            echo 'connected to device'
            exit 0
        elif [ "$1" = disconnect ]; then
            echo 'disconnected device'
            exit 0
        fi
        exit 1
        """
        try Data(script.utf8).write(to:fake)
        try FileManager.default.setAttributes([.posixPermissions:0o700],ofItemAtPath:fake.path)
        let k=Kit(scrcpy:fake,adb:fake)
        _=try k.wireless("pair","192.168.1.12:45001",code:"123456")
        _=try k.wireless("connect","192.168.1.12:44001")
        _=try k.wireless("disconnect","192.168.1.12:44001")
        precondition((try? k.wireless("pair","192.168.1.12:45001",code:"1"))==nil)
        precondition((try? k.wireless("shell","192.168.1.12:45001"))==nil)
        try verifyMailbox(dir)
        print("通过 Wi-Fi 地址过滤、只读任务、模拟配对/连接/断开及本机通信")
        for width in [1024,1280,1440,1728,1920,2560,3840] {
            for row in [1,2] {
                let slots=Slot.grid(left:346,top:40,right:width,bottom:825,rows:row)
                precondition(slots.count>=2)
                for (i,cell) in slots.enumerated() {
                    precondition(cell.x>=346 && cell.x+cell.width<=width && cell.y+cell.height<=825)
                    for other in slots.dropFirst(i+1) {
                        precondition(cell.x+cell.width<=other.x || cell.y+cell.height<=other.y)
                    }
                }
                let r=slots[0].arguments(for:phones[0],title:"Android 01")
                let s=slots[1].arguments(for:phones[1],title:"Android 02")
                precondition(r[0]=="--serial=a38" && s[0]=="--serial=b41")
                precondition(r[1] != s[1])
            }
        }
        let tasks=[Assignment(name:"Android 01",kind:.compare,note:"门店限制"),
                   Assignment(name:"Android 02",kind:.video,note:""),
                   Assignment(name:"iPhone 镜像",kind:.draft,note:"活动日期")]
        let brief=Assignment.brief(tasks)
        precondition(tasks.allSatisfy{brief.contains($0.line)})
        precondition(!Assignment.brief([tasks[0]]).contains("活动日期"))
        precondition(!Kit.verify(Data([0,1,2])))
        if CommandLine.arguments.count==2 {
            let archive=try Data(contentsOf:URL(fileURLWithPath:CommandLine.arguments[1]))
            precondition(Kit.verify(archive))
            print("官方安装包 SHA-256 匹配")
        }
        try await verifyService(tempStore);try await verifyLearning(tempStore);try verifySOP(tempStore)
        try await verifyMeter(tempStore)
        try await verifyMobileSteps()
        print("通过：USB 设备解析及过滤、独立序列号与窗口标题、14 种屏幕布局、任务分离、错误校验值拒绝。")
    }
}
@MainActor func verifyMeter(_ root:URL) async throws{
    let url=root.appendingPathComponent("usage.json")
    let db=CareStore(url:url)
    let q="卡皮巴拉在哪儿？森林课堂几点表演？"
    let initial=db.park
    func plan(_ text:String)->TextPacket? {DeskRouter.plan(MatchEngine.make(text,alias:"测试",park:db.park),db.park)}
    guard let combined=plan(q),combined.job == .complex,combined.references.count==2,
          plan("表演几点？")?.job == .clarify,plan("卡皮巴拉在哪儿？")?.job == .rewrite else{throw Issue("未识别演练问题")}
    for bad in ["投诉","卡皮巴拉在哪里，电话18888888888","抽奖小程序","中奖怎么核销","明天森林课堂几点表演？","我的订单在哪"]{precondition(plan(bad)==nil)}
    var r=Route();r.kind = .responses;r.endpoint="http://external.example/v1"
    precondition(!r.valid)
    r.endpoint="http://127.0.0.1:9000/v1/chat/completions"
    precondition(r.valid && r.isLoop)
    r.endpoint="https://example.invalid/v1/responses"
    var config=CostPolicy();config[.complex]=r;config.daily=0.3
    db.change{$0.policy=config}
    func enqueue(_ a:String,_ device:String)->Ticket {
        precondition(db.receive(q,alias:a,deviceKey:device) != nil)
        return db.park.items[0]
    }
    let t=enqueue("绝不上传的名字","手机 1")
    let packet=DeskRouter.plan(t,db.park)!
    let chat=Data(#"{"choices":[{"finish_reason":"stop","message":{"content":"OK"}}],"usage":{"prompt_tokens":28,"completion_tokens":2}}"#.utf8)
    let parsed=try Completion.parse(chat,kind:.chat)
    precondition(parsed.usage?.0==28 && parsed.answer=="OK")
    let a=Data(#"{"status":"completed","output":[{"type":"message","content":[{"type":"output_text","text":"卡皮巴拉在溪谷区，森林课堂上午 10:30 开始。"}]}],"usage":{"input_tokens":110,"output_tokens":32}}"#.utf8)
    let reply=try Completion.parse(a,kind:.responses)
    precondition(!DeskRouter.suitable("改成 19:47 开场",packet))
    let first=await db.generate(t,packet,allowRequest:true,credential:{_ in "fake-credential"},send:{req,kind in
        let body=String(decoding:req.httpBody!,as:UTF8.self)
        precondition(!body.contains("绝不上传") && !body.contains("手机 1") && !body.contains("fake-credential"))
        precondition(kind == .responses && body.contains("森林课堂") && req.value(forHTTPHeaderField:"Authorization")=="Bearer fake-credential")
        return reply
    })
    precondition(first?.0==reply.answer && db.park.spent==r.cost(110,32) && db.cached(packet,now:Date().addingTimeInterval(1900))==nil)
    let t2=enqueue("游客二","手机 2")
    let second=await db.generate(t2,packet,allowRequest:false,credential:{_ in fatalError("缓存读取了密钥")})
    precondition(second?.0==reply.answer && db.park.today.count==2 && db.park.today[1].device=="手机 2" && db.park.today[1].amount==0)
    let disk=CareStore(url:url)
    let data=try String(contentsOf:url,encoding:.utf8)
    precondition(disk.park.spent==db.park.spent && !data.contains("fake-credential"))
    config.daily=0;config.cache=false;db.change{$0.policy=config}
    let t3=enqueue("游客三","手机 2")
    let rejected=await db.generate(t3,packet,allowRequest:true,credential:{_ in fatalError("超预算读取了密钥")})
    precondition(rejected==nil && db.park.items.first?.reason.contains("预算")==true)
    config.daily=0.1;db.change{$0.policy=config}
    let t4=enqueue("游客四","手机 1")
    let timeout=await db.generate(t4,packet,allowRequest:true,credential:{_ in "fake"},send:{_,_ in throw Issue("断线")})
    precondition(timeout==nil && db.park.today.last?.held==true && db.park.items.first?.reason.contains("失败")==true)
    let t5=enqueue("游客五","手机 1")
    let stale=await db.generate(t5,packet,allowRequest:true,credential:{_ in "fake"},send:{_,_ in
        db.change{$0.facts.removeAll{$0.kind == .show}}
        return reply
    })
    precondition(stale==nil && db.park.today.last?.status=="已丢弃" && plan(q)==nil)
    db.change{$0.policy=initial.config}
    precondition(db.cached(packet)==nil)
    print("通过两类模拟协议、三种分流、隐私拦截、按设备计量、缓存、预算、失败保留、过期结果丢弃")
}

func verifyMailbox(_ dir:URL)throws{
        let server=Mailbox(directory:dir)
        try server.prepare()
        let queue=DispatchQueue(label:"test-command")
        let result=DispatchSemaphore(value:0)
        queue.async {
            let answer:String;do {answer=try Mailbox(directory:dir).request(["list"])}catch{fatalError(error.localizedDescription)}
            precondition(answer=="done")
            result.signal()
        }
        var received=false
        for _ in 0..<70 {
            server.read { args in precondition(args == ["list"]);return "done" }
            if result.wait(timeout:.now()+0.1) == .success {received=true;break}
        }
        precondition(received)
}

@MainActor func renderDesk()throws {
    _=NSApplication.shared
    let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer{try? FileManager.default.removeItem(at:root)}
    let db=CareStore(url:root.appendingPathComponent("test.json"))
    db.receive("卡皮巴拉在哪儿？森林课堂几点表演？",alias:"访客 01")
    var config=CostPolicy()
    config[.complex].kind = .responses;config.daily=1
    db.change{$0.policy=config}
    db.rehearseHelpDesk()
    let client=db.park.clients.last!
    var demo=client;demo.name="亲子游客 · 小林";demo.tags="亲子、演出咨询";demo.owner="游客中心";demo.starred=true
    db.putClient(demo)
    db.schedule(client.id,CRMTask(title:"确认下午森林课堂的场次是否调整",owner:"游客中心",due:Date().addingTimeInterval(-60),ticket:db.park.items.first?.id))
    db.note(client.id,"希望下午到园，需先核对当日公告。")
    db.receive("水豚在哪里？",alias:"游客 03");db.receive("停车场在哪里",alias:"游客 04")
    for (offset,page) in [CareTab.crm,.crm,.crm,.crm,.agenda,.manual,.sop,.inbox,.library,.metrics,.lab].enumerated() {
        db.navigate(page)
        if offset==1 {db.openCustomer(client.id)}
        if offset==2 {db.openCustomer(client.id,pane:.tasks)}
        if offset==3 {db.openCustomer(client.id,pane:.material)}
        let coach=Coach()
        let view=HStack(spacing:0) {
            CareRail(db:db,coach:coach)
            Divider()
            VStack(spacing:0){AttentionBar(db:db);if page == .lab{LearningLab(db:db,desk:Desk())}else{CarePage(db:db,coach:coach)}}
        }.background(Color(red:0.068,green:0.083,blue:0.105)).preferredColorScheme(.dark).tint(accent)
        let host=NSHostingView(rootView:view)
        let window=NSWindow(contentRect:NSRect(x:0,y:0,width:1120,height:715),styleMask:[.borderless],backing:.buffered,defer:false)
        window.appearance=NSAppearance(named:.darkAqua)
        window.contentView=host
        host.layoutSubtreeIfNeeded()
        RunLoop.current.run(until:Date().addingTimeInterval(0.25))
        guard let rep=host.bitmapImageRepForCachingDisplay(in:host.bounds) else{throw Issue("无法创建演练预览")}
        host.cacheDisplay(in:host.bounds,to:rep)
        if let path=ProcessInfo.processInfo.environment["PREVIEW_DIR"],let data=rep.representation(using:.png,properties:[:]){
            try data.write(to:URL(fileURLWithPath:path).appendingPathComponent(String(offset)+page.rawValue+".png"))
        }
        print(page.rawValue,host.bounds)
    }
}

@MainActor final class FakeMobile:MobileIO {
    var epoch=UUID(),fresh=true
    var queue=[WeScreen]()
    var log=[String]()
    var changeDuringRead=false
    func hierarchy() async throws->WeScreen{
        guard !queue.isEmpty else{throw Issue("无页面")}
        if changeDuringRead{epoch=UUID()}
        return queue.removeFirst()
    }
    func openWeCom(){epoch=UUID();log.append("launch")}
    func press(_ point:CGPoint,on page:WeScreen)throws{epoch=UUID();log.append("tap")}
    func pasteDraft(_ text:String)->Bool{epoch=UUID();log.append("paste");return true}
}
@MainActor func verifyMobileSteps() async throws {
    let size=CGSize(width:1080,height:2340)
    func node(_ text:String,_ box:String,_ edit:Bool=false,_ focus:Bool=false)->String{
        "<node package=\"com.tencent.wework\" bounds=\"\(box)\" class=\"android.widget.\(edit ? "EditText":"TextView")\" text=\"\(text)\" enabled=\"true\" focused=\"\(focus)\"/>"
    }
    func screen(_ body:String)throws->WeScreen{
        try WeScreen.read(Data(("<hierarchy>"+body+"</hierarchy>\nUI dumped").utf8),size:size)
    }
    let title="本人自聊",draft="这是测试"
    let tab=node("消息","[2,2080][180,2280]")+node("通讯录","[840,2080][1070,2280]")
    let row=node(title,"[200,360][520,430]")
    let list=try screen(tab+row)
    let head=node(title,"[410,100][670,222]")
    let field="[140,2050][834,2210]"
    let empty=try screen(head+node("",field,true))
    let focused=try screen(head+node("",field,true,true))
    let filled=try screen(head+node(draft,field,true,true))
    let old=try screen(head+node("未发草稿",field,true,true))
    let wrong=try screen(node("其他联系人","[410,100][670,222]")+node("",field,true,true))
    let duplicates=try screen(tab+row+row)
    precondition((try? duplicates.listTarget(title))==nil)
    precondition((try? screen(head+node("安全验证",field)))==nil)
    precondition((try? screen(head.replacingOccurrences(of:"com.tencent.wework",with:"other.app")))==nil)
    let driver=FakeMobile(),run=MobileRun()
    driver.queue=[list,empty,focused,filled]
    await run.execute(driver,title:title,draft:draft,launch:true,delay:0)
    precondition(run.verified && driver.log==["launch","tap","tap","paste"] && run.reads==4 && run.actions==4)
    for pages in [[duplicates],[wrong],[old],[empty,wrong],[empty,old],[empty,empty],[focused,focused,wrong],[empty,focused,old]]{
        driver.log=[];driver.queue=pages
        await run.execute(driver,title:title,draft:draft,launch:false,delay:0)
        precondition(!run.verified && driver.log.filter{$0=="paste"}.count==(pages.count==3 ? 1:0))
    }
    driver.changeDuringRead=true;driver.log=[];driver.queue=[list]
    await run.execute(driver,title:title,draft:draft,launch:false,delay:0)
    precondition(!run.verified && driver.log.isEmpty)
    print("通过企微列表定位、标题、输入框、焦点、粘贴回读、错人、旧草稿、安全提示及操作中断检查")
}

func verifySOP(_ dir:URL)throws {
    let url=dir.appendingPathComponent("flow.json")
    var db=CareStore(url:url)
    @discardableResult func ask(_ q:String,_ a:String="甲",_ phone:String?=nil)->Ticket {
        guard let id=db.receive(q,alias:a,phone:phone),let t=db.park.items.first,t.id==id else{fatalError("未能接收 "+q)}
        return t
    }
    precondition(db.park.flows.count==3 && db.park.flows.allSatisfy{$0.enabled})
    let start=ask("表演几点？")
    precondition(start.flow?.waiting==0 && db.stillValid(start) && start.answer.contains("哪场"))
    precondition(ask("森林课堂","乙").flow?.waiting==1)
    db=CareStore(url:url)
    let second=ask("森林课堂")
    precondition(second.flow?.waiting==1 && !db.stillValid(start))
    let finish=ask("今天下午")
    precondition(finish.answer.contains("14:30") && finish.fact?.kind == .show && db.stillValid(finish))
    precondition(ask("明天呢","乙").stage == .human)
    precondition(ask("今天森林课堂几点表演","丙").fact?.kind == .show)
    precondition(ask("动物在哪里","丁").flow?.waiting==0)
    precondition(ask("水豚","丁").answer.contains("溪谷区"))
    precondition(ask("我要抽奖","戊").flow?.cardID != nil)
    precondition(ask("抽","己").flow?.waiting==0)
    precondition(ask("好","己").flow?.cardID==nil)
    let card=ask("我要参加","己")
    precondition(card.flow?.cardID != nil && db.stillValid(card) && card.stage == .human)
    db.change{p in if let i=p.facts.firstIndex(where:{$0.kind == .lottery}){p.facts[i].answer="另一活动"}}
    precondition(!db.stillValid(card))
    let explicit=ask("我要抽奖","改活动")
    precondition(db.stillValid(explicit))
    db.change{$0.procedures?[2].enabled=false}
    precondition(!db.stillValid(explicit))
    db.change{$0.procedures?[2].enabled=true}
    precondition(ask("我要参加","单独参加").flow?.cardID==nil)
    ask("抽奖","庚");precondition(ask("不想参加","庚").flow?.cardID==nil)
    ask("抽奖","辛");precondition(ask("我中奖了怎么核销","辛").flow==nil)
    ask("表演几点","壬");precondition(ask("投诉","壬").stage == .human)
    db.change{$0.facts.removeAll{$0.kind == .show}}
    precondition(!db.stillValid(finish))
    let still=ask("我想看表演","等待")
    db.change{$0.procedures?[0].revision=UUID()}
    precondition(!db.stillValid(still))
    var r=SOP(name:"分入口指引",enabled:true,triggers:"接驳车",questions:[AskStep(.choice)],end:.say,message:"请在{自定义选项}稍等。",owner:"服务台",escalate:"包车")
    r.questions[0].options="南门，北门"
    db.add("真实园区测试")
    precondition(!db.park.flows.contains(where:\.enabled))
    db.change{$0.procedures?.insert(r,at:0)}
    let pending=ask("接驳车","相同代号","phoneA")
    precondition(pending.flow?.waiting==0 && pending.stage == .review && !pending.mock)
    precondition(ask("北门","相同代号","phoneB").flow==nil)
    let branch=ask("北门","相同代号","phoneA")
    precondition(branch.answer=="请在北门稍等。" && db.stillValid(branch))
    precondition(ask("接驳车包车","预约").owner=="服务台")
    let old=ask("接驳车","超时")
    precondition(!FlowEngine.valid(old,db.park,now:Date().addingTimeInterval(1900)))
    let changed=ask("接驳车","改动")
    db.change{$0.procedures?[0].enabled=false}
    precondition(!db.stillValid(changed))
    precondition(ask("北门","改动").flow==nil)
    print("通过 SOP 跨轮、进度重载、跳步、过期、分支、取消、核销、卡片、跨手机隔离与模板停用检查")
}

@MainActor func verifyLearning(_ dir:URL)async throws{
    let board=FarmBoard(),r=TapeRunner()
    var time=0.0
    r.timingProvider={.fixed};board.now={time};r.attach(board)
    r.waitClock={n in time+=Double(n)/1e9}
    var reports=[TapeReport]()
    r.onReport={reports.append($0)}
    r.record()
    for s in [FarmStage.ripe,.bare,.sown]{
        r.captureGesture(s.move)
        while r.working {await Task.yield()}
        precondition(!r.failed,r.note)
    }
    r.waitStep(3);r.finishRecord()
    precondition(r.tape.steps.count==4 && r.canRun)
    r.tape.rounds=1000;r.tape.gap=60
    let saved=r.tape
    time=0
    await r.execute(once:false)
    precondition(r.completed==1000 && r.actions==3000 && r.checks==6000 && !r.failed,r.note)
    precondition(time==6000+999*60 && reports.last?.rounds==1000)
    print("示范录制与虚拟时钟回放通过",r.completed,"轮",r.actions,"手势",r.checks,"次核对",time,"秒")
    let file=dir.appendingPathComponent("lab.json")
    let store=CareStore(url:file)
    store.change{$0.tapes=[saved];$0.runHistory=reports}
    let copy=CareStore(url:file).park
    precondition(copy.tapes?.first==saved && copy.runHistory?.first?.checks==6000)
    board.stage = .bare
    await r.execute(once:true)
    precondition(r.failed && r.actions==0 && r.checks==7)
    r.load(saved);r.tape.steps[0].after=FarmStage.growing.stamp
    await r.execute(once:true)
    precondition(r.failed && r.actions==1 && r.checks==8 && board.stage == .bare)
    r.load(saved);r.tape.steps[0].after=FarmStage.ripe.stamp
    precondition(!r.canRun)
    r.load(saved);r.tape.width=721;precondition(!r.canRun)
    r.load(saved);r.tape.app="different";precondition(!r.canRun)
    r.load(saved);r.tape.binding="other";precondition(!r.canRun)
    r.load(saved)
    var paused=0
    r.waitClock={n in
        time+=Double(n)/1e9
        if r.actions==1 && !r.paused{r.pause()}
        else if r.paused{paused+=1;if paused==3{r.stop()}}
    }
    await r.execute(once:true)
    precondition(!r.playing && r.actions==1 && r.completed==0 && paused==3 && reports.last?.status=="手动停止")
    let a=TapSpot(x:0.25,y:0.6)
    let hold=TapeMove.gesture(a,a,duration:0.7),size=CGSize(width:800,height:600)
    let args=try hold.arguments(size)
    precondition(args==["swipe","200","360","200","360","700"])
    precondition(TapeMove.gesture(a,a,duration:0.1).kind == .tap)
    precondition(TapeMove.gesture(a,TapSpot(x:0.85,y:0.6),duration:0.2).kind == .drag)
    precondition(!TapeMove(kind:.tap,from:TapSpot(x:1,y:0)).valid)
    let devices=Phone.parse("emulator-5554 device model:Virtual\nemulator-5556 device model:Virtual\n127.0.0.1:5555 device model:Virtual\nemulator-bad device\n127.0.0.1:70000 device")
    precondition(Kit.unique(devices){_ in "same98765"}.count==3)
    let focus="mCurrentFocus=Window{abcd u0 com.example.game/.MainActivity}"
    let valid=try AndroidBoard.foreground(focus)
    precondition(valid=="u0 com.example.game/.MainActivity")
    for dump in ["mCurrentFocus=null",focus+"\n"+focus,focus.replacingOccurrences(of:"com.example.game",with:"com.tencent.wework")]{
        precondition((try? AndroidBoard.foreground(dump))==nil)
    }
    let folder=dir.appendingPathComponent("mockadb")
    try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
    func png(_ name:String,_ color:CGColor)throws{
        let ctx=CGContext(data:nil,width:800,height:600,bitsPerComponent:8,bytesPerRow:3200,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.noneSkipLast.rawValue)!
        ctx.setFillColor(color);ctx.fill(CGRect(origin:.zero,size:size))
        let im=ctx.makeImage()!
        try NSBitmapImageRep(cgImage:im).representation(using:.png,properties:[:])!.write(to:folder.appendingPathComponent(name))
    }
    try png("first",CGColor(red:1,green:0,blue:0,alpha:1))
    try png("second",CGColor(red:0,green:1,blue:0,alpha:1))
    let adb=folder.appendingPathComponent("adb"),sent=folder.appendingPathComponent("sent")
    let script="""
    #!/bin/sh
    cd "$(dirname "$0")" || exit 1
    [ "$2" = emulator-5554 ] || exit 2
    case "$3 $4" in
      'shell dumpsys') echo '\(focus)' ;;
      'exec-out screencap') if [ -e sent ]; then cat second; else cat first; fi ;;
      'shell input') echo "$*" >> sent ;;
      *) exit 3 ;;
    esac
    """
    try script.write(to:adb,atomically:true,encoding:.utf8)
    try FileManager.default.setAttributes([.posixPermissions:0o700],ofItemAtPath:adb.path)
    let android=AndroidBoard(Kit(scrcpy:adb,adb:adb),"emulator-5554")
    let live=TapeRunner();live.timingProvider={.fixed};live.attach(android);live.waitClock={_ in}
    live.refresh();while live.working{await Task.yield()}
    live.record();live.captureGesture(hold);while live.working{await Task.yield()}
    live.finishRecord()
    precondition(live.canRun,live.note)
    try FileManager.default.removeItem(at:sent)
    await live.execute(once:true)
    let output=try String(contentsOf:sent,encoding:.utf8)
    precondition(output=="-s emulator-5554 shell input swipe 200 360 200 360 700\n")
    precondition(live.actions==1 && live.completed==1 && live.checks==2,live.note)
    try FileManager.default.removeItem(at:sent)
    android.maySend={false}
    await live.execute(once:true)
    precondition(live.failed && live.actions==0 && !FileManager.default.fileExists(atPath:sent.path))
    print("暂停停止、校验中止、保存重载、多模拟器和模拟 ADB 截图手势通过")
    let monitor=PhoneFeed()
    monitor.quality = .still
    monitor.start("emulator-5554",Kit(scrcpy:adb,adb:adb))
    for _ in 0..<80 where !monitor.fresh {try await Task.sleep(nanoseconds:50_000_000)}
    precondition(monitor.fresh)
    precondition(monitor.userInput(["tap","180","200"]))
    precondition(!monitor.userInput(["keyevent","4"]))
    for _ in 0..<80 where monitor.busy {try await Task.sleep(nanoseconds:50_000_000)}
    let taps=try String(contentsOf:sent,encoding:.utf8)
    precondition(taps=="-s emulator-5554 shell input tap 180 200\n")
    monitor.stop()
    print("手动操作通过 · 模拟 ADB 实际收到一次点击，无额外导航命令")
    let realClock=TapeRunner()
    realClock.start(once:true)
    realClock.start(once:false)
    while realClock.occupied {try await Task.sleep(nanoseconds:100_000_000)}
    precondition(realClock.completed==1 && realClock.actions==3 && realClock.checks==6 && realClock.frame?.farm == .ripe,realClock.note)
    print("实时试跑一轮、拦截重复启动和成熟状态更新通过")
}

@MainActor func verifyService(_ dir:URL)async throws{
    let url=dir.appendingPathComponent("service.json")
    let db=CareStore(url:url)
    db.rehearseHelpDesk()
    let cases=Array(db.park.items.reversed())
    precondition(cases.count==5 && cases.filter{$0.mock && $0.stage == .done}.count==4)
    precondition(cases[0].answer.contains("溪谷区") && cases[3].answer.contains("14:30"))
    precondition(db.pendingTakeovers.count==1 && cases.last?.stage == .human)
    var t=cases.last!
    let original=db.park.id
    db.add("另一园区")
    db.showTakeover(db.pendingTakeovers[0])
    precondition(db.tab == .manual && db.selection==t.id && db.park.id==original)
    t.claimed=Date();t.owner="客服甲";db.update(t)
    precondition(db.pendingTakeovers.isEmpty)
    db.receive("水豚在哪？",alias:t.alias)
    precondition(db.park.items.first?.stage == .human && db.park.items.first?.owner=="客服甲" && db.park.items.first?.answer=="")
    let loaded=CareStore(url:url)
    precondition(loaded.pendingTakeovers.count==1 && loaded.park.items[1].claimed != nil)
    print("客服联测通过：水豚位置、演出追问、当天场次、投诉转人工、跨园区定位、认领与持久化")
    let title="本人自聊"
    func node(_ s:String,_ box:String,_ edit:Bool=false)->String{
        "<node package=\"com.tencent.wework\" bounds=\"\(box)\" class=\"android.widget.\(edit ? "EditText":"TextView")\" text=\"\(s)\" enabled=\"true\" focused=\"true\"/>"
    }
    func page(_ field:String="",bubble:String="",recipient:String="本人自聊",right:Bool=true)throws->WeScreen{
        let head=node(recipient,"[410,100][670,222]")
        let editor=node(field,"[140,1250][814,1390]",true)
        let button=field.isEmpty ? "":node("发送","[852,1260][1070,1380]")
        let last=bubble.isEmpty ? "":node(bubble,right ? "[258,890][930,1200]":"[110,890][610,1200]")
        return try WeScreen.read(Data(("<hierarchy>"+head+editor+button+last+"</hierarchy>").utf8),size:CGSize(width:1080,height:2340))
    }
    let q="水豚在哪里？",text="【演练AAAA01】"+q
    let answer="【模拟客服AAAA01】"+cases[0].answer
    let mobile=FakeMobile(),runner=ServiceTrial()
    mobile.queue=try [page(),page(text),page(bubble:text),page(bubble:text),page(answer,bubble:text),page(bubble:answer)]
    await runner.run(feed:mobile,db:db,key:"A01",title:title,question:q,tag:"AAAA01",delay:0)
    precondition(runner.replies==1 && runner.taps==2 && mobile.log==["paste","tap","paste","tap"],runner.log.joined())
    precondition(db.park.items.first?.stage == .done && db.park.items.first?.answer==cases[0].answer)
    let risk="我要投诉",msg="【演练AAAA02】"+risk
    mobile.log=[];mobile.queue=try [page(),page(msg),page(bubble:msg)]
    await runner.run(feed:mobile,db:db,key:"A01",title:title,question:risk,tag:"AAAA02",delay:0)
    precondition(runner.replies==0 && runner.taps==1 && db.park.items.first?.stage == .human && mobile.log==["paste","tap"])
    for (i,pages) in try [[page("旧草稿")],[page(recipient:"访客")],[page(),page(text,recipient:"访客")],[page(),page(text),page(bubble:text,right:false)]].enumerated(){
        mobile.log=[];mobile.queue=pages
        await runner.run(feed:mobile,db:db,key:"A01",title:title,question:q,tag:"AAAA01",delay:0)
        precondition(runner.replies==0 && runner.taps==(i==3 ? 1:0))
    }
    let interrupted="AB9988",first="【演练AB9988】"+q
    let resumedAnswer="【模拟客服AB9988】"+cases[0].answer
    let thread=FlowEngine.phoneThread(nil,"自聊演练 "+interrupted)
    db.incident(key:"A01",reason:"未确认标题",thread:thread,parkID:db.park.id)
    let shown=try page(bubble:first)
    let job=ServiceTrial.recoverable(shown,title,db,"A01")!
    precondition(ServiceTrial.recoverable(shown,title,db,"A02")==nil)
    let draftScreen=try page("已有草稿",bubble:first),wrongSide=try page(bubble:first,right:false)
    precondition(ServiceTrial.recoverable(draftScreen,title,db,"A01")==nil)
    precondition(ServiceTrial.recoverable(wrongSide,title,db,"A01")==nil)
    let multi=node(title,"[410,100][670,222]")+node("21:11","[410,268][670,312]")+node("","[140,1250][814,1390]",true)+node(first,"[258,720][930,890]")+node("新消息","[120,935][720,1110]")
    let msgPage=try WeScreen.read(Data(("<hierarchy>"+multi+"</hierarchy>").utf8),size:CGSize(width:1080,height:2340))
    precondition((try? msgPage.header())==title && ServiceTrial.recoverable(msgPage,title,db,"A01")==nil)
    mobile.log=[];mobile.queue=try [shown,shown,page(resumedAnswer,bubble:first),page(bubble:resumedAnswer)]
    await runner.run(feed:mobile,db:db,key:"A01",title:title,question:q,tag:interrupted,delay:0,resume:job)
    precondition(runner.replies==1 && runner.taps==1 && mobile.log==["paste","tap"],runner.log.joined())
    precondition(ServiceTrial.recoverable(shown,title,db,"A01")==nil && db.park.items.filter{$0.threadID==thread}.count==1)
    let reload=CareStore(url:url)
    precondition(reload.park.items.first{$0.id==job.id}?.stage == .done)
    print("断点续答通过，已回复、后续消息、旧草稿、错误设备、左侧问题均拒绝，回读结果持久化")
    db.add("杭动测试")
    var hz=Zoo.pending
    var entries=[
        Fact(question:"卡皮巴拉",answer:"卡皮巴拉在小动物乐园。",tags:"水豚",source:"synthetic fixture"),
        Fact(question:"小熊猫",answer:"小熊猫在小动物乐园。",tags:"小熊猫馆",source:"synthetic fixture"),
        Fact(question:"长颈鹿",answer:"长颈鹿馆在大象馆附近。",tags:"长颈鹿馆",source:"synthetic fixture"),
        Fact(question:"小动物乐园",answer:"小动物乐园在熊山后面。",tags:"小动物区",source:"synthetic fixture"),
        Fact(question:"杂技馆",answer:"杂技馆在大象馆和金鱼馆之间。",tags:"杂技场馆",source:"synthetic fixture")
    ]
    for i in entries.indices { entries[i].kind = .animal }
    var sea=Fact(question:"海狮行为展示",answer:"待填写",tags:"海狮",source:"synthetic fixture");sea.kind = .show;entries.append(sea)
    var acrobat=Fact(question:"杂技表演",answer:"待填写",tags:"杂技",source:"synthetic fixture");acrobat.kind = .show;entries.append(acrobat)
    hz.facts+=entries
    try HangzhouService.publish(&hz,entries)
    try HangzhouService.publish(&hz,entries)
    precondition(hz.facts.filter(\.active).count==5 && hz.flows.filter(\.enabled).count==4 && Zoo.card(hz)==nil)
    let before=hz.id
    db.file.parks[db.index]=hz;db.switchPark(before)
    let auto=ReceptionRun()
    for (i,query) in [q,"小熊猫在什么位置呀","请问长颈鹿馆怎么去","小动物乐园在哪","杂技馆在哪里","几点有演出","我想抽","我已经添加了你，现在我们可以开始聊天了。"].enumerated(){
        db.receive(query,alias:"来访",phone:"user"+String(i))
        let item=db.park.items.first!
        precondition(HangzhouService.direct(item,db.park),query+" "+item.reason)
        mobile.log=[];mobile.queue=try [page(bubble:query,right:false),page(item.answer,bubble:query,right:false),page(bubble:item.answer)]
        let sent=await auto.deliver(mobile,db,item,title:title,raw:query,delay:0)
        precondition(sent && mobile.log==["paste","tap"] && db.park.items.first?.stage == .done,auto.message)
    }
    for (i,query) in ["我要参加","好","卡皮巴拉今天可以互动吗","我想投诉","今天海狮表演几点","长颈鹿在哪，票价多少","不要抽奖"].enumerated(){
        db.receive(query,alias:"来访",phone:i==0 ? "user6":"block"+String(i))
        let item=db.park.items.first!
        precondition(!HangzhouService.direct(item,db.park),query)
    }
    for (i,p) in try [page(bubble:q,recipient:"其他人",right:false),page("已有草稿",bubble:q,right:false),page(bubble:"新来信",right:false),page(bubble:q)].enumerated(){
        db.receive(q,alias:"来访",phone:"stop"+String(i))
        mobile.log=[];mobile.queue=[p]
        let sent=await auto.deliver(mobile,db,db.park.items.first!,title:title,raw:q,delay:0)
        precondition(!sent && mobile.log.isEmpty && db.park.items.first?.stage == .human)
    }
    let base=node(title,"[410,100][670,222]")+node("","[140,1250][814,1390]",true)
    let card=node("抽奖助手","[200,430][420,510]")+node(HangzhouService.cardTitle,"[330,560][928,712]")
    let menu=node("收藏","[400,880][670,986]")+node("转发","[260,880][396,986]")
    func sample(_ s:String)throws->WeScreen{try WeScreen.read(Data(("<hierarchy>"+base+s+"</hierarchy>").utf8),size:CGSize(width:1080,height:2340))}
    precondition((try? sample(card).cardPoint(HangzhouService.cardTitle)) != nil)
    precondition((try? sample(card+card).cardPoint(HangzhouService.cardTitle)) == nil)
    precondition((try? sample(menu).forwardPoint()) != nil && (try? sample(menu+menu).forwardPoint()) == nil)
    let device="mock-A01"
    var ticket=Ticket(alias:"卡片测试",question:"我要参加",answer:"",stage:.human,reason:"核对原卡",score:0,fromPhone:true)
    ticket.threadID=FlowEngine.phoneThread(VisitorGate.identity(device,title),"")
    let beforeCard=try page(bubble:ticket.question,right:false)
    try beforeCard.verifyCardThread(ticket,device:device,title:HangzhouService.cardTitle,after:false)
    let received=try sample(card)
    try received.verifyCardThread(ticket,device:device,title:HangzhouService.cardTitle,after:true)
    precondition((try? received.verifyCardThread(ticket,device:"other",title:HangzhouService.cardTitle,after:true))==nil)
    precondition((try? received.verifyCardThread(ticket,device:device,title:HangzhouService.cardTitle,after:false))==nil)
    let wrongSideCard=try sample(card.replacingOccurrences(of:"[330,560][928,712]",with:"[112,560][600,712]"))
    precondition((try? wrongSideCard.verifyCardThread(ticket,device:device,title:HangzhouService.cardTitle,after:true))==nil)
    let adjacent=try sample(node("先别回复","[120,780][480,850]")+node(q,"[120,920][480,1010]"))
    do{_=try adjacent.latestInbound(title);preconditionFailure("不得跳过连续来信")}catch{}
    print("转发检查通过：明确意愿、原设备、唯一右侧原卡、拒绝左侧卡片和连续来信")
    precondition(!WeScreen.fullName("测试(不完整") && !WeScreen.fullName("访客…") && WeScreen.fullName("用户(内部)"))
    let isolated=db.trialCopy()!
    precondition(isolated.isolatedTrial && isolated.park.items.isEmpty && isolated.park.clients.isEmpty && isolated.park.facts.count==5 && isolated.park.sandbox)
    let reference=hz.facts.first{$0.question=="卡皮巴拉" && $0.active}!.answer
    let selfQ="【演练BA1101】"+q,selfA="【模拟客服BA1101】"+reference
    mobile.log=[];mobile.queue=try [page(),page(selfQ),page(bubble:selfQ),page(bubble:selfQ),page(selfA,bubble:selfQ),page(bubble:selfA)]
    let originalCount=db.park.items.count
    await runner.run(feed:mobile,db:isolated,key:"A01",title:title,question:q,tag:"BA1101",delay:0)
    precondition(runner.replies==1 && db.park.items.count==originalCount && !FileManager.default.fileExists(atPath:isolated.url.path))
    let favoriteMenu=node("转发","[200,890][600,990]")+node("取消收藏","[200,992][600,1098]")
    precondition((try? sample(favoriteMenu).forwardPoint()) != nil)
    let timeNode=node("22:23","[445,204][641,268]")
    let earlier=try sample(timeNode+node("【演练AA4499】"+q,"[235,930][920,1060]"))
    let another=try sample(node("另一个名称","[410,109][655,207]"))
    precondition((try? earlier.header())==title && (try? another.header())==nil)
    precondition(ServiceTrial.visibleInterruption(earlier,title,isolated,"A01",q,"AB4499")==nil)
    let saved=ServiceTrial.visibleInterruption(earlier,title,isolated,"A01",q,"AA4499")!
    mobile.log=[];mobile.queue=try [earlier,earlier,page("【模拟客服AA4499】"+reference,bubble:saved.text),page(bubble:"【模拟客服AA4499】"+reference)]
    await runner.run(feed:mobile,db:isolated,key:"A01",title:title,question:q,tag:saved.code,delay:0,resume:saved)
    precondition(runner.replies==1 && mobile.log==["paste","tap"])
    print("通过键盘上推时间戳、双标题拦截、已发问题按编号只续答")
    print("通过正式知识副本隔离、本人自聊答复、收藏转发菜单、截断标题拦截")
    print("杭州自动接待通过：五条路线、演出与抽奖追问、敏感分流、错人、草稿、方向、来信变化、转发菜单与重复原卡")
    db.add("正式园区")
    mobile.log=[]
    await runner.run(feed:mobile,db:db,key:"A01",title:title,question:q,delay:0)
    precondition(mobile.log.isEmpty)
    print("模拟企微联测通过：本人一问一答、投诉只问不答、旧草稿和错会话拦截、左侧回执拒绝、正式园区禁止自测")
}

@MainActor func verifyCRM() throws {
    let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
    defer{try? FileManager.default.removeItem(at:root)}
    let url=root.appendingPathComponent("crm.json")
    var f=CareFile()
    var legacy=Park.demo
    legacy.items=[Ticket(alias:"访客A",question:"天气",answer:"",stage:.done,reason:"",score:0),
                  Ticket(alias:"访客A",question:"停车",answer:"",stage:.done,reason:"",score:0)]
    f.parks[0]=legacy
    try JSONEncoder().encode(f).write(to:url)
    let db=CareStore(url:url)
    precondition(db.park.clients.count==1 && db.park.directory.first?.tickets.count==2)
    var c=db.park.clients[0]
    c.owner="导览台";c.name="亲子甲";c.tags="亲子, 年卡、亲子";c.starred=true
    precondition(db.putClient(c) && db.park.clients.first?.tags=="亲子、年卡")
    precondition(!db.putClient(Customer.manual("访客A")))
    precondition(!db.putClient(Customer.manual("13800000000")))
    precondition(db.note(c.id,"偏好下午场") && !db.note(c.id,"13800000000"))
    var nav=CRMNav()
    nav.search="下午场";nav.owner="导览台";nav.tag="年卡";nav.segment = .star
    precondition(db.park.directory[0].matches(nav,Date()))
    let next=CRMTask(title:"核对演出",owner:"导览台",due:Date().addingTimeInterval(-60))
    precondition(db.schedule(c.id,next))
    nav.segment = .due
    precondition(db.park.directory[0].matches(nav,Date()))
    c.stage = .archived
    precondition(!db.putClient(c))
    precondition(db.complete(c.id,next.id,"已核对") && !db.complete(c.id,next.id,"重复完成"))
    precondition(db.putClient(c))
    let tID=db.receive("水豚在哪里",alias:"访客A")!
    let t=db.park.items.first!
    precondition(t.flow != nil && t.fact != nil && db.park.profile(t)?.id==c.id && db.park.profile(t)?.stage == .serving)
    precondition(!db.putClient(c))
    db.openCustomer(c.id)
    db.openTicket(t,client:c.id)
    db.resource(.library,t,t.fact?.id)
    precondition(db.crm.knowledge==t.fact?.id && db.tab == .library)
    db.returnToWork()
    precondition(db.tab == .inbox && db.selection==tID && db.crm.linked==c.id)
    db.resource(.sop,t,t.flow!.rule);db.returnToWork()
    precondition(db.selection==tID && db.crm.linked==c.id)
    let saved=CareStore(url:url)
    precondition(saved.park.clients.count==1 && saved.park.history(c).count==3 && saved.park.clients[0].tasks[0].result=="已核对")
    let csv="访客代号,备注名,负责人,标签\n访客A,同名,客服,已存在\n甲,同名,客服,\"亲子,年卡\"\n甲,同名,不同,重复"
    let rows=try ClientCSV.parse(csv,park:saved.park)
    precondition(rows.count==1 && rows[0].labels.count==2)
    precondition((try? ClientCSV.parse("错误格式",park:saved.park))==nil)
    precondition(db.batchAssign([c.id],owner:"演出组",tag:"亲子、回访",expected:db.park.id))
    precondition(db.park.clients[0].tags=="亲子、年卡、回访" && db.park.clients[0].owner=="演出组")
    precondition(!db.batchAssign([c.id,UUID()],owner:"未知",tag:"",expected:db.park.id))
    precondition(db.park.clients[0].owner=="演出组")
    db.add("隔离园")
    precondition(db.crm.linked==nil && db.park.clients.isEmpty)
    db.change{$0.facts=Zoo.training}
    db.receive("今天森林课堂几点表演",alias:"同名",phone:"A")
    db.receive("那下午几点？",alias:"同名",phone:"B")
    precondition(db.park.items.first?.fact==nil && db.park.clients.count==2)
    db.receive("那下午几点？",alias:"同名",phone:"A")
    precondition(db.park.items.first?.fact?.kind == .show && db.park.clients.count==2)
    db.receive("我要投诉",alias:"同名")
    var claim=db.park.items.first!
    claim.claimed=Date();claim.owner="值班甲";db.update(claim)
    precondition(db.park.clients.count==3 && db.park.profile(claim)?.owner=="值班甲")
    db.incident(key:"A01",reason:"断线",thread:"unrelated",parkID:db.park.id)
    precondition(db.park.clients.count==3)
    db.locked=true
    precondition(!db.note(db.park.clients[0].id,"未保存") && db.park.clients[0].notes.isEmpty)
    print("CRM 通过：旧版迁移、客户去重、备注和标签、回访到期和完成、归档重开、双向跳转、数据重载、批量导入、跨园区和跨设备隔离、接管认领、只读保护")
}
