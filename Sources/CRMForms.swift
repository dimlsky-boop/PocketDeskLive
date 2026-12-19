import SwiftUI
import UniformTypeIdentifiers

struct ClientEditor:View {
    @ObservedObject var db:CareStore
    @State var c:Customer
    var new=false
    @Environment(\.dismiss) var dismiss
    var body:some View{
        VStack(alignment:.leading,spacing:16){
            Text(new ? "新建客户":"编辑客户档案").font(.title2.bold())
            Grid(alignment:.leading,horizontalSpacing:16,verticalSpacing:14){
                GridRow{Text("访客代号");TextField("唯一代号，用于关联会话",text:$c.code).disabled(!new)}
                GridRow{Text("备注名");TextField("仅供内部辨认",text:$c.name)}
                GridRow{Text("负责人");TextField("客服代号或岗位",text:$c.owner)}
                GridRow{Text("客户标签");TextField("亲子、年卡、演出咨询",text:$c.tags)}
                GridRow{Text("接待阶段");Picker("",selection:$c.stage){ForEach(CRMStage.allCases,id:\.self){s in Text(s.rawValue).tag(s)}}.labelsHidden()}
                GridRow{Text("重点客户");Toggle("在客户列表标星",isOn:$c.starred).toggleStyle(.checkbox)}
            }
            Text("代号保存后固定。请使用脱敏代号，勿录入电话、证件号或订单号。").font(.callout).foregroundStyle(.secondary)
            CRMWarning(db:db)
            HStack{Button("取消"){dismiss()};Spacer()
                Button("保存档案"){
                    if new {c.code=c.code.neat;c.thread=Customer.manual(c.code).thread}
                    if db.putClient(c){dismiss();db.openCustomer(c.id,pane:new ? .history:db.crm.pane,fromTasks:!new && db.crm.fromTasks)}
                }.buttonStyle(.borderedProminent).disabled(db.locked || c.code.neat.isEmpty)
            }
        }.padding(26).frame(width:460).textFieldStyle(.roundedBorder)
    }
}
struct CRMWarning:View {
    @ObservedObject var db:CareStore
    var body:some View{if !db.alert.isEmpty {Text(db.alert).foregroundStyle(.orange).font(.callout)}}
}
struct FollowEditor:View {
    @ObservedObject var db:CareStore
    let c:Customer
    @State var task:CRMTask
    var finishing=false
    @Environment(\.dismiss) var dismiss
    var body:some View{
        VStack(alignment:.leading,spacing:14){
            Text((finishing ? "完成跟进":"安排跟进")+" · "+c.title).font(.title2.bold())
            if finishing {
                Text(task.title).bold()
                Text("处理结果（仅内部可见）").foregroundStyle(.secondary)
                TextEditor(text:$task.result).frame(height:96)
            }else{
                TextField("跟进事项，例如核实周末场次后回复",text:$task.title)
                TextField("负责人或岗位",text:$task.owner)
                DatePicker("提醒时间",selection:$task.due,displayedComponents:[.date,.hourAndMinute])
                if task.ticket != nil {Text("已关联当前咨询").tagStyle()}
            }
            Text("本机工作台记录跟进，不会给游客发送消息。").font(.callout).foregroundStyle(.secondary)
            CRMWarning(db:db)
            HStack{Button("取消"){dismiss()};Spacer()
                Button(finishing ? "保存结果":"保存跟进"){
                    let ok=finishing ? db.complete(c.id,task.id,task.result):db.schedule(c.id,task)
                    if ok {db.alert="";dismiss()}
                }.buttonStyle(.borderedProminent).disabled(db.locked || (finishing ? task.result.neat.isEmpty:task.title.neat.isEmpty || task.owner.neat.isEmpty))
            }
        }.padding(25).frame(width:440).textFieldStyle(.roundedBorder)
    }
}
struct TicketLinks:View {
    @ObservedObject var db:CareStore
    let ticket:Ticket
    @State var follow:CRMTask?
    @State var saveAsFact:Fact?
    var body:some View{
        VStack(alignment:.leading,spacing:8){
            if let c=db.park.profile(ticket) {
                HStack{
                    Button{db.openCustomer(c.id)} label:{Label(c.title,systemImage:"person.crop.circle").lineLimit(1)}
                    Text(c.owner.isEmpty ? "未分配":c.owner).lineLimit(1).foregroundStyle(.secondary)
                    Spacer()
                    Button("安排跟进"){db.alert="";follow=CRMTask(title:"",owner:c.owner.isEmpty ? ticket.owner:c.owner,due:Date().addingTimeInterval(3600),ticket:ticket.id)}
                }.sheet(item:$follow){task in FollowEditor(db:db,c:c,task:task)}
            }
            HStack{
                let fact=ticket.fact ?? ticket.flow?.cardSnapshot
                Button(fact==nil ? "查知识库":"查看知识原文"){db.resource(.library,ticket,fact?.id)}
                Button(ticket.flow==nil ? "查接待 SOP":"查看对应 SOP"){db.resource(.sop,ticket,ticket.flow?.rule)}
                if ticket.stage == .done && !ticket.equipmentOnly && !ticket.answer.isEmpty && !ticket.mock {
                    Button("提炼为待审问答"){
                        saveAsFact=Fact(question:ticket.question.redacted,answer:ticket.answer.redacted,source:"人工整理 · "+String(ticket.id.uuidString.prefix(6)))
                    }
                }
            }.controlSize(.small)
        }.sheet(item:$saveAsFact){f in FactEdit(db:db,entry:f,proposal:true)}
    }
}

enum ClientCSV {
    static func parse(_ text:String,park:Park)throws->[Customer]{
        let rows=Intake.split(text.replacingOccurrences(of:"\u{feff}",with:""),separator:",")
        guard rows.count<=5001,rows.first==["访客代号","备注名","负责人","标签"] else{throw Issue("请使用客户导入模板，最多 5000 行。")}
        var made=[Customer](),seen=Set(park.clients.map(\.thread))
        for (i,r) in rows.enumerated().dropFirst() where !r.allSatisfy(\.isEmpty) {
            guard r.count==4,Customer.validCode(r[0]) else{throw Issue("第 \(i+1) 行格式或代号有误，请使用脱敏代号。")}
            var c=Customer.manual(r[0]);c.name=r[1];c.owner=r[2];c.tags=r[3]
            guard let clean=c.clean() else{throw Issue("第 \(i+1) 行包含号码、邮箱或字段过长。")}
            if seen.insert(c.thread).inserted {made.append(clean)}
        }
        return made
    }
}
struct BatchCustomers:View {
    @ObservedObject var db:CareStore
    @State var rows=[Customer]()
    @State var msg=""
    @Environment(\.dismiss) var dismiss
    func read(){
        let panel=NSOpenPanel();panel.allowedContentTypes=[.commaSeparatedText]
        guard panel.runModal() == .OK,let url=panel.url else{return}
        rows=[]
        do{
            guard (try url.resourceValues(forKeys:[.fileSizeKey]).fileSize ?? Int.max)<=4_000_000 else{throw Issue("请分批导入，每次最多 4 MB。")}
            rows=try ClientCSV.parse(String(contentsOf:url,encoding:.utf8),park:db.park)
            msg=rows.isEmpty ? "没有可新增的客户":"预览新增 \(rows.count) 位客户，重复代号已跳过。"
        }catch{msg=error.localizedDescription}
    }
    var body:some View{
        VStack(alignment:.leading,spacing:13){
            Text("批量建档 · "+db.park.name).font(.title2.bold())
            Text("UTF-8 CSV 表头依次为访客代号、备注名、负责人、标签。每位客户使用唯一代号，最多 5000 行。导入只新增手工档案，不覆盖已有客户或关联手机。").foregroundStyle(.secondary)
            Button("选择 CSV 文件",action:read)
            Text(msg).foregroundStyle(accent)
            ScrollView{LazyVStack(alignment:.leading){ForEach(rows){r in
                Text([r.code,r.name,r.owner,r.tags].joined(separator:"   ·   ")).padding(.vertical,4)
                Divider()
            }}}
            CRMWarning(db:db)
            HStack{Button("取消"){dismiss()};Spacer()
                Button("确认导入"){
                    if db.commitCRM(db.park.clients+rows){db.crm=CRMNav();db.alert="已新增 \(rows.count) 位客户";dismiss()}
                }.disabled(rows.isEmpty || db.locked).buttonStyle(.borderedProminent)
            }
        }.padding(24).frame(width:550,height:470)
    }
}

struct CRMSelection:Identifiable {
    let id=UUID()
    var park:UUID
    var people:[Customer]
}
struct AssignmentSheet:View{
    @ObservedObject var db:CareStore
    var list:CRMSelection
    @State var agent=""; @State var tag=""
    @State var overwrite=false
    @Environment(\.dismiss) var dismiss
    var replacing:Int {agent.neat.isEmpty ? 0:list.people.filter{!$0.owner.isEmpty && $0.owner != agent.neat}.count}
    var body:some View{
        VStack(alignment:.leading,spacing:13){
            Text("批量更新 · \(list.people.count) 位客户").font(.title2.bold())
            Text("范围为刚才的筛选结果。留空的字段保持原样，已认领的人工工单和已有跟进任务不改派。").foregroundStyle(.secondary)
            TextField("分配负责人或岗位",text:$agent).onChange(of:agent){_,_ in overwrite=false}
            TextField("追加标签，多个标签用逗号分隔",text:$tag)
            if replacing>0 {Toggle("确认更换 \(replacing) 位客户的原负责人",isOn:$overwrite).toggleStyle(.checkbox).foregroundStyle(.orange)}
            ScrollView{LazyVStack(alignment:.leading,spacing:8){
                ForEach(list.people){c in
                    HStack{Text(c.title).bold();Text(c.code).foregroundStyle(.secondary);Spacer();Text(c.owner.isEmpty ? "未分配":c.owner)}
                    Divider()
                }
            }}
            CRMWarning(db:db)
            HStack{
                Button("取消"){dismiss()};Spacer()
                Button("更新 \(list.people.count) 位客户"){
                    if db.batchAssign(Set(list.people.map(\.id)),owner:agent,tag:tag,expected:list.park) {
                        db.alert="已保存 \(list.people.count) 位客户的档案。";dismiss()
                    }
                }.buttonStyle(.borderedProminent).disabled(db.locked || (agent.neat.isEmpty && tag.neat.isEmpty) || (replacing>0 && !overwrite))
            }
        }.padding(24).frame(width:485,height:460).textFieldStyle(.roundedBorder)
    }
}
