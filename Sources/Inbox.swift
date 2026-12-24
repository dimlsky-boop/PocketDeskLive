import SwiftUI
import FoundationModels

struct Inbox:View {
    @ObservedObject var db:CareStore
    let human:Bool
    @State var alias="访客 01"
    @State var question=""
    @State var filter="全部"
    @State var search=""
    var linked:Customer? {db.park.clients.first{$0.id==db.crm.linked}}
    var rows:[Ticket] {db.park.items.filter{t in
        (linked==nil || t.crmKey==linked?.thread) && (human ? t.stage == .human:(filter=="全部" || filter==t.stage.rawValue)) && (search.isEmpty || (t.alias+t.question).localizedCaseInsensitiveContains(search) || db.park.profile(t)?.summary.localizedCaseInsensitiveContains(search)==true)
    }}
    func ask(_ value:String){
        filter="全部";search="";db.alert=""
        if db.receive(value,alias:alias) != nil {question=""}
        if db.park.items.first(where:{$0.id==db.selection})?.stage == .human {db.alert="需人工核实，已加入人工接管。"}
    }
    var body:some View {
        VStack(spacing:12) {
            if let c=linked {
                HStack{
                    Button("‹  返回客户详情"){db.openCustomer(c.id,pane:db.crm.pane,fromTasks:db.crm.fromTasks)}
                    Text(c.title).bold()
                    Text("仅此客户").tagStyle()
                    Spacer()
                    Button("查看全部"){db.crm.linked=nil;filter="全部";search=""}
                }
            }else if !human {
                VStack(alignment:.leading,spacing:10){
                    HStack{
                        TextField("访客代号",text:$alias).frame(width:105)
                        TextField("输入游客问题，可用同一代号继续追问",text:$question).onSubmit{ask(question)}
                        Button(db.park.sandbox ? "模拟来信":"录入咨询"){ask(question)}.buttonStyle(.borderedProminent).disabled(question.neat.isEmpty || question.count>500 || alias.neat.isEmpty)
                    }
                    if db.park.sandbox {
                        HStack {Text("快速演练").foregroundStyle(.secondary)
                            Button("位置和场次"){ask("卡皮巴拉在哪儿？森林课堂几点表演？")}.controlSize(.small)
                            ForEach(["卡皮巴拉在哪儿？","森林课堂几点表演？","表演几点？","抽","中奖怎么核销？"],id:\.self){q in Button(q){ask(q)}.controlSize(.small)}
                        }
                    }else{Text("只录入脱敏提问。也可以在手机工作台选定当前会话后取词。").font(.caption).foregroundStyle(.secondary)}
                }.textFieldStyle(.roundedBorder).slab()
            }
            HStack(alignment:.top,spacing:16){
                VStack(alignment:.leading,spacing:10){
                    HStack{
                        TextField("搜索会话",text:$search).textFieldStyle(.roundedBorder)
                        if !human {Picker("",selection:$filter){ForEach(["全部"]+Stage.allCases.map(\.rawValue),id:\.self){Text($0)}}.labelsHidden().frame(width:96)}
                    }
                    if rows.isEmpty {Text(human ? "暂无待接管问题":"暂无会话").foregroundStyle(.secondary)}
                    ScrollView{LazyVStack(spacing:8){
                        ForEach(rows){t in
                            Button{db.selection=t.id;db.alert=""}label:{
                                VStack(alignment:.leading,spacing:6){
                                    HStack{Text(db.park.profile(t)?.title ?? t.alias).bold().lineLimit(1);Spacer();Text(t.stage.rawValue).tagStyle(t.stage == .human ? .orange:accent)}
                                    Text(t.question).lineLimit(2).multilineTextAlignment(.leading)
                                    Text(t.created.formatted(date:.abbreviated,time:.shortened)).font(.caption).foregroundStyle(.secondary)
                                }.padding(12).frame(maxWidth:.infinity,alignment:.leading).background(db.selection==t.id ? accent.opacity(0.15):.white.opacity(0.045),in:RoundedRectangle(cornerRadius:12)).contentShape(Rectangle())
                            }.buttonStyle(.plain)
                        }
                    }}
                }.frame(width:247)
                Divider()
                if let t=rows.first(where:{$0.id==db.selection}) ?? rows.first {
                    TicketView(db:db,item:t).id(t.id)
                }else {
                    ContentUnavailableView(human ? "暂无待接管咨询":"等待咨询",systemImage:human ? "person.crop.circle.badge.checkmark":"bubble.left.and.text.bubble.right",description:Text(human ? "资料不足、过期或涉及权益的问题会出现在这里。":"录入问题后，可查看答案依据和历史对话。"))
                }
            }
        }
    }
}
struct TicketView:View {
    @ObservedObject var db:CareStore
    let item:Ticket
    @State var text=""
    @State var owner=""
    @State var remark=""
    @State var working=false
    @State var ai=false
    @State var method=""
    @State var hint=""
    var context:[Ticket]{Array(db.park.items.filter{$0.crmKey==item.crmKey && $0.created<item.created}.prefix(4).reversed())}
    var usable:Bool {db.stillValid(item)}
    var superseded:Bool {
        item.stage == .review && item.flow != nil && db.park.items.contains{$0.crmKey==item.crmKey && $0.created>item.created}
    }
    func handoff(){
        var t=item;t.stage = .human;t.claimed=nil;t.reason="主动转交 · 请复核";t.flow?.waiting=nil;t.summary=remark;t.answer=text;t.owner=owner;db.update(t)
    }
    func finish(){
        var t=item;t.stage = .done;t.closed=Date();t.owner=owner.neat;t.summary=remark.neat
        if item.stage == .human {t.answer=text;t.method="人工处理";t.fact=nil}
        db.update(t);db.alert="本地已标记处理完成，未操作手机。"
    }
    func approve(){
        guard usable else{return}
        var t=item;t.answer=text.neat;t.stage = .approved
        if ai {t.method="本机 AI · 已复核"}else if !method.isEmpty {t.method=method+" · 已复核"}else if item.answer != text.neat {t.method="人工编辑"}
        db.update(t)
    }
    var body:some View{
        ScrollView{
            VStack(alignment:.leading,spacing:14){
                HStack{Text(item.alias).font(.headline);Text(item.fromPhone ? "手机识别":db.park.sandbox ? "模拟":"手动录入").tagStyle(.secondary);Spacer();Text(item.stage.rawValue).tagStyle(item.stage == .human ? .orange:accent)}
                TicketLinks(db:db,ticket:item)
                if !context.isEmpty {
                    DisclosureGroup("同一访客的最近 \(context.count) 次咨询"){
                        ForEach(context){old in
                            VStack(alignment:.leading,spacing:4){Text(old.question);Text(old.stage == .done ? old.answer:old.stage.rawValue).foregroundStyle(.secondary)}.slab()
                        }
                    }
                }
                Text(item.question).font(.title3.weight(.medium)).textSelection(.enabled).slab()
                if let f=item.flow {
                    FlowBadge(state:f)
                    if !usable && item.stage != .done && item.stage != .human {Text("已收到后续消息，或流程和资料已变更，请核对最新会话。").foregroundStyle(.orange)}
                }
                if let f=item.fact {
                    VStack(alignment:.leading,spacing:7){
                        HStack{Label("答案依据",systemImage:"book.closed");Spacer();Text("匹配分 \(item.score) / 100").tagStyle()}
                        Text(f.question).bold()
                        Text(f.answer).textSelection(.enabled)
                        Text(f.source+" · "+item.reason).font(.caption).foregroundStyle(.secondary)
                    }.slab()
                    if !usable && item.stage != .done {Text("依据已变更或过期，请转人工重新核实。").foregroundStyle(.orange)}
                } else {Text(item.reason).foregroundStyle(.orange)}
                if superseded {
                    Button("结束被后续咨询取代的草稿"){
                        var old=item;old.stage = .done;old.closed=Date();old.answer="";old.method="旧草稿已关闭，未发送";old.summary=old.method;db.update(old)
                    }
                }
                if item.stage == .review || item.stage == .human {
                    if item.stage == .human {
                        Text(item.origin+" · "+(item.claimed == nil ? "等待认领":"已认领 · "+item.owner)).foregroundStyle(.orange)
                        if db.park.name=="杭州动物园" {HangzhouReference().slab()}
                        if item.reason.hasPrefix("缺少唯一有效活动"){
                            Button("去知识库核实活动有效期"){db.navigate(.library)}
                        }
                        if item.reason.hasPrefix("抽奖卡片"){
                            if item.flow==nil || usable {CardTask(db:db,ticket:item)}
                            else {Text("该检查单已失效，请重新核对活动与意愿。").foregroundStyle(.orange)}
                        }
                        TextField("接管人或岗位",text:$owner)
                        TextField("处理备注，不填游客隐私",text:$remark)
                        Button(item.claimed == nil ? "认领并保存备注":"更新接管备注"){
                            var t=item;t.owner=owner.neat;t.claimed=Date();t.summary=remark.neat;t.answer=text;db.update(t);hint="已记录接管人和备注"
                        }.disabled(owner.neat.isEmpty)
                    }
                    HStack{Text(item.stage == .human ? "人工处理结果":"回复草稿").font(.headline);Spacer()
                        if item.stage == .review && item.flow==nil {
                            Button("本机 AI 润色"){
                                working=true
                                let park=db.park
                                Task{@MainActor in
                                    defer{working=false}
                                    do {let v=try await MatchEngine.polish(item,park:park);if db.park.id==park.id {text=v;ai=true;hint="请对照原文复核事实及数字。"}}
                                    catch {hint=error.localizedDescription}
                                }
                            }.disabled(!usable || working || !SystemLanguageModel.default.isAvailable)
                        }
                    }
                    ModelAction(db:db,item:item,text:$text,working:$working,ai:$ai,hint:$hint,method:$method)
                    TextEditor(text:$text).frame(minHeight:95).padding(6).background(Color.black.opacity(0.12),in:RoundedRectangle(cornerRadius:8)).disabled(working)
                    Text("\(text.count) / 240   ·   仅单行文字").font(.caption).foregroundStyle(.secondary)
                    if item.stage == .human {
                        Button("标记人工已处理",action:finish).disabled(working || owner.neat.isEmpty || text.neat.isEmpty || text.count>240)
                    }else{
                        HStack{Button("转人工",action:handoff);Spacer();Button("核准草稿",action:approve).buttonStyle(.borderedProminent).disabled(!usable || working || VideoLink.clipboardPacket(text)==nil || text.folded==item.question.folded)}
                    }
                }else{
                    VStack(alignment:.leading,spacing:8){
                        Text(item.mock ? "模拟回复已完成":item.method).font(.headline).foregroundStyle(accent)
                        Text(item.answer).textSelection(.enabled)
                        if !item.owner.isEmpty {Text(item.owner+"  "+item.summary).foregroundStyle(.secondary)}
                    }.slab()
                    if item.stage == .approved {
                        if db.park.sandbox {
                            Button("完成模拟回复",action:finish).disabled(!usable)
                        }else{
                            Text("核对手机会话后再粘贴并手动发送。复制会替换电脑剪贴板。").font(.callout).foregroundStyle(.secondary)
                            HStack{
                                Button("复制核准文本"){guard db.stillValid(item) else{hint="当前资料或流程已失效，请重新核实。";return};NSPasteboard.general.clearContents();NSPasteboard.general.setString(item.answer,forType:.string);hint="已复制，未发送"}.disabled(!usable)
                                Button("转人工",action:handoff)
                                Button("标记已处理",action:finish)
                            }
                        }
                    }
                }
                if !hint.isEmpty{Text(hint).font(.callout).foregroundStyle(.orange)}
            }.textFieldStyle(.roundedBorder).padding(.trailing,6)
        }.frame(maxWidth:.infinity).onAppear{
            if let b=db.crmDrafts[item.id],b.original==item {
                text=b.text;owner=b.owner;remark=b.remark;method=b.method;ai=b.ai;return
            }
            text=item.answer;owner=item.owner.isEmpty ? db.park.profile(item)?.owner ?? "":item.owner;remark=item.summary
            if let p=DeskRouter.plan(item,db.park),p.job == .complex,text.isEmpty {
                text=p.local;method="本地合并";hint="已合并本地依据，未请求模型。请逐项核实。"
            }
        }.onDisappear {
            if (item.stage == .review || item.stage == .human),db.park.items.contains(item) {
                db.crmDrafts[item.id]=CRMBuffer(original:item,text:text,owner:owner,remark:remark,method:method,ai:ai)
            }
        }
    }
}

struct CardTask:View {
    @ObservedObject var db:CareStore
    let ticket:Ticket
    @State var intent=false
    @State var recipient=false
    @State var authentic=false
    @State var result=""
    var body:some View{
        VStack(alignment:.leading,spacing:9){
            Label("抽奖助手 · 待转发卡片",systemImage:"square.on.square").font(.headline)
            if let card=Zoo.card(db.park) {
                Text(card.question+" · "+card.answer).bold()
                Text(card.source+"  /  "+(card.until?.formatted(date:.numeric,time:.omitted) ?? "缺少有效期")).foregroundStyle(.secondary)
                Toggle("已看到游客明确要参加",isOn:$intent)
                Toggle("已核对小程序名称、活动标题与有效期",isOn:$authentic)
                Toggle("仅当前这位游客，已核对对象",isOn:$recipient)
                Button(db.park.sandbox ? "模拟卡片核对":"在手机工作台转发原卡"){
                    guard Zoo.card(db.park)==card,ticket.flow==nil || db.stillValid(ticket) else{result="活动已变更，请停止。";return}
                    if !db.park.sandbox {
                        guard ticket.flow?.cardID==card.id,ticket.stage == .human else{result="缺少当前 SOP 的参加确认，请在会话核实。";return}
                        db.forwardTicket=ticket.id
                        db.navigate(.home)
                        return
                    }
                    result="请在企微找到原卡片，选择转发，核对唯一接收人后停下。不要用截图或文字替代小程序。未发送。"
                }.disabled(!(intent && recipient && authentic))
                Text(result).font(.callout).foregroundStyle(.mint)
            }else{Text("没有唯一有效的抽奖卡片，请先在知识库登记活动标题、素材位置和有效期。").foregroundStyle(.orange)}
            Button("打开卡片示范"){db.navigate(.teach)}
        }.toggleStyle(.checkbox).slab()
    }
}
