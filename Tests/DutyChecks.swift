import Foundation
import AppKit
@MainActor final class DutyMock:DutyIO {
    var epoch=UUID(),fresh=true
    var queue=[DutyScreen](),log=[String]()
    var interruptAt=0
    func audit(_ image:CGImage)async throws->PatrolRead {PatrolRead()}
    func capture(_ id:String)async throws->DutyScreen {
        guard !queue.isEmpty else{throw Issue("测试缺页面")}
        if interruptAt==queue.count {epoch=UUID()}
        return queue.removeFirst()
    }
    func hierarchy()async throws->WeScreen {throw Issue("未配置")}
    func openWeCom(){fatalError()}
    func back()throws{epoch=UUID();log.append("back")}
    var holdTimes=[Int]()
    func hold(_ p:CGPoint,on page:WeScreen,ms:Int)throws{holdTimes.append(ms);epoch=UUID();log.append("hold")}
    func press(_ p:CGPoint,on page:WeScreen)throws{epoch=UUID();log.append("tap"+String(Int(p.y)))}
    func pasteDraft(_ text:String)->Bool{epoch=UUID();log.append("paste"+text);return true}
}
@MainActor func checkDuty()async throws{
    let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer{try? FileManager.default.removeItem(at:root)}
    try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
    var hz=Zoo.pending
    let fixture=root.appendingPathComponent("service-fixture.csv")
    let fixtureText="""
问题,答案,关键词,有效期,类型
卡皮巴拉,卡皮巴拉在小动物乐园。,水豚,,动物位置
小熊猫,小熊猫在小动物乐园。,小熊猫馆,,动物位置
长颈鹿,长颈鹿馆在大象馆附近。,长颈鹿馆,,动物位置
小动物乐园,小动物乐园在熊山后面。,小动物区,,动物位置
杂技馆,杂技馆在大象馆和金鱼馆之间。,杂技场馆,,动物位置
海狮行为展示,待填写,海狮,,演出排期
杂技表演,待填写,杂技,,演出排期
抽奖助手,待填写,互动体验抽奖,,抽奖卡片
"""
    try fixtureText.write(to:fixture,atomically:true,encoding:.utf8)
    try HangzhouService.publish(&hz,Intake.read(fixture))
    let source="本人素材",person="游客甲",caption=ServiceAction.note
    let png=CGImageSourceCreateWithURL(URL(fileURLWithPath:"Samples/show.png") as CFURL,nil)!
    let art=CGImageSourceCreateImageAtIndex(png,0,nil)!
    func picture(_ flipped:Bool=false)->CGImage{
        let ctx=CGContext(data:nil,width:1000,height:2200,bitsPerComponent:8,bytesPerRow:4000,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(CGColor(gray:1,alpha:1));ctx.fill(CGRect(x:0,y:0,width:1000,height:2200))
        ctx.setFillColor(CGColor(gray:0,alpha:1));ctx.fill(CGRect(x:flipped ? 100:40,y:1660,width:60,height:120))
        ctx.draw(art,in:CGRect(x:500,y:1086,width:400,height:254))
        return ctx.makeImage()!
    }
    let img=picture(),other=picture(true)
    func n(_ text:String,_ rect:String,_ kind:String="TextView")->String{
        "<node package=\"com.tencent.wework\" bounds=\""+rect+"\" class=\"android.widget."+kind+"\" text=\""+text+"\" enabled=\"true\" focused=\"true\"/>"
    }
    func page(_ body:String,_ pic:CGImage?=nil)throws->DutyScreen{
        let x=try WeScreen.read(Data(("<hierarchy>"+body+"</hierarchy>").utf8),size:CGSize(width:1000,height:2200))
        return DutyScreen(page:x,image:pic ?? img)
    }
    let nav=n("消息","[50,2030][165,2130]")+n("通讯录","[320,2030][490,2130]")+n(source,"[200,304][460,350]")
    let name=n(person,"[200,427][380,473]")+n("@微信","[382,427][480,473]")+n("","[40,420][160,540]","ImageView")
    let unread=try page(nav+name+n("1","[145,405][176,435]"))
    let list=try page(nav+name)
    let header=n(person,"[360,102][540,160]")+n("@微信","[545,102][658,160]")
    let owner=n(source,"[360,102][640,160]")
    func field(_ text:String="")->String {n(text,"[140,1830][755,1960]","EditText")}
    let card=n("抽奖助手","[450,750][680,820]")+n(HangzhouService.cardTitle,"[405,840][895,1000]")
    let show=n("图片","[500,860][900,1114]","ImageView")
    let menu=try page(n("转发","[200,330][380,400]")+n("多选","[410,330][600,400]"))
    let selector=n("选择联系人","[350,100][650,166]")+name
    let dest=try page(selector)
    let confirm=n("发送给：","[160,400][380,480]")+n(person,"[320,535][550,597]")+n("发送","[680,1050][850,1150]")
    let cardDialog=try page(confirm+n("[小程序]","[320,620][550,680]"))
    let imageDialog=try page(confirm+n("[图片]","[320,620][550,680]"))
    let send=n("发送","[810,1840][956,1930]")
    let received=try page(header+card+field())
    let drafted=try page(header+card+field(caption)+send)
    let done=try page(header+card+field()+n(caption,"[320,1180][889,1360]"))
    func incoming(_ text:String)throws->DutyScreen {try page(header+n(text,"[130,640][500,710]")+field())}
    func run(_ pages:[DutyScreen])->(Duty,DutyMock){
        let db=CareStore(url:root.appendingPathComponent(UUID().uuidString))
        db.file.parks=[hz];db.file.selected=hz.id
        let feed=DutyMock();feed.queue=pages
        let spec=Shift(source:source,card:true,show:true,text:true,until:Date().addingTimeInterval(3600))
        let duty=Duty(phone:PatrolPhone(id:"a",serial:"x",model:"test",slot:"A01"),plan:PatrolPlan(enabled:true),shift:spec,io:feed,db:db,alive:{true})
        duty.delay=0
        return (duty,feed)
    }
    let q=try incoming("抽")
    let start=[unread,unread,q,q,list,try page(owner+field()+card),menu,dest,cardDialog,cardDialog]
    let full=start+[try page(owner+field()+card),list,received,received,drafted,done,done,list,list]
    let (d,m)=run(full)
    d.timingProvider={ActionTiming(hold:PaceRange(915,915))}
    _=try await d.cycle()
    precondition(m.holdTimes==[915])
    precondition(d.sent==1 && d.db.park.items.first?.stage == .done && m.queue.isEmpty && m.log.filter{$0=="tap1100"}.count==1 && m.log.contains("paste"+caption))
    m.queue=[unread,unread,q,list,list]
    _=try await d.cycle()
    precondition(d.sent==1 && m.log.filter{$0=="tap1100"}.count==1)
    let s=try incoming("表演时间"),r=try page(header+show+field())
    let (b,mb)=run([unread,unread,s,s,list,try page(owner+field()+show),menu,dest,imageDialog,imageDialog,r,r,list,list])
    b.timingProvider={.fixed}
    _=try await b.cycle()
    precondition(mb.holdTimes==[840])
    precondition(b.sent==1 && mb.queue.isEmpty && !mb.log.contains("paste"+caption))
    let text=try incoming("卡皮巴拉在哪儿")
    let reply=hz.facts.first{$0.question=="卡皮巴拉" && $0.active}!.answer
    let textDone=try page(header+n(reply,"[320,1120][883,1210]")+field())
    let draft=try page(header+n("卡皮巴拉在哪儿","[130,640][500,710]")+field(reply)+send)
    let (c,mc)=run([unread,unread,text,text,draft,textDone,textDone,list,list])
    _=try await c.cycle()
    precondition(c.sent==1 && mc.log.contains("paste"+reply))
    let (e,me)=run([unread,unread,try incoming("中奖怎么核销"),try incoming("中奖怎么核销"),list,list])
    _=try await e.cycle()
    precondition(e.staff==1 && me.log.count==2 && e.db.park.items.first?.stage == .human)
    for bad in [try page(selector,other),try page(selector+name),try page(nav),try page(selector.replacingOccurrences(of:person,with:"游客乙"))]{
        let (x,m)=run(Array(start.prefix(7))+[bad])
        do{_=try await x.cycle();throw Issue("错人未拦截")}catch{precondition(!m.log.contains("tap1100") && m.log.filter{$0=="tap450"}.count==1)}
    }
    let secondName=name.replacingOccurrences(of:person,with:"游客乙")
    let list2=try page(nav+secondName+n("1","[145,405][176,435]"))
    let thread2=try page(header.replacingOccurrences(of:person,with:"游客乙")+n("中奖怎么核销","[130,640][500,710]")+field())
    let (many,mm)=run(Array(full.dropLast())+[list2,list2,thread2,thread2,list,list])
    _=try await many.cycle()
    precondition(many.sent==1 && many.found==2 && many.staff==1 && mm.queue.isEmpty && many.db.park.customers?.count==2)
    let targetRow=try unread.rows(true,exclude:source)[0]
    for bad in [try page(confirm+n("别人","[550,535][720,597]")+n("[小程序]","[320,620][550,680]")),
                try page(confirm+n("[小程序]错误活动","[320,620][550,680]")),imageDialog] {
        precondition((try? bad.confirm(targetRow,action:.card))==nil)
    }
    let (expired,mexp)=run(full)
    expired.stop("测试停止")
    do{_=try await expired.cycle();preconditionFailure()}catch{precondition(mexp.log.isEmpty)}
    let (z,mz)=run(full);mz.interruptAt=full.count-9
    do{_=try await z.cycle();preconditionFailure()}catch{precondition(!mz.log.contains("tap1100"))}
    let (u,mu)=run(start+[received,received,try page(header+field("草稿"))])
    do{_=try await u.cycle();preconditionFailure()}catch{u.recordFailure(error.localizedDescription)}
    precondition(u.db.park.items.first?.stage == .human && u.db.park.items.first!.summary.contains("原卡已回读") && !mu.log.contains("tap1885"))
    for raw in ["抽","我要抽奖","发我抽奖小程序","我想抽"] {precondition(ServiceAction.choose(raw,invited:false) == .card)}
    for raw in ["抽中了","别发","不用了","抽不中","我要核销","不要抽奖","好"] {precondition(ServiceAction.choose(raw,invited:true) != .card)}
    for raw in ["表演时间","今天海狮行为展示几点","杂技表演几点","几点有演出"] {precondition(ServiceAction.choose(raw,invited:false) == .show)}
    print("自动值班通过 · 列表进入 / 原卡及配文分步回读 / 原图比对 / 文字回复 / 返回列表 / 误选拦截 / 接管 / 部分成功 / 去重")
}
