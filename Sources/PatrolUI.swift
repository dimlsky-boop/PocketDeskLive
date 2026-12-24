import SwiftUI

struct PatrolBar:View {
    @ObservedObject var hub:PatrolHub
    @ObservedObject var desk:Desk
    @ObservedObject var db:CareStore
    @State private var dutyPanel=false
    let paused:Bool
    let selected:String
    @State private var show=false
    @State private var scanAt=Date.distantPast
    @State private var tick=Timer.publish(every:1,on:.main,in:.common).autoconnect()
    var body:some View {
        HStack(spacing:12){
            Button{show=true}label:{Label("巡查设置",systemImage:"clock.arrow.2.circlepath")}.buttonStyle(.bordered)
            Button{dutyPanel=true}label:{Label("自动值班",systemImage:"bubble.left.and.bubble.right")}.buttonStyle(.bordered).disabled(db.tab == .lab)
            TimingButton().fixedSize()
            if hub.duties.values.contains(where:{$0.active}) {
                Button("停止发送",role:.destructive){hub.endShifts("手动停止")}
            }
            if !hub.failure.isEmpty {Text(hub.failure).foregroundStyle(.orange)}
            else if hub.enabled.isEmpty {Text("按手机设置巡查间隔与值班时段").foregroundStyle(.secondary)}
            else {
                let alerts=hub.running.filter{(hub.clocks[$0]?.result?.unread.count ?? 0)>0}
                let id=alerts.first ?? hub.key(selected).flatMap{hub.enabled.contains($0) ? $0:nil} ?? hub.enabled[0]
                Text(hub.name(id)).bold()
                Text(hub.status(id)).foregroundStyle(alerts.isEmpty ? Color.secondary:.orange)
                if let due=hub.clocks[id]?.due {Text("下次 "+PatrolPlan.clock(due)).monospacedDigit()}
                if alerts.count>1 {Text("共 \(alerts.count) 台待查看").foregroundStyle(.orange)}
            }
            Spacer()
            if !hub.enabled.isEmpty {
                Text("巡查 \(hub.running.count) / \(hub.enabled.count)").monospacedDigit()
                Button(hub.paused ? "恢复巡查":"暂停巡查"){hub.paused.toggle();hub.pulse(desk,blocked:paused)}
            }
        }.font(.callout).lineLimit(1).padding(.horizontal,17).frame(height:42)
        .background(accent.opacity(0.045))
        .onReceive(tick){date in
            if !hub.plans.isEmpty || show || dutyPanel {
                if !desk.busy && !desk.recovering && !paused && !desk.scanning && !desk.hold && (!hub.enabled.isEmpty || show || dutyPanel) && date>=scanAt {
                    desk.scan();scanAt=date.addingTimeInterval(6)
                }
                hub.pulse(desk,blocked:paused,at:date)
            }
        }
        .sheet(isPresented:$dutyPanel){DutyPanel(db:db,hub:hub,desk:desk,initial:selected)}
        .sheet(isPresented:$show){PatrolBoard(hub:hub,desk:desk,initial:hub.key(selected),close:{show=false})}
    }
}

struct PatrolWindow:View {
    @StateObject var hub=PatrolHub()
    @ObservedObject var desk:Desk
    @State private var tick=Timer.publish(every:1,on:.main,in:.common).autoconnect()
    @State private var scanAt=Date.distantPast
    var body:some View {
        PatrolBoard(hub:hub,desk:desk,initial:nil,close:nil)
            .onAppear{desk.auto=false;desk.scan();scanAt=Date().addingTimeInterval(6)}
            .onReceive(tick){date in
                if date>=scanAt {desk.scan();scanAt=date.addingTimeInterval(6)}
                hub.pulse(desk,blocked:false,at:date)
            }
    }
}

struct PatrolBoard:View {
    @ObservedObject var hub:PatrolHub
    @ObservedObject var desk:Desk
    let initial:String?
    let close:(()->Void)?
    @State var selection:String?
    @AppStorage("alertSound55") var sound=true
    var body:some View {
        VStack(alignment:.leading,spacing:16) {
            HStack(spacing:12){
                Image(systemName:"clock.arrow.2.circlepath").font(.title).foregroundStyle(accent)
                VStack(alignment:.leading,spacing:3){
                    Text("手机巡查").font(.title2.bold())
                    Text("北京时间  "+PatrolPlan.clock(hub.now)+"   ·   已连接 \(hub.phones.count) 台").font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                }
                Spacer()
                Toggle("提示音",isOn:$sound).toggleStyle(.switch).controlSize(.small)
                Button(hub.paused ? "恢复全部":"暂停全部"){hub.paused.toggle()}.disabled(hub.enabled.isEmpty)
                Button{desk.scan()}label:{Image(systemName:"arrow.clockwise")}.help("刷新设备").disabled(desk.scanning)
                if let close {Button("完成",action:close).keyboardShortcut(.cancelAction)}
            }
            if close==nil {Text("独立巡查窗口仅支持只读。要自动值班，请退出其他版本并重新打开 5.14。").font(.callout).foregroundStyle(.secondary)}
            if !hub.failure.isEmpty {Text(hub.failure).foregroundStyle(.orange)}
            if hub.connected.count>hub.phones.count {Text("正在核对设备身份。无法核实时不套用其他手机的设置，15 秒后重试。").font(.callout).foregroundStyle(.orange)}
            HStack(spacing:18) {
                VStack(alignment:.leading,spacing:12) {
                    HStack {Text("安卓设备").bold();Spacer();Text("\(hub.enabled.count) 台已开启").font(.caption).foregroundStyle(.secondary)}
                    ScrollView {
                        VStack(spacing:8) {
                            ForEach(hub.identities,id:\.self){id in
                                let p=hub.plan(id)
                                let c=hub.clocks[id]
                                let selected=(selection ?? initial ?? hub.identities.first)==id
                                let bad=c?.result?.reason != nil || hub.phones[id]==nil || !(c?.result?.unread.isEmpty ?? true)
                                Button {selection=id} label:{
                                    VStack(alignment:.leading,spacing:7){
                                        HStack{Image(systemName:"iphone");Text(hub.name(id)).fontWeight(.semibold).lineLimit(1);Spacer()
                                            Text(p.enabled ? "\(p.seconds) 秒":"关闭").font(.caption.monospacedDigit())}
                                        Text(hub.status(id)).font(.callout).foregroundStyle(bad ? Color.orange:Color.secondary).lineLimit(2)
                                        if p.enabled,let next=c?.due {Text("下次 "+PatrolPlan.clock(next)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)}
                                    }.padding(12).frame(maxWidth:.infinity,alignment:.leading)
                                        .background(selected ? accent.opacity(0.13):.white.opacity(0.04),in:RoundedRectangle(cornerRadius:10))
                                        .overlay(RoundedRectangle(cornerRadius:10).stroke(selected ? accent.opacity(0.6):Color.clear))
                                        .contentShape(Rectangle())
                                }.buttonStyle(.plain)
                            }
                        }
                    }
                }.frame(width:233)
                Divider()
                if let id=selection ?? initial ?? hub.identities.first,hub.identities.contains(id) {
                    PatrolForm(hub:hub,id:id).id(id)
                }else{
                    ContentUnavailableView("等待已授权的安卓手机",systemImage:"iphone.radiowaves.left.and.right",description:Text(desk.banner))
                }
            }
            Divider()
            Label("普通巡查只读。另行启动自动值班后会进入会话并发送，修改排班将停止本机发送。",systemImage:"eye").font(.callout).foregroundStyle(.secondary)
        }.padding(22).frame(minWidth:820,idealWidth:870,minHeight:565,idealHeight:610)
        .background(Color(red:0.063,green:0.077,blue:0.103)).preferredColorScheme(.dark).tint(accent)
        .onChange(of:hub.identities,initial:true){_,ids in
            if let selection,ids.contains(selection){return}
            selection=initial.flatMap{ids.contains($0) ? $0:nil} ?? ids.first
        }
    }
}

struct PatrolForm:View {
    @ObservedObject var hub:PatrolHub
    let id:String
    @State private var draft:PatrolPlan
    @State private var interval:String
    @State private var chatInterval:String
    @State private var message=""
    init(hub:PatrolHub,id:String) {
        self.hub=hub;self.id=id
        let p=hub.plan(id)
        _draft=State(initialValue:p);_interval=State(initialValue:String(p.seconds));_chatInterval=State(initialValue:String(p.chatSeconds))
    }
    private var candidate:PatrolPlan {
        var p=draft
        p.seconds=Int(interval) ?? 0
        p.chatSeconds=Int(chatInterval) ?? 0
        return p
    }
    private func time(_ path:WritableKeyPath<PatrolPlan,Int>)->Binding<Date> {
        let cal=PatrolPlan.calendar
        return Binding(get:{cal.startOfDay(for:hub.now).addingTimeInterval(Double(draft[keyPath:path]*60))},set:{d in
            draft[keyPath:path]=cal.component(.hour,from:d)*60+cal.component(.minute,from:d)
        })
    }
    private var limit:Binding<Bool> {
        Binding(get:{draft.expires != nil},set:{on in
            let six=PatrolPlan.calendar.startOfDay(for:hub.now).addingTimeInterval(18*3600)
            draft.expires=on ? (six>hub.now ? six:hub.now.addingTimeInterval(3600)):nil
        })
    }
    var body:some View {
        let clock=hub.clocks[id]
        let plan=candidate
        VStack(alignment:.leading,spacing:13){
            HStack {
                VStack(alignment:.leading,spacing:3){
                    Text(hub.name(id)).font(.title3.bold())
                    Text("设备标识  "+String(id.prefix(8))).font(.caption.monospaced()).foregroundStyle(.secondary)
                }
                Spacer()
                Toggle("启用巡查",isOn:$draft.enabled).toggleStyle(.switch)
            }
            Grid(alignment:.leading,horizontalSpacing:18,verticalSpacing:12){
                GridRow {
                    Text("列表间隔")
                    HStack{
                        TextField("秒数",text:$interval).frame(width:64).accessibilityLabel("列表间隔秒数")
                        Text("秒")
                        ForEach([15,30,60,120],id:\.self){n in Button("\(n) 秒"){interval=String(n)}.controlSize(.small).tint(interval==String(n) ? accent:.secondary)}
                    }
                }
                GridRow {
                    Text("单聊间隔")
                    HStack{
                        TextField("秒数",text:$chatInterval).frame(width:64).accessibilityLabel("单聊间隔秒数")
                        Text("秒").padding(.trailing,6)
                        Text("仅在另行启动单聊接待后使用").font(.caption).foregroundStyle(.secondary)
                    }
                }
                GridRow {
                    Text("值班时段")
                    Picker("范围",selection:$draft.allDay){
                        Text("全天").tag(true);Text("每天指定时段").tag(false)
                    }.labelsHidden().pickerStyle(.segmented).frame(width:211)
                }
                if !draft.allDay {
                    GridRow {
                        Text("起止时间")
                        HStack{
                            DatePicker("开始",selection:time(\.start),displayedComponents:.hourAndMinute).labelsHidden().accessibilityLabel("开始时间")
                            Text(draft.start>draft.end ? "至次日":"至")
                            DatePicker("结束",selection:time(\.end),displayedComponents:.hourAndMinute).labelsHidden().accessibilityLabel("结束时间")
                        }
                    }
                }
                GridRow {
                    Toggle("到期停止",isOn:limit).toggleStyle(.checkbox)
                    if draft.expires != nil {
                        DatePicker("停止时间",selection:Binding(get:{draft.expires ?? hub.now},set:{draft.expires=$0}),displayedComponents:[.date,.hourAndMinute]).labelsHidden()
                    }else{Text("每天重复，直到关闭").font(.callout).foregroundStyle(.secondary)}
                }
            }.textFieldStyle(.roundedBorder).environment(\.timeZone,PatrolPlan.calendar.timeZone).environment(\.locale,Locale(identifier:"zh_CN"))
            Divider()
            VStack(alignment:.leading,spacing:7){
                HStack{Text(hub.status(id)).font(.headline);Spacer();Text("已检查 \(clock?.count ?? 0) 次").font(.caption)}
                HStack{
                    Text("上次 "+(clock?.completed.map{PatrolPlan.clock($0)} ?? "—"))
                    Spacer()
                    if let due=clock?.due {
                        Text("下次 "+(PatrolPlan.calendar.isDate(due,inSameDayAs:hub.now) ? "":"明天 ")+PatrolPlan.clock(due))
                    }else{Text("下次 —")}
                }.font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                Text("当前设置   "+(hub.plan(id).enabled ? "\(hub.plan(id).seconds) 秒  ·  "+hub.plan(id).summary : "未开启")).font(.caption).foregroundStyle(.secondary)
            }.slab()
            Spacer(minLength:0)
            HStack{
                if !plan.valid {Text("间隔须为 5–3600 整秒，起止时间不能相同。").foregroundStyle(.orange)}
                else if plan.enabled && plan.expires.map({$0<=hub.now}) == true {Text("请更新到期时间。").foregroundStyle(.orange)}
                else {Text(plan != hub.plan(id) ? "更改未保存，切换设备会放弃修改":message).foregroundStyle(.secondary)}
                Spacer()
                Button("保存到本机"){
                    do {try hub.save(id,plan);message="已保存到 "+hub.name(id)}
                    catch {message="保存失败："+error.localizedDescription}
                }.buttonStyle(.borderedProminent).disabled(!plan.valid || (plan.enabled && (plan.expires.map{$0<=hub.now} ?? false)) || !hub.failure.isEmpty)
            }.font(.callout)
        }.padding(.vertical,4).frame(maxWidth:.infinity,alignment:.leading)
    }
}
