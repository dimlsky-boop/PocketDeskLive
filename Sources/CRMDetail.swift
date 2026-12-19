import SwiftUI

struct CustomerPage:View {
    @ObservedObject var db:CareStore
    let row:CRMRow
    var c:Customer{row.c}
    @State var edit=false
    @State var follow:CRMTask?
    @State var query=""
    @State var note=""
    @State var search=""
    @State var pendingOnly=false
    var subtitle:String {
        let source=c.phone ? "手机单聊":"访客代号"
        let agent=c.owner.isEmpty ? "未分配":"负责人  "+c.owner
        return "\(source)  \(c.code)    ·    \(agent)    ·    \(row.tickets.count) 条咨询"
    }
    var body:some View{
        VStack(alignment:.leading,spacing:14){
            HStack(spacing:14){
                CRMBadge(c:c,side:52)
                VStack(alignment:.leading,spacing:5){
                    HStack{
                        Text(c.title).font(.title2.bold()).lineLimit(1)
                        Text(c.stage.rawValue).tagStyle()
                        if row.human>0 {Text("\(row.human) 待人工").tagStyle(.orange)}
                    }
                    Text(subtitle).foregroundStyle(.secondary).lineLimit(1)
                    if !c.tags.isEmpty {Text(c.tags).font(.callout).foregroundStyle(accent).lineLimit(1).help(c.tags)}
                }
                Spacer(minLength:2)
                Button{var x=c;x.starred.toggle();db.putClient(x)}label:{Image(systemName:c.starred ? "star.fill":"star").foregroundStyle(c.starred ? Color.yellow:Color.secondary)}.help("标记重点客户")
                Button("编辑档案"){db.alert="";edit=true}
                Button("安排跟进"){
                    db.alert="";follow=CRMTask(title:"",owner:c.owner,due:Date().addingTimeInterval(3600),ticket:row.tickets.first?.id)
                }.buttonStyle(.borderedProminent)
            }.slab()
            HStack{
                Picker("详情",selection:$db.crm.pane){
                    ForEach(ProfilePane.allCases,id:\.self){v in
                        Text(v.rawValue+(v == .tasks && !c.open.isEmpty ? " (\(c.open.count))":"")).tag(v)
                    }
                }.labelsHidden().pickerStyle(.segmented).frame(width:405)
                Spacer()
                if let due=c.open.first {
                    Button{db.crm.pane = .tasks}label:{Label(crmDate(due.due)+" 跟进",systemImage:"clock")}.foregroundStyle(.orange).buttonStyle(.plain)
                }
            }
            switch db.crm.pane {
            case .history:history
            case .tasks:notes
            case .material:resources
            }
        }.sheet(isPresented:$edit){ClientEditor(db:db,c:c)}
        .sheet(item:$follow){f in FollowEditor(db:db,c:c,task:f)}
    }
    var history:some View{
        let rows=row.tickets.filter{!pendingOnly || $0.stage != .done}
        return VStack(alignment:.leading,spacing:10){
            if !c.phone && c.thread==Customer.manual(c.code).thread {
                HStack{
                    TextField("录入这位客户的新咨询，继续当前接待流程",text:$query).textFieldStyle(.roundedBorder).onSubmit{ask()}
                    Button("录入并接待",action:ask).disabled(query.neat.isEmpty || query.count>500)
                    Toggle("仅待处理",isOn:$pendingOnly).toggleStyle(.checkbox)
                }
            }else{
                HStack{Text("手机代号来自设备和会话标题，请在手机端核实同名客户。").foregroundStyle(.secondary);Spacer();Toggle("仅待处理",isOn:$pendingOnly).toggleStyle(.checkbox)}
            }
            if rows.isEmpty {ContentUnavailableView("暂无对应会话",systemImage:"bubble.left.and.bubble.right")}
            ScrollView{LazyVStack(alignment:.leading,spacing:10){
                ForEach(rows){t in
                    VStack(alignment:.leading,spacing:9){
                        HStack{
                            Text(crmDate(t.created)).font(.callout).foregroundStyle(.secondary)
                            Text(t.origin).font(.caption).foregroundStyle(.secondary)
                            Text(t.stage.rawValue).tagStyle(t.stage == .human ? .orange:accent)
                            Spacer()
                            Button(t.stage == .human ? "处理接管 ›":"打开会话 ›"){db.openTicket(t,client:c.id)}
                        }
                        Text(t.question).font(.headline).textSelection(.enabled)
                        if !t.answer.isEmpty {Text((t.stage == .done ? "处理记录  ":"参考草稿  ")+t.answer).foregroundStyle(.secondary).lineLimit(3).textSelection(.enabled)}
                        if t.stage == .human || !t.summary.isEmpty {Text([t.reason,t.owner,t.summary].filter{!$0.isEmpty}.joined(separator:" · ")).font(.callout).foregroundStyle(.orange)}
                        HStack{
                            if let f=t.flow {Button("SOP · "+f.name){db.resource(.sop,t,f.rule)}}
                            if let f=t.fact ?? t.flow?.cardSnapshot {Button("依据 · "+f.question){db.resource(.library,t,f.id)}}
                        }.controlSize(.small).lineLimit(1)
                    }.slab()
                }
            }}
        }
    }
    func ask(){
        guard !query.neat.isEmpty,query.count<=500,!c.phone,Customer.manual(c.code).thread==c.thread else{return}
        if let id=db.receive(query,alias:c.code),let t=db.park.items.first(where:{$0.id==id}) {
            query="";db.openTicket(t,client:c.id)
        }
    }
    var notes:some View{
        HStack(alignment:.top,spacing:16){
            VStack(alignment:.leading,spacing:10){
                Text("回访计划  ·  \(c.open.count) 待完成").font(.headline)
                ScrollView{
                    LazyVStack(alignment:.leading,spacing:10){
                        if c.tasks.isEmpty {Text("点右上方「安排跟进」设置提醒。").foregroundStyle(.secondary)}
                        ForEach(c.open+c.tasks.filter{$0.closed != nil}.sorted{$0.closed!>$1.closed!}){task in
                            ReminderCard(db:db,c:c,task:task,compact:true)
                        }
                    }
                }
            }.frame(maxWidth:.infinity,alignment:.leading)
            Divider()
            VStack(alignment:.leading,spacing:10){
                Text("内部备注与变更记录").font(.headline)
                HStack{
                    TextField("记录偏好或接待要点",text:$note,axis:.vertical).lineLimit(1...4).textFieldStyle(.roundedBorder)
                    Button("保存"){if db.note(c.id,note){note="";db.alert=""}}.disabled(note.neat.isEmpty)
                }
                ScrollView{LazyVStack(alignment:.leading,spacing:12){
                    ForEach(c.notes){n in
                        VStack(alignment:.leading,spacing:5){
                            Text(crmDate(n.at)).font(.caption).foregroundStyle(.secondary)
                            Text(n.content).textSelection(.enabled)
                            Divider()
                        }
                    }
                    Text("建档于 "+c.since.formatted(date:.abbreviated,time:.shortened)).font(.caption).foregroundStyle(.secondary)
                }}
            }.frame(maxWidth:.infinity,alignment:.leading)
        }
    }
    var resources:some View{
        let ids=Set(row.tickets.compactMap{$0.fact?.id ?? $0.flow?.cardID})
        let rules=Set(row.tickets.compactMap{$0.flow?.rule})
        let list=db.park.facts.filter{search.neat.isEmpty ? ids.contains($0.id):($0.question+$0.answer+$0.tags).localizedCaseInsensitiveContains(search.neat)}
        return HStack(alignment:.top,spacing:18){
            VStack(alignment:.leading,spacing:10){
                HStack{
                    Text(search.neat.isEmpty ? "引用过的知识":"园区知识检索").font(.headline)
                    Spacer()
                    Button("全部知识"){db.resource(.library,nil,nil)}
                }
                TextField("在本园区搜索关键词和答案",text:$search).textFieldStyle(.roundedBorder)
                ScrollView{LazyVStack(alignment:.leading,spacing:10){
                    if list.isEmpty {Text(search.neat.isEmpty ? "暂无引用，可输入关键词查资料。":"未找到相关知识").foregroundStyle(.secondary)}
                    ForEach(list){f in
                        VStack(alignment:.leading,spacing:8){
                            HStack{Text(f.question).bold();Spacer();Text(f.active ? "生效":"待核实").tagStyle(f.active ? accent:.orange)}
                            Text(f.answer).lineLimit(4).textSelection(.enabled)
                            Text(f.source).foregroundStyle(.secondary).font(.caption)
                            Button("打开知识条目"){db.resource(.library,nil,f.id)}
                        }.slab()
                    }
                }}
            }.frame(maxWidth:.infinity)
            Divider()
            VStack(alignment:.leading,spacing:10){
                HStack{Text("接待 SOP").font(.headline);Spacer();Button("管理流程"){db.resource(.sop,nil,nil)}}
                ScrollView{LazyVStack(alignment:.leading,spacing:10){
                    if let t=row.tickets.first,let x=t.flow {
                        Text("最近一次接待 · "+x.result).font(.callout).foregroundStyle(.secondary)
                        FlowBadge(state:x)
                    }
                    ForEach(db.park.flows){rule in
                        VStack(alignment:.leading,spacing:7){
                            HStack{Text(rule.name).bold();Spacer();Text(rule.enabled ? "已启用":"停用").tagStyle(rule.enabled ? accent:.secondary)}
                            Text((rules.contains(rule.id) ? "曾触发 · ":"")+rule.end.rawValue).foregroundStyle(.secondary)
                            Button("查看流程与试跑"){db.resource(.sop,nil,rule.id)}
                        }.slab()
                    }
                }}
            }.frame(maxWidth:.infinity)
        }
    }
}
struct ReminderCard:View {
    @ObservedObject var db:CareStore
    var c:Customer
    var task:CRMTask
    var compact=false
    @State var editor=false
    @State var finish=false
    var body:some View{
        VStack(alignment:.leading,spacing:9){
            HStack{
                if !compact {Button(c.title){db.openCustomer(c.id,pane:.tasks,fromTasks:true)}.buttonStyle(.plain).foregroundStyle(accent).bold()}
                Text(task.owner).foregroundStyle(.secondary)
                Spacer()
                if let when=task.closed {Text("完成于 "+crmDate(when)).tagStyle()}
                else {Text(crmDate(task.due)).tagStyle(task.due<=Date() ? .pink:.cyan)}
            }
            Text(task.title).font(.headline)
            if task.closed != nil {Text(task.result).foregroundStyle(.secondary)}
            HStack {
                if let id=task.ticket,let t=db.park.history(c).first(where:{$0.id==id}){
                    Button("关联会话"){if !compact{db.crm.fromTasks=true;db.crm.pane = .tasks};db.openTicket(t,client:c.id)}
                }
                Spacer()
                if task.closed==nil {
                    Button("编辑"){db.alert="";finish=false;editor=true}
                    Button("完成跟进"){db.alert="";finish=true;editor=true}.buttonStyle(.borderedProminent)
                }
            }
        }.slab().sheet(isPresented:$editor){FollowEditor(db:db,c:c,task:task,finishing:finish)}
    }
}
struct CRMAgenda:View {
    @ObservedObject var db:CareStore
    @State var filter="待完成"
    @State var query=""
    var body:some View{
        TimelineView(.periodic(from:.now,by:30)){tick in
            let rows=db.agenda.filter{x in
                let t=x.task
                guard query.neat.isEmpty || (x.c.summary+t.owner+t.title).localizedCaseInsensitiveContains(query.neat) else{return false}
                if filter=="已完成"{return t.closed != nil}
                return t.closed==nil && (filter=="待完成" || (filter=="已到期" && t.due<=tick.date) || (filter=="今天" && Calendar.current.isDateInToday(t.due)))
            }
            VStack(alignment:.leading,spacing:14){
                HStack{
                    Picker("",selection:$filter){ForEach(["待完成","已到期","今天","已完成"],id:\.self){Text($0)}}.labelsHidden().pickerStyle(.segmented).frame(width:370)
                    TextField("搜客户、负责人、跟进事项",text:$query).textFieldStyle(.roundedBorder)
                }
                Text("共 \(rows.count) 项  ·  按计划时间排列。完成跟进不会关闭人工工单。").foregroundStyle(.secondary)
                if rows.isEmpty {ContentUnavailableView("暂无对应跟进",systemImage:"calendar.badge.checkmark",description:Text("从客户详情或会话中安排下一次跟进。"))}
                ScrollView{
                    LazyVStack(alignment:.leading,spacing:10){
                        ForEach(rows){x in ReminderCard(db:db,c:x.c,task:x.task)}
                    }
                }
            }
        }
    }
}
