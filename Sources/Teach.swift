import SwiftUI

enum SkillMove:String,Codable,CaseIterable {
    case hold="长按原卡片", forward="点击转发", target="指明接收人", verify="核对后停下"
    var icon:String {switch self {case .hold:return "hand.tap";case .forward:return "arrowshape.turn.up.right";case .target:return "person.crop.circle";case .verify:return "shield.lefthalf.filled"}}
}
struct DemoPoint:Identifiable,Codable,Equatable {
    var id=UUID()
    let action:SkillMove
    var x:Double
    var y:Double
    var note:String
}
struct Lesson:Identifiable,Codable {
    var id=UUID()
    var name:String
    var steps:[DemoPoint]
    var practice:Bool
    var created=Date()
    // Combine repeat demonstrations only when their normalized positions agree.
    static func align(_ samples:[Lesson])->Lesson? {
        guard let first=samples.first,samples.count>1,samples.allSatisfy({$0.complete && !$0.practice && $0.name==first.name}) else{return nil}
        var out=first;out.id=UUID()
        for i in first.steps.indices {
            let x=samples.map{$0.steps[i].x}.sorted(),y=samples.map{$0.steps[i].y}.sorted()
            if x.last!-x.first!>0.12 || y.last!-y.first!>0.12 {return nil}
            out.steps[i].x=x[x.count/2];out.steps[i].y=y[y.count/2]
        }
        return out
    }
    var complete:Bool {steps.map(\.action)==SkillMove.allCases && steps.allSatisfy{(0...1).contains($0.x) && (0...1).contains($0.y)}}
}
final class Coach:ObservableObject {
    @Published var liveID:String?
    @Published var steps=[DemoPoint]()
    @Published var name="转发抽奖小程序"
    @Published var hint=""
    @Published var replay:Lesson?
    @Published var index=0
    @Published var sessionPark:UUID?
    @Published var recorded=false
    @Published var landmark:CGPoint?
    @Published var finding=false
    @Published var needsHelp=false
    var helpText:String? {
        guard needsHelp,let action=point?.action,action == .hold || action == .forward else{return nil}
        let name=action == .hold ? "抽奖助手原卡片":"单条转发菜单"
        return "企业微信操作求助。当前要核对"+name+"，本机没有找到唯一匹配。请只给出人工检查方法，不接管设备，不选择联系人，不发送。出现风险或登录提示请停止。"
    }
    var next:SkillMove? {SkillMove.allCases.dropFirst(steps.count).first}
    var point:DemoPoint? {guard let l=replay,l.steps.indices.contains(index) else{return nil};return l.steps[index]}
    func reset(){needsHelp=false;landmark=nil;finding=false;liveID=nil;steps=[];hint="";replay=nil;index=0;sessionPark=nil;recorded=false}
    func begin(_ id:String?,_ park:UUID){
        reset();liveID=id;sessionPark=park
        hint=id==nil ? "在模拟抽奖卡片上长按，按顺序操作。":"教学中，所有点击仅作标记，不会传到手机。请在实体手机上切换页面。"
    }
    @discardableResult func mark(_ kind:SkillMove,_ x:Double,_ y:Double,note:String="")->Bool{
        guard sessionPark != nil,replay==nil,next==kind,(0...1).contains(x),(0...1).contains(y) else{return false}
        steps.append(DemoPoint(action:kind,x:x,y:y,note:note))
        hint=next==nil ? "示范已完成。请保存步骤，未执行发送。":"已记录「"+kind.rawValue+"」，下一步 "+(next?.rawValue ?? "")
        return true
    }
    func save(_ store:CareStore){
        let l=Lesson(name:String(name.neat.prefix(36)),steps:steps,practice:liveID==nil)
        guard !recorded,l.complete,!l.name.isEmpty,store.park.id==sessionPark else{return}
        store.change{$0.lessons.insert(l,at:0)};recorded=true;hint="已存入本园区的示范库。"
    }
    func guide(_ lesson:Lesson,device:String?,park:UUID) {
        guard lesson.complete else{return}
        reset();sessionPark=park;liveID=device;replay=lesson
    }
    func advance(){
        guard let l=replay else{return}
        needsHelp=false;landmark=nil;hint="";finding=false
        if index<l.steps.count-1 {index+=1}
        else {reset();hint="回放结束，未传送任何手机指令。"}
    }
}
extension Coach {
    static func locate(_ lines:[Line],for action:SkillMove)->CGPoint? {
        guard (try? Reading.checkSafety(lines)) != nil else{return nil}
        let names=action == .hold ? ["抽奖助手"]:(action == .forward ? ["转发"]:[])
        let hits=lines.filter{l in names.contains(l.text.neat)}
        guard hits.count==1,let a=hits.first else{return nil}
        return CGPoint(x:a.rect.midX,y:a.rect.midY)
    }
    func find(_ feed:PhoneFeed){
        guard let link=replay,let step=point,feed.fresh,!finding else{return}
        let epoch=feed.epoch
        needsHelp=false;finding=true;landmark=nil;hint="正在本机定位…"
        feed.readingImage { [weak self] img in
            guard let me=self,me.replay?.id==link.id,me.point?.id==step.id else{return}
            guard let img=img,feed.epoch==epoch else {me.finding=false;me.hint="画面已变化。";return}
            DispatchQueue.global(qos:.utility).async{
                let lines=(try? Reading.scan(img,region:CGRect(x:0,y:0,width:1,height:1))) ?? []
                let safe=(try? Reading.checkSafety(lines)) != nil
                let mark=Self.locate(lines,for:step.action)
                DispatchQueue.main.async{
                    guard me.replay?.id==link.id,me.point?.id==step.id else{return}
                    me.finding=false
                    guard feed.epoch==epoch,feed.fresh else{me.hint="画面已变化。";return}
                    guard safe else{me.reset();me.hint="检测到安全提示，示范已停止。请在手机核实。";return}
                    me.needsHelp=mark==nil
                    me.landmark=mark
                    me.hint=mark==nil ? "未找到唯一文字。橙色为历史标记，请勿据此发送。":"绿色为本次定位，仅供核对。页面变化后请重新定位。"
                }
            }
        }
    }
}
struct TeachingOverlay:View {
    @ObservedObject var coach:Coach
    let rect:CGRect
    @State var start:Date?
    var body:some View {
        ZStack(alignment:.topLeading){
            Color.black.opacity(0.06).contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance:0).onChanged{value in
                    if start==nil{start=value.time}
                }.onEnded{value in
                    defer{start=nil}
                    guard coach.replay==nil,let next=coach.next,rect.contains(value.location),
                         hypot(value.translation.width,value.translation.height)<14 else{return}
                    if next == .hold && value.time.timeIntervalSince(start ?? value.time)<0.45 {coach.hint="请按住消息至少半秒。";return}
                    let p=value.location
                    coach.mark(next,(p.x-rect.minX)/rect.width,(p.y-rect.minY)/rect.height)
                })
            if let m=coach.point ?? coach.steps.last {
                let xy:CGPoint=coach.landmark ?? CGPoint(x:m.x,y:m.y)
                let n:Int=coach.replay==nil ? coach.steps.count:coach.index+1
                let edge:Color=coach.landmark==nil ? .orange:.mint
                Text(String(n)).bold().frame(width:40,height:40).background(edge.opacity(0.24),in:Circle())
                    .overlay(Circle().stroke(edge,lineWidth:3))
                    .position(x:rect.minX+rect.width*xy.x,y:rect.minY+rect.height*xy.y).allowsHitTesting(false)
            }
        }.overlay(alignment:.top){Text("仅标注 · 手机触控已暂停").font(.caption.bold()).foregroundStyle(.black).padding(7).background(.orange,in:Capsule()).allowsHitTesting(false)}
    }
}
struct LiveCoach:View {
    @ObservedObject var coach:Coach
    @ObservedObject var store:CareStore
    let id:String
    let ready:Bool
    let feed:PhoneFeed
    var body:some View {
        VStack(alignment:.leading,spacing:12){
            if coach.liveID != nil {
                Text(coach.replay==nil ? "标注转发步骤":"跟随示范").font(.title3.bold())
                Text("工作台只记录位置，不读取联系人。请在实体手机上切换页面，标注到接收人时即可停下，不要真的转发。").font(.callout)
                if let point=coach.point {
                    Text("\(coach.index+1) / 4   "+point.action.rawValue).bold()
                    Text(point.note)
                    if coach.index<2 {
                        Button("重新定位文字"){coach.find(feed)}.disabled(coach.finding)
                            .onAppear{coach.find(feed)}
                            .onChange(of:point.id){_,_ in coach.find(feed)}
                        if let brief=coach.helpText {
                            Text(brief).font(.caption).foregroundStyle(.secondary)
                            Button("复制给 Skydive 求助"){
                                NSPasteboard.general.clearContents();NSPasteboard.general.setString(brief,forType:.string)
                                coach.hint="已复制通用说明，不含画面或聊天内容。需自行提交。"
                            }
                        }
                    }
                    Text("橙色为历史位置。请核对实际活动、当前对象和页面。").font(.caption)
                    Button(coach.index==3 ? "结束回放":"下一步"){coach.advance()}.disabled(coach.finding)
                } else {
                    TextField("示范名称",text:$coach.name)
                    Text(coach.next?.rawValue ?? "等待保存").font(.headline).foregroundStyle(.orange)
                    ForEach($coach.steps){$s in TextField(s.action.rawValue+" · 添加说明",text:$s.note)}
                    if coach.next == .verify {Button("标记核对点，不发送"){coach.mark(.verify,0.5,0.5,note:"核对对象和内容后停下")}}
                    if !coach.steps.isEmpty && !coach.recorded {Button("撤销上一步"){coach.steps.removeLast();coach.hint=""}}
                    if coach.next==nil {Button("保存示范"){coach.save(store)}.disabled(coach.recorded || coach.name.neat.isEmpty)}
                }
                Text(coach.hint).font(.caption).foregroundStyle(.secondary)
                Button("退出标注"){coach.reset()}
            }else{
                if !coach.hint.isEmpty {Text(coach.hint).foregroundStyle(.orange)}
                Button("标注转发示范"){coach.begin(id,store.park.id)}.disabled(!ready)
                let lessons=store.park.lessons.filter{!$0.practice && $0.complete}
                if !lessons.isEmpty {
                    Menu("跟随真机示范"){
                        ForEach(Array(Set(lessons.map(\.name))).sorted(),id:\.self){name in
                            let runs=lessons.filter{$0.name==name}
                            if let combined=Lesson.align(runs){
                                Button(name+" · 合并 "+String(runs.count)+" 次"){coach.guide(combined,device:id,park:store.park.id)}
                            }else if let latest=runs.first{
                                Button(name+(runs.count>1 ? " · 位置不一致，仅用最新":"")){coach.guide(latest,device:id,park:store.park.id)}
                            }
                        }
                    }.disabled(!ready)
                }
            }
        }.frame(maxWidth:.infinity,alignment:.leading)
    }
}

struct Practice:View {
    @ObservedObject var db:CareStore
    @ObservedObject var coach:Coach
    @State var chosen="游客 01"
    @State var error=""
    var step:Int {coach.replay==nil ? coach.steps.count:coach.index}
    var body:some View{
        HStack(alignment:.top,spacing:20){
            ScrollView {
                VStack(alignment:.leading,spacing:13){
                    Text("抽奖小程序转发").font(.title3.bold())
                    Text("示范一遍转发流程，保存后可逐步回放。这里使用模拟联系人，不会操作真机。").foregroundStyle(.secondary)
                    if coach.replay==nil {
                        TextField("示范名",text:$coach.name).textFieldStyle(.roundedBorder)
                        Button(coach.sessionPark==nil ? "开始示范":"重新示范"){coach.begin(nil,db.park.id)}.buttonStyle(.borderedProminent)
                    }else{
                        Text("回放 · "+(coach.replay?.name ?? "")).foregroundStyle(.mint)
                    }
                    ForEach(Array(SkillMove.allCases.enumerated()),id:\.offset){ i,m in
                        HStack{
                            Image(systemName:i<step ? "checkmark.circle.fill":m.icon).frame(width:20)
                            Text(m.rawValue)
                            Spacer()
                            if i==step && coach.sessionPark != nil{Text("当前").tagStyle()}
                        }.foregroundStyle(i<=step && coach.sessionPark != nil ? Color.mint:Color.secondary)
                    }
                    if coach.recorded {Text("示范已保存").foregroundStyle(.mint)}
                    else if step==4 {Button("保存示范"){coach.save(db)}.disabled(coach.name.neat.isEmpty).buttonStyle(.borderedProminent)}
                    Text(coach.hint).font(.caption)
                    Divider()
                    SavedSkills(db:db,coach:coach)
                    Text("真机示范请在手机工作台选择「标注转发示范」。切换页面将结束未保存的教学。").font(.caption).foregroundStyle(.secondary)
                }.slab()
            }.frame(minWidth:245,maxWidth:355)
            VStack(spacing:14){
                Label("转发练习场",systemImage:"iphone").font(.headline)
                Divider()
                if coach.sessionPark==nil {
                    ContentUnavailableView("等待示范",systemImage:"hand.tap",description:Text("点击左侧开始示范。"))
                } else {
                    Text("游客 01  ·  我想抽奖，发我一下吧").font(.caption).foregroundStyle(.secondary)
                    VStack(alignment:.leading,spacing:10){
                        Label("抽奖助手",systemImage:"gift.fill").foregroundStyle(.mint)
                        Text("卡皮巴拉互动体验抽奖").font(.title3.bold())
                        Text("小程序  ·  模拟卡片").font(.caption).foregroundStyle(.secondary)
                    }.slab().contentShape(Rectangle())
                        .onLongPressGesture(minimumDuration:0.5){if step==0{coach.mark(.hold,0.42,0.23,note:"找到活动原卡，核对抽奖助手名称和标题，再长按")}}
                    if coach.replay != nil,let point=coach.point {
                        Label(point.action.rawValue,systemImage:point.action.icon).font(.title3).foregroundStyle(.mint)
                        Text(point.note).multilineTextAlignment(.center)
                        if step>=2 {Text("接收人 · "+(coach.replay?.steps[2].note ?? "")).bold()}
                        Spacer()
                        Button(step==3 ? "结束回放":"下一步"){coach.advance()}.buttonStyle(.borderedProminent)
                    }else{
                        if step==0{
                            Text("长按上方卡片半秒，或使用下方按钮。").foregroundStyle(.secondary)
                            Button("模拟长按卡片"){coach.mark(.hold,0.42,0.23,note:"找到活动原卡，核对抽奖助手名称和标题，再长按")}
                        }else if step==1 {
                            Button("转发"){coach.mark(.forward,0.50,0.42,note:"只选单条转发")}.buttonStyle(.borderedProminent)
                        }else if step==2 {
                            Text("选择模拟接收人")
                            ForEach(["游客 01","游客 02","游客群"],id:\.self){person in
                                Button(person){
                                    guard person=="游客 01" else{error="对象不符，已停下。请只选发起请求的游客。";return}
                                    error="";chosen=person;coach.mark(.target,0.5,0.44,note:person)
                                }
                            }
                            Text(error).foregroundStyle(.orange)
                        }else{
                            Text("接收人 · "+chosen).bold()
                            Text("请复核原文、接收范围与个人信息。").foregroundStyle(.secondary)
                            if step==3 {Button("核对完毕，停在发送前"){coach.mark(.verify,0.5,0.82,note:"再次检查内容和对象，不自动发送")}.buttonStyle(.borderedProminent)}
                            else {Label("已停下，未发送",systemImage:"checkmark.shield").foregroundStyle(.mint)}
                        }
                        Spacer()
                    }
                }
            }.padding(22).frame(minWidth:295,maxWidth:.infinity,maxHeight:.infinity).background(Color.black.opacity(0.24),in:RoundedRectangle(cornerRadius:24))
        }
    }
}

struct SavedSkills:View {
    @ObservedObject var db:CareStore
    @ObservedObject var coach:Coach
    var names:[String]{Array(Set(db.park.lessons.map(\.name))).sorted()}
    var body:some View {
        Text("已保存 \(names.count) 项 · \(db.park.lessons.count) 次示范").font(.headline)
        ForEach(names,id:\.self){name in
            let group=db.park.lessons.filter{$0.name==name && $0.complete}
            let live=group.filter{!$0.practice}
            let practice=group.filter{$0.practice}
            DisclosureGroup(name){
                VStack(alignment:.leading,spacing:7){
                    Text("真机 \(live.count) 次   ·   练习 \(practice.count) 次").font(.caption)
                    if live.count>1 {
                        Text(Lesson.align(live)==nil ? "位置差异较大，请重新标注":"已合并多次标注，回放时优先定位文字").foregroundStyle(.orange)
                    }
                    if let sample=live.first ?? practice.first {
                        ForEach(sample.steps){s in
                            Label(s.action.rawValue,systemImage:s.action.icon)
                            if !s.note.isEmpty {Text(s.note).font(.caption).foregroundStyle(.secondary)}
                        }
                    }
                    if let l=practice.first {Button("回放练习"){coach.guide(l,device:nil,park:db.park.id)}}
                    if !live.isEmpty {Button("前往手机工作台跟随示范"){coach.reset();db.tab = .home}}
                }.frame(maxWidth:.infinity,alignment:.leading).padding(.vertical,6)
            }
        }
    }
}
