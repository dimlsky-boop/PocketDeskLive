import SwiftUI
import AppKit

extension PatrolHub {
    func endShifts(_ message:String){
        for d in duties.values where d.active {d.stop(message)}
        now=Date()
    }
    func arm(_ id:String,_ spec:Shift,desk:Desk,db:CareStore)throws{
        let p=plan(id)
        guard !paused,let phone=phones[id],let card=desk.cards.first(where:{$0.id==phone.serial && $0.phone?.ready==true}),
              !desk.busy,!desk.recovering,!desk.hold,!chat.contains(id),duties[id]?.active != true,duties[id]?.busy != true,
              p.open(Date()),!db.locked,!db.park.sandbox,db.park.mode != .assist,db.park.name=="杭州动物园",db.tab == .home,
              spec.until>Date(),spec.until.timeIntervalSinceNow<=86400,
              spec.card || spec.text || spec.show,WeScreen.fullName(spec.source),spec.caption==ServiceAction.note,
              card.feed.fresh,card.feed.stream,card.feed.taskSize != nil,!card.feed.holdNext else{throw Issue("请核对排班、素材、正式园区和手机工作台视频，关闭其他接待任务后重试。")}
        let feed=card.feed
        feed.clearHumanTakeover()
        feed.onDuty=true
        duties[id]=Duty(phone:phone,plan:p,shift:spec,io:feed,db:db){[weak self,weak desk,weak db,weak card] in
            guard let self,let desk,let card,let db else{return false}
            return !self.paused && self.plan(id)==p && self.phones[id]==phone && db.tab == .home &&
            !desk.busy && !desk.recovering && !desk.hold && !self.chat.contains(id) &&
            desk.cards.contains(where:{$0===card && $0.phone?.ready==true}) && !card.feed.holdNext && card.feed.stream && card.feed.taskDevice==phone.serial
        }
        clocks[id,default:PatrolClock()].reset()
        now=Date()
    }
}

struct DutyPanel:View {
    @ObservedObject var db:CareStore
    @ObservedObject var hub:PatrolHub
    @ObservedObject var desk:Desk
    let initial:String
    @State var selected:String?
    @Environment(\.dismiss) private var dismiss
    var body:some View{
        VStack(alignment:.leading,spacing:16){
            HStack{
                Label("自动值班",systemImage:"bubble.left.and.bubble.right.fill").font(.title2.bold())
                Text("杭州动物园   /   北京时间 "+PatrolPlan.clock(hub.now)).foregroundStyle(.secondary)
                Spacer()
                Button("全部停止",role:.destructive){hub.endShifts("已手动停止")}
                Button("完成"){dismiss()}.keyboardShortcut(.cancelAction)
            }
            Divider()
            HStack(alignment:.top,spacing:20){
                VStack(alignment:.leading,spacing:10){
                    Text("手机与任务").bold()
                    ScrollView{
                        ForEach(hub.identities,id:\.self){id in
                            Button{selected=id}label:{
                                VStack(alignment:.leading,spacing:6){
                                    Text(hub.name(id)).bold()
                                    Text(hub.status(id)).font(.callout).foregroundStyle(hub.duties[id]?.active==true ? accent:.secondary)
                                    Text(hub.plan(id).enabled ? "每 \(hub.plan(id).seconds) 秒 · "+hub.plan(id).summary:"巡查未开启").font(.caption)
                                }.padding(12).frame(maxWidth:.infinity,alignment:.leading).background(selected==id ? accent.opacity(0.15):Color.white.opacity(0.05),in:RoundedRectangle(cornerRadius:10))
                            }.buttonStyle(.plain)
                        }
                    }
                }.frame(width:215)
                Divider()
                if let id=selected {
                    DutyDetail(db:db,hub:hub,desk:desk,id:id).id(id)
                }else{ContentUnavailableView("等待已授权的手机",systemImage:"iphone",description:Text("请先在巡查设置中开启对应手机的列表巡查。"))}
            }
        }.padding(22).frame(width:880,height:670).background(Color(red:0.063,green:0.077,blue:0.103)).preferredColorScheme(.dark).tint(accent)
        .onChange(of:hub.identities,initial:true){_,ids in
            if let selected,ids.contains(selected){return}
            selected=hub.key(initial) ?? ids.first
        }
    }
}

struct DutyDetail:View {
    @ObservedObject var db:CareStore
    @ObservedObject var hub:PatrolHub
    @ObservedObject var desk:Desk
    let id:String
    @State var spec=Shift(source:"夏至-工作人员",card:false,show:false,text:false,until:PatrolPlan.calendar.nextDate(after:Date(),matching:DateComponents(hour:18,minute:0),matchingPolicy:.nextTime) ?? Date())
    @State var allow=false
    @State var message=""
    var body:some View {
        let d=hub.duties[id]
        let p=hub.plan(id)
        VStack(alignment:.leading,spacing:12){
            HStack{
                Text(hub.name(id)).font(.title3.bold())
                Text(String(id.prefix(8))).monospaced().foregroundStyle(.secondary)
                Spacer()
                Text("本次巡查 \(hub.clocks[id]?.count ?? 0) 轮")
            }
            if let d {
                VStack(alignment:.leading,spacing:8){
                    if d.lastPauseMS>0{Text("最近一次动作后计划等待 \(d.lastPauseMS) 毫秒").font(.caption.monospacedDigit()).foregroundStyle(.secondary)}
                    HStack{
                        Label(d.active ? "自动值班中":"已停止自动发送",systemImage:d.active ? "play.circle.fill":"pause.circle").foregroundStyle(d.active ? accent:.orange)
                        Spacer()
                        if d.active{Button("停止并接管",role:.destructive){d.takeover();hub.now=Date()}.buttonStyle(.borderedProminent)}
                    }
                    Text(d.tally).monospacedDigit()
                    Text(d.status).lineLimit(3)
                    if d.active {
                        Text("本班截止 "+(PatrolPlan.calendar.isDate(d.shift.until,inSameDayAs:hub.now) ? "":"明天 ")+PatrolPlan.clock(d.shift.until)+"   ·   列表间隔 \(p.seconds) 秒")
                        Text([d.shift.card ? "原卡和配文":"",d.shift.show ? "演出图":"",d.shift.text ? "标准文字":""].filter{!$0.isEmpty}.joined(separator:"  /  "))
                        Text("本班记录").bold().padding(.top,10)
                        ScrollView{VStack(alignment:.leading,spacing:8){ForEach(Array(d.events.enumerated()),id:\.offset){_,e in Text(e).font(.callout.monospacedDigit())}}.frame(maxWidth:.infinity,alignment:.leading)}
                    }
                }.slab()
            }
            if d?.active != true {
                ScrollView{
                    VStack(alignment:.leading,spacing:13){
                        Text("本班授权").font(.headline)
                        DatePicker("停止发送时间",selection:$spec.until,displayedComponents:[.date,.hourAndMinute])
                            .environment(\.timeZone,PatrolPlan.calendar.timeZone).environment(\.locale,Locale(identifier:"zh_CN"))
                        Text("最长 24 小时，巡查时段结束、暂停、离开手机工作台或重启后需重新启动。").font(.callout).foregroundStyle(.secondary)
                        Toggle("标准文字 · 已发布的问候、位置和白名单问答",isOn:$spec.text)
                        Toggle("抽奖 · 已核实本期原卡和配文有效，允许分别发送",isOn:$spec.card)
                        Text(HangzhouService.cardTitle+"\n"+ServiceAction.note).font(.callout).foregroundStyle(.secondary).padding(.leading,22)
                        HStack{
                            Toggle("演出时间 · 已核实右图适用，允许转发",isOn:$spec.show)
                            Spacer()
                            if let url=Bundle.main.url(forResource:"show",withExtension:"webp"),let img=NSImage(contentsOf:url){Image(nsImage:img).resizable().scaledToFit().frame(width:146)}
                        }
                        HStack{Text("本人素材会话全名");TextField("请输入本人聊天标题",text:$spec.source).textFieldStyle(.roundedBorder)}
                        Text("本人会话须置顶并在列表可见，打开后能看到所选原素材。保持企微消息列表和全部手机画面可见。无法核对时会转人工。").font(.callout).foregroundStyle(.secondary)
                        Divider()
                        Toggle("已核对设备和企微账号，允许进入外部单聊、清除未读并真实发送",isOn:$allow)
                        if !p.open(hub.now) || hub.paused {Text("请在巡查设置中开启本机巡查，并确认当前在值班时段内。").foregroundStyle(.orange)}
                        else if db.tab != .home || db.park.name != "杭州动物园" || db.park.mode == .assist {Text("请先进入杭州动物园正式园区的手机工作台并启用标准接待。").foregroundStyle(.orange)}
                        if !message.isEmpty {Text(message).foregroundStyle(.orange)}
                        Button("启动本机自动值班"){
                            do{try hub.arm(id,spec,desk:desk,db:db);message=""}catch{message=error.localizedDescription}
                            allow=false
                        }.buttonStyle(.borderedProminent).disabled(!allow || !p.open(hub.now) || hub.paused || (!spec.text && !spec.card && !spec.show) || d?.busy==true)
                    }.frame(maxWidth:.infinity,alignment:.leading).padding(5)
                }
            }
        }.frame(maxWidth:.infinity,alignment:.leading)
    }
}
