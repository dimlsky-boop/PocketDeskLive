import SwiftUI

struct FlowBadge:View {
    var state:FlowProgress
    var body:some View{
        VStack(alignment:.leading,spacing:8){
            HStack{
                Label(state.name,systemImage:"list.number").bold()
                Spacer()
                Text("SOP   \((state.waiting ?? (state.labels.count-1))+1) / \(state.labels.count)").tagStyle()
            }
            HStack(spacing:4) {
                ForEach(state.labels.indices,id:\.self){i in
                    Capsule().fill(i<=(state.waiting ?? state.labels.count) ? accent:Color.white.opacity(0.12)).frame(height:4)
                }
            }
            ForEach(state.values.keys.sorted(),id:\.self){key in
                HStack {Image(systemName:"checkmark.circle.fill").foregroundStyle(accent);Text(key).foregroundStyle(.secondary);Text(state.values[key] ?? "")}
            }
        }.slab()
    }
}

struct FlowCenter:View {
    @ObservedObject var db:CareStore
    @State private var editing:SOP?
    @State private var testing:SOP?
    @State private var remove:SOP?
    @State private var selection:UUID?
    var list:[SOP] {db.park.flows}
    var active:SOP? {if let id=selection{return list.first{$0.id==id}};return list.first}
    func persist(_ rows:[SOP]){
        let i=db.index,prior=list
        db.file.parks[i].procedures=rows
        if !db.save(){db.file.parks[i].procedures=prior}
    }
    func put(_ draft:SOP){
        var rows=list,change=draft
        change.revision=UUID()
        if let i=rows.firstIndex(where:{$0.id==change.id}){rows[i]=change}
        else{rows.append(change)}
        selection=change.id;persist(rows)
    }
    func move(_ rule:SOP,_ diff:Int){
        var rows=list
        guard let i=rows.firstIndex(where:{$0.id==rule.id}),rows.indices.contains(i+diff) else{return}
        rows.swapAt(i,i+diff);persist(rows)
    }
    var body:some View{
        VStack(alignment:.leading,spacing:12) {
            HStack{
                Text("按顺序匹配第一条启用的流程。没有匹配时，继续查知识库。").foregroundStyle(.secondary)
                Spacer()
                Menu("套用模板"){
                    ForEach(SOP.presets(false)){s in Button(s.name){var r=s;r.name+=" · 副本";editing=r}}
                }
                Button("新建 SOP"){editing=SOP()}.buttonStyle(.borderedProminent)
            }.disabled(db.locked)
            HStack(alignment:.top,spacing:16){
                ScrollView{
                    VStack(spacing:10){
                        ForEach(Array(list.enumerated()),id:\.element.id){i,r in
                            Button{selection=r.id}label:{
                                VStack(alignment:.leading,spacing:8){
                                    HStack {
                                        Text(String(format:"%02d",i+1)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                                        Text(r.name).bold().lineLimit(1)
                                        Spacer()
                                        Circle().fill(r.enabled ? accent:Color.gray).frame(width:7,height:7)
                                    }
                                    Text(r.triggers).lineLimit(2).foregroundStyle(.secondary)
                                    Text(r.end.rawValue).tagStyle(r.enabled ? accent:.secondary)
                                }.multilineTextAlignment(.leading).padding(13).frame(maxWidth:.infinity,alignment:.leading)
                                .background(active?.id==r.id ? accent.opacity(0.14):.white.opacity(0.045),in:RoundedRectangle(cornerRadius:12))
                                .contentShape(Rectangle())
                            }.buttonStyle(.plain)
                        }
                    }
                }.frame(width:248)
                Divider()
                if let s=active {ScrollView{details(s)}.id(s.id)}
                else if selection != nil {ContentUnavailableView("原流程已删除",systemImage:"list.number",description:Text("可在左侧选择其他流程。"))}
                else{ContentUnavailableView("创建首条接待流程",systemImage:"list.number",description:Text("从模板开始，或为自己的业务设置触发词、追问和处理动作。"))}
            }
        }.onAppear{selection=db.crm.sop}.sheet(item:$editing){r in FlowEditor(park:db.park,rule:r,save:put)}
        .sheet(item:$testing){r in FlowTrial(park:db.park,rule:r)}
        .confirmationDialog("删除此流程？现有会话会保留，旧步骤将失效。",isPresented:Binding(get:{remove != nil},set:{if !$0{remove=nil}}),presenting:remove){r in
            Button("删除 "+r.name,role:.destructive){selection=nil;persist(list.filter{$0.id != r.id})}
        }
    }
    @ViewBuilder func details(_ r:SOP)->some View{
        VStack(alignment:.leading,spacing:14){
            HStack{
                Text(r.name).font(.title3.bold())
                Spacer()
                Toggle(r.enabled ? "启用中":"已停用",isOn:Binding(get:{r.enabled},set:{value in
                    var updated=r;updated.enabled=value
                    if value,let problem=updated.problem(db.park){db.alert=problem;return}
                    put(updated)
                })).toggleStyle(.switch).disabled(db.locked)
            }
            HStack{
                Button("编辑流程"){editing=r}.disabled(db.locked)
                Button("试跑对话"){testing=r}.buttonStyle(.borderedProminent)
                Spacer()
                Button{move(r,-1)}label:{Image(systemName:"arrow.up")}.help("提高优先级").disabled(list.first?.id==r.id || db.locked)
                Button{move(r,1)}label:{Image(systemName:"arrow.down")}.help("降低优先级").disabled(list.last?.id==r.id || db.locked)
                Menu{
                    Button("复制为新流程"){var x=r;x.id=UUID();x.name+=" · 副本";x.enabled=false;editing=x}
                    Button("删除",role:.destructive){remove=r}
                }label:{Image(systemName:"ellipsis")}.fixedSize().disabled(db.locked)
            }
            VStack(alignment:.leading,spacing:8){
                Text(r.exact ? "完全匹配任一词":"包含任一触发词").font(.caption).foregroundStyle(.secondary)
                Text(SOP.terms(r.triggers).joined(separator:"  ·  "))
                if r.includeTopics && !r.exact && [.program,.location].contains(r.end) {Text("同时识别库内名称与问路或时间意图").font(.caption).foregroundStyle(.secondary)}
                if !r.escalate.isEmpty {Text("遇到以下词转人工  "+r.escalate).font(.caption).foregroundStyle(.orange)}
            }.slab()
            if let notes=r.demoNotes {
                DisclosureGroup("示范检查单 · 仅供人工复核"){
                    ForEach(notes.indices,id:\.self){i in Text(notes[i]).frame(maxWidth:.infinity,alignment:.leading)}
                }.slab()
            }
            ForEach(Array(r.questions.enumerated()),id:\.element.id){i,q in
                VStack(alignment:.leading,spacing:8){
                    HStack{Text("\(i+1)").tagStyle();Text(q.kind.rawValue).bold();Spacer();Text("已有信息则跳过").font(.caption).foregroundStyle(.secondary)}
                    Text(q.text)
                    if q.kind == .choice {Text(q.options).foregroundStyle(.secondary)}
                }.slab()
            }
            VStack(alignment:.leading,spacing:8){
                Label(r.end.rawValue,systemImage:"checkmark.circle.fill").foregroundStyle(accent).bold()
                if r.end == .say {Text(r.message)}
                if r.end == .faq {Text(db.park.facts.first{$0.id==r.faq}?.question ?? "条目不可用")}
                if r.end == .card {Text("核对原卡、活动有效期与唯一接收人，由人完成转发。")}
                Text("有效窗口 \(r.timeout) 分钟   ·   接管岗位 "+(r.owner.neat.isEmpty ? "待分配":r.owner)).font(.caption).foregroundStyle(.secondary)
            }.slab()
            if let issue=r.problem(db.park) {Text(issue).foregroundStyle(.orange)}
            Text("两次追问仍缺资料、活动失效或遇到风险时转人工。新问题优先匹配新流程。试跑不写入会话，也不操作手机。").font(.caption).foregroundStyle(.secondary)
        }.padding(.trailing,5)
    }
}

struct FlowEditor:View {
    let park:Park
    @State var rule:SOP
    let save:(SOP)->Void
    var draftOnly=false
    @Environment(\.dismiss) var dismiss
    var body:some View{
        VStack(alignment:.leading,spacing:14){
            HStack{
                Text("编辑接待 SOP").font(.title2.bold())
                Spacer()
                if draftOnly {Text("仅存为停用草稿").tagStyle(.orange)} else {Toggle("保存后启用",isOn:$rule.enabled).toggleStyle(.switch)}
            }
            ScrollView{
                VStack(alignment:.leading,spacing:13){
                    TextField("流程名称",text:$rule.name)
                    if let notes=rule.demoNotes {
                        DisclosureGroup("示范检查单 · 仅供参考，随流程保存"){
                            ForEach(notes.indices,id:\.self){i in Text(notes[i]).frame(maxWidth:.infinity,alignment:.leading)}
                        }
                    }
                    HStack{
                        Text("触发条件").bold()
                        Spacer()
                        Picker("",selection:$rule.exact){Text("包含").tag(false);Text("完全匹配").tag(true)}.labelsHidden().pickerStyle(.segmented).frame(width:180)
                    }
                    TextField("多个关键词用逗号分开",text:$rule.triggers,axis:.vertical).lineLimit(1...3)
                    if !rule.exact && [.program,.location].contains(rule.end) {Toggle("也匹配知识库里的名称和问路或时间意图",isOn:$rule.includeTopics)}
                    TextField("本流程内遇到这些词转人工，如 包场,团体预约",text:$rule.escalate)
                    Divider()
                    HStack{
                        Text("按顺序追问").bold()
                        Spacer()
                        Menu("添加步骤"){
                            ForEach(AskKind.allCases,id:\.self){k in
                                Button(k.rawValue){rule.questions.append(AskStep(k))}.disabled(rule.questions.contains{$0.kind==k})
                            }
                        }.fixedSize()
                    }
                    if rule.questions.isEmpty {Text("不添加追问时，直接执行下方动作。").foregroundStyle(.secondary)}
                    ForEach(Array(rule.questions.enumerated()),id:\.element.id){i,s in
                        question(s,i)
                    }
                    Divider()
                    Picker("信息齐全后",selection:$rule.end){
                        ForEach(Outcome.allCases,id:\.self){o in Text(o.rawValue)}
                    }
                    if rule.end == .say {
                        TextField("回复话术",text:$rule.message,axis:.vertical).lineLimit(2...5)
                        Text("可用变量 "+rule.questions.map{"{"+$0.kind.rawValue+"}"}.joined(separator:"  ")).font(.caption).foregroundStyle(.secondary)
                    }
                    if rule.end == .faq {
                        Picker("知识来源",selection:$rule.faq){
                            Text("请选择").tag(nil as UUID?)
                            ForEach(park.facts.filter{$0.kind == .faq && $0.active}){f in Text(f.question).tag(Optional(f.id))}
                        }
                    }
                    if rule.end == .card {
                        Text("仅在游客明确表示参加、活动唯一且有效时生成核对清单，可进入手机工作台定位原卡、长按和转发，收件人与发送由人确认。").font(.callout).foregroundStyle(.orange)
                    }
                    HStack{
                        TextField("人工接管岗位",text:$rule.owner)
                        Picker("会话有效期",selection:$rule.timeout){ForEach([5,10,15,30,60,120],id:\.self){Text("\($0) 分钟")}}.frame(width:200)
                    }
                    Text("保存修改后，旧版本的未完成步骤将失效。请勿在话术中收集个人敏感信息。").font(.caption).foregroundStyle(.secondary)
                }.padding(4)
            }
            if let issue=rule.problem(park){Text(issue).foregroundStyle(.orange)}
            HStack{Button("取消"){dismiss()};Spacer();Button("保存流程"){save(rule);dismiss()}.buttonStyle(.borderedProminent).disabled(rule.problem(park) != nil)}
        }.textFieldStyle(.roundedBorder).padding(22).frame(width:594,height:598)
    }
    func question(_ step:AskStep,_ i:Int)->some View{
        VStack(alignment:.leading,spacing:8){
            HStack{
                Text("\(i+1) · "+step.kind.rawValue).fontWeight(.medium)
                Spacer()
                Button{rule.questions.swapAt(i,i-1)}label:{Image(systemName:"arrow.up")}.disabled(i==0)
                Button{rule.questions.swapAt(i,i+1)}label:{Image(systemName:"arrow.down")}.disabled(i+1==rule.questions.count)
                Button{rule.questions.removeAll{$0.id==step.id}}label:{Image(systemName:"xmark")}
            }.buttonStyle(.borderless)
            TextField("追问话术",text:Binding(get:{step.text},set:{v in if let j=rule.questions.firstIndex(where:{$0.id==step.id}){rule.questions[j].text=v}}))
            if step.kind == .choice {
                TextField("可识别选项，例如 南门,北门",text:Binding(get:{step.options},set:{v in if let j=rule.questions.firstIndex(where:{$0.id==step.id}){rule.questions[j].options=v}}))
            }
            if step.kind == .consent {Text("明确表示“我要参加”或“我要抽奖”才通过。简单的“好”不会触发转发。").font(.caption)}
        }.slab()
    }
}

struct FlowTrial:View {
    let park:Park
    let rule:SOP
    @State var turns=[Ticket]()
    @State var text=""
    @Environment(\.dismiss) var dismiss
    var samples:[String] {
        switch rule.end {
        case .program:return ["表演几点？","森林课堂","今天下午","明天呢？"]
        case .location:return ["动物在哪里？","卡皮巴拉","想看大熊猫"]
        case .card:return ["抽奖","好","我要参加","不要了","中奖怎么核销？"]
        default:return Array((SOP.terms(rule.triggers)+rule.questions.flatMap{SOP.terms($0.options)}).prefix(4))
        }
    }
    func simulate(_ input:String){
        guard !input.neat.isEmpty,input.count<=500 else{return}
        var p=park,r=rule;r.enabled=true;p.procedures=[r];p.items=Array(turns.reversed());p.mode = .assist
        let t=MatchEngine.make(input.neat,alias:"试跑访客",park:p)
        turns.append(FlowEngine.apply(t,raw:input.neat,park:p,thread:"trial"))
        text=""
    }
    var body:some View{
        VStack(alignment:.leading,spacing:13){
            HStack{
                Text(rule.name).font(.title2.bold())
                Spacer()
                Button("重置"){turns=[];text=""}
                Button("完成"){dismiss()}
            }
            Text("只测试这一条流程，不保存对话，不连接手机或模型。").foregroundStyle(.secondary)
            ScrollViewReader{reader in
                ScrollView{
                    if turns.isEmpty {ContentUnavailableView("模拟游客来信",systemImage:"bubble.left.and.text.bubble.right",description:Text("触发词  "+rule.triggers))}
                    ForEach(turns){t in
                        VStack(alignment:.leading,spacing:9){
                            HStack{Spacer();Text(t.question).padding(10).background(Color.blue.opacity(0.22),in:RoundedRectangle(cornerRadius:10))}
                            if let f=t.flow {FlowBadge(state:f)}
                            else {Text(t.stage == .human ? "人工核实":"未触发 SOP，采用普通问答").font(.caption)}
                            Text(t.reason).foregroundStyle(t.stage == .human ? Color.orange:accent)
                            if !t.answer.isEmpty {Text(t.answer).textSelection(.enabled)}
                            if !t.owner.isEmpty {Text("接管岗位  "+t.owner).font(.caption)}
                            Divider()
                        }.id(t.id)
                    }
                }.onChange(of:turns.count){_,_ in if let id=turns.last?.id {reader.scrollTo(id,anchor:.bottom)}}
            }
            ScrollView(.horizontal,showsIndicators:false){
                HStack{ForEach(Array(samples.enumerated()),id:\.offset){_,q in Button(q){simulate(q)}.controlSize(.small)}}
            }
            HStack{
                TextField("输入下一句",text:$text).textFieldStyle(.roundedBorder).onSubmit{simulate(text)}
                Button("试跑"){simulate(text)}.buttonStyle(.borderedProminent).disabled(text.neat.isEmpty || text.count>500)
            }
        }.padding(22).frame(width:575,height:560).preferredColorScheme(.dark)
    }
}
