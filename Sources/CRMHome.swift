import SwiftUI

func crmDate(_ date:Date)->String {
    let formatter=DateFormatter()
    formatter.locale=Locale(identifier:"zh_CN")
    formatter.dateFormat=Calendar.current.isDateInToday(date) ? "今天 HH:mm":"MM/dd HH:mm"
    return formatter.string(from:date)
}
struct CRMBadge:View {
    let c:Customer
    var side:CGFloat=36
    var body:some View{
        let tint:Color=c.starred ? .yellow:c.phone ? .cyan:accent
        ZStack {
            RoundedRectangle(cornerRadius:side*0.32).fill(tint.opacity(0.12))
            Image(systemName:c.starred ? "star.fill":c.phone ? "iphone":"person.fill").font(.system(size:side*0.45,weight:.medium)).foregroundStyle(tint)
        }.frame(width:side,height:side)
    }
}
struct CRMHome:View {
    @ObservedObject var db:CareStore
    @State var creating=false
    @State var batch=false
    @State var assignment:CRMSelection?
    var body:some View{
        if let row=db.park.detail(db.crm.selected){
            CustomerPage(db:db,row:row).id(row.id)
        }else{
            TimelineView(.periodic(from:.now,by:30)){tick in
                directory(tick.date)
            }
            .sheet(isPresented:$creating){ClientEditor(db:db,c:Customer.manual(""),new:true)}
            .sheet(isPresented:$batch){BatchCustomers(db:db)}
            .sheet(item:$assignment){x in AssignmentSheet(db:db,list:x)}
        }
    }
    func directory(_ now:Date)->some View{
        let all=db.park.directory
        let active=all.filter{$0.c.stage != .archived}
        let list=all.filter{$0.matches(db.crm,now)}
        return VStack(alignment:.leading,spacing:14){
            HStack(spacing:12){
                tile(.all,active.count,"person.2.fill",accent)
                tile(.human,active.filter{$0.human>0}.count,"person.fill.questionmark",.orange)
                tile(.due,active.filter{$0.c.open.first.map{$0.due<=now} ?? false}.count,"clock.badge.exclamationmark",.pink)
                tile(.star,active.filter{$0.c.starred}.count,"star.fill",.yellow)
            }
            HStack(spacing:9){
                HStack{
                    Image(systemName:"magnifyingglass").foregroundStyle(.secondary)
                    TextField("搜客户、标签、问题或备注",text:$db.crm.search).textFieldStyle(.plain)
                    if !db.crm.search.isEmpty {Button{db.crm.search=""} label:{Image(systemName:"xmark.circle.fill")}.buttonStyle(.plain)}
                }.padding(9).background(Color.white.opacity(0.06),in:RoundedRectangle(cornerRadius:9))
                Picker("",selection:$db.crm.segment){
                    ForEach(Segment.allCases,id:\.self){v in Text(v.rawValue).tag(v)}
                }.labelsHidden().frame(width:114).onChange(of:db.crm.segment){_,v in if v == .archive {db.crm.stage=nil}}
                filterMenu(all)
                Button("导入客户"){db.alert="";batch=true}
                Button{db.alert="";creating=true}label:{Label("新建客户",systemImage:"plus")}.buttonStyle(.borderedProminent)
            }
            HStack {
                Text("共 \(list.count) 位").fontWeight(.semibold)
                if let s=db.crm.stage {Text(s.rawValue).tagStyle()}
                if !db.crm.owner.isEmpty {Text(db.crm.owner).tagStyle()}
                if !db.crm.tag.isEmpty {Text(db.crm.tag).tagStyle()}
                if list.count != all.count || filters || !db.crm.search.isEmpty {Button("重置筛选"){db.crm=CRMNav()}.controlSize(.small)}
                Spacer()
                Text("按最近接待时间排序").foregroundStyle(.secondary)
                Button("批量分配 / 标签"){
                    db.alert="";assignment=CRMSelection(park:db.park.id,people:list.map(\.c))
                }.disabled(list.isEmpty || db.locked).controlSize(.small)
            }.font(.callout)
            if list.isEmpty {
                ContentUnavailableView{
                    Label(all.isEmpty ? "从第一位客户开始":"没有符合条件的客户",systemImage:"person.2")
                }description:{Text(all.isEmpty ? "新建档案或在会话中心录入咨询，系统会按代号建档。":"可切换分组，或清空关键词和筛选条件。")}
                actions:{
                    if all.isEmpty {
                        Button("打开会话中心"){db.navigate(.inbox)}
                        if db.park.sandbox {Button("演练接待与转人工"){db.rehearseHelpDesk()}}
                    }else{Button("重置筛选"){db.crm=CRMNav()}}
                }
            }else{
                VStack(spacing:0){
                    columns("客户 / 标签","最近咨询","负责人","接待状态","下次跟进").font(.caption.weight(.medium)).foregroundStyle(.secondary).padding(.vertical,12).background(.white.opacity(0.04))
                    ScrollView{
                        LazyVStack(spacing:0){
                            ForEach(list){r in
                                ClientLine(db:db,row:r,now:now)
                                Divider().opacity(0.65)
                            }
                        }
                    }
                }.background(Color.white.opacity(0.025),in:RoundedRectangle(cornerRadius:12)).clipShape(RoundedRectangle(cornerRadius:12)).overlay(RoundedRectangle(cornerRadius:12).stroke(.white.opacity(0.08)))
            }
        }
    }
    func columns(_ a:String,_ b:String,_ c:String,_ d:String,_ e:String)->some View{
        HStack(spacing:12){
            Text(a).frame(width:193,alignment:.leading)
            Text(b).frame(maxWidth:.infinity,alignment:.leading)
            Text(c).frame(width:84,alignment:.leading)
            Text(d).frame(width:80,alignment:.leading)
            Text(e).frame(width:110,alignment:.leading)
            Color.clear.frame(width:12,height:1)
        }.padding(.horizontal,15)
    }
    var filters:Bool {db.crm.stage != nil || !db.crm.tag.isEmpty || !db.crm.owner.isEmpty}
    func filterMenu(_ all:[CRMRow])->some View{
        Menu{
            Menu("负责人"){
                Button("不限"){db.crm.owner=""}
                ForEach(Set(all.map{$0.c.owner}.filter{!$0.isEmpty}).sorted(),id:\.self){o in Button(o){db.crm.owner=o}}
            }
            Menu("标签"){
                Button("不限"){db.crm.tag=""}
                ForEach(Set(all.flatMap{$0.c.labels}).sorted(),id:\.self){o in Button(o){db.crm.tag=o}}
            }
            Menu("接待阶段"){
                Button("不限"){db.crm.stage=nil}
                ForEach(CRMStage.allCases.filter{$0 != .archived},id:\.self){s in Button(s.rawValue){db.crm.stage=s;db.crm.segment = .all}}
            }
            Divider()
            Button("重置筛选"){db.crm=CRMNav()}
        }label:{Label("筛选",systemImage:"line.3.horizontal.decrease.circle")}.frame(width:89)
    }
    func tile(_ segment:Segment,_ n:Int,_ symbol:String,_ color:Color)->some View{
        let selected=db.crm.segment==segment
        return Button{db.crm=CRMNav();db.crm.segment=segment}label:{
            HStack(spacing:13){
                Image(systemName:symbol).foregroundStyle(color).font(.system(size:17)).frame(width:36,height:36).background(color.opacity(0.11),in:Circle())
                VStack(alignment:.leading,spacing:3){
                    Text(segment.rawValue).font(.callout).foregroundStyle(.secondary)
                    Text(String(n)).font(.system(size:23,weight:.semibold,design:.rounded)).monospacedDigit()
                }
                Spacer(minLength:2)
            }.padding(14).background(selected ? color.opacity(0.08):.white.opacity(0.04),in:RoundedRectangle(cornerRadius:12)).overlay(RoundedRectangle(cornerRadius:12).stroke(selected ? color.opacity(0.5):.white.opacity(0.08))).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
}
struct ClientLine:View {
    @ObservedObject var db:CareStore
    var row:CRMRow,now:Date
    @State var hover=false
    var body:some View{
        let c=row.c
        Button{db.openCustomer(c.id)}label:{
            HStack(spacing:12){
                HStack(spacing:10){
                    CRMBadge(c:c)
                    VStack(alignment:.leading,spacing:4){
                        Text(c.title).font(.headline).lineLimit(1).help(c.title)
                        Text(c.tags.isEmpty ? (c.phone ? "手机单聊":db.park.sandbox ? "演练":"手工录入"):c.tags).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                }.frame(width:193,alignment:.leading)
                VStack(alignment:.leading,spacing:4){
                    Text(row.tickets.first?.question ?? "暂无咨询").lineLimit(1)
                    Text(crmDate(row.last)+"  ·  \(row.tickets.count) 条").foregroundStyle(.secondary).font(.caption)
                }.frame(maxWidth:.infinity,alignment:.leading)
                Text(c.owner.isEmpty ? "未分配":c.owner).foregroundStyle(c.owner.isEmpty ? .secondary:.primary).lineLimit(1).frame(width:84,alignment:.leading)
                Text(row.status).tagStyle(row.human>0 ? .orange:row.active>0 ? .cyan:accent).frame(width:80,alignment:.leading)
                Group{
                    if let due=c.open.first?.due {Text(crmDate(due)).foregroundStyle(due<=now ? Color.pink:Color.primary)}
                    else{Text("—").foregroundStyle(.secondary)}
                }.font(.callout).frame(width:110,alignment:.leading)
                Image(systemName:"chevron.right").font(.caption).foregroundStyle(hover ? accent:Color.secondary).frame(width:12)
            }.padding(.horizontal,15).padding(.vertical,13).background(hover ? accent.opacity(0.08):.clear).contentShape(Rectangle())
        }.buttonStyle(.plain).onHover{hover=$0}
    }
}
