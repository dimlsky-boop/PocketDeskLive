import AppKit
import FoundationModels

enum DemoScene:String,Codable,CaseIterable {
    case list="消息列表",chat="聊天窗口",card="抽奖卡片",menu="转发菜单",target="选择联系人",confirm="发送确认",show="演出咨询",animal="位置咨询",unknown="画面变化",blocked="安全提示",unread="识别失败"
    var suggestion:String {
        switch self {
        case .list:return "核对外部单聊和未读标记"
        case .chat:return "核对会话对象和最新一条提问"
        case .card:return "核对原卡、活动有效期和参加意愿"
        case .menu:return "检查是否选择单条转发"
        case .target:return "人工核对唯一收件人，重名时停止"
        case .confirm:return "人工核对对象和内容，发送结果待查"
        case .show:return "确认演出名称和日期，核对当日排期"
        case .animal:return "确认动物名称，查已审核的场馆位置"
        case .blocked:return "停止操作并转人工"
        case .unknown,.unread:return "请补充此处做了什么"
        }
    }
    static func classify(_ lines:[Line])->DemoScene {
        let words=lines.map{Reading.normalize($0.text)}
        let all=words.joined(separator:" ")
        func has(_ values:String...)->Bool {values.contains{all.contains($0)}}
        if (try? Reading.checkSafety(lines)) == nil || has("验证码","风险提示","安全验证","输入密码","解锁密码","登录验证","付款密码"){return .blocked}
        if has("发送给","转发给") && (words.contains("发送") || words.contains("确定") || has("留言","取消")) {return .confirm}
        if has("选择联系人","选择会话","最近聊天","选择接收人","选择一个聊天","选择转发对象") {return .target}
        if words.contains("转发") && has("收藏","多选","复制","删除","引用","撤回","逐条转发"){return .menu}
        if has("通讯录","工作台") && has("消息") && has("我的","工作台","文档"){return .list}
        if has("抽奖助手","抽奖小程序","互动免费体验","抽奖入口","我要抽奖") {return .card}
        if has("表演","演出","开演","场次","森林课堂") && has("几点","排期","时间","什么时候","几场","场次") {return .show}
        if has("动物","水豚","卡皮巴拉","熊猫","老虎","猴子","长颈鹿","大象","企鹅") && has("在哪","哪里","怎么走","怎么去","位置") {return .animal}
        if has("外部联系人","@微信","按住说话","输入消息","微信用户","对方正在输入"){return .chat}
        return .unknown
    }
}
struct DemoMoment:Codable,Identifiable {
    var id=UUID()
    let time:Double
    var scene:DemoScene
    var note:String
    var stamp:String {String(format:"%02d:%04.1f",Int(time)/60,time.truncatingRemainder(dividingBy:60))}
    init(_ time:Double,_ scene:DemoScene,_ prior:DemoScene?=nil){
        self.time=(time*10).rounded()/10; self.scene=scene
        switch (prior,scene) {
        case (.card,.menu):note="可能长按了原卡，需确认手势"
        case (.menu,.target):note="可能点击了转发，需核对收件人"
        case (.target,.confirm):note="可能已选人，人工复核对象和卡片"
        case (.confirm,.chat),(.confirm,.list),(.confirm,.card):note="可能已返回，需回查是否发出，勿重复发送"
        default:note=scene.suggestion
        }
    }
}
struct DemoReview:Codable,Identifiable {
    var id=UUID()
    var name="客服示范"
    var created=Date()
    var fromPhone=false
    var warnings=[String]()
    var steps=[DemoMoment]()
    var insight=""
    var scenes:[DemoScene]{steps.map(\.scene)}
    var outcome:Outcome? {
        guard warnings.isEmpty,!scenes.contains(.blocked),!scenes.contains(.unread) else{return nil}
        let matches:[(DemoScene,Outcome)]=[(.card,.card),(.animal,.location),(.show,.program)]
        let topics=matches.filter{scenes.contains($0.0)}
        return topics.count==1 ? topics.first?.1:nil
    }
    var template:SOP? {
        guard let goal=outcome,var rule=SOP.presets(false).first(where:{$0.end==goal}) else{return nil}
        rule.demoNotes=steps.map{$0.stamp+" · "+$0.scene.rawValue+" · "+String($0.note.prefix(200))}
        rule.name=String(name.neat.prefix(26))+" · 示范草稿"
        return rule
    }
    var assessment:String {
        if scenes.contains(.blocked){return "出现安全提示，已截断分析。请人工处理。"}
        if !warnings.isEmpty || scenes.contains(.unread){return "画面不完整，请补录或人工复核。"}
        if scenes.contains(.card) || scenes.contains(.menu) || scenes.contains(.target) {
            var chain:[DemoScene]=[.card,.menu,.target,.confirm]
            for s in scenes where s==chain.first {chain.removeFirst()}
            if let next=chain.first{return "转发路径缺少「"+next.rawValue+"」的连续证据，建议补录。"}
            return "已看到从原卡到确认页的转发路径。收件人、配文和发送结果仍需人工核对。"
        }
        if outcome == .program {return "建议先问演出名称和日期，再核对排期。无法从录像确认排期是否有效。"}
        if outcome == .location {return "建议先确认动物，再查已审核的场馆位置。缺资料时交给人工。"}
        return "暂未确定单一客服场景。请逐帧补充动作，可拆成单个任务重新示范。"
    }
    // Only fixed scene names and timestamps are sent to the optional local model.
    var modelInput:String {steps.map{$0.stamp+" "+$0.scene.rawValue}.joined(separator:"\n")}
    func analyze()async throws->String{
        guard SystemLanguageModel.default.isAvailable else{throw Issue("本机模型不可用，仍可按时间线复盘。")}
        let model=LanguageModelSession(instructions:"你负责复盘企微客服示范。只根据时间和画面分类用中文写三行，分别概括可能的操作顺序、缺失的证据、人工复核事项。所有动作是推测，不得断言已发送、已选对人或成功，不能生成脚本或编造细节。")
        let result=try await model.respond(to:modelInput)
        return String(result.content.prefix(420))
    }
    var textReport:String {
        let rows=steps.map{$0.stamp+"  "+$0.scene.rawValue+"  "+$0.note}
        return ([name,fromPhone ? "来源 · 手机示范":"来源 · 导入视频","以下是推测和人工备注，未验证触点或发送结果。"]+warnings+[assessment,insight]+rows).joined(separator:"\n")
    }
}
extension CareStore {
    func storeDemo(_ item:DemoReview,delete:Bool=false)->Bool {
        let old=park.observations,i=index
        var list=old ?? []
        list.removeAll{$0.id==item.id}
        if !delete {list.insert(item,at:0)}
        file.parks[i].observations=list
        if save(){return true}
        file.parks[i].observations=old
        return false
    }
}
