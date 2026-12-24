import SwiftUI
import AppKit

@MainActor protocol DutyIO:MobileIO {
    func capture(_ id:String)async throws->DutyScreen
    func audit(_ image:CGImage)async throws->PatrolRead
    func hold(_ point:CGPoint,on page:WeScreen,ms:Int)throws
    func back()throws
}
extension PhoneFeed:DutyIO {
    @MainActor func audit(_ image:CGImage)async throws->PatrolRead {
        try await Task.detached(priority:.utility){
            guard let map=BadgeMap(image) else{throw Issue("列表画面无法读取")}
            let lines=try Reading.scan(image,region:CGRect(x:0,y:0,width:1,height:1))
            try Reading.checkSafety(lines)
            return PatrolProbe.classify(lines,red:map.red)
        }.value
    }
    @MainActor func capture(_ id:String)async throws->DutyScreen {
        let stamp=epoch,device=taskDevice
        guard onDuty,let k=taskKit,!holdNext else{throw Issue("请检查视频控制和长按开关")}
        let page=try await hierarchy()
        let valid=await Task.detached{PatrolProbe.identity(k,device)==id && PatrolProbe.focus(k,device)}.value
        guard valid,stamp==epoch,fresh,let image else{throw Issue("手机身份、前台应用或画面发生变化")}
        return DutyScreen(page:page,image:image)
    }
    @MainActor func hold(_ point:CGPoint,on page:WeScreen,ms:Int)throws{
        guard let image,taskSize==page.size else{throw Issue("画面变化")}
        let xy=[String(Int(point.x*CGFloat(image.width)/page.size.width)),String(Int(point.y*CGFloat(image.height)/page.size.height))]
        guard input(["swipe"]+xy+xy+[String(ms)]) else{throw Issue("未能长按原素材")}
    }
    @MainActor func back()throws {
        guard input(["keyevent","4"]) else{throw Issue("未能返回列表")}
    }
}
struct Shift {
    var source:String
    var card:Bool
    var show:Bool
    var text:Bool
    var until:Date
    var caption=ServiceAction.note
}
@MainActor final class Duty {
    let phone:PatrolPhone, plan:PatrolPlan, shift:Shift, io:DutyIO, db:CareStore, parkID:UUID
    let alive:()->Bool
    private var stamp:UUID
    private var job:Task<Void,Never>?
    private(set) var active=true
    var busy:Bool {job != nil}
    var sent=0,staff=0,found=0,failures=0
    var status="等待巡查"
    var events=[String]()
    var ticket:Ticket?
    var thread=""
    var current=""
    var delay:UInt64=1_300_000_000
    var timingProvider:()->ActionTiming={ActionTiming.load()}
    private var timing=ActionTiming.fixed
    private(set) var lastPauseMS=0
    private var attempted=false
    private let safety=InteractionCircuit("自动值班",threshold:1)
    var tally:String {"发现 \(found)  ·  回复 \(sent)  ·  转人工 \(staff)  ·  异常 \(failures)"}
    init(phone:PatrolPhone,plan:PatrolPlan,shift:Shift,io:DutyIO,db:CareStore,alive:@escaping ()->Bool){
        self.phone=phone;self.plan=plan;self.shift=shift;self.io=io;self.db=db;parkID=db.park.id;self.alive=alive;stamp=io.epoch
    }
    func log(_ text:String){
        status=text
        events.insert(PatrolPlan.clock(Date())+"   "+text,at:0)
        events=Array(events.prefix(40))
    }
    var eligible:Bool {
        active && !safety.blocked && ((io as? PhoneFeed)?.automationAllowed ?? true) && alive() && !db.locked && db.park.id==parkID && !db.park.sandbox && db.park.name=="杭州动物园" && db.park.mode != .assist && Date()<shift.until && plan.open(Date()) && stamp==io.epoch
    }
    func stop(_ text:String){
        if active {log(text)}
        active=false;job?.cancel()
        (io as? PhoneFeed)?.onDuty=false
    }
    func takeover(_ text:String="已手动接管") {
        safety.takeover(text)
        (io as? PhoneFeed)?.claimHumanControl(text)
        stop(text)
    }
    func guardLive()throws{
        try Task.checkCancellation()
        guard eligible,io.fresh else{throw Issue(safety.blocked ? safety.label : "人工操作、排班、配置或连接改变")}
        if let t=ticket {
            guard db.park.items.first(where:{$0.threadID==t.threadID})==t else{throw Issue("工单已变化，请核对")}
        }
    }
    func read()async throws->DutyScreen {
        try guardLive()
        let screen=try await io.capture(phone.id)
        try guardLive()
        return screen
    }
    func move(_ act:()throws->Void)async throws->DutyScreen {
        try guardLive()
        try act()
        stamp=io.epoch
        // Tests can set delay to zero to skip device I/O. Production never uses
        // the old fixed delay as a readiness signal.
        if delay == 0 { return try await read() }
        lastPauseMS=0
        return try await AdaptiveInteractionWait.value(
            timeout: 8,
            check: { try self.guardLive() },
            probe: { try await self.read() },
            signature: { $0.page.signature },
            onPoll: { self.lastPauseMS=$0 }
        )
    }
    func tap(_ p:CGPoint,_ screen:DutyScreen)async throws->DutyScreen{
        try await move{try io.press(p,on:screen.page)}
    }
    func leave(_ title:String)async throws->DutyScreen {
        var page=try await move{try io.back()}
        if !page.isList {
            _=try page.page.field(title)
            page=try await move{try io.back()}
        }
        guard page.isList else{throw Issue("未能返回企微列表")}
        return page
    }
    func update(_ change:(inout Ticket)->Void)throws {
        try guardLive()
        guard var t=ticket else{throw Issue("工单不存在")}
        change(&t);db.update(t);ticket=t
        guard db.save() else{throw Issue("工单保存失败")}
    }
    func recordFailure(_ reason:String) {
        failures+=1
        safety.trip(reason, hard: reason.contains("安全提示") || reason.contains("账号保护"))
        let msg=(attempted ? "发送结果需核对，勿重发 · ":"")+reason
        if let t=ticket,let i=db.file.parks.firstIndex(where:{$0.id==parkID}),let j=db.file.parks[i].items.firstIndex(where:{$0==t}), t.stage != .done {
            var hold=t;hold.stage = .human;hold.reason=msg;hold.method="自动值班中断";hold.flow?.waiting=nil
            db.file.parks[i].items[j]=hold;db.save();staff+=1
        }else{
            db.incident(key:phone.slot,reason:msg,thread:thread.isEmpty ? "duty-"+phone.id:thread,parkID:parkID)
        }
        stop(msg)
        if status != msg {log(msg)}
    }
    func start(_ finish:@escaping(PatrolRead)->Void){
        guard job==nil,active else{return}
        job=Task {
            let result:PatrolRead
            do{result=try await cycle()}
            catch{
                let reason=error is CancellationError ? "已停止，请核对当前会话":error.localizedDescription
                recordFailure(reason)
                result = .unavailable(status)
            }
            job=nil;finish(result)
        }
    }
    func cycle()async throws->PatrolRead {
        timing=timingProvider();lastPauseMS=0
        log("检查企微列表")
        var visited=Set<String>()
        for _ in 0..<6 {
            ticket=nil;thread="";attempted=false
            let list=try await read()
            _=try list.page.listTarget(shift.source)
            let candidates=try list.rows(true,exclude:shift.source)
            guard let row=candidates.first(where:{!visited.contains($0.title)}) else{
                let unmatched=try await io.audit(list.image)
                try guardLive()
                if let r=unmatched.reason {throw Issue(r)}
                if !unmatched.unread.isEmpty {throw Issue("有可见未读，但无法唯一匹配企微控件，请接管")}
                log("本轮完成 · "+tally);return unmatched
            }
            visited.insert(row.title)
            let visitor=VisitorGate.identity(phone.id,row.title)
            thread=FlowEngine.phoneThread(visitor,"")
            current=String(visitor.prefix(8))
            log("核对访客 "+current)
            let check=try await read()
            let position=try check.match(row,list:true,source:shift.source)
            _=try check.page.listTarget(shift.source)
            guard try list.match(row,list:true,source:shift.source)==position else{throw Issue("列表位置有变，未进入会话")}
            found+=1
            let chat=try await tap(position,check)
            let title=try chat.target(row)
            let raw:String
            do{raw=try chat.question(row)}catch{
                db.incident(key:phone.slot,reason:"请核对未读会话 "+current+" · "+error.localizedDescription,thread:thread,parkID:parkID)
                staff+=1;log("转人工 · "+current)
                _=try await leave(title);continue
            }
            let action=ServiceAction.choose(raw,invited:chat.invited)
            let previousID=FlowEngine.phoneThread(VisitorGate.identity(phone.serial,title),"")
            let outstanding=db.park.items.contains{($0.threadID==thread || $0.threadID==previousID) && ($0.stage != .done || (Date().timeIntervalSince($0.created)<86400 && (($0.question.folded==raw.folded) || (action == .card && $0.method.contains("原卡")) || (action == .show && $0.method.contains("演出图")))))}
            if outstanding {
                log("已处理或有待办，跳过 "+current)
                if !db.park.items.contains(where:{$0.threadID==thread && $0.stage == .human}) {
                    db.incident(key:phone.slot,reason:"已有回复或待办，请核对重复请求 "+current,thread:thread,parkID:parkID);staff+=1
                }
                _=try await leave(title);continue
            }
            guard let id=db.receive(raw,alias:"访客 "+current,phone:visitor,deviceKey:phone.slot+" · "+String(phone.id.prefix(8))),
                  let t=db.park.items.first(where:{$0.id==id}) else{throw Issue("无法保存来信")}
            ticket=t
            guard db.save() else{throw Issue("无法记录会话，发送已停止")}
            let ok=try await handle(row,raw,action,chat)
            if !ok {staff+=1;log("已转人工 · "+current)}
            ticket=nil;attempted=false
            let end=try await read()
            _=try end.target(row)
            _=try await leave(title)
        }
        log("本轮已处理 6 个会话，下一轮继续")
        return PatrolRead()
    }
    func handle(_ row:DutyRow,_ raw:String,_ action:ServiceAction,_ chat:DutyScreen) async throws->Bool {
        guard let t=ticket,t.question==raw,raw==raw.redacted else{return try handover("来信需人工核对")}
        let title=try chat.target(row)
        let original=try chat.question(row)
        guard original==raw else{throw Issue("来信变化")}
        if action == .staff {return try handover("权益、取消、风险或复杂问题")}
        if action == .standard {
            guard shift.text,HangzhouService.direct(t,db.park),db.stillValid(t) else{return try handover(t.reason)}
            log("复核知识库文字")
            try await sendText(row,title,raw,t.answer,card:false)
            try complete("知识库文字")
            return true
        }
        let kind:Outcome=action == .card ? .card:.program
        let rules=db.park.flows.filter{$0.enabled && $0.end==kind}
        guard rules.count==1,let rule=rules.first,rule.problem(db.park)==nil,
              rule.questions.map(\.kind)==(action == .card ? [.consent]:[.show,.day]),
              !SOP.terms(rule.escalate).contains(where:raw.folded.contains),
              action == .card ? shift.card:shift.show else{return try handover("本班素材未授权或 SOP 未启用")}
        let registered=db.park.facts.filter{$0.kind == .lottery && $0.enabled}
        if action == .card && !registered.isEmpty && (registered.count != 1 || !registered[0].active || registered[0].answer != HangzhouService.cardTitle) {
            return try handover("已登记抽奖活动冲突或过期")
        }
        guard !chat.hasCard || action != .card,chat.shows().isEmpty || action != .show,
              !chat.nodes.contains(where:{$0.value==shift.caption}) else{return try handover("已见同一素材或配文，不重复发送")}
        try update{$0.stage = .review;$0.flow=nil;$0.fact=nil;$0.answer="";$0.reason="值班核对素材";$0.method="值班待回查";$0.closed=nil}
        let latest=try await read()
        guard try latest.question(row)==raw,!latest.hasCard || action != .card,latest.shows().isEmpty || action != .show else{throw Issue("客户会话已变化")}
        log(action == .card ? "定位抽奖原卡":"比对演出时间原图")
        let list=try await leave(title)
        let source=try await tap(list.page.listTarget(shift.source),list)
        let point=try source.asset(action,source:shift.source)
        let menu=try await move{try io.hold(point,on:source.page,ms:timing.duration(.hold,base:840,scope:.service))}
        let selector=try await tap(menu.page.forwardPoint(),menu)
        let dialog=try await tap(selector.recipient(row,source:shift.source),selector)
        let button=try dialog.confirm(row,action:action)
        let final=try await read()
        guard try final.confirm(row,action:action)==button,db.park.flows.contains(rule),db.park.facts.filter({$0.kind == .lottery && $0.enabled})==registered else{throw Issue("确认框或 SOP 已变化")}
        log("收件人核对通过，等待素材回读")
        try update{$0.summary="已进入转发确认步骤，如中断先回查，勿重发"}
        attempted=true
        var after=try await tap(button,final)
        if (try? after.page.header())==shift.source {
            _=try after.page.field(shift.source)
            after=try await leave(shift.source)
        }
        if after.isList {
            let pos=try after.match(row,list:false,source:shift.source)
            after=try await tap(pos,after)
        }
        try after.receipt(row,action:action)
        if action == .card {
            try update{$0.summary="原卡已回读，配文尚未确认";$0.method="原卡已回读"}
            log("原卡已回读，发送配文")
            try await sendText(row,title,raw,shift.caption,card:true)
        }
        try complete(action == .card ? "原卡及配文":"演出图")
        return true
    }
    func handover(_ why:String)throws->Bool {
        try update{$0.stage = .human;$0.closed=nil;$0.reason=why;$0.method="待人工接管";$0.flow?.waiting=nil}
        return false
    }
    func complete(_ what:String)throws{
        try update{$0.stage = .done;$0.method="自动值班 · "+what;$0.reason="本机回读一致";$0.summary=what+"已回读";$0.closed=Date()}
        sent+=1;log(what+"已回读 · "+current)
    }
    func sendText(_ row:DutyRow,_ title:String,_ raw:String,_ message:String,card:Bool)async throws {
        func validate(_ screen:DutyScreen,_ draft:String="")throws{
            _=try screen.target(row,expected:draft)
            if card {
                guard shift.card,db.park.flows.contains(where:{$0.enabled && $0.end == .card}) else{throw Issue("活动 SOP 已停用")}
                guard !screen.nodes.contains(where:{!$0.editor && $0.value==message}) else{throw Issue("已有配文")}
                try screen.receipt(row,action:.card,draft:draft)
            }else{
                guard let t=ticket,HangzhouService.direct(t,db.park),db.stillValid(t),try screen.question(row,expected:draft)==raw,
                      !screen.nodes.contains(where:{!$0.editor && $0.value==message}) else{throw Issue("来信或知识变化，或已有回复")}
            }
        }
        var screen=try await read()
        try validate(screen)
        let input=try screen.page.field(title)
        if !input.focused {
            screen=try await tap(input.center,screen)
            try validate(screen)
        }
        _=try screen.page.field(title,focus:true)
        guard db.save() else{throw Issue("账本不可写")}
        let draft=try await move{guard io.pasteDraft(message) else{throw Issue("未能输入文字")}}
        try validate(draft,message)
        let send=try draft.page.sendPoint(title:title,text:message)
        attempted=true
        let receipt=try await tap(send,draft)
        _=try receipt.target(row)
        if card {try receipt.receipt(row,action:.card,note:message)}
        else{try receipt.page.echo(title:title,text:message)}
    }
}
