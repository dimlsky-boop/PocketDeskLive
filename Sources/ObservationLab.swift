import SwiftUI
import UniformTypeIdentifiers
import FoundationModels

struct LearningLab:View {
    @ObservedObject var db:CareStore
    @ObservedObject var desk:Desk
    @StateObject private var s=DemoSession()
    @State private var chosen=Set<UUID>()
    @State private var gestures=false
    func export(){
        let panel=NSSavePanel()
        panel.allowedContentTypes=[.pdf];panel.nameFieldStringValue="PocketDesk-复盘.pdf"
        panel.prompt="导出所选画面"
        panel.message="仅导出勾选的原画面和分类，不会自动打码。请确认不含个人资料、验证码或私密对话。"
        guard panel.runModal() == .OK,let url=panel.url else{return}
        do{
            let bytes=try DemoExport.pdf(s.draft,s.pictures,chosen)
            try bytes.write(to:url,options:.atomic)
            s.message="已导出到本机，分享前请检查隐私"
        }catch{s.message=error.localizedDescription}
    }
    @State private var action:(()->Void)?
    @State private var prompt=""
    @State private var confirming=false
    @State private var editing:SOP?
    private let timer=Timer.publish(every:0.33,on:.main,in:.common).autoconnect()
    var devices:[DeviceCard]{desk.cards.filter{$0.phone?.ready==true}}
    var saved:[DemoReview]{db.park.observations ?? []}
    var empty:Bool{s.draft.steps.isEmpty}
    func ask(_ title:String,_ fn:@escaping ()->Void){
        prompt=title;action=fn;confirming=true
    }
    func replace(_ fn:@escaping ()->Void){
        if s.dirty {ask("放弃未保存的复盘？",fn)}else{fn()}
    }
    func choose(){
        let p=NSOpenPanel()
        p.allowedContentTypes=[.mpeg4Movie,.quickTimeMovie,UTType(filenameExtension:"m4v") ?? .movie]
        p.allowsMultipleSelection=false;p.canChooseDirectories=false;p.prompt="分析视频"
        if p.runModal() == .OK,let url=p.url {replace{s.run(url)}}
    }
    func store(){
        let name=String(s.draft.name.neat.prefix(56))
        guard !name.isEmpty else{s.message="请填写示范名称";return}
        s.draft.name=name
        if db.storeDemo(s.draft){s.dirty=false;s.message="已保存文字复盘，可在本园区重新打开"}
        else{s.message="未能保存，请检查账本权限"}
    }
    func create(_ rule:SOP){
        var item=rule;item.enabled=false
        let i=db.index,old=db.park.procedures
        db.file.parks[i].procedures=[item]+(old ?? [])
        if db.save(){s.message="已放入「接待 SOP」，待试跑，尚未启用"}
        else {db.file.parks[i].procedures=old;s.message="未能保存 SOP"}
    }
    var history:some View{
        Menu("复盘记录 · \(saved.count)"){
            ForEach(saved){item in
                Button(item.name+" · "+item.created.formatted(date:.numeric,time:.shortened)){replace{s.load(item)}}
            }
            if !saved.isEmpty{
                Divider()
                Menu("删除记录"){
                    ForEach(saved){item in
                        Button(item.name){ask("删除这份文字记录？已生成的 SOP 不受影响。"){
                            if db.storeDemo(item,delete:true){
                                if s.draft.id==item.id{s.load()}
                            }else{s.message="删除失败"}
                        }}
                    }
                }.disabled(db.locked)
            }
        }.frame(width:142).disabled(s.busy || saved.isEmpty)
    }
    var header:some View {
        HStack(spacing:12){
            Text("示范学习").font(.title2.bold())
            Text("本机分析").tagStyle(accent)
            Spacer()
            history
            Button("手势录制与回放"){gestures=true}.disabled(s.busy)
        }.padding(.horizontal,20).frame(height:58)
    }
    func beginPhone(_ serial:String){
        replace{
            guard let k=desk.kit,devices.contains(where:{$0.id==serial}) else{s.message="设备已离线";return}
            s.begin(serial,k)
        }
    }
    var phoneMenu:some View {
        Menu{
            if devices.isEmpty {Text("请先在手机工作台连接安卓设备")}
            ForEach(devices){device in
                let title="\(device.key) · \(device.phone?.model ?? "") · \(device.id)"
                Button(title){beginPhone(device.id)}
            }
            Divider()
            Button("刷新设备"){desk.scan()}.disabled(desk.scanning)
        }label:{Label("在手机上示范",systemImage:"iphone")}.frame(width:160)
    }
    var source:some View {
        HStack(spacing:10){
            if s.recording{
                Button("结束并分析"){s.finish()}.buttonStyle(.borderedProminent).tint(.red)
                Button("取消采集"){s.cancel()}
                Text("仅观察 · "+(devices.first{$0.id==s.device}?.key ?? "已断开")).tagStyle(.orange)
            } else if s.analyzing {
                ProgressView(value:s.fraction).frame(width:165)
                Button("取消分析"){s.cancel()}
            } else {
                Button(action:choose){Label("导入录屏或录像",systemImage:"film")}.buttonStyle(.borderedProminent)
                BindButton(desk:desk)
                phoneMenu
                if !empty {Button("清空"){replace{s.load()}}}
            }
            Spacer()
            Text(s.message.isEmpty ? "单段 ≤ 5 分钟":s.message).font(.callout).foregroundStyle(s.recording ? accent:Color.secondary).lineLimit(2).help(s.message)
        }.padding(.horizontal,20).frame(height:54).background(accent.opacity(0.045))
    }
    func guide(_ icon:String,_ title:String,_ note:String)->some View{
        VStack(alignment:.leading,spacing:12){
            Image(systemName:icon).foregroundStyle(accent).font(.title)
            Text(title).font(.headline)
            Text(note).foregroundStyle(.secondary).lineSpacing(5).fixedSize(horizontal:false,vertical:true)
            Spacer(minLength:0)
        }.slab()
    }
    var welcome:some View{
        VStack(alignment:.leading,spacing:18){
            Text("先示范一次，再逐步复盘").font(.title2.bold())
            HStack(alignment:.top,spacing:14){
                guide("film","已有视频","导入 MP4、MOV 或 M4V。录屏最清楚，外拍时请让手机占满画面，避免反光。")
                guide("hand.tap","直接操作手机","选中已授权的安卓手机。看到实时画面后，照常在手机上操作，结束后点「结束并分析」。")
                guide("checklist","核对步骤","对照关键帧修改动作说明。可将识别出的单一场景套入接待模板，生成停用的 SOP。")
            }.fixedSize(horizontal:false,vertical:true)
            VStack(alignment:.leading,spacing:10){
                Label("试一次抽奖卡片转发",systemImage:"rectangle.stack").font(.headline)
                Text("打开原卡   →   调出转发菜单   →   选择测试会话   →   停在发送确认页").foregroundStyle(accent)
                Text("每个页面停留约 1 秒。请用自己的测试会话，避开密码、验证码和个人资料。").foregroundStyle(.secondary)
            }.slab()
            Text("本页暂停工作台巡查。观察模式不向手机发送手势或文字。分析不读取声音，默认不保存视频或截图。").font(.callout).foregroundStyle(.secondary)
        }.padding(26).frame(maxWidth:1050)
    }
    var preview:some View {
        VStack(spacing:10){
            if s.recording{
                HStack{Circle().fill(.red).frame(width:8,height:8);Text("手机实况 · 只读").bold()}
                if let image=s.feed.image {Image(decorative:image,scale:1).resizable().scaledToFit()}
                else {ProgressView().frame(maxHeight:.infinity)}
                Text("请直接在手机上操作").foregroundStyle(.secondary)
            }else if let key=s.selected,let data=s.pictures[key],let image=NSImage(data:data){
                Image(nsImage:image).resizable().scaledToFit()
                Text("关键画面 · 仅本次可见").font(.caption).foregroundStyle(.secondary)
            }else{
                Image(systemName:"text.document").font(.largeTitle).foregroundStyle(accent)
                Text("仅保留文字步骤").foregroundStyle(.secondary)
            }
        }.padding(12).frame(maxWidth:.infinity,maxHeight:.infinity).background(Color.black.opacity(0.36),in:RoundedRectangle(cornerRadius:14))
    }
    var reviewHeader:some View {
        VStack(alignment:.leading,spacing:10){
            HStack{
                TextField("示范名称",text:$s.draft.name).textFieldStyle(.roundedBorder).onChange(of:s.draft.name){_,n in
                    if n != saved.first(where:{$0.id==s.draft.id})?.name && !empty{s.dirty=true}
                }
                Button("保存复盘"){store()}.disabled(db.locked || empty)
                Button("复制文字"){
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(s.draft.textReport,forType:.string)
                    s.message="已复制文字和备注，不含截图"
                }
            }
            Text(s.draft.assessment).foregroundStyle(accent).fixedSize(horizontal:false,vertical:true)
            ForEach(s.draft.warnings,id:\.self){Text($0).foregroundStyle(.orange)}
            if s.draft.scenes.contains(.unread) {
                Text("本机文字识别失败。可对照画面手动选择分类，或导出所选画面交给助手复盘。").font(.callout).foregroundStyle(.orange)
            }
            if !s.draft.insight.isEmpty {Text(s.draft.insight).textSelection(.enabled)}
            HStack{
                if SystemLanguageModel.default.isAvailable {
                    Button("本机 AI 复盘"){s.summarize()}.disabled(!s.draft.warnings.isEmpty)
                }
                if let rule=s.draft.template {
                    Button("生成 SOP 草稿"){editing=rule}.disabled(db.locked)
                    Text("套用「"+rule.end.rawValue+"」模板").font(.caption).foregroundStyle(.secondary)
                }
            }
            if !s.pictures.isEmpty{
                HStack{
                    Button("导出所选画面 · \(chosen.count)"){export()}.disabled(chosen.isEmpty)
                    Text("PDF 含原画面，请先检查隐私").font(.caption).foregroundStyle(.orange)
                }
            }
            Text("画面分类和动作推测均可修改。请勿在备注里写入客户资料。").font(.caption).foregroundStyle(.secondary)
        }.slab()
    }
    func row(_ step:Binding<DemoMoment>)->some View {
        let item=step.wrappedValue,active=s.selected==item.id
        return VStack(alignment:.leading,spacing:7){
            HStack{
                Button{ s.selected=item.id }label:{
                    Label(item.stamp,systemImage:active ? "eye.fill":"photo").monospacedDigit().foregroundStyle(active ? accent:Color.secondary)
                }.buttonStyle(.plain)
                Picker("画面",selection:step.scene){
                    ForEach(DemoScene.allCases,id:\.self){scene in Text(scene.rawValue).tag(scene)}
                }.labelsHidden().frame(width:135).disabled(item.scene == .blocked && s.draft.warnings.contains(where:{$0.contains("安全提示")}))
                Spacer()
                if s.pictures[item.id] != nil && item.scene != .blocked {
                    Toggle("导出",isOn:Binding(get:{chosen.contains(item.id)},set:{on in
                        if on {chosen.insert(item.id)}else{chosen.remove(item.id)}
                    })).toggleStyle(.checkbox).fixedSize()
                }
                Button{
                    let key=item.id
                    chosen.remove(key)
                    s.draft.steps.removeAll{$0.id==key};s.pictures[key]=nil
                    if s.selected==key {s.selected=s.draft.steps.first?.id}
                    s.dirty=true;s.draft.insight=""
                }label:{Image(systemName:"minus.circle")}.buttonStyle(.plain).disabled(s.draft.steps.count<=1 || item.scene == .blocked).help("移除此步")
            }
            TextField("补充动作或检查事项",text:step.note,axis:.vertical).textFieldStyle(.roundedBorder).lineLimit(1...4)
        }.padding(11).background(active ? accent.opacity(0.09):Color.white.opacity(0.04),in:RoundedRectangle(cornerRadius:10))
        .contentShape(Rectangle()).simultaneousGesture(TapGesture().onEnded{s.selected=item.id})
        .onChange(of:item.scene){_,scene in
            guard let i=s.draft.steps.firstIndex(where:{$0.id==item.id}) else{return}
            if scene == .blocked {chosen.remove(item.id)}
            s.draft.steps[i].note=scene.suggestion;s.draft.insight="";s.dirty=true
        }.onChange(of:item.note){_,_ in s.dirty=true}
    }
    var body:some View{
        VStack(spacing:0){
            header;Divider();source;Divider()
            if s.recording {
                HStack(spacing:26){
                    preview.frame(maxWidth:420)
                    guide("hand.raised","示范进行中","本页只看画面。请在目标页面稍作停留。完成操作后点上方「结束并分析」。离开本页将停止采集并丢弃未保存的画面。").frame(maxWidth:340,maxHeight:230)
                }.padding(20).frame(maxWidth:.infinity,maxHeight:.infinity)
            }else if empty {
                ScrollView{welcome}
            }else{
                HStack(alignment:.top,spacing:16){
                    preview.frame(minWidth:210,idealWidth:305,maxWidth:420)
                    ScrollView {
                        LazyVStack(alignment:.leading,spacing:9){
                            reviewHeader
                            Text("操作时间线 · \(s.draft.steps.count) 步"+(s.dirty ? "    未保存":"")).font(.headline)
                            ForEach($s.draft.steps){step in row(step)}
                        }.padding(.trailing,5)
                    }.frame(minWidth:420)
                }.padding(16).disabled(s.busy)
            }
        }.onReceive(timer){_ in s.tick(online:devices.contains{$0.id==s.device})}
        .onChange(of:s.draft.id){_,_ in chosen.removeAll()}
        .onDisappear{s.cancel()}
        .alert(prompt,isPresented:$confirming){
            Button("取消",role:.cancel){action=nil}
            Button("确定",role:.destructive){let fn=action;action=nil;fn?()}
        }
        .sheet(isPresented:$gestures){
            VStack(spacing:0){
                HStack{Spacer();Button("返回复盘"){gestures=false}}.padding(10)
                GestureLab(db:db,desk:desk)
            }.frame(width:900,height:635).preferredColorScheme(.dark)
        }
        .sheet(item:$editing){rule in FlowEditor(park:db.park,rule:rule,save:create,draftOnly:true)}
    }
}
