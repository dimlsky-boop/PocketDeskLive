import SwiftUI
import UniformTypeIdentifiers
import FoundationModels
import CryptoKit

enum CareTab:String,CaseIterable {
    case crm="客户管理",agenda="跟进任务",home="手机工作台",lab="示范学习",inbox="会话中心",library="园区知识库",sop="接待 SOP",manual="人工接管",teach="操作能力库",costs="模型与成本",metrics="数据看板",settings="客服配置"
    var icon:String {
        switch self {case .crm:return "person.2";case .agenda:return "calendar.badge.clock";case .lab:return "record.circle";case .home:return "rectangle.grid.2x2";case .inbox:return "bubble.left.and.bubble.right";case .sop:return "list.number";case .library:return "books.vertical";case .manual:return "person.crop.circle.badge.exclamationmark";case .costs:return "creditcard";case .teach:return "hand.draw";case .metrics:return "chart.bar";case .settings:return "slider.horizontal.3"}
    }
}
let accent=Color(red:0.32,green:0.87,blue:0.72)
extension View {
    func slab()->some View{self.padding(16).frame(maxWidth:.infinity,alignment:.leading).background(Color.white.opacity(0.045),in:RoundedRectangle(cornerRadius:14)).overlay(RoundedRectangle(cornerRadius:14).stroke(.white.opacity(0.075)))}
    func tagStyle(_ c:Color = .mint)->some View {self.font(.caption.weight(.medium)).foregroundStyle(c).padding(.horizontal,9).padding(.vertical,4).background(c.opacity(0.12),in:Capsule())}
}
struct CareRail:View {
    @ObservedObject var db:CareStore
    @ObservedObject var coach:Coach
    @ViewBuilder func section(_ title:String,_ pages:[CareTab])->some View{
        Text(title).font(.caption.weight(.medium)).foregroundStyle(.secondary).padding(.top,10).padding(.bottom,3).padding(.leading,9)
        ForEach(pages,id:\.self){page in
            Button{
                if db.tab != page || page == .crm {coach.reset();db.navigate(page)}
            }label:{
                HStack(spacing:9){
                    Image(systemName:page.icon).frame(width:19)
                    Text(page.rawValue).fontWeight(.medium)
                    Spacer(minLength:0)
                    if page == .manual {
                        let n=db.park.items.filter{$0.stage == .human}.count
                        if n>0 {Text(String(n)).font(.caption.bold()).foregroundStyle(.orange)}
                    }
                    if page == .agenda {
                        TimelineView(.periodic(from:.now,by:30)){tick in
                            let n=db.agenda.filter{$0.task.closed==nil && $0.task.due<=tick.date}.count
                            if n>0 {Text(String(n)).font(.caption.bold()).foregroundStyle(.orange)}
                        }
                    }
                }.padding(.horizontal,9).frame(height:32).background(db.tab==page ? accent.opacity(0.14):.clear,in:RoundedRectangle(cornerRadius:8)).contentShape(Rectangle())
            }.buttonStyle(.plain).foregroundStyle(db.tab==page ? accent:.white.opacity(0.8))
        }
    }
    var body:some View {
        VStack(alignment:.leading,spacing:8){
            Label("PocketDesk",systemImage:"square.stack.3d.up.fill").font(.system(size:17,weight:.bold)).foregroundStyle(accent).padding(.vertical,14)
            Picker("园区",selection:Binding(get:{db.park.id},set:{coach.reset();db.switchPark($0)})){
                ForEach(db.file.parks){p in Text(p.name).tag(p.id)}
            }.labelsHidden().frame(maxWidth:.infinity)
            Text(db.park.sandbox ? "演练 · 虚构数据":(db.park.mode == .assist ? "正式园区 · 人工发送":"正式园区 · 可启动接待")).tagStyle(db.park.sandbox ? .orange:accent)
            Divider()
            ScrollView(.vertical,showsIndicators:false) {
                VStack(alignment:.leading,spacing:3) {
                    section("客户服务",[.crm,.agenda,.inbox,.manual])
                    section("接待管理",[.library,.sop,.metrics])
                    section("设备与设置",[.home,.lab,.teach,.costs,.settings])
                }
            }
            Spacer()
            Text("本机存储   /   5.14.0").font(.caption.monospaced()).foregroundStyle(.secondary)
        }.padding(14).frame(width:181).background(Color.black.opacity(0.23))
    }
}
struct CarePage:View {
    @ObservedObject var db:CareStore
    @ObservedObject var coach:Coach
    var body:some View{
        VStack(alignment:.leading,spacing:16){
            HStack{
                if let dest=db.crm.backTo, db.tab == .sop || db.tab == .library {
                    Button("‹  返回"+(dest == .crm ? "客户详情":dest.rawValue)){db.returnToWork()}
                }else if db.tab == .crm,db.crm.selected != nil {
                    Button(db.crm.fromTasks ? "‹  跟进任务":"‹  客户列表"){db.navigate(db.crm.fromTasks ? .agenda:.crm)}
                }
                Label(db.tab == .crm && db.crm.selected != nil ? "客户详情":db.tab.rawValue,systemImage:db.tab.icon).font(.title2.bold())
                if db.tab == .crm {Text("CRM").tagStyle(accent)}
                Spacer()
                if db.tab == .inbox && db.crm.linked==nil && db.park.sandbox {Button("演练接待与转人工"){db.rehearseHelpDesk()}.buttonStyle(.borderedProminent)}
                Text(db.park.name).foregroundStyle(.secondary)
                Text(db.park.sandbox ? db.park.mode.rawValue+"演练":(db.park.mode == .assist ? "真人审核":"按 SOP 接待")).tagStyle()
            }
            if !db.alert.isEmpty {HStack{Text(db.alert).foregroundStyle(.orange);Spacer();Button("收起"){db.alert=""}}}
            Group{
                switch db.tab {
                case .crm:CRMHome(db:db)
                case .agenda:CRMAgenda(db:db)
                case .sop:FlowCenter(db:db)
                case .library:LibraryPage(db:db)
                case .teach:Practice(db:db,coach:coach)
                case .inbox,.manual:Inbox(db:db,human:db.tab == .manual)
                case .settings:SettingsPage(db:db)
                case .costs:CostCenter(db:db)
                case .metrics:Metrics(db:db)
                default:EmptyView()
                }
            }.id(db.park.id.uuidString+db.tab.rawValue)
            Spacer(minLength:0)
        }.padding(22).frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topLeading)
    }
}

struct LibraryPage:View{
    @ObservedObject var db:CareStore
    @State var query=""
    @State var edit:Fact?
    @State var preview=[Fact]()
    @State var loading=false
    @State var transcript=""
    @State var paste=false
    @State var pendingOnly=false
    @State var focusedID:UUID?
    @State var kind:Kind?
    var items:[Fact] {db.park.facts.filter{f in (focusedID==nil || focusedID==f.id) && (kind==nil || f.kind==kind) && (!pendingOnly || !f.active) && (query.isEmpty || (f.question+f.answer+f.tags+f.source).localizedCaseInsensitiveContains(query))}}
    func pick(){
        let panel=NSOpenPanel()
        panel.allowedContentTypes=["docx","doc","xlsx","csv","pdf","md","txt","tsv"].compactMap{UTType(filenameExtension:$0)}
        panel.allowsMultipleSelection=true;panel.canChooseDirectories=false
        guard panel.runModal() == .OK else{return}
        let urls=panel.urls,park=db.park.id
        loading=true
        DispatchQueue.global(qos:.userInitiated).async{
            let r=Result{try urls.flatMap{try Intake.read($0)}}
            DispatchQueue.main.async{
                loading=false
                guard db.park.id==park else{return}
                switch r {case .success(let f):preview=f;case .failure(let e):db.alert=e.localizedDescription}
            }
        }
    }
    var body:some View{
        VStack(alignment:.leading,spacing:12){
            HStack{
                TextField("搜索问题、答案或来源",text:$query).textFieldStyle(.roundedBorder)
                Toggle("待审及过期",isOn:$pendingOnly).toggleStyle(.checkbox)
                Button("新增"){edit=Fact(question:"",answer:"")}
                Button("粘贴问答"){paste=true}
                Button("导入文件",action:pick).buttonStyle(.borderedProminent).disabled(loading)
            }
            Text("已生效 \(db.park.facts.filter(\.active).count) / \(db.park.facts.count)  ·  支持 Word、XLSX、CSV、PDF、TXT、Markdown。表格列含问题、答案、关键词、有效期和类型。").font(.callout).foregroundStyle(.secondary)
            HStack{
                Picker("分类",selection:$kind){
                    Text("全部分类").tag(nil as Kind?)
                    ForEach(Kind.allCases,id:\.self){k in Text(k.rawValue).tag(Optional(k))}
                }.frame(width:180)
                if focusedID != nil {Button("显示全部资料"){focusedID=nil;kind=nil;query="";pendingOnly=false}}
                Spacer()
                if !db.park.sandbox && db.park.name.contains("杭") {
                    Button("发布杭动路线与 SOP"){db.publishRoutes()}.disabled(db.locked)
                    Button("预览杭动历史问答"){
                        do {preview=try CRMSeed.entries()}
                        catch{db.alert=error.localizedDescription}
                    }
                }
            }
            if db.park.name=="杭州动物园" {HangzhouReference()}
            if loading {ProgressView()}
            if items.isEmpty {ContentUnavailableView("还没有匹配的知识",systemImage:"books.vertical",description:Text("先导入园区资料，或添加一组标准问答。"))}
            ScrollView{
                LazyVStack(alignment:.leading,spacing:10){
                    ForEach(items){ f in
                        VStack(alignment:.leading,spacing:8){
                            HStack{
                                Text(f.kind.rawValue).tagStyle(.secondary)
                                Text(f.question).font(.headline).lineLimit(2)
                                Spacer()
                                Text(f.active ? "生效":f.enabled ? "已过期":"待审 / 停用").tagStyle(f.active ? accent:.orange)
                                Button("编辑"){edit=f}
                            }
                            Text(f.answer).lineLimit(3).textSelection(.enabled)
                            HStack {Text(f.source);Spacer();if let d=f.until {Text("有效至 "+d.formatted(date:.numeric,time:.omitted))}}.font(.caption).foregroundStyle(.secondary)
                        }.slab()
                    }
                }
            }
        }
        .onAppear{focusedID=db.crm.knowledge}
        .sheet(item:$edit){ f in FactEdit(db:db,entry:f) }
        .sheet(isPresented:$paste){
            VStack(alignment:.leading,spacing:12){
                Text("从问答或脱敏聊天记录提取").font(.title3.bold())
                Text("每行用「游客：」「客服：」或「问：」「答：」开头。先移除姓名、订单、联系方式等个人信息。").foregroundStyle(.secondary)
                TextEditor(text:$transcript).frame(height:225)
                HStack{Button("取消"){paste=false;transcript=""};Spacer();Button("预览提取结果"){
                    let result=Intake.article(transcript,"粘贴问答")
                    paste=false;transcript=""
                    if result.isEmpty {db.alert="没有识别到有效问答"}else{DispatchQueue.main.asyncAfter(deadline:.now()+0.35){preview=result}}
                }.disabled(transcript.neat.isEmpty)}
            }.padding(22).frame(width:520)
        }
        .sheet(isPresented:Binding(get:{!preview.isEmpty},set:{if !$0 {preview=[]}})){
            VStack(alignment:.leading,spacing:12){
                Text("导入预览 · \(preview.count) 条").font(.title2.bold())
                Text("将导入「"+db.park.name+"」。重复内容自动跳过，所有新条目需编辑核准后才生效。").foregroundStyle(.secondary)
                ScrollView{LazyVStack(alignment:.leading){ForEach(preview){f in
                    VStack(alignment:.leading){Text(f.question).bold();Text(f.answer);Text(f.source).font(.caption).foregroundStyle(.secondary)}.slab()
                }}}
                HStack{Button("取消"){preview=[]};Spacer();Button("导入待审核"){
                    focusedID=nil;kind=nil;query="";pendingOnly=true;let n=db.insert(preview);db.alert="新增 \(n) 条，跳过 \(preview.count-n) 条重复内容。请逐条编辑核准。";preview=[]
                }.buttonStyle(.borderedProminent)}
            }.padding(22).frame(width:570,height:490)
        }
    }
}
struct FactEdit:View{
    @ObservedObject var db:CareStore
    @State var entry:Fact
    var proposal=false
    @Environment(\.dismiss) var dismiss
    var body:some View{
        VStack(alignment:.leading,spacing:12){
            Text(proposal ? "提炼问答 · 移除个人信息和一次性结果":"编辑标准问答").font(.title2.bold())
            Picker("业务类型",selection:$entry.kind){ForEach(Kind.allCases,id:\.self){Text($0.rawValue).tag($0)}}
            TextField(entry.kind == .faq ? "游客问题":"动物、场次或卡片名称",text:$entry.question)
            if entry.kind == .show || entry.kind == .visit {Text("有效期请选择实际服务日期。只匹配今天的场次或开放记录。").foregroundStyle(.orange)}
            if entry.kind == .lottery {Text("答案填卡片完整标题，来源填素材存放处，需设置活动截止日期。").foregroundStyle(.orange)}
            Text("标准回答 · 建议 225 字以内").font(.caption)
            TextEditor(text:$entry.answer).frame(height:132)
            TextField("关键词或同义问法，用逗号分隔",text:$entry.tags)
            TextField("资料来源",text:$entry.source)
            HStack{Toggle("设置有效期",isOn:Binding(get:{entry.until != nil},set:{entry.until=$0 ? Date():nil}))
                if entry.until != nil {DatePicker("有效至",selection:Binding(get:{entry.until ?? Date()},set:{entry.until=$0}),displayedComponents:.date)}
            }
            if proposal {Text("保存后须在知识库再次审核方可启用。").foregroundStyle(.orange)}else{Toggle("已核对资料，启用此答案",isOn:$entry.enabled)}
            Text("过期或停用后不再用于拟稿。内容修改后，历史草稿需重新核实。").font(.caption).foregroundStyle(.secondary)
            HStack{Button("取消"){dismiss()};Spacer();Button("保存"){
                if proposal {entry.enabled=false;let count=db.insert([entry]);db.alert=count>0 ? "已加入知识库待审核":"已存在相同知识";dismiss();return}
                db.change{p in if let i=p.facts.firstIndex(where:{$0.id==entry.id}){p.facts[i]=entry}else{p.facts.insert(entry,at:0)}}
                dismiss()
            }.buttonStyle(.borderedProminent).disabled(!entry.valid || entry.source.neat.isEmpty || (entry.enabled && (entry.answer.neat=="待填写" || entry.source.hasPrefix("待核实") || (entry.kind != .faq && entry.kind != .animal && entry.until==nil))))}
        }.padding(24).frame(width:530).textFieldStyle(.roundedBorder)
    }
}
struct SettingsPage:View {
    @ObservedObject var db:CareStore
    @State var name=""
    @State var args=Park(name:"")
    var body:some View{
        ScrollView{
            VStack(alignment:.leading,spacing:18){
                VStack(alignment:.leading,spacing:10){
                    Text("独立园区").font(.headline)
                    HStack{TextField("新园区名称",text:$name);Button("创建并切换"){db.add(name);name=""}.disabled(name.neat.isEmpty)}
                    Text("知识、示范、会话与设置按园区分开。正式园区不会继承虚构资料。").foregroundStyle(.secondary)
                }.slab()
                VStack(alignment:.leading,spacing:15){
                    Text("客服身份与回复方式").font(.headline)
                    HStack{Text("园区名称");TextField("园区名称",text:$args.name).disabled(args.sandbox)}
                    HStack{Text("客服称呼");TextField("客服称呼",text:$args.agent)}
                    HStack{Text("开场用语");TextField("可留空，例如「这里是小松。」",text:$args.greeting)}
                    Picker("语气",selection:$args.style){ForEach(["简洁","亲切"],id:\.self){Text($0)}}.pickerStyle(.segmented)
                    Picker("接待模式",selection:$args.mode){ForEach(db.park.sandbox ? Mode.allCases:[.assist,.standard],id:\.self){Text($0.rawValue).tag($0)}}.pickerStyle(.segmented)
                    Text(db.park.sandbox ? args.mode.note:"半自动可在手机工作台启动指定单聊的 SOP 自动回复。转发时请核对接收人。").foregroundStyle(accent)
                    Text(SystemLanguageModel.default.isAvailable ? "本机模型可用，可手动润色。":"本机模型不可用，仍能检索标准回答、编辑草稿和转人工。").foregroundStyle(.secondary)
                    Button("保存配置"){
                        guard !db.file.parks.contains(where:{$0.name==args.name.neat && $0.id != db.park.id}) else{db.alert="园区名称重复";return}
                        db.change{$0.name=args.name.neat;$0.agent=args.agent.neat;$0.style=args.style;$0.greeting=args.greeting;$0.mode=args.mode}
                        db.alert="配置已保存"
                    }.buttonStyle(.borderedProminent).disabled(args.agent.neat.isEmpty || args.name.neat.isEmpty || args.greeting.count>30 || args.name.count>32)
                }.slab()
                Text("资料和入队问题保存在本机当前用户目录。号码与邮箱会尝试遮盖，仍需自行脱敏。请勿导入证件号、支付信息或游客隐私。").font(.callout).foregroundStyle(.secondary)
            }
        }.textFieldStyle(.roundedBorder).onAppear{args=db.park}
    }
}

struct Metrics:View {
    @ObservedObject var db:CareStore
    var body:some View{
        let p=db.park,items=p.items,done=items.filter{$0.stage == .done}
        let durations=done.compactMap{t in t.closed.map{$0.timeIntervalSince(t.created)}}
        let rate=items.isEmpty ? "—":String(done.count*100/items.count)+"%"
        let avg=durations.isEmpty ? "—":String(format:"%.1f 秒",durations.reduce(0,+)/Double(durations.count))
        let review=items.filter{$0.stage == .review}.count
        let handoff=items.filter{$0.stage == .human}.count
        let values:[(String,String)]=[("咨询量",String(items.count)),("待审核",String(review)),("待人工",String(handoff)),("已处理",String(done.count)),("处理率",rate),("平均处理用时",avg)]
        ScrollView{
            CRMStats(db:db)
            LazyVGrid(columns:Array(repeating:GridItem(.flexible()),count:3),spacing:12){
                ForEach(values,id:\.0){k,v in VStack(alignment:.leading,spacing:11){Text(k).foregroundStyle(.secondary);Text(v).font(.title.bold()).foregroundStyle(accent)}.slab()}
            }
            Text("仅统计当前园区的本机记录，处理完成不等于消息送达。").font(.caption).foregroundStyle(.secondary).padding(.vertical)
            let ranks=Dictionary(grouping:items,by:{$0.fact?.question ?? $0.reason}).map{($0.key,$0.value.count)}.sorted{$0.1>$1.1}
            VStack(alignment:.leading,spacing:14){Text("常见问题与接管原因").font(.headline)
                if ranks.isEmpty {Text("暂无会话").foregroundStyle(.secondary)}
                ForEach(ranks.prefix(10),id:\.0){k,n in HStack{Text(k).lineLimit(1).frame(maxWidth:.infinity,alignment:.leading);ProgressView(value:Double(n),total:Double(max(items.count,1))).frame(width:130);Text(String(n))}}
            }.slab()
        }
    }
}

struct CRMStats:View {
    @ObservedObject var db:CareStore
    var body:some View{
        TimelineView(.periodic(from:.now,by:30)){tick in
            let rows=db.park.directory
            VStack(alignment:.leading,spacing:12){
                HStack{Text("客户概览").font(.headline);Spacer();Text("按客户去重 · 点击查看名单").font(.caption).foregroundStyle(.secondary)}
                HStack(spacing:10){
                    ForEach([Segment.all,.human,.unassigned,.due,.star],id:\.self){group in
                        let state=CRMNav(segment:group)
                        let n=rows.filter{$0.matches(state,tick.date)}.count
                        Button{db.navigate(.crm);db.crm=state}label:{
                            VStack(alignment:.leading,spacing:6){
                                Text(group.rawValue).foregroundStyle(.secondary)
                                HStack{Text(String(n)).font(.title2.bold()).foregroundStyle(group == .due || group == .human ? Color.orange:accent);Spacer();Image(systemName:"chevron.right").font(.caption).foregroundStyle(.secondary)}
                            }.padding(10).background(.white.opacity(0.04),in:RoundedRectangle(cornerRadius:9)).contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                }
            }.slab()
        }
    }
}
