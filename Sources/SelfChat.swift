import SwiftUI
import Foundation

extension WeScreen {
    func sendPoint(title:String,text:String)throws->CGPoint{
        let input=try field(title,expect:text,focus:true)
        let candidates=nodes.filter{n in
            n.active && !n.editor && n.value=="发送" && n.bounds.midX>size.width*0.75 &&
            n.bounds.midX>input.bounds.maxX && abs(n.bounds.midY-input.bounds.midY)<max(input.bounds.height,80)
        }
        guard candidates.count==1 else{throw Issue("没有唯一可确认的发送按钮，保留草稿。")}
        return CGPoint(x:candidates[0].bounds.midX,y:candidates[0].bounds.midY)
    }
    func echo(title:String,text:String,expect:String="")throws{
        let input=try field(title,expect:expect)
        let list=nodes.filter{!$0.editor && $0.value==text && $0.bounds.maxX>size.width*0.69 &&
            $0.bounds.midY>size.height*0.125 && $0.bounds.maxY<=input.bounds.minY}
        guard list.count==1,!nodes.contains(where:{["发送失败","重发","重新发送","未发送","对方拒收"].contains($0.value)}) else{
            throw Issue("无法确认本机右侧消息或存在失败标记。请检查记录，勿重复发送。")
        }
    }
}
struct PendingTrial:Equatable {
    var id:UUID
    var code:String
    var question:String
    var text:String {"【演练"+code+"】"+question}
}
extension WeScreen {
    func lastQuestion(_ title:String,_ text:String,_ tag:String,expect:String="")throws {
        try echo(title:title,text:text,expect:expect)
        let box=try field(title,expect:expect)
        guard let message=nodes.first(where:{!$0.editor && $0.value==text}),
              !nodes.contains(where:{n in
                  guard !n.editor,!n.value.neat.isEmpty else{return false}
                  return n.value.contains("【模拟客服"+tag+"】") ||
                    (n.bounds.minY>=message.bounds.maxY && n.bounds.maxY<box.bounds.minY-size.height*0.014)
              }) else{throw Issue("问题下方已有其他消息或回复，已停止。")}
    }
}
@MainActor final class ServiceTrial:ObservableObject {
    static let examples=["水豚在哪里？","今天森林课堂几点表演？","表演几点？","我要投诉","中奖怎么核销？"]
    @Published var running=false
    @Published var log=[String]()
    @Published var replies=0
    @Published var taps=0
    private var task:Task<Void,Never>?
    // Only recover a question that is both on screen and tied to a local, unclaimed device incident.
    static func recoverable(_ p:WeScreen,_ title:String,_ db:CareStore,_ key:String)->PendingTrial? {
        guard db.park.sandbox,!db.locked,(try? p.field(title)) != nil else{return nil}
        let matches=p.nodes.compactMap{n -> PendingTrial? in
            let text=n.value
            guard !n.editor,text.hasPrefix("【演练"),text.count>=11 else{return nil}
            let code=String(text.dropFirst(3).prefix(6))
            guard code.range(of:"^[A-F0-9]{6}$",options:.regularExpression) != nil,
                  let q=examples.first(where:{text=="【演练"+code+"】"+$0}),
                  (try? p.lastQuestion(title,text,code)) != nil else{return nil}
            let thread=FlowEngine.phoneThread(nil,"自聊演练 "+code)
            let related=db.park.items.filter{$0.threadID==thread}
            guard related.count==1,let item=related.first,item.stage == .human,
                  item.claimed==nil,item.method=="手机任务中止",item.deviceKey==key,
                  item.created.timeIntervalSinceNow <= 0,item.created.timeIntervalSinceNow > -1800,
                  Calendar.current.isDateInToday(item.created) else{return nil}
            return PendingTrial(id:item.id,code:code,question:q)
        }
        return matches.count==1 ? matches[0]:nil
    }
    static func visibleInterruption(_ page:WeScreen,_ title:String,_ db:CareStore,_ key:String,_ q:String,_ code:String)->PendingTrial? {
        guard db.isolatedTrial,db.park.sandbox,examples.contains(q),!db.locked,
              code.range(of:"^[A-F0-9]{6}$",options:.regularExpression) != nil else{return nil}
        let thread=FlowEngine.phoneThread(nil,"自聊演练 "+code)
        guard !db.park.items.contains(where:{$0.threadID==thread}),
              (try? page.lastQuestion(title,"【演练"+code+"】"+q,code)) != nil else{return nil}
        db.incident(key:key,reason:"手工核对自聊末条演练问题",thread:thread,parkID:db.park.id)
        return recoverable(page,title,db,key)
    }
    func stop(){task?.cancel()}
    func start(feed:MobileIO,db:CareStore,key:String,title:String,question:String,resume:PendingTrial?=nil){
        guard !running,task==nil else{return}
        task=Task{[weak self] in
            guard let self=self else{return}
            defer{self.task=nil}
            await self.run(feed:feed,db:db,key:key,title:title,question:question,tag:resume?.code ?? String(UUID().uuidString.prefix(6)),resume:resume)
        }
    }
    func run(feed:MobileIO,db:CareStore,key:String,title:String,question:String,tag:String=String(UUID().uuidString.prefix(6)),delay:UInt64=1_650_000_000,resume:PendingTrial?=nil)async{
        guard !running,db.park.sandbox,!db.locked,Self.examples.contains(question),WeScreen.validTitle(title),!Task.isCancelled else{return}
        let parkID=db.park.id
        let alias="自聊演练 "+tag
        let thread=FlowEngine.phoneThread(nil,alias)
        let safety=InteractionCircuit("自聊演练",threshold:1)
        var epoch=feed.epoch
        let message="【演练"+tag+"】"+question
        var ticket:UUID?
        running=true;log=["正在核对本人自聊与输入框"];taps=0;replies=0
        defer{running=false}
        func check()throws{
            try Task.checkCancellation()
            guard !safety.blocked,(feed as? PhoneFeed)?.automationAllowed ?? true,feed.epoch==epoch,feed.fresh,db.park.id==parkID,db.park.sandbox,!db.locked else{throw Issue(safety.blocked ? safety.label : "设备或园区已改变，任务中止。")}
        }
        func page()async throws->WeScreen{
            try check()
            let p=try await feed.hierarchy()
            try check()
            guard try p.header()==title else{throw Issue("当前聊天与已核对的本人标题不同。")}
            return p
        }
        func settle()async throws{
            epoch=feed.epoch
            try await AdaptiveInteractionWait.condition(
                timeout: 8,
                check: { try check() },
                ready: { feed.fresh && ((feed as? PhoneFeed)?.unavailable != true) }
            )
        }
        func send(_ text:String,previous:String?,validate:()->Bool)async throws{
            guard VideoLink.clipboardPacket(text) != nil else{throw Issue("文字无法安全写入，请人工处理。")}
            var p=try await page()
            let input=try p.field(title)
            if !input.focused{
                try feed.press(CGPoint(x:input.bounds.midX,y:input.bounds.midY),on:p)
                try await settle();p=try await page()
            }
            _=try p.field(title,focus:true)
            if let previous=previous {try p.lastQuestion(title,previous,tag)}
            guard !p.nodes.contains(where:{$0.value==text}),validate(),feed.pasteDraft(text) else{throw Issue("重复内容、资料变化或写入未确认，停止操作。")}
            try await settle()
            let draft=try await page()
            let button=try draft.sendPoint(title:title,text:text)
            if let previous=previous {try draft.lastQuestion(title,previous,tag,expect:text)}
            guard validate() else{throw Issue("知识或处理状态变化，保留草稿。")}
            try check()
            try feed.press(button,on:draft);taps+=1
            log.append(previous==nil ? "已点发送问题，等待回读":"已点发送回复，等待回读")
            try await settle()
            // A transient tree during a keyboard transition must never cause another tap.
            let result=try await AdaptiveInteractionWait.screen(
                timeout: 8,
                check: { try check() },
                probe: {
                    let p=try await feed.hierarchy()
                    guard let actual=try? p.header() else{throw Issue("请检查回执")}
                    guard actual==title else{throw Issue("回读时会话已改变，停止操作。")}
                    return p
                }
            )
            try result.echo(title:title,text:text)
        }
        do{
            guard db.save() else{throw Issue("无法保存演练记录。")}
            let id:UUID
            let t:Ticket
            if let job=resume {
                let p=try await page()
                guard job.text==message,Self.recoverable(p,title,db,key)==job,
                      let index=db.park.items.firstIndex(where:{$0.id==job.id}) else{
                    log.append("未能再次确认原问题和中断记录，未操作手机。");return
                }
                let old=db.park.items[index]
                var restored=FlowEngine.apply(MatchEngine.make(question,alias:alias,park:db.park,thread:thread),raw:question,park:db.park,thread:thread)
                restored.created=old.created;restored.id=job.id;restored.deviceKey=key+" · 本人自聊"
                restored.summary="中断后核对原问题，仅续答。原提示："+old.reason
                db.change{park in park.items[index]=restored;park.attach(restored)}
                id=restored.id;t=restored;ticket=id
                guard db.save() else{throw Issue("保存恢复进度失败，未发送。")}
                log.append("已核对原问题 "+tag+" · 不重复发问")
            }else{
                try await send(message,previous:nil,validate:{true})
                log.append("问题回读一致，匹配知识库与接待 SOP")
                guard let received=db.receive(question,alias:alias,deviceKey:key+" · 本人自聊"),
                      let entry=db.park.items.first(where:{$0.id==received}) else{throw Issue("未能创建本次会话，请人工核对。")}
                id=received;t=entry
            }
            ticket=id
            guard t.stage != .human else{log.append("需要人工接管，未发送回复");return}
            let answer="【模拟客服"+tag+"】"+t.answer
            func valid()->Bool{
                db.park.items.first(where:{$0.id==id})==t && db.stillValid(t) && !t.answer.neat.isEmpty && t.answer.redacted==t.answer && (t.fact != nil || t.flow?.waiting != nil)
            }
            guard valid() else{throw Issue("缺少可用依据，未自动回复。")}
            var pending=t;pending.mock=false;pending.closed=nil;pending.stage = .review
            db.update(pending)
            guard db.save() else{throw Issue("演练记录写入失败，未发送回复。")}
            try await send(answer,previous:message,validate:{
                db.park.items.first(where:{$0.id==id})==pending && db.stillValid(pending)
            })
            guard db.park.items.first(where:{$0.id==id})==pending else{throw Issue("工单状态变化，请人工核对。")}
            var done=pending;done.stage = .done;done.closed=Date();done.method="本人自聊 · 右侧回读一致"
            db.update(done);replies=1
            log.append("已完成一问一答 · 本机消息回读一致")
        }catch{
            let why=error is CancellationError ? "人工停止，检查手机后再继续。":error.localizedDescription
            log.append(why)
            if let id=ticket,let i=db.file.parks.firstIndex(where:{$0.id==parkID}),
               let j=db.file.parks[i].items.firstIndex(where:{$0.id==id}){
                var t=db.file.parks[i].items[j]
                t.stage = .human;t.reason=why;t.mock=false;t.closed=nil;t.method="自聊待核对"
                db.file.parks[i].items[j]=t;db.save()
            }else{
                db.incident(key:key,reason:why,thread:thread,parkID:parkID)
            }
        }
    }
}
extension CareStore {
    func trialCopy()->CareStore? {
        guard !locked,!park.sandbox else{return nil}
        let copy=CareStore(url:FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        copy.isolatedTrial=true
        var p=Park(name:"知识副本 · "+park.name,sandbox:true)
        p.facts=park.facts.filter(\.active)
        p.procedures=park.flows.filter(\.enabled)
        p.mode = .assist
        p.customers=[]
        copy.file.parks=[p];copy.file.selected=p.id
        return copy
    }
}
struct SandboxTrialPanel:View {
    @ObservedObject var feed:PhoneFeed
    @ObservedObject var db:CareStore
    let key:String
    @StateObject private var trial=ServiceTrial()
    @State private var question="水豚在哪里？"
    @State private var title=""
    @State private var confirmed=false
    @State private var reading=false
    @State private var hint=""
    @State private var identity=UUID()
    @State private var pending:PendingTrial?
    @State private var previousCode=""
    var body:some View{
        VStack(alignment:.leading,spacing:8){
            Label("客服自聊联测",systemImage:"bubble.left.and.bubble.right.fill").font(.headline)
            if db.park.sandbox {
                Text("仅本人自聊 · 真机发送演练问题和模拟回复。投诉等只发问题，随即转人工。").font(.caption).foregroundStyle(.secondary)
                if !trial.running {
                    Picker("提问",selection:$question){
                        ForEach(ServiceTrial.examples,id:\.self){q in Text(q).tag(q)}
                    }.labelsHidden()
                    if db.isolatedTrial {
                        TextField("仅续答时填原问题的 6 位编号",text:$previousCode).textFieldStyle(.roundedBorder)
                            .onChange(of:previousCode){_,_ in title="";confirmed=false;pending=nil}
                    }
                    Button(reading ? "读取中…":"读取本人自聊"){
                        confirmed=false;reading=true;hint="";title="";pending=nil
                        Task{@MainActor in
                            defer{reading=false}
                            do{
                                let p=try await feed.hierarchy();let name=try p.header();_=try p.field(name)
                                let code=previousCode.neat.uppercased()
                                let found=ServiceTrial.recoverable(p,name,db,key)
                                if !code.isEmpty {
                                    let job=found ?? ServiceTrial.visibleInterruption(p,name,db,key,question,code)
                                    guard let job=job,job.code==code,job.question==question else{throw Issue("末条演练问题与编号不一致，或已有后续消息。未操作手机。")}
                                    pending=job
                                }else{pending=found}
                                title=name;identity=feed.epoch
                            }
                            catch{hint=error.localizedDescription}
                        }
                    }.disabled(reading || !feed.stream || !feed.fresh)
                    if !hint.isEmpty {Text(hint).font(.caption).foregroundStyle(.orange)}
                    if !title.isEmpty {
                        Text(title).bold().lineLimit(1)
                        Toggle("已核对为本人，可写入手机剪贴板",isOn:$confirmed).toggleStyle(.checkbox).font(.caption)
                        if let job=pending {
                            Text("已发问题 "+job.code+" · "+job.question).foregroundStyle(.orange)
                            Button("只续答，不重发问题"){
                                confirmed=false
                                trial.start(feed:feed,db:db,key:key,title:title,question:job.question,resume:job)
                            }.buttonStyle(.borderedProminent).disabled(!confirmed || reading || db.locked || !feed.fresh || identity != feed.epoch)
                        }else{
                        Button("发送自测并自动接待"){
                            confirmed=false
                            trial.start(feed:feed,db:db,key:key,title:title,question:question)
                        }.buttonStyle(.borderedProminent).disabled(!confirmed || reading || db.locked || !feed.fresh || identity != feed.epoch)
                        }
                    }
                }else{Button("停止并转人工"){trial.stop()}}
                if !db.isolatedTrial,!trial.running,trial.replies==1,let id=db.selection,let t=db.park.items.first(where:{$0.id==id && $0.method=="本人自聊 · 右侧回读一致"}),let c=db.park.profile(t) {
                    Button("查看本轮客户档案"){db.openCustomer(c.id)}
                }
                ForEach(Array(trial.log.enumerated()),id:\.offset){i,s in Text(s).font(.caption).fixedSize(horizontal:false,vertical:true)}
            }
        }.onChange(of:feed.epoch){_,_ in if !trial.running{confirmed=false;title=""}}
        .onChange(of:question){_,_ in confirmed=false;title="";pending=nil}
        .onChange(of:trial.running){_,v in if !v{title="";confirmed=false}}
        .onDisappear{trial.stop();confirmed=false;title=""}
    }
}

struct SelfChatPanel:View {
    @ObservedObject var feed:PhoneFeed
    @ObservedObject var db:CareStore
    let key:String
    @State private var isolated:CareStore?
    var body:some View {
        if db.park.sandbox {
            SandboxTrialPanel(feed:feed,db:db,key:key)
        }else if let copy=isolated {
            Text(copy.park.name+" · 不写入正式 CRM").foregroundStyle(.secondary)
            SandboxTrialPanel(feed:feed,db:copy,key:key)
        }else{
            Text("对客自动回复请用「接待」。仅在本人自聊测试已生效的知识和 SOP，真机发送带编号的演练消息。").foregroundStyle(.secondary)
            Button("加载本园知识副本 · 仅本人测试"){isolated=db.trialCopy()}.disabled(db.locked)
        }
    }
}
