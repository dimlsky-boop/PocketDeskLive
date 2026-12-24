import Foundation

enum AskKind:String,Codable,CaseIterable {
    case show="演出名称", day="到园日期", animal="动物名称", choice="自定义选项", consent="参加意愿"
    var prompt:String {
        switch self{
        case .show:return "您想看哪场演出呀？"
        case .day:return "请问您打算哪天来园？"
        case .animal:return "请问您想找哪种动物？"
        case .choice:return "请问您需要哪一项服务？"
        case .consent:return "您想参加本次抽奖吗？需要入口的话，请回复「我要参加」。"
        }
    }
}
struct AskStep:Identifiable,Codable,Equatable {
    var id=UUID()
    var kind:AskKind
    var text:String
    var options=""
    init(_ kind:AskKind){self.kind=kind;self.text=kind.prompt}
}
enum Outcome:String,Codable,CaseIterable {
    case program="查演出排期",location="查动物位置",faq="指定知识条目",say="固定话术",card="转发小程序检查单",staff="转人工"
}
struct SOP:Identifiable,Codable,Equatable {
    var id=UUID()
    var revision=UUID()
    var name=""
    var enabled=false
    var triggers=""
    var exact=false
    var timeout=30
    var questions=[AskStep]()
    var end=Outcome.say
    var message=""
    var faq:UUID?
    var owner=""
    var escalate=""
    var includeTopics=false
    var demoNotes:[String]?
    static func terms(_ raw:String)->[String]{
        raw.components(separatedBy:CharacterSet(charactersIn:"，,、|；;\n")).map(\.folded).filter{!$0.isEmpty}
    }
    func matches(_ text:String)->Bool{
        let q=text.folded
        return Self.terms(triggers).contains{(exact || $0=="抽") ? q==$0:q.contains($0)}
    }
    static func presets(_ enabled:Bool)->[SOP] {
        let a=SOP(name:"演出时间与场馆",enabled:enabled,triggers:"表演,演出,场次,开演,森林课堂",questions:[AskStep(.show),AskStep(.day)],end:.program,owner:"演出服务台",includeTopics:true)
        let b=SOP(name:"动物在哪里",enabled:enabled,triggers:"动物在哪,找动物,动物位置,卡皮巴拉,水豚,大熊猫,熊猫馆",questions:[AskStep(.animal)],end:.location,owner:"游客中心",includeTopics:true)
        let c=SOP(name:"领取抽奖入口",enabled:enabled,triggers:"抽奖,想抽,来一抽,要抽,抽一下,抽吧,抽",questions:[AskStep(.consent)],end:.card,owner:"活动运营")
        return [a,b,c]
    }
    func problem(_ park:Park)->String?{
        guard !name.neat.isEmpty,name.count<=36,!Self.terms(triggers).isEmpty,triggers.count<=400 else{return "请填写名称和触发词，名称最多 36 字。"}
        guard !park.flows.contains(where:{$0.id != id && $0.name.neat==name.neat}) else{return "请换一个不同的流程名称。"}
        let kinds=questions.map(\.kind)
        guard Set(kinds).count==kinds.count else{return "每类信息只需收集一次。"}
        for step in questions{
            guard VideoLink.clipboardPacket(step.text) != nil,step.text==step.text.redacted else{return "每个追问需要填写不含号码、邮箱的单行话术，最多 240 字。"}
            if step.kind == .choice && Set(Self.terms(step.options)).count<2 {return "自定义选项需要至少两个不同的关键词。"}
        }
        switch end{
        case .program:if !kinds.contains(.show) || !kinds.contains(.day){return "查询排期需要演出名称和到园日期。"}
        case .location:if !kinds.contains(.animal){return "查询位置需要动物名称。"}
        case .card:if !kinds.contains(.consent){return "转发检查单需要先确认参加意愿。"}
        case .faq:if !park.facts.contains(where:{$0.kind == .faq && $0.active && $0.id==faq}){return "请选择唯一有效的通用问答。"}
        case .say:if VideoLink.clipboardPacket(message)==nil || message.redacted != message{return "请填写不含号码、邮箱的单行回复，最多 240 字。"}
        case .staff:if owner.neat.isEmpty{return "请填写接管岗位。"}
        }
        return nil
    }
}
struct FlowProgress:Codable,Equatable {
    var rule:UUID,revision:UUID,name:String
    var labels:[String]
    var values=[String:String]()
    var topicIDs=[String:UUID]()
    var waiting:Int?
    var tries=0
    var result=""
    var cardID:UUID?
    var cardSnapshot:Fact?
    var began=Date()
    var thread:String
}
extension Park {
    var flows:[SOP] {procedures ?? []}
    mutating func setupFlows(){if procedures==nil{procedures=SOP.presets(sandbox)}}
}
enum FlowEngine {
    static func phoneThread(_ phone:String?,_ alias:String)->String{
        tokenDigest(phone.map{"device:"+$0} ?? "manual:"+alias)
    }
    static func alive(_ t:Ticket,_ rule:SOP,now:Date)->Bool{
        guard let progress=t.flow,progress.rule==rule.id,progress.revision==rule.revision,rule.enabled,
              Calendar.current.isDate(progress.began,inSameDayAs:now),
              now.timeIntervalSince(t.created)<Double(rule.timeout*60) else{return false}
        return true
    }
    static func choose(_ q:String,park:Park,thread:String,now:Date=Date())->(SOP,FlowProgress)? {
        let list=park.flows.filter(\.enabled)
        let match=list.first{r in
            if r.matches(q){return true}
            if r.exact || !r.includeTopics {return false}
            if r.end == .program && ["几点","时间","开场"].contains(where:q.contains) {return !find(.show,q,park).isEmpty}
            if r.end == .location && ["哪里","在哪","哪儿","怎么走","怎么去","位置","在什么地方","哪个馆","怎么到"].contains(where:q.contains) {return !find(.animal,q,park).isEmpty}
            return false
        }
        let last=park.items.first{($0.threadID ?? $0.flow?.thread)==thread}
        if let last=last,last.stage != .human,last.method != "人工处理",let state=last.flow,state.waiting != nil,
           let rule=list.first(where:{alive(last,$0,now:now)}),match==nil || match?.id==rule.id {
            return (rule,state)
        }
        guard let rule=match else{return nil}
        return (rule,FlowProgress(rule:rule.id,revision:rule.revision,name:rule.name,labels:rule.questions.map{$0.kind.rawValue}+[rule.end.rawValue],began:now,thread:thread))
    }
    static func find(_ factKind:Kind,_ query:String,_ park:Park)->[Fact]{
        park.facts.filter{f in
            guard f.kind==factKind,f.active else{return false}
            if factKind == .show && !(f.until.map{Calendar.current.isDateInToday($0)} ?? false){return false}
            return Zoo.aliases(f).contains(where:query.folded.contains)
        }
    }
    static func material(_ rule:SOP,_ state:FlowProgress,_ park:Park)->Fact? {
        let result:Fact?
        switch rule.end {
        case .program,.location:
            let type:AskKind=rule.end == .program ? .show:.animal
            let key=type.rawValue
            guard let term=state.values[key] else{return nil}
            let matches=find(type == .show ? .show:.animal,term,park)
            guard matches.count==1,matches.first?.id==state.topicIDs[key] else{return nil}
            result=matches.first
        case .faq:
            result=park.facts.first{$0.id==rule.faq && $0.kind == .faq && $0.active}
        default:return nil
        }
        guard let f=result,VideoLink.clipboardPacket(f.answer) != nil,f.answer.redacted==f.answer,
              !MatchEngine.sensitive.contains(where:f.answer.contains) else{return nil}
        return f
    }
    static func apply(_ incoming:Ticket,raw:String,park:Park,thread:String,now:Date=Date())->Ticket {
        var t=incoming;t.threadID=thread
        let q=raw.folded
        func has(_ words:[String])->Bool{words.contains(where:q.contains)}
        let protected=MatchEngine.sensitive.contains(where:q.contains) || raw.redacted != raw || raw.contains("[号码]") || raw.contains("[邮箱]") || has(["核销","兑奖","优惠","抵扣","中奖","抽中","兑换","用券","领奖","几折","多少钱","没抽到","抽不到","退费","受伤","打款","证件","安全验证","取消订单"])
        if protected {
            t.stage = .human;t.answer="";t.mock=false;t.closed=nil;t.fact=nil;t.method="等待接管"
            if !t.reason.contains("核销"){t.reason="权益、安全或个人信息 · 人工核实"}
            return t
        }
        guard let (rule,previous)=choose(raw,park:park,thread:thread,now:now) else{return t}
        var state=previous
        let cancelled=has(["别发","不要","不需要","不用了","不参加","不想","不抽","取消","算了","停止","结束流程"]) || ["不","否","不用","不了"].contains(q)
        func resolve(_ result:String,_ answer:String="",_ fact:Fact?=nil,human:Bool=false,wait:Int?=nil)->Ticket {
            state.waiting=wait;state.result=result
            t.flow=state;t.answer=answer;t.stage=human ? .human:.review;t.reason=result
            t.fact=fact;t.score=fact==nil ? 0:100;t.method="SOP · "+rule.name
            t.mock=false;t.closed=nil;t.owner=human ? rule.owner:""
            return t
        }
        if cancelled {return resolve("游客已取消 · 结束流程，不执行后续动作",human:true)}
        if SOP.terms(rule.escalate).contains(where:q.contains){return resolve("匹配人工分流词 · 请接管",human:true)}
        if let message=rule.problem(park){return resolve("流程配置待核实 · "+message,human:true)}
        if raw.count>110 || t.reason.contains("多项咨询") || t.reason.contains("复合咨询") {
            return t
        }
        if has(["明天","后天","昨天","周末","星期","下周","下个月","改期","停演","周一","周二","周三","周四","周五","周六","周日","月","号","今晚"]) && rule.end == .program {
            return resolve("非今日或场次有变 · 核对当日公告",human:true)
        }
        if rule.end == .location && previous.waiting==nil && !has(["哪里","在哪","哪儿","怎么走","怎么去","位置","在什么地方","哪个馆","怎么到","位置","几号馆","找","怎么到","怎么去"]) && rule.includeTopics && !rule.exact {return t}
        if rule.end == .location && has(["喂","摸","互动","开放","看得到","能看到","出展","闭馆","表演","演出","票价","停车","租车","厕所","洗手间"]) {return t}
        if rule.end == .program && has(["雨","天气","下雪"]) {return t}
        if rule.end == .card && has(["规则","打不开","次数","几次","怎么用","不能","转给","别人","群里"]) {return resolve("活动问题需人工核实 · 不转发",human:true)}
        for s in rule.questions {
            let key=s.kind.rawValue
            switch s.kind {
            case .animal,.show:
                let kind:Kind=s.kind == .show ? .show:.animal
                let hits=find(kind,q,park)
                if hits.count>1 {return resolve("有多条匹配资料 · 请人工核实",human:true)}
                if let f=hits.first {
                    state.values[key]=f.question;state.topicIDs[key]=f.id
                }else if park.facts.contains(where:{$0.kind==kind && Zoo.aliases($0).contains(where:q.contains)}) {
                    return resolve("资料过期、停用或日期不符 · 请人工核实",human:true)
                }
            case .day:
                if has(["今天","今日","现在","刚到","已经到园"]) {state.values[key]="今天"}
            case .choice:
                let found=Set(SOP.terms(s.options).filter(q.contains))
                if found.count>1 {return resolve("选项不唯一 · 请人工确认",human:true)}
                if let choice=found.first {state.values[key]=choice}
            case .consent:
                if ["我要参加","我要抽奖","我想抽奖","请发抽奖入口","发我抽奖小程序","参加抽奖","我要参加抽奖","请发给我抽奖入口"].contains(q){
                    state.values[key]="明确参加"
                }
            }
        }
        if let pos=rule.questions.firstIndex(where:{state.values[$0.kind.rawValue]==nil}){
            state.tries=state.waiting==pos ? state.tries+1:1
            if state.tries>2 {return resolve("连续两次未取得所需信息，转人工",human:true)}
            let step=rule.questions[pos]
            return resolve("待补充 · "+step.kind.rawValue,step.text,wait:pos)
        }
        switch rule.end{
        case .program,.location,.faq:
            guard let f=material(rule,state,park) else{return resolve("没有唯一有效资料，转人工",human:true)}
            return resolve("已查到资料 · 请核对后回复",f.answer,f)
        case .say:
            var answer=rule.message
            for (k,v) in state.values {answer=answer.replacingOccurrences(of:"{"+k+"}",with:v)}
            guard VideoLink.clipboardPacket(answer) != nil,!answer.contains("{") else{return resolve("请核对话术变量",human:true)}
            return resolve("固定话术 · 待审核",answer)
        case .card:
            guard let f=Zoo.card(park),state.values[AskKind.consent.rawValue] != nil else{return resolve("缺少唯一有效活动，转人工，不转发",human:true)}
            state.cardID=f.id;state.cardSnapshot=f
            return resolve("抽奖卡片 · 已确认意愿，需人工核对活动和接收人",human:true)
        case .staff:return resolve("按流程转交 · "+rule.owner,human:true)
        }
    }
    static func valid(_ t:Ticket,_ park:Park,now:Date=Date())->Bool {
        guard let state=t.flow,let rule=park.flows.first(where:{alive(t,$0,now:now)}),
              park.items.first(where:{$0.threadID==state.thread})?.id==t.id,rule.problem(park)==nil else{return false}
        if let f=t.fact{return material(rule,state,park)==f}
        if let id=state.cardID {return Zoo.card(park)?.id==id && Zoo.card(park)==state.cardSnapshot}
        return state.waiting != nil || rule.end == .say
    }
}
