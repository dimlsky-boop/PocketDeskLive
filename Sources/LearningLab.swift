import SwiftUI
import AppKit

private struct FarmScene:View {
    let stage:FarmStage
    var body:some View{
        Canvas { g,size in
            g.scaleBy(x:size.width/720,y:size.height/540)
            func box(_ x:Double,_ y:Double,_ w:Double,_ h:Double,_ r:Double,_ color:Color) {
                g.fill(Path(roundedRect:CGRect(x:x,y:y,width:w,height:h),cornerRadius:r),with:.color(color))
            }
            func oval(_ x:Double,_ y:Double,_ w:Double,_ h:Double,_ c:Color){
                g.fill(Path(ellipseIn:CGRect(x:x,y:y,width:w,height:h)),with:.color(c))
            }
            func caption(_ s:String,_ x:Double,_ y:Double,_ n:Double,_ color:Color){
                g.draw(Text(s).font(.system(size:n,weight:.bold,design:.rounded)).foregroundColor(color),at:CGPoint(x:x,y:y))
            }
            let green=Color(red:0.12,green:0.38,blue:0.24)
            let soil=Color(red:0.45,green:0.24,blue:0.14)
            box(0,0,720,540,0,Color(red:0.59,green:0.85,blue:0.94))
            oval(567,18,84,84,.yellow.opacity(0.45));oval(576,27,66,66,.yellow)
            for x in [86.0,387.0] {
                oval(x,50,110,32,.white.opacity(0.87));oval(x+30,32,50,48,.white.opacity(0.92))
            }
            oval(-100,84,600,252,Color(red:0.34,green:0.68,blue:0.48))
            oval(304,66,560,286,Color(red:0.25,green:0.57,blue:0.37))
            box(0,149,720,400,0,Color(red:0.61,green:0.79,blue:0.34))
            for i in 0..<16 {box(Double(i)*48,118,13,57,6,Color(red:1,green:0.87,blue:0.61))}
            box(0,133,720,10,0,Color(red:1,green:0.87,blue:0.61))
            box(36,174,648,224,30,green.opacity(0.6))
            box(36,166,648,224,30,Color(red:0.98,green:0.72,blue:0.40))
            box(46,176,628,202,24,soil)
            for j in 0..<2{
                let y=239.0+Double(j)*96
                box(58,y-48,604,76,23,stage == .growing ? Color.black.opacity(0.18):Color.orange.opacity(0.26))
                for i in 0..<5{
                    let x=119.0+Double(i)*120
                    oval(x-38,y-8,76,24,.black.opacity(0.26))
                    if stage == .ripe{
                        var p=Path()
                        p.move(to:CGPoint(x:x-27,y:y-12))
                        p.addCurve(to:CGPoint(x:x+27,y:y-12),control1:CGPoint(x:x-29,y:y-46),control2:CGPoint(x:x+29,y:y-46))
                        p.addQuadCurve(to:CGPoint(x:x+3,y:y+26),control:CGPoint(x:x+21,y:y+16))
                        p.addQuadCurve(to:CGPoint(x:x-27,y:y-12),control:CGPoint(x:x-21,y:y+15))
                        g.fill(p,with:.color(.orange))
                        box(x-20,y-15,20,5,2,.yellow.opacity(0.8));box(x+4,y-3,16,5,2,soil.opacity(0.45))
                    }
                    if stage == .ripe || stage == .growing{
                        let top=y-(stage == .ripe ? 31:2)
                        oval(x-7,top-33,15,36,.green)
                        oval(x-27,top-20,27,19,Color(red:0.65,green:0.91,blue:0.24))
                        oval(x,top-20,27,19,Color(red:0.42,green:0.83,blue:0.18))
                    }
                    if stage == .sown {oval(x-10,y-5,20,14,.yellow)}
                }
            }
            if stage == .sown{
                box(142,250,436,54,27,green)
                caption("从左向右滑动浇水   →",360,276,26,.white)
            }
            for i in 0..<2{
                let x=43.0+Double(i)*331.0
                let active=(i==0 && stage == .ripe) || (i==1 && stage == .bare)
                box(x,420,303,91,25,green)
                box(x,412,303,89,25,active ? Color.yellow:Color(red:0.81,green:0.9,blue:0.65))
                caption(i==0 ? "收 获":"播 种",x+151,455,32,green)
            }
        }.clipped().accessibilityLabel(stage.instruction)
    }
}
private struct TrainingSurface:View {
    @ObservedObject var r:TapeRunner
    @State private var started:Date?
    @State private var point:CGPoint?
    var body:some View{
        GeometryReader { geo in
            if let f=r.frame {
                let rect=TouchMap(CGSize(width:f.width,height:f.height),in:geo.size).rect
                ZStack{
                    if let farm=f.farm {FarmScene(stage:farm)}
                    else if let img=f.picture {Image(decorative:img,scale:1).resizable()}
                    if let point=point {Circle().stroke(.white,lineWidth:3).background(.mint.opacity(0.5),in:Circle()).frame(width:26,height:26).position(point)}
                }.frame(width:rect.width,height:rect.height).contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance:0).onChanged{v in
                    guard r.recording,!r.working else{return}
                    if started==nil {started=v.time}
                    point=v.location
                }.onEnded{v in
                    defer{started=nil;point=nil}
                    guard let start=started,r.recording,!r.working else{return}
                    let a=TapSpot(x:v.startLocation.x/rect.width,y:v.startLocation.y/rect.height)
                    let b=TapSpot(x:v.location.x/rect.width,y:v.location.y/rect.height)
                    guard a.valid,b.valid else{r.note="手势超出画面，请重试。";return}
                    r.captureGesture(.gesture(a,b,duration:v.time.timeIntervalSince(start)))
                }).position(x:rect.midX,y:rect.midY)
            }else{Text(r.working ? "正在读取画面…":"请打开目标应用并刷新画面").foregroundStyle(.secondary).frame(maxWidth:.infinity,maxHeight:.infinity)}
        }.background(.black.opacity(0.24)).clipShape(RoundedRectangle(cornerRadius:12))
    }
}
private struct StepLine:View{
    let step:TapeStep
    let number:Int
    @ObservedObject var r:TapeRunner
    var isWait:Bool {step.move.kind == .wait}
    var current:Bool {r.playing && r.index==number}
    var seconds:Binding<Int>{
        Binding(get:{isWait ? step.move.ms/1000:step.settle},set:{v in
            guard let i=r.tape.steps.firstIndex(where:{$0.id==step.id}),!r.occupied else{return}
            if isWait{r.tape.steps[i].move.ms=min(86400,max(1,v))*1000}
            else{r.tape.steps[i].settle=min(60,max(1,v))}
            r.dirty=true
        })
    }
    var body:some View{
        HStack(spacing:9){
            Text("\(number+1)").font(.caption.monospacedDigit()).frame(width:23,height:23).background(accent.opacity(0.14),in:Circle()).foregroundStyle(accent)
            Image(systemName:isWait ? "timer":step.move.kind == .drag ? "arrow.right":"hand.tap").frame(width:18)
            VStack(alignment:.leading,spacing:2){
                Text(step.label).lineLimit(1)
                if !step.valid {Text("无明显变化，请删除重录").foregroundStyle(.orange).font(.caption)}
                else if !isWait {Text("\(step.move.kind.rawValue) · \(Int(step.move.from.x*100))%, \(Int(step.move.from.y*100))%").font(.caption).foregroundStyle(.secondary)}
            }
            Spacer()
            Text(isWait ? "等待":"动作后").font(.caption).foregroundStyle(.secondary)
            TextField("",value:seconds,format:.number.grouping(.never)).frame(width:48).multilineTextAlignment(.trailing)
            Text("秒").font(.caption)
            Button {r.tape.steps.removeAll{$0.id==step.id};r.dirty=true}label:{Image(systemName:"minus.circle")}.buttonStyle(.plain).help("删除此步")
        }.padding(.horizontal,9).frame(height:48).background(current ? accent.opacity(0.22):Color.white.opacity(0.045),in:RoundedRectangle(cornerRadius:8)).disabled(r.occupied)
    }
}

struct GestureLab:View {
    @ObservedObject var db:CareStore
    @ObservedObject var desk:Desk
    @StateObject private var r=TapeRunner()
    @State private var source="demo"
    @State private var wait=3
    @State private var question=""
    @State private var detail=""
    @State private var confirm=false
    @State private var proceed:(()->Void)?
    private let clock=Timer.publish(every:0.5,on:.main,in:.common).autoconnect()
    var available:[DeviceCard]{desk.cards.filter{$0.phone?.ready==true}.sorted{Phone.virtual($0.id) && !Phone.virtual($1.id)}}
    var saved:[ActionTape]{(db.park.tapes ?? []).filter{$0.binding==r.device}}
    var locked:Bool {r.occupied || r.recording}
    func ask(_ title:String,_ message:String,_ fn:@escaping ()->Void){
        question=title;detail=message;proceed=fn;confirm=true
    }
    func replace(_ fn:@escaping ()->Void){
        if r.dirty{ask("放弃未保存的修改？","当前的示范和参数将被替换。",fn)}else{fn()}
    }
    func select(_ id:String){
        guard !locked,id != source else{return}
        replace{
            if id=="demo"{source=id;r.attach(FarmBoard())}
            else if let k=desk.kit,available.contains(where:{$0.id==id}){
                source=id;r.attach(AndroidBoard(k,id));r.refresh()
            }
        }
    }
    func save(_ new:Bool=false){
        var t=r.tape
        if new {t.id=UUID()}
        t.name=String(t.name.neat.prefix(60));t.created=Date()
        let old=db.park.tapes,i=db.index
        var list=old ?? [];list.removeAll{$0.id==t.id};list.insert(t,at:0)
        db.file.parks[i].tapes=list
        if db.save(){r.tape=t;r.dirty=false;r.note="已保存「"+t.name+"」。"}
        else{db.file.parks[i].tapes=old;r.note="写入失败，请检查存储权限。"}
    }
    func play(_ once:Bool){
        if r.demo{r.start(once:once);return}
        ask("向已选设备发送真实手势？","\(source) · \(r.tape.app)\n\(r.tape.name) · \(r.tape.steps.count) 步 × \(once ? 1:r.tape.rounds) 轮\n请确认起始画面、应用授权和操作范围。只在允许自动化的应用中使用，避开交易和通讯。"){r.start(once:once)}
    }
    var header:some View{
        HStack(spacing:12){
            Text("示范学习").font(.title2.bold())
            TimingButton().disabled(locked)
            Spacer()
            Picker("操作对象",selection:Binding(get:{source},set:{select($0)})){
                Text("练习农场").tag("demo")
                ForEach(available){c in Text("\(c.key) · \(c.phone?.model ?? "") · \(c.id)").tag(c.id)}
                if source != "demo" && !available.contains(where:{$0.id==source}){Text("设备离线").tag(source)}
            }.frame(width:258).disabled(locked)
            Button{desk.scan()}label:{Image(systemName:"arrow.clockwise")}.disabled(locked || desk.scanning).help("扫描已授权的安卓模拟器和手机")
            Menu("载入示范 · \(saved.count)"){
                if r.demo{Button("范例 · 胡萝卜"){replace{r.load(FarmStage.example)}}}
                ForEach(saved){s in Button(s.name+" · "+s.created.formatted(date:.numeric,time:.shortened)){replace{r.load(s)}}}
                if !saved.isEmpty{
                    Divider()
                    Menu("删除已保存的示范"){
                        ForEach(saved){s in Button(s.name+" · "+s.created.formatted(date:.numeric,time:.shortened)){
                            ask("删除「"+s.name+"」？","仅删除本园区的这份示范。"){db.change{$0.tapes?.removeAll{$0.id==s.id}}}
                        }}
                    }
                }
            }.frame(width:145).disabled(locked)
        }.padding(.horizontal,20).frame(height:62)
    }
    var controls:some View{
        HStack{
            if r.recording {
                Button("结束录制"){r.finishRecord()}.buttonStyle(.borderedProminent).tint(.red).disabled(r.working)
                TextField("秒",value:$wait,format:.number.grouping(.never)).frame(width:50)
                Button("添加等待（秒）"){r.waitStep(wait)}.disabled(r.working || !(1...86400).contains(wait))
            }else if r.playing {
                Button(r.paused ? "继续":"暂停"){r.pause()}.buttonStyle(.borderedProminent)
            }else{
                Button{replace{
                    if r.demo{r.record()}
                    else{ask("录制将同步操作设备","\(source) · \(r.frame?.app ?? "")\n请在左侧画面操作。每个手势都会立即发送，请确认应用允许录制并避开敏感页面。"){r.record()}}
                }}label:{Label("录制",systemImage:"record.circle").foregroundStyle(.pink)}
                    .disabled(r.working || r.frame==nil)
                Button("试跑一轮"){play(true)}.disabled(!r.canRun)
                Button{play(false)}label:{Label("循环执行",systemImage:"repeat")}.buttonStyle(.borderedProminent).disabled(!r.canRun)
            }
            Spacer()
            if locked{Button("停止"){r.stop()}.foregroundStyle(.orange)}
        }
    }
    var monitor:some View {
        VStack(alignment:.leading,spacing:12){
            HStack{
                Label(r.demo ? "练习农场":source,systemImage:r.demo ? "leaf.fill":"iphone").font(.headline).lineLimit(1)
                Spacer()
                if r.recording {Text("录制中").tagStyle(.pink)}
                else if let farm=r.frame?.farm{Text(farm.title).tagStyle(accent)}
                if r.demo{Button("重置"){r.resetFarm()}.disabled(locked)}
                else{Button("刷新画面"){r.refresh()}.disabled(r.occupied)}
            }
            if r.demo {TrainingSurface(r:r).aspectRatio(4.0/3.0,contentMode:.fit)}
            else {TrainingSurface(r:r).frame(height:420)}
            if let farm=r.frame?.farm {
                Text(r.recording ? farm.instruction:"收获 → 播种 → 向右滑动浇水 → 等待成熟").font(.callout).foregroundStyle(.secondary)
            }else{
                Text(r.frame?.app ?? "等待设备就绪").lineLimit(1).font(.caption)
                Text(r.frame.map{!r.tape.steps.isEmpty && !r.tape.accepts($0)} == true ? "设备、应用窗口或尺寸与示范不同，请回到起始页再刷新。":"这里的手势会真实执行。画面按步骤刷新，录制期间可手动刷新。").font(.caption).foregroundStyle(.orange)
            }
            controls
            Divider()
            HStack{
                Circle().fill(r.failed ? .orange:accent).frame(width:8,height:8)
                Text(r.paused ? "已暂停，已发送的动作可能仍在完成":r.working ? "正在核对画面…":r.note).fixedSize(horizontal:false,vertical:true)
                Spacer()
                if r.countdown>0 {Text("\(r.countdown) 秒").monospacedDigit().foregroundStyle(accent)}
            }
            if r.failed {
                HStack{
                    Button("本机 AI 排查"){r.diagnose()}.disabled(r.reporting)
                    Button("复制 Skydive 求助说明"){let p=NSPasteboard.general;p.clearContents();p.setString(r.brief,forType:.string);r.advice="已复制文字说明，未发送。"}
                }
                if !r.advice.isEmpty {Text(r.advice).font(.callout)}
            }
        }.slab()
    }
    func numeric(_ name:String,_ key:WritableKeyPath<ActionTape,Int>,_ limit:Int)->some View{
        VStack(alignment:.leading,spacing:5){
            Text(name).font(.caption).foregroundStyle(.secondary)
            TextField(name,value:Binding(get:{r.tape[keyPath:key]},set:{r.tape[keyPath:key]=max(1,min(limit,$0));r.dirty=true}),format:.number.grouping(.never))
                .textFieldStyle(.roundedBorder).help("1 – \(limit)")
        }.frame(maxWidth:.infinity).disabled(r.occupied)
    }
    var editor:some View{
        VStack(alignment:.leading,spacing:12){
            HStack{
                Text("操作步骤").font(.headline)
                Text("\(r.tape.steps.count) 步").tagStyle(.secondary)
                Spacer()
                if r.dirty {Text("未保存").font(.caption).foregroundStyle(.orange)}
                if saved.contains(where:{$0.id==r.tape.id}){Button("另存"){save(true)}.disabled(locked || !r.tape.runnable)}
                Button("保存"){save()}.disabled(locked || !r.tape.runnable)
            }
            TextField("示范名称",text:Binding(get:{r.tape.name},set:{r.tape.name=$0;r.dirty=true})).textFieldStyle(.roundedBorder).disabled(r.occupied)
            if r.tape.steps.isEmpty {
                Text("点「录制」，在左侧依次点击、长按或滑动。停顿满 2 秒会自动加入等待步骤。").foregroundStyle(.secondary).frame(height:115)
            }else{
                ScrollViewReader { reader in
                    ScrollView{
                        VStack(spacing:6){
                            ForEach(Array(r.tape.steps.enumerated()),id:\.element.id){i,s in
                                StepLine(step:s,number:i,r:r).id(i)
                            }
                        }
                    }.frame(height:210)
                    .onChange(of:r.index){_,i in reader.scrollTo(i)}
                    .onChange(of:r.tape.steps.count){_,n in if n>0 && r.recording{reader.scrollTo(n-1)}}
                }
            }
            Divider()
            Text("循环设置").font(.headline)
            HStack(spacing:14){
                numeric("执行轮数",\.rounds,10000)
                numeric("轮间隔（秒）",\.gap,86400)
                numeric("校验重试（次）",\.timeout,60)
            }
            Text("等待时不取图。页面不符会每秒复查，超限即停，手势不重发。切换页面将停止任务。").font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
        }.slab()
    }
    var stats:some View {
        VStack(alignment:.leading,spacing:10){
            HStack{
                Text("本次执行").font(.headline)
                Spacer()
                Text("完成 \(r.completed) 轮  ·  \(r.actions) 次手势  ·  \(r.checks) 次核对").monospacedDigit().font(.callout)
            }
            if let s=r.log.first {Text(s).font(.caption).foregroundStyle(.secondary).lineLimit(2)}
            if let reports=db.park.runHistory,!reports.isEmpty{
                DisclosureGroup("最近记录 · \(reports.count)"){
                    ForEach(reports){v in
                        HStack{
                            Text(v.date.formatted(date:.numeric,time:.shortened))
                            Text(v.name).lineLimit(1);Spacer()
                            Text("\(v.rounds) 轮 · "+v.status)
                        }.font(.caption).foregroundStyle(.secondary)
                    }
                }.font(.callout)
            }
        }.slab()
    }
    var body:some View{
        VStack(spacing:0){
            header
            Divider()
            ScrollView{
                HStack(alignment:.top,spacing:16){
                    monitor.frame(minWidth:386,maxWidth:610)
                    VStack(spacing:14){editor;stats}.frame(minWidth:368,maxWidth:580)
                }.padding(18).frame(maxWidth:.infinity)
            }
        }.onReceive(clock){_ in r.tickFarm()}
        .onAppear{
            let key=db.park.id
            r.onReport={ [weak db] report in
                guard let db=db,let i=db.file.parks.firstIndex(where:{$0.id==key}) else{return}
                let history=db.file.parks[i].runHistory ?? []
                db.file.parks[i].runHistory=Array(([report]+history).prefix(50));db.save()
            }
        }
        .onDisappear{r.stop()}
        .onChange(of:available.map(\.id)){_,ids in
            if !r.demo && !ids.contains(source){r.stop();r.frame=nil;r.note="设备已离线，任务停止。"}
        }
        .alert(question,isPresented:$confirm){
            Button("取消",role:.cancel){proceed=nil}
            Button("确认"){let fn=proceed;proceed=nil;fn?()}
        }message:{Text(detail)}
    }
}
