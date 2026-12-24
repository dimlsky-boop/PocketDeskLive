import SwiftUI
import Foundation

// The hierarchy lives in memory only. Never execute labels as input or commands.
struct WeNode {
    var value:String
    var bounds:CGRect
    var editor:Bool
    var focused:Bool
    var active:Bool
    var picture=false
}
final class WeScreen:NSObject,XMLParserDelegate {
    private(set) var nodes=[WeNode]()
    private var labels=[String]()
    private var foreign=false
    let size:CGSize
    init(_ size:CGSize){self.size=size}
    func parser(_ parser:XMLParser,didStartElement el:String,namespaceURI:String?,qualifiedName:String?,attributes a:[String:String]){
        guard el=="node" else{return}
        let value=a["text"] ?? "",desc=a["content-desc"] ?? ""
        if !value.isEmpty {labels.append(value)}
        if !desc.isEmpty {labels.append(desc)}
        guard a["package"]=="com.tencent.wework" else{foreign=true;return}
        let bounds=a["bounds"] ?? ""
        guard bounds.range(of:#"^\[\d+,\d+\]\[\d+,\d+\]$"#,options:.regularExpression) != nil else{return}
        let v=bounds.split(whereSeparator:{!$0.isNumber}).compactMap{Double($0)}
        guard v.count==4,v[2]>v[0],v[3]>v[1],v[2]<=size.width,v[3]<=size.height else{return}
        let rect=CGRect(x:v[0],y:v[1],width:v[2]-v[0],height:v[3]-v[1])
        let edit=a["class"]?.hasSuffix("EditText")==true
        nodes.append(WeNode(value:edit || !value.isEmpty ? value:desc,bounds:rect,editor:edit,focused:a["focused"]=="true",active:a["enabled"]=="true" && a["password"] != "true",picture:a["class"]?.hasSuffix("ImageView")==true))
    }
    static func read(_ data:Data,size:CGSize)throws->WeScreen{
        let failure=Issue("无法读取企微控件，请核实前台应用、解锁状态和竖屏方向。")
        guard size.height>size.width,size.width>100,data.count<4_000_000,
              let start=data.range(of:Data("<hierarchy".utf8))?.lowerBound,
              let end=data.range(of:Data("</hierarchy>".utf8))?.upperBound,end>start else{throw failure}
        let p=XMLParser(data:Data(data[start..<end]))
        let page=WeScreen(size);p.delegate=page;p.shouldResolveExternalEntities=false
        guard p.parse(),!page.nodes.isEmpty,!page.foreign else{throw failure}
        try Reading.checkSafety(page.labels.map{Line(text:$0,rect:.zero)})
        guard !page.labels.contains(where:{s in ["登录密码","同意并继续","滑动验证","身份验证","账号保护"].contains(where:s.contains)}) else{throw Issue("检测到安全提示，已停止。")}
        return page
    }
    static func validTitle(_ text:String)->Bool {
        text.neat==text && (2...48).contains(text.count) && !["群聊","选择联系人","选择会话","发送给","通讯录","企业微信","转发","搜索","消息","工作台"].contains(where:text.contains) &&
        text.range(of:"[（(][0-9]+[）)]",options:.regularExpression)==nil && text.rangeOfCharacter(from:.controlCharacters)==nil
    }
    var editors:[WeNode]{nodes.filter{$0.editor}}
    static func timestamp(_ text:String)->Bool {
        text.neat.range(of:#"^((昨天|今天|前天|星期[一二三四五六日]|周[一二三四五六日]|[0-9]{1,2}月[0-9]{1,2}日)\s*)?(上午|下午|晚上|中午|凌晨)?\s*([01]?[0-9]|2[0-3])[:：][0-5][0-9]$"#,options:.regularExpression) != nil
    }
    func header()throws->String{
        let rows=nodes.filter{ n in
            guard !n.editor,!["@微信","微信"].contains(n.value),Self.validTitle(n.value),!Self.timestamp(n.value) else{return false}
            return n.bounds.minY/size.height<0.104 && n.bounds.midY/size.height<0.100 && abs(n.bounds.midX/size.width-0.5)<0.16
        }
        guard rows.count==1,editors.count==1 else{throw Issue("检测到 \(rows.count) 个标题、\(editors.count) 个输入框。请核对单聊和文字模式。")}
        return rows[0].value
    }
    func listTarget(_ title:String)throws->CGPoint {
        guard Self.validTitle(title),editors.isEmpty,
              nodes.contains(where:{$0.value=="通讯录" && $0.bounds.midY>size.height*0.83}),
              nodes.contains(where:{$0.value=="消息" && $0.bounds.midY>size.height*0.83}),
              !nodes.contains(where:{["选择联系人","发送给","转发给","多选"].contains($0.value)}) else{throw Issue("当前不是可确认的企微消息列表，请手动进入自聊。")}
        let hits=nodes.filter{$0.value==title && $0.active && $0.bounds.midX<size.width*0.70 && $0.bounds.midY>size.height*0.13 && $0.bounds.midY<size.height*0.88}
        guard hits.count==1 else{throw Issue("列表中找不到唯一自聊名称。请手动进入，未点击。")}
        return CGPoint(x:hits[0].bounds.midX,y:hits[0].bounds.midY)
    }
    var signature: String {
        nodes.map { node in
            let r = node.bounds
            return "\(node.value)|\(Int(r.minX))|\(Int(r.minY))|\(Int(r.width))|\(Int(r.height))|\(node.editor ? 1 : 0)|\(node.focused ? 1 : 0)"
        }.joined(separator: "\n")
    }

    func field(_ name:String,expect:String="",focus:Bool=false)throws->WeNode{
        guard try header()==name,let input=editors.first,input.active,input.bounds.width>size.width*0.24,input.bounds.midY>size.height*0.35 else{throw Issue("会话或输入框与目标不符，已停下。")}
        guard input.value==expect || (expect.isEmpty && !focus && !input.focused && ["发消息或按住...","发消息或按住…","发消息或按住说话"].contains(input.value)) else{throw Issue(expect.isEmpty ? "输入框中已有文字，保留原草稿。":"未能确认草稿完全一致，勿重复执行。")}
        guard !focus || input.focused else{throw Issue("输入框未获得焦点，请检查手机。")}
        return input
    }
}

extension PhoneFeed {
    @MainActor func hierarchy()async throws->WeScreen {
        guard let k=taskKit,let size=taskSize, fresh else{throw Issue("请等待视频和屏幕尺寸就绪。")}
        let key=taskDevice,version=epoch
        let result=try await Task.detached(priority:.userInitiated){
            guard let data=PhoneFeed.call(k,key,["shell","-tt","uiautomator","dump","/dev/tty"]) else{throw Issue("无法获取手机控件，请手动核对画面。")}
            return try WeScreen.read(data,size:size)
        }.value
        guard version==epoch,fresh,taskSize==size,taskDevice==key else{throw Issue("画面或连接已改变，已停止。")}
        return result
    }
    @MainActor func press(_ point:CGPoint,on page:WeScreen)throws {
        guard fresh,page.size==taskSize,let pic=image else{throw Issue("画面已变化。")}
        let x=Int(point.x*CGFloat(pic.width)/page.size.width),y=Int(point.y*CGFloat(pic.height)/page.size.height)
        guard input(["tap",String(x),String(y)]) else{throw Issue("操作未送出，请检查视频状态。")}
    }
}

@MainActor protocol MobileIO:AnyObject {
    var epoch:UUID {get}
    var fresh:Bool {get}
    func hierarchy()async throws->WeScreen
    func openWeCom()
    func press(_ point:CGPoint,on page:WeScreen)throws
    func pasteDraft(_ text:String)->Bool
}
extension PhoneFeed:MobileIO {}

@MainActor final class MobileRun:ObservableObject {
    @Published var running=false
    @Published var reads=0
    @Published var actions=0
    @Published var steps=[String]()
    @Published var verified=false
    private var job:Task<Void,Never>?
    private var generation=UUID()
    private let safety=InteractionCircuit("自聊任务",threshold:1)
    func stop(){
        generation=UUID()
        job?.cancel();job=nil
        if running {steps.append("已停止后续步骤，请检查手机。")}
        running=false
    }
    func begin(_ feed:MobileIO,title:String,draft:String,launch:Bool){
        guard !running else{return}
        job=Task{await execute(feed,title:title,draft:draft,launch:launch)}
    }
    func execute(_ feed:MobileIO,title:String,draft:String,launch:Bool,delay:UInt64=1_600_000_000)async{
        guard !running,!Task.isCancelled,WeScreen.validTitle(title),VideoLink.clipboardPacket(draft) != nil else{return}
        let id=UUID();generation=id;running=true;reads=0;actions=0;steps=[];verified=false
        safety.reset()
        defer{if generation==id {running=false;job=nil}}
        var epoch=feed.epoch
        func check()throws {
            try Task.checkCancellation()
            guard generation==id,!safety.blocked,(feed as? PhoneFeed)?.automationAllowed ?? true,feed.epoch==epoch,feed.fresh else{throw Issue(safety.blocked ? safety.label : "屏幕被操作或连接已改变，已停止。")}
        }
        func settle(_ action:String)async throws{
            epoch=feed.epoch;actions+=1;steps.append(action)
            try await AdaptiveInteractionWait.condition(
                timeout: 8,
                check: { try check() },
                ready: { feed.fresh && ((feed as? PhoneFeed)?.unavailable != true) }
            )
        }
        func page()async throws->WeScreen{
            try check();reads+=1
            let p=try await feed.hierarchy()
            try check();return p
        }
        do{
            try check()
            if launch {feed.openWeCom();try await settle("已请求打开企业微信")}
            var p=try await page()
            if p.editors.isEmpty {
                let point=try p.listTarget(title)
                try feed.press(point,on:p)
                try await settle("已点选唯一同名会话")
                p=try await page()
            }
            let field=try p.field(title)
            guard !p.nodes.contains(where:{$0.value==draft}) else{throw Issue("当前页已有相同内容，停止重复写入。")}
            steps.append("标题匹配，输入框为空")
            if !field.focused {
                try feed.press(CGPoint(x:field.bounds.midX,y:field.bounds.midY),on:p)
                try await settle("已点击输入框")
            }
            let focused=try await page()
            _=try focused.field(title,focus:true)
            guard !focused.nodes.contains(where:{$0.value==draft}) else{throw Issue("发现相同内容，未写入。")}
            try check()
            guard feed.pasteDraft(draft) else{throw Issue("粘贴未确认，请检查手机。")}
            try await settle("已请求写入一次，正在回读")
            let final=try await page()
            _=try final.field(title,expect:draft)
            verified=true;steps.append("回读一致，已停在发送前")
        }catch{
            safety.trip(error.localizedDescription,hard:true)
            if generation==id {steps.append(safety.label)}
        }
    }
}
struct PhoneTaskPanel:View {
    @ObservedObject var feed:PhoneFeed
    @StateObject private var run=MobileRun()
    @State private var title=""
    @State private var draft="自聊演练 · 您想看哪场表演，计划哪天来园？我帮您核对当天的场次。"
    @State private var launch=true
    @State private var checked=false
    @State private var hint=""
    @State private var reading=false
    var body:some View{
        VStack(alignment:.leading,spacing:9){
            Label("企微自聊任务",systemImage:"iphone.and.arrow.forward").font(.headline)
            Text("从消息列表找本人，或从已打开的自聊开始。任务只写入草稿。").font(.caption).foregroundStyle(.secondary)
            VStack(alignment:.leading,spacing:9){
                TextField("本人自聊完整标题",text:$title).textFieldStyle(.roundedBorder)
                Button(reading ? "读取中…":"读取当前聊天标题"){
                    reading=true;hint="";checked=false
                    Task{@MainActor in
                        defer{reading=false}
                        do{let page=try await feed.hierarchy();title=try page.header();launch=false;hint="请确认标题与本人一致。"}
                        catch{hint=error.localizedDescription}
                    }
                }.disabled(!feed.fresh || !feed.stream || reading)
                TextField("单行草稿",text:$draft,axis:.vertical).textFieldStyle(.roundedBorder).lineLimit(2...5)
                Toggle("先打开企业微信",isOn:$launch)
                Toggle("已确认是本人，允许覆盖手机剪贴板",isOn:$checked)
            }.disabled(run.running).toggleStyle(.checkbox)
            if !feed.stream {Text("自动填入需要 H.264 视频模式。").foregroundStyle(.orange)}
            if !hint.isEmpty {Text(hint).font(.caption)}
            if run.running {
                Button("停止后续操作"){run.stop()}
            }else{
                Button("执行到草稿回读"){
                    hint="";checked=false
                    run.begin(feed,title:title,draft:draft,launch:launch)
                }.disabled(!checked || reading || !feed.fresh || !feed.stream || feed.taskSize==nil || !WeScreen.validTitle(title) || VideoLink.clipboardPacket(draft)==nil).buttonStyle(.borderedProminent)
            }
            if !run.steps.isEmpty || run.running {
                HStack{Text("控件读取 \(run.reads) 次");Spacer();Text("操作指令 \(run.actions) 次")}.font(.caption.monospacedDigit()).foregroundStyle(accent)
                ForEach(Array(run.steps.enumerated()),id:\.offset){i,s in Text("\(i+1). "+s).font(.callout)}
                if run.running {ProgressView().controlSize(.small)}
            }
        }.onChange(of:title){_,_ in checked=false}.onChange(of:draft){_,_ in checked=false}
        .onChange(of:launch){_,_ in checked=false}
        .onChange(of:feed.epoch){_,_ in checked=false}
        .onDisappear{run.stop();checked=false}
    }
}
