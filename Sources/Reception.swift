import Foundation
import SwiftUI

enum HangzhouService {
    static let cardTitle="柠檬鲸 邀你免费抽奖：卡皮巴拉互动免费体验 等"
    static let welcome="大同学和小同学，你们好，欢迎加入杭动 · 狂野课堂！想找哪种动物、看哪场表演，都可以问我。"
    static let locations=["卡皮巴拉","小熊猫","长颈鹿","小动物乐园","杂技馆"]
    static func publish(_ p:inout Park,_ entries:[Fact]) throws {
        guard !p.sandbox,p.name=="杭动 · 待核实" || p.name=="杭州动物园" else{throw Issue("请在杭动园区发布。")}
        let pages=entries.filter{$0.kind == .animal && locations.contains($0.question) && $0.valid && $0.answer != "待填写"}
        guard pages.count==5,Set(pages.map(\.question)).count==5 else{throw Issue("位置资料不完整。")}
        var edited=p
        for page in pages {
            guard !edited.facts.contains(where:{$0.kind == .animal && $0.question==page.question && $0.active && $0.fingerprint != page.fingerprint}) else{throw Issue("存在冲突，请先核查 "+page.question)}
            var fact=page
            if let i=edited.facts.firstIndex(where:{$0.fingerprint==page.fingerprint}){
                if edited.facts[i].active {continue}
                fact=edited.facts[i]
                fact.id=edited.facts[i].id
                edited.facts.remove(at:i)
            }
            fact.enabled=true
            fact.source="杭动 · 企微历史问答 · 2026-12-19"
            edited.facts.insert(fact,at:0)
        }
        if let i=edited.facts.firstIndex(where:{$0.kind == .lottery && $0.answer=="待填写" && !$0.enabled}),
           !edited.facts.contains(where:{$0.kind == .lottery && $0.answer==cardTitle}){
            edited.facts[i].answer=cardTitle
            edited.facts[i].source="企微原卡 · 确认活动有效期后启用，勿用文字代替"
        }
        edited.setupFlows()
        for template in SOP.presets(true) {
            guard let i=edited.flows.firstIndex(where:{$0.name==template.name}) else{continue}
            var rule=edited.flows[i]
            guard rule.end==template.end,rule.questions.map(\.kind)==template.questions.map(\.kind),rule.problem(edited)==nil else{throw Issue("流程已定制，请逐条核对："+rule.name)}
            if !rule.enabled {rule.enabled=true;rule.revision=UUID();edited.procedures?[i]=rule}
        }
        if !edited.flows.contains(where:{$0.name=="新客问候"}) {
            edited.procedures?.append(SOP(name:"新客问候",enabled:true,triggers:"我已经添加了你现在我们可以开始聊天了,你好,您好,在吗",exact:true,end:.say,message:welcome))
        }
        edited.name="杭州动物园"
        edited.mode = .standard
        p=edited
    }
    static func direct(_ t:Ticket,_ park:Park)->Bool {
        guard !park.sandbox,park.mode != .assist,t.stage == .review,t.fromPhone,
              let f=t.flow,let rule=park.flows.first(where:{$0.id==f.rule && $0.enabled}),
              FlowEngine.valid(t,park),t.answer==t.answer.redacted,VideoLink.clipboardPacket(t.answer) != nil,
              !t.answer.contains("演练"),!t.answer.contains("已核销"),
              !park.items.contains(where:{$0.threadID==t.threadID && $0.stage == .human}) else{return false}
        let q=t.question.folded
        guard !q.isEmpty,q.count<=36,!["不要","不想","取消","不能","核销","退款","账","投诉","付款","价格","买票","意外","危险","走失","急救","帮我转","二维码","举报","退票","伤","付费","咬","坏了","多少钱","互动","还有吗","出展","投喂","可以摸","开放","下雨","停演","优惠","充值","过期","领券","发票","停止","没找到","领奖","兑奖","中奖","丢失"].contains(where:q.contains) else{return false}
        let plain=["请问","一下","你好","您好","麻烦","请问下","呢","呀","啊","哈","噢","哦","谢谢","的","请","请教"].reduce(q){$0.replacingOccurrences(of:$1,with:"")}
        if let wait=f.waiting {
            guard rule.questions.indices.contains(wait),rule.questions[wait].text==t.answer,f.tries==1 else{return false}
            switch rule.questions[wait].kind {
            case .show: return ["表演几点","演出几点","几点表演","几点演出","几点有演出","今天表演几点","今天几点有演出","表演时间","演出时间","有什么表演"].contains(plain)
            case .animal: return ["动物在哪里","动物在哪","动物在哪儿","找动物","动物位置"].contains(plain)
            case .consent: return ["抽","抽奖","想抽","我要抽","我想抽","可以抽奖吗","抽一下","我想抽奖了"].contains(plain)
            case .day:
                return park.facts.contains{a in a.kind == .show && a.active && Zoo.aliases(a).contains{topic in
                    ["","几点","几点表演","几点演出","表演几点","时间"].contains{plain==topic+$0}
                }}
            default:return false
            }
        }
        if rule.end == .say {
            return rule.exact && rule.matches(q) && rule.questions.isEmpty && t.answer==rule.message && rule.message==welcome &&
            !park.items.contains{$0.id != t.id && $0.threadID==t.threadID}
        }
        guard let fact=t.fact, fact.active,t.answer==fact.answer else{return false}
        switch rule.end {
        case .location:
            guard fact.kind == .animal else{return false}
            let places=["在哪","在哪儿","在哪里","在哪里呀","在什么位置","怎么走","怎么去","怎么到","哪个馆","在哪个馆","位置","在什么地方","在哪边","在哪个位置","在哪里啊","在哪儿啊"]
            let hasAsked=park.items.contains{$0.id != t.id && $0.threadID==t.threadID && $0.stage == .done && $0.flow?.began==f.began && $0.flow?.waiting != nil}
            return Zoo.aliases(fact).contains{a in
                (hasAsked && plain==a) || places.contains{plain==a+$0 || plain==$0+a} || plain=="怎么去"+a+"馆"
            }
        case .program:
            guard fact.kind == .show,let date=fact.until,Calendar.current.isDateInToday(date) else{return false}
            if ["今天","今天下午","今日"].contains(plain){return true}
            return Zoo.aliases(fact).contains{a in ["几点","表演几点","几点表演","几点演出","演出时间","时间","几点开始"].contains{
                plain=="今天"+a+$0 || plain==a+"今天"+$0 || plain==a+$0
            }}
        case .faq:return fact.kind == .faq && plain==fact.question.folded
        default:return false
        }
    }
}

extension CareStore {
    func publishRoutes() {
        let before=park
        do {
            var updated=before
            try HangzhouService.publish(&updated,CRMSeed.entries())
            file.parks[index]=updated
            guard save() else{file.parks[index]=before;return}
            alert="已发布 5 条历史路线，接待 SOP 已启用。未核实的活动和排期继续转人工。"
        }catch{alert=error.localizedDescription}
    }
}
extension WeScreen {
    static func fullName(_ title:String)->Bool {
        let s=title.precomposedStringWithCompatibilityMapping
        return validTitle(title) && !s.contains("...") && s.filter{$0=="("}.count==s.filter{$0==")"}.count
    }
    func latestInbound(_ name:String,expected:String="")throws->String? {
        guard Self.fullName(name) else{throw Issue("标题显示不完整，无法安全区分客户。请转人工。")}
        let input=try field(name,expect:expected)
        let area=nodes.filter{n in !n.editor && !n.value.neat.isEmpty && n.bounds.midY>size.height*0.13 && n.bounds.maxY<=input.bounds.minY-size.height*0.012 && n.bounds.width<size.width*0.96}
        let labels=area.filter{$0.bounds.minX>size.width*0.10 && $0.bounds.maxX<size.width*0.92}
        guard let last=labels.max(by:{$0.bounds.midY<$1.bounds.midY}) else{return nil}
        let r=last.bounds
        if labels.contains(where:{$0.bounds.midY>r.midY-2 && $0.bounds != r && $0.bounds.maxX>size.width*0.70}) {return nil}
        guard r.minX<size.width*0.255,r.midX<size.width*0.48,r.maxX<size.width*0.70,
              r.height<size.height*0.14,last.value.count<=200,
              !area.contains(where:{$0.bounds.midY>r.maxY && $0.bounds.width>size.width*0.06}),
              (last.value.folded=="发我抽奖小程序" || !["图片","语音","小程序","视频","翻译","引用","文件","撤回了一条消息"].contains(where:last.value.contains))
              else{return nil}
        if let prev=labels.filter({$0.bounds.maxY<=r.minY && $0.bounds.minX<size.width*0.26 && $0.bounds.maxX<size.width*0.7}).max(by:{$0.bounds.midY<$1.bounds.midY}),
            r.minY-prev.bounds.maxY<size.height*0.075,
            !labels.contains(where:{$0.bounds.minY>prev.bounds.maxY && $0.bounds.maxY<r.minY && $0.bounds.maxX>size.width*0.7}) {
            throw Issue("连续收到多条消息，请核对上下文")
        }
        return last.value.neat
    }
}
@MainActor final class ReceptionRun:ObservableObject {
    @Published var active=false
    @Published var message=""
    @Published var count=0
    @Published var lastID:UUID?
    private var session:Task<Void,Never>?
    private var allowed:()->Bool = {true}
    private let safety=InteractionCircuit("自动接待",threshold:1)
    func stop(){session?.cancel();active=false}
    func takeover(_ text:String="已手动接管") { safety.takeover(text); stop(); message=text }

    func start(_ feed:MobileIO,_ db:CareStore,device:String,key:String,title:String,includeCurrent:Bool,patrol:PatrolHub?=nil){
        guard session==nil,!active,!db.locked,!db.park.sandbox,db.park.mode != .assist else{return}
        safety.reset()
        let identity=patrol?.key(device)
        if let patrol, let id=identity {
            if patrol.duties[id]?.active==true {message="当前手机正在自动值班";return}
            let p=patrol.plan(id)
            if p.enabled && (!p.open(Date()) || patrol.paused) {message="巡查暂停或不在值班时间";return}
            patrol.chat.insert(id)
            allowed={ [weak patrol] in
                guard let patrol,patrol.key(device)==id,patrol.plan(id)==p else{return false}
                return !p.enabled || (!patrol.paused && p.open(Date()))
            }
        } else if let patrol,!patrol.plans.isEmpty {
            message="设备身份尚未确认，请等待巡查设置识别手机";return
        } else {
            allowed={ [weak patrol] in patrol?.plans.isEmpty ?? true }
        }
        let interval=identity.flatMap{patrol?.plan($0).chatSeconds} ?? 5
        active=true;count=0;message="核对当前单聊"
        let parkID=db.park.id,visitor=VisitorGate.identity(device,title)
        session=Task{
            defer{if let id=identity {patrol?.chat.remove(id)};self.active=false;self.session=nil;self.allowed={true}}
            var epoch=feed.epoch
            var prior:String?,handled:String?
            var initial=true
            while !Task.isCancelled {
                do{
                    guard allowed(),!safety.blocked else{message=safety.label;return}
                    guard feed.fresh,feed.epoch==epoch,db.park.id==parkID,db.park.mode != .assist else{throw Issue("画面、园区或操作已改变")}
                    let page=try await feed.hierarchy()
                    try Task.checkCancellation()
                    let q=try page.latestInbound(title)
                    guard allowed(),feed.epoch==epoch,feed.fresh,db.park.id==parkID else{throw Issue("页面变化")}
                    if initial {initial=false;if !includeCurrent {handled=q}}
                    if q==nil {prior=nil}
                    if let q=q,q != handled,q==prior {
                        handled=q
                        guard let id=db.receive(q,alias:"访客 "+String(visitor.prefix(8)),phone:visitor,deviceKey:key+" · "+String(tokenDigest(device).prefix(8))) else{
                            message="近期已处理同一问题，未重发";prior=nil;continue
                        }
                        lastID=id
                        guard let t=db.park.items.first(where:{$0.id==id}) else{throw Issue("入队失败")}
                        let ok=await deliver(feed,db,t,title:title,raw:q)
                        if !ok{return}
                        epoch=feed.epoch;prior=nil
                    }else{
                        prior=q
                        message=(q==nil || q==handled) ? "等待新来信 · 已回复 \(count) 条":"检测到左侧来信，正在复核"
                    }
                    for _ in 0..<interval {
                        try await Task.sleep(nanoseconds:1_000_000_000)
                        if !allowed(){message="巡查配置变化或值班结束，接待已停止";return}
                    }
                }catch{
                    if !Task.isCancelled {
                        safety.trip(error.localizedDescription,hard:true)
                        message=safety.label+" · 已暂停"
                        db.incident(key:key,reason:message,thread:FlowEngine.phoneThread(visitor,""),parkID:parkID)
                    }
                    return
                }
            }
        }
    }
    func deliver(_ feed:MobileIO,_ db:CareStore,_ t:Ticket,title:String,raw:String,delay:UInt64=1_550_000_000)async->Bool {
        let pid=db.park.id
        var epoch=feed.epoch
        if t.stage == .human {message=t.reason+" · 已转人工";return false}
        func check()throws{
            try Task.checkCancellation()
            guard allowed(),db.park.id==pid,!db.locked,feed.epoch==epoch,feed.fresh,
                  db.park.items.first(where:{$0.id==t.id})==t,raw==t.question,
                  HangzhouService.direct(t,db.park),db.stillValid(t) else{throw Issue("超出自动接待范围或资料、会话变化")}
        }
        func settle()async throws{
            epoch=feed.epoch
            try await AdaptiveInteractionWait.condition(
                timeout: 8,
                check: { try check() },
                ready: { feed.fresh && ((feed as? PhoneFeed)?.unavailable != true) }
            )
        }
        func screen(_ expected:String="")async throws->WeScreen{
            try check()
            let p=try await feed.hierarchy()
            try check()
            guard try p.latestInbound(title,expected:expected)==raw else{throw Issue("最后一条来信变化")}
            return p
        }
        do{
            try check()
            guard db.save() else{throw Issue("记录未保存")}
            var page=try await screen()
            let input=try page.field(title)
            if !input.focused {
                try feed.press(CGPoint(x:input.bounds.midX,y:input.bounds.midY),on:page)
                try await settle();page=try await screen()
            }
            _=try page.field(title,focus:true)
            guard !page.nodes.contains(where:{$0.value==t.answer}),feed.pasteDraft(t.answer) else{throw Issue("重复回复或未能粘贴")}
            try await settle()
            let ready=try await screen(t.answer)
            let button=try ready.sendPoint(title:title,text:t.answer)
            try check()
            try feed.press(button,on:ready)
            try await settle()
            let receipt=try await feed.hierarchy()
            try check()
            try receipt.echo(title:title,text:t.answer)
            var done=t;done.method="自动接待 · 手机回读一致";done.stage = .done;done.closed=Date()
            db.update(done)
            guard db.save() else{throw Issue("回读成功，保存失败")}
            message="已发送并回读 · "+t.question;count+=1
            return true
        }catch{
            safety.trip(error.localizedDescription,hard:true)
            message=safety.label+" · 请接管，勿重复发送"
            if let i=db.file.parks.firstIndex(where:{$0.id==pid}),let j=db.file.parks[i].items.firstIndex(where:{$0.id==t.id && $0.stage != .done}){
                var x=db.file.parks[i].items[j]
                x.stage = .human;x.reason=message;x.claimed=nil;x.method="自动接待待核对";x.flow?.waiting=nil
                db.file.parks[i].items[j]=x;db.save()
            }
            return false
        }
    }
}
struct ReceptionPanel:View {
    @EnvironmentObject var patrol:PatrolHub
    @ObservedObject var db:CareStore
    @ObservedObject var feed:PhoneFeed
    let device:String,key:String
    @StateObject var runner=ReceptionRun()
    @State var confirmed=false
    @State var title=""
    @State var hint=""
    @State var includeCurrent=false
    @State var stamp=UUID()
    @State var checking=false
    var body:some View{
        VStack(alignment:.leading,spacing:9){
            Label("自动接待 · 当前企微单聊",systemImage:"bubble.left.and.bubble.right").font(.headline)
            if db.park.sandbox || db.park.mode == .assist {
                Text("请在正式园区启用标准接待并核对有效知识。").foregroundStyle(.orange)
            }else if runner.active {
                Text(title).bold()
                Button("停止自动接待"){runner.stop()}.tint(.orange).buttonStyle(.borderedProminent)
            }else{
                Text("仅处理选定会话的新文字。发送会覆盖手机剪贴板。切换会话或离开此页即停。").font(.caption)
                Button("核对当前单聊"){
                    confirmed=false;title="";hint="";checking=true;includeCurrent=false
                    let version=feed.epoch
                    Task{@MainActor in
                        defer{checking=false}
                        do{
                            let p=try await feed.hierarchy();let h=try p.header()
                            _=try p.field(h)
                            guard version==feed.epoch else{throw Issue("设备状态变化")}
                            let preview=try p.latestInbound(h)
                            stamp=version;title=h;hint=preview ?? "等待下一条左侧来信"
                        }catch{hint=error.localizedDescription}
                    }
                }.disabled(checking || !feed.fresh || !feed.stream)
                if !title.isEmpty {
                    Text(title).bold()
                    Toggle("已核对唯一客户，允许按 SOP 自动发送",isOn:$confirmed).toggleStyle(.checkbox)
                    Toggle("同时处理当前未回复的末条文字",isOn:$includeCurrent).toggleStyle(.checkbox)
                    Button("开始自动接待"){
                        runner.start(feed,db,device:device,key:key,title:title,includeCurrent:includeCurrent,patrol:patrol)
                        confirmed=false;hint=""
                    }.buttonStyle(.borderedProminent).disabled(!confirmed || db.locked || stamp != feed.epoch || !feed.fresh)
                }
                Text(hint).lineLimit(3).foregroundStyle(.secondary)
            }
            if !runner.active && !db.park.sandbox {
                DisclosureGroup("试跑已发布的 SOP"){LiveTrial(db:db)}
            }
            if !runner.message.isEmpty {Text(runner.message).foregroundStyle(runner.active ? accent:.orange)}
            if !runner.active,let id=runner.lastID,let t=db.park.items.first(where:{$0.id==id}){Button("查看会话与接管"){db.openTicket(t)}}
        }.onDisappear{runner.stop();confirmed=false;title=""}
    }
}

extension WeScreen {
    func originalCardPoint(_ title:String)throws->CGPoint{
        if editors.isEmpty,nodes.contains(where:{$0.value=="收藏" && $0.bounds.minY<size.height*0.12}){
            let hits=nodes.filter{n in !n.editor && n.value.folded==title.folded && n.bounds.midY>size.height*0.13 && n.bounds.maxY<size.height*0.95}
            guard hits.count==1,let hit=hits.first,nodes.contains(where:{$0.value.folded=="小程序" && abs($0.bounds.midY-hit.bounds.midY)<size.height*0.065}) else{throw Issue("收藏页卡片标题不完整或重复，请核对封面后用单次长按。")}
            return CGPoint(x:hit.bounds.midX,y:hit.bounds.midY)
        }
        return try cardPoint(title)
    }
    func cardPoint(_ title:String,expected:String="")throws->CGPoint{
        let chat=try header()
        let entry=try field(chat,expect:expected)
        let labels=nodes.filter{!$0.editor && $0.bounds.midY>size.height*0.13 && $0.bounds.maxY<entry.bounds.minY}
        let cards=labels.filter{$0.value.folded==title.folded}
        guard cards.count==1,let card=cards.first,
              labels.contains(where:{$0.value.folded=="抽奖助手" && abs($0.bounds.midY-card.bounds.midY)<size.height*0.26}) else{throw Issue("未读到唯一的抽奖助手原卡。请目视核对后使用单次长按。")}
        return CGPoint(x:card.bounds.midX,y:card.bounds.midY)
    }
    func verifyCardThread(_ t:Ticket,device:String,title:String,after:Bool)throws{
        let h=try header()
        let input=try field(h)
        guard Self.fullName(h),FlowEngine.phoneThread(VisitorGate.identity(device,h),"")==t.threadID else{throw Issue("手机或客户与接待记录不符")}
        if !after {
            guard try latestInbound(h)==t.question,!nodes.contains(where:{$0.value.folded==title.folded}) else{throw Issue("意愿已变化或已见相同卡片，请人工核实。")}
        }else{
            let point=try cardPoint(title)
            guard let rect=nodes.first(where:{$0.value.folded==title.folded})?.bounds,rect.maxX>size.width*0.69,
                  point.x>size.width*0.50,!nodes.contains(where:{["重发","发送失败","未发送","重新发送"].contains($0.value) ||
                  (!$0.editor && $0.bounds.minY>rect.maxY && $0.bounds.maxY<input.bounds.minY && !$0.value.neat.isEmpty && !["小程序","抽奖助手"].contains($0.value))})
                  else{throw Issue("未确认末条为右侧新原卡，勿重复转发。")}
        }
    }
    func forwardPoint()throws->CGPoint{
        let buttons=nodes.filter{$0.value=="转发" && $0.active && !$0.editor}
        guard buttons.count==1,nodes.contains(where:{["收藏","多选","删除","引用","取消收藏"].contains($0.value)}),
              !nodes.contains(where:{["选择联系人","发送给","选择会话"].contains($0.value)}) else{throw Issue("未识别到唯一的转发菜单，请在手机画面操作。")}
        return CGPoint(x:buttons[0].bounds.midX,y:buttons[0].bounds.midY)
    }
}
struct ForwardPanel:View {
    @ObservedObject var db:CareStore
    @ObservedObject var feed:PhoneFeed
    let device:String
    @State var checked:UUID?
    var ticket:Ticket? {db.park.items.first{$0.id==db.forwardTicket}}
    @State var hint=""
    @State var working=false
    @State var job:Task<Void,Never>?
    var title:String {Zoo.card(db.park)?.answer ?? HangzhouService.cardTitle}
    func verify(_ t:Ticket,after:Bool){
        working=true;hint="核验目标会话与卡片"
        job=Task{@MainActor in
            defer{working=false}
            do{
                let p=try await feed.hierarchy()
                try Task.checkCancellation()
                guard t.fromPhone,t==ticket,db.stillValid(t),let card=t.flow?.cardSnapshot,t.stage == .human else{throw Issue("非原设备会话或活动已变更")}
                try p.verifyCardThread(t,device:device,title:card.answer,after:after)
                if after {
                    guard checked==t.id else{throw Issue("缺少转发前的核对记录")}
                    var done=t
                    done.closed=Date();done.stage = .done;done.method="原卡转发 · 手机右侧已回读"
                    done.summary += " 企微原卡回读一致，未确认对端已读。"
                    db.update(done)
                    guard db.save() else{throw Issue("保存失败，请人工核查")}
                    hint="已回读右侧小程序，已更新会话。"
                    checked=nil;db.forwardTicket=nil
                }else{checked=t.id;hint="会话核对通过。现在打开原卡所在聊天。"}
            }catch{hint=error.localizedDescription}
        }
    }
    func perform(_ menu:Bool){
        working=true;hint="正在核对手机画面";feed.holdNext=false
        let expected=title
        job=Task{@MainActor in
            defer{working=false}
            do{
                let p=try await feed.hierarchy()
                try Task.checkCancellation()
                guard expected==title,let pic=feed.image,feed.fresh else{throw Issue("画面或活动变化")}
                if let t=ticket {
                    guard db.stillValid(t),t.stage == .human,t.flow?.cardSnapshot==Zoo.card(db.park),t.flow?.cardSnapshot != nil else{throw Issue("转发任务已失效，请重新核对")}
                }
                if menu{
                    guard try feed.interactive(.service,{try feed.press(p.forwardPoint(),on:p);return true}) else{throw Issue("请等待当前动作完成")}
                    hint="请在企微选择唯一接收人，核实卡片与收件人后再发送。"
                }else{
                    let timing=ActionTiming.load()
                    let point=try p.originalCardPoint(expected)
                    let xy=[String(Int(point.x*CGFloat(pic.width)/p.size.width)),String(Int(point.y*CGFloat(pic.height)/p.size.height))]
                                let hold=timing.duration(.hold,base:840,scope:.service)
                    guard feed.interactive(.service,timing:timing,{feed.input(["swipe"]+xy+xy+[String(hold)])}) else{throw Issue("未能长按，请等待画面刷新")}
                    hint="请核对原卡与菜单，再点转发。"
                }
            }catch{hint=error.localizedDescription}
        }
    }
    var body:some View{
        VStack(alignment:.leading,spacing:10){
            Label("转发小程序原卡",systemImage:"arrowshape.turn.up.right").font(.headline)
            Text(title).fontWeight(.medium)
            if db.park.sandbox {Text("演练园区不操作真实卡片").foregroundStyle(.orange)}
            else{
                if let t=ticket {
                    Text(t.alias+" · "+t.origin).bold()
                    if t.fromPhone {
                        if checked==t.id {
                            Button("已发送，返回客户会话核验原卡"){verify(t,after:true)}.disabled(working || !feed.fresh)
                        }else{
                            Button("转发前核验当前客户会话"){verify(t,after:false)}.disabled(working || !feed.fresh)
                        }
                    }else{Text("手工咨询无法自动匹配会话，请核实对象并手工结案。").font(.caption)}
                    Button("退出转发任务"){checked=nil;db.forwardTicket=nil;hint=""}.disabled(working)
                }
                if Zoo.card(db.park)==nil {Text("活动有效期未核实，仅供本人自聊测试。").foregroundStyle(.orange)}
                Text("打开企微收藏或本人自聊。收藏页标题不完整时，核对封面后使用单次长按。").font(.callout)
                Group{
                    Button("定位原卡并长按"){perform(false)}
                    Button(feed.holdNext ? "取消下一次长按":"下一次点按改为长按"){feed.holdNext.toggle()}
                    Button("点选「转发」"){perform(true)}.buttonStyle(.borderedProminent)
                }.disabled(!feed.fresh || working || (ticket?.fromPhone==true && checked != ticket?.id))
                if feed.holdNext {Text("请点画面中的小程序卡片").foregroundStyle(.orange)}
                Text(hint).foregroundStyle(accent)
                Divider()
                Text("客户明确参加后，核对活动、客户和原卡。用手机画面选人并确认发送，返回目标会话核实卡片。").font(.caption)
            }
        }.onDisappear{job?.cancel();feed.holdNext=false}
    }
}

struct HangzhouReference:View {
    var body:some View{
        DisclosureGroup("客服核对资料 · 仅供人工查阅"){
            VStack(alignment:.leading,spacing:6){
                Text("常规开奖为每周五 12 点。该时间不能作为本期活动截止日。")
                Text("券有效期记录为 10 天。长颈鹿互动 20 元、优惠券 5 元，卡皮巴拉互动 30 元、优惠券 10 元。")
                Text("来源为 2026 年 12 月 19 日飞书知识库。请以当期活动、现场标价及券面为准，核销由人工处理。").foregroundStyle(.secondary)
            }.font(.callout).frame(maxWidth:.infinity,alignment:.leading).padding(.top,5)
        }
    }
}

struct LiveTrial:View{
    @ObservedObject var db:CareStore
    @State var prompt=""
    @State var previous:[Ticket]=[]
    func run(_ question:String){
        guard !question.neat.isEmpty,question.count<=200 else{return}
        var p=db.park;p.items=previous
        let a=MatchEngine.make(question.neat,alias:"预览访客",park:p,phone:true,thread:"preview")
        var t=FlowEngine.apply(a,raw:question.neat,park:p,thread:"preview")
        p.items.insert(t,at:0)
        if HangzhouService.direct(t,p){t.stage = .done;t.closed=Date()}else{t.stage = .human}
        previous.insert(t,at:0);prompt=""
    }
    var body:some View{
        VStack(alignment:.leading,spacing:12){
            Text(db.park.name+" · 接待试跑").font(.headline)
            Text("使用当前已发布资料，不发消息，不写入客户档案。").foregroundStyle(.secondary).font(.caption)
            HStack{
                ForEach(["你好","水豚在哪里？","表演几点？","我想抽"],id:\.self){q in Button(q){run(q)}.controlSize(.small)}
            }.disabled(previous.first?.stage == .human)
            TextField("输入脱敏问题，回车试跑",text:$prompt).textFieldStyle(.roundedBorder).onSubmit{run(prompt)}.disabled(previous.first?.stage == .human)
            HStack{
                Button("试跑"){run(prompt)}.disabled(prompt.neat.isEmpty || prompt.count>200 || previous.first?.stage == .human)
                Button("换一位访客"){previous=[];prompt=""}
            }
            if let last=previous.first {
                Text(last.stage == .done ? "将自动回复":"转人工 · 本轮停止").tagStyle(last.stage == .done ? accent:.orange)
                Text(last.question).font(.callout).foregroundStyle(.secondary)
                Text(last.stage == .done ? last.answer:last.reason).textSelection(.enabled)
            }
        }.slab()
    }
}
