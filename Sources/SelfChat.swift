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
@MainActor final class ServiceTrial:ObservableObject {
    static let examples=["水豚在哪里？","今天森林课堂几点表演？","表演几点？","我要投诉","中奖怎么核销？"]
    @Published var running=false
    @Published var log=[String]()
    @Published var replies=0
    @Published var taps=0
    private var task:Task<Void,Never>?
    func stop(){task?.cancel()}
    func start(feed:MobileIO,db:CareStore,key:String,title:String,question:String){
        guard !running,task==nil else{return}
        task=Task{[weak self] in
            guard let self=self else{return}
            defer{self.task=nil}
            await self.run(feed:feed,db:db,key:key,title:title,question:question)
        }
    }
    func run(feed:MobileIO,db:CareStore,key:String,title:String,question:String,tag:String=String(UUID().uuidString.prefix(6)),delay:UInt64=1_650_000_000)async{
        guard !running,db.park.sandbox,!db.locked,Self.examples.contains(question),WeScreen.validTitle(title),!Task.isCancelled else{return}
        let parkID=db.park.id
        let alias="自聊演练 "+tag
        let thread=FlowEngine.phoneThread(nil,alias)
        var epoch=feed.epoch
        let message="【演练"+tag+"】"+question
        var ticket:UUID?
        running=true;log=["正在核对本人自聊与输入框"];taps=0;replies=0
        defer{running=false}
        func check()throws{
            try Task.checkCancellation()
            guard feed.epoch==epoch,feed.fresh,db.park.id==parkID,db.park.sandbox,!db.locked else{throw Issue("设备或园区已改变，任务中止。")}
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
            try await Task.sleep(nanoseconds:delay)
            for _ in 0..<20 where !feed.fresh {try await Task.sleep(nanoseconds:200_000_000)}
            try check()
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
            if let previous=previous {try p.echo(title:title,text:previous)}
            guard !p.nodes.contains(where:{$0.value==text}),validate(),feed.pasteDraft(text) else{throw Issue("重复内容、资料变化或写入未确认，停止操作。")}
            try await settle()
            let draft=try await page()
            let button=try draft.sendPoint(title:title,text:text)
            if let previous=previous {try draft.echo(title:title,text:previous,expect:text)}
            guard validate() else{throw Issue("知识或处理状态变化，保留草稿。")}
            try check()
            try feed.press(button,on:draft);taps+=1
            log.append(previous==nil ? "已点发送问题，等待回读":"已点发送回复，等待回读")
            try await settle()
            let result=try await page()
            try result.echo(title:title,text:text)
        }
        do{
            guard db.save() else{throw Issue("无法保存演练记录。")}
            try await send(message,previous:nil,validate:{true})
            log.append("问题回读一致，匹配知识库与接待 SOP")
            guard let id=db.receive(question,alias:alias,deviceKey:key+" · 本人自聊"),
                  let t=db.park.items.first(where:{$0.id==id}) else{throw Issue("未能创建本次会话，请人工核对。")}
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
struct SelfChatPanel:View {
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
    var body:some View{
        VStack(alignment:.leading,spacing:8){
            Label("客服自聊联测",systemImage:"bubble.left.and.bubble.right.fill").font(.headline)
            if db.park.sandbox {
                Text("仅本人自聊 · 真机发送演练问题和模拟回复。投诉等只发问题，随即转人工。").font(.caption).foregroundStyle(.secondary)
                if !trial.running {
                    Picker("提问",selection:$question){
                        ForEach(ServiceTrial.examples,id:\.self){q in Text(q).tag(q)}
                    }.labelsHidden()
                    Button(reading ? "读取中…":"读取本人自聊"){
                        confirmed=false;reading=true;hint="";title=""
                        Task{@MainActor in
                            defer{reading=false}
                            do{let p=try await feed.hierarchy();let name=try p.header();_=try p.field(name);title=name;identity=feed.epoch}
                            catch{hint=error.localizedDescription}
                        }
                    }.disabled(reading || !feed.stream || !feed.fresh)
                    if !hint.isEmpty {Text(hint).font(.caption).foregroundStyle(.orange)}
                    if !title.isEmpty {
                        Text(title).bold().lineLimit(1)
                        Toggle("已核对为本人，可写入手机剪贴板",isOn:$confirmed).toggleStyle(.checkbox).font(.caption)
                        Button("发送自测并自动接待"){
                            confirmed=false
                            trial.start(feed:feed,db:db,key:key,title:title,question:question)
                        }.buttonStyle(.borderedProminent).disabled(!confirmed || reading || db.locked || !feed.fresh || identity != feed.epoch)
                    }
                }else{Button("停止并转人工"){trial.stop()}}
                ForEach(Array(trial.log.enumerated()),id:\.offset){i,s in Text(s).font(.caption).fixedSize(horizontal:false,vertical:true)}
            }else{Text("正式园区请使用「游客」接收咨询，回复需人工核准。").foregroundStyle(.secondary)}
        }.onChange(of:feed.epoch){_,_ in if !trial.running{confirmed=false;title=""}}
        .onChange(of:question){_,_ in confirmed=false}
        .onChange(of:trial.running){_,v in if !v{title="";confirmed=false}}
        .onDisappear{trial.stop();confirmed=false;title=""}
    }
}
