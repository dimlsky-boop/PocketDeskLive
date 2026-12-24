import Foundation

enum Kind:String,CaseIterable,Codable {
    case faq="通用问答", animal="动物位置", show="演出排期", visit="互动开放", lottery="抽奖卡片"
}
enum Zoo {
    static var training:[Fact] {
        var a=Fact(question:"卡皮巴拉",answer:"演练地图上，卡皮巴拉在溪谷区的水豚馆。您现在靠近哪个场馆？我可以再帮您看路线。",tags:"水豚,卡皮吧啦",source:"虚构园区 · 导览图",enabled:true)
        a.kind = .animal
        var b=Fact(question:"森林课堂",answer:"演练日的森林课堂在松果剧场，上午 10:30、下午 14:30 各一场。请留意现场调整通知。",tags:"森林演出",source:"虚构园区 · 演练日排期",until:Date(),enabled:true)
        b.kind = .show
        var c=Fact(question:"抽奖助手",answer:"松果动物园 · 互动体验抽奖（模拟卡片）",tags:"抽奖",source:"虚构素材库 · 置顶活动",until:Date(),enabled:true)
        c.kind = .lottery
        return [a,b,c]
    }
    static var pending:Park {
        var p=Park(name:"杭动 · 待核实")
        for (topic,tags,kind) in [("卡皮巴拉","水豚,卡皮吧啦",Kind.animal),("大熊猫","熊猫馆",.animal),("小动物乐园","小动物区",.animal),("卡皮巴拉","水豚",.visit),("演出名称待填写","",.show),("抽奖助手","抽奖",.lottery)] {
            var f=Fact(question:topic,answer:"待填写",tags:tags,source:"待核实 · 请替换为园区资料")
            f.kind=kind;p.facts.append(f)
        }
        return p
    }
    static func aliases(_ f:Fact)->[String] {
        ([f.question]+f.tags.components(separatedBy:CharacterSet(charactersIn:",，、;；|"))).map(\.folded).filter{$0.count>=2}
    }
    static func route(_ input:String,_ park:Park,_ previous:Ticket?)->MatchPlan? {
        let q=input.folded
        func has(_ parts:[String])->Bool{parts.contains(where:q.contains)}
        func hold(_ note:String)->MatchPlan{MatchPlan(item:nil,score:0,why:note)}
        let redemption=has(["核销","兑换","兑奖","领奖","中奖","抽中","抽到了","抵扣","优惠","块钱","多少钱","几折","折扣","抽不到","没抽到","用券"])
        let lottery=has(["抽奖","想抽","再抽","抽一次","小程序","来一抽","抽一下"]) || ["抽","抽吧","要抽","可以抽吗"].contains(q)
        let locate=has(["哪里","在哪","哪儿","怎么走","怎么去","位置","在什么地方","哪个馆","怎么到","位置","怎么找","在哪边","到哪","几号馆"])
        let show=has(["演出","表演","场次","剧场","开演","排期"]) || (previous?.fact?.kind == .show && has(["几点","下午","上午","明天","今天","下一场","时间"]))
        let visit=has(["互动","能摸","摸摸","喂食","投喂","放出来","能看到","能看吗","开放","能见到","出展","闭馆","还在吗"])
        if redemption {return hold(locate ? "复合咨询 · 分别核对展区位置和优惠规则":"优惠或核销 · 核实券种、适用项目和有效期，不发抽奖卡")}
        if lottery {
            if has(["不抽","不要","不用","不想","别发","算了","取消","不参加","不了","规则","机会","次数","几次","什么时候","怎么玩","怎么用","打不开","不能"]) {return hold("活动意图待确认 · 不转发")}
            if has(["发","抽","参加","要","给我"]) {
                return hold("抽奖卡片 · 需确认意愿、有效活动和接收人")
            }
            return hold("请先确认游客是否需要抽奖入口")
        }
        if ["好","好的","可以","行","嗯","要"].contains(q){return hold("简短回应 · 请核对上文，不能据此转发卡片")}
        if (locate && show) || (visit && show) || (visit && locate){return hold("复合咨询 · 请分开核对位置、排期与开放状态")}
        if show && has(["雨","天气"]) && !has(["几点","时间","今天","明天","现在","取消","停演"]) {return nil}
        if !locate && !visit && !show {return nil}
        let kind:Kind=show ? .show:visit ? .visit:.animal
        if has(["明天","后天","昨天","周末","星期","下周","周一","周二","周三","周四","周五","周六","周日","号","月","临时","停演","取消","改期"]) && kind != .animal {return hold("日期或场次变动 · 请核对对应日期公告")}
        let all=park.facts.filter{$0.kind==kind}
        var matched=all.filter{f in aliases(f).contains(where:q.contains)}
        if matched.isEmpty,let prior=previous?.fact,prior.kind==kind,has(["那","它","这个","刚才","下一场"]),!has(["熊猫","水豚","卡皮","老虎","大象","狮子","猴","长颈鹿","企鹅","鸟"]) {matched=all.filter{$0.id==prior.id}}
        if kind == .animal && matched.isEmpty {
            if has(["停车","洗手间","厕所","婴儿车","推车","游客中心","失物","母婴室","入口","出口"]) {return nil}
            return hold("动物位置待核实 · 请确认动物名和游客当前地标")
        }
        if matched.isEmpty && kind == .show {return hold("演出待补充 · 请先问场次名称和到园日期")}
        let usable=matched.filter{$0.active && ($0.kind == .animal || ($0.until.map{Calendar.current.isDateInToday($0)} ?? false))}
        guard usable.count==1,let f=usable.first else{return hold(usable.count>1 ? "多条园区资料冲突 · 需核对":"缺少有效园区资料 · 请核对最新公告或展区状态")}
        guard f.answer.count<=225,f.answer != "待填写",f.answer.redacted==f.answer,!MatchEngine.sensitive.contains(where:f.answer.contains) else{return hold("该条资料需要人工复核")}
        return MatchPlan(item:f,score:92,why:kind.rawValue+" · 已匹配园区资料")
    }
    static func card(_ p:Park)->Fact? {
        let cards=p.facts.filter{$0.kind == .lottery && $0.active && $0.until != nil && $0.answer != "待填写"}
        return cards.count==1 ? cards.first:nil
    }
    static func clarify(_ reason:String)->String {
        if reason.contains("演出待补充"){return "您想看哪场表演，打算哪天来园呀？我帮您核对当天场次。"}
        if reason.contains("动物位置"){return "您想找哪种动物？方便告诉我您现在旁边的场馆或路牌吗？"}
        if reason.contains("缺少有效"){return "我先帮您核对一下当天的安排，避免您白跑一趟。"}
        if reason.contains("复合咨询"){return "您现在在哪个场馆附近？我先帮您确认位置，活动规则也会单独核对。"}
        return ""
    }
}
