import Foundation
import AppKit

enum ServiceAction:Equatable {
    case card, show, standard, staff
    static let note="抽中了体验可以找我核销～下周周五还有大奖抽奖🌹"
    static func choose(_ raw:String,invited:Bool)->Self {
        let q=raw.folded
        guard raw==raw.redacted,!q.isEmpty,!MatchEngine.sensitive.contains(where:q.contains) else{return .staff}
        if ["抽","抽吧","要抽","想抽","我要抽","我想抽","抽奖","我要抽奖","想抽奖","我想抽奖","参加抽奖","我要参加抽奖","发我抽奖小程序","请发抽奖入口","发我抽奖入口","请发给我抽奖入口","抽一下","来一抽","可以抽奖吗"].contains(q) || (invited && ["我要参加","参加"].contains(q)){return .card}
        if ["不要","不抽","退款","核销","兑奖","中奖","抽中","抽不到","没抽到","过期","投诉","明天","后天","下雨","停演","取消","抽奖","小程序"].contains(where:q.contains){return .staff}
        var query=q
        for s in ["你好","您好","请问一下","请问","麻烦问下","今天","今日"] where query.hasPrefix(s){query.removeFirst(s.count)}
        while let last=query.last,"呀啊呢吗哈".contains(last){query.removeLast()}
        let times=["几点","时间","时间表","排期","几点开始","几点钟","几点有","什么时候","什么时候开始","几点表演","几点演出","几点开始表演","几点开始演出","表演时间","演出时间"]
        for topic in ["演出","表演","节目","杂技","杂技表演","杂技演出","海狮","海狮表演","海狮行为展示","海狮展示","海狮演出","演出场次","表演场次"] {
            if times.contains(where:{query==topic+$0 || query==$0+topic}) || ["有","的"].contains(where:{query=="几点"+$0+topic || query==topic+$0+"时间"}) {return .show}
        }
        if ["演出时间表发我一下","发我表演时间表","有表演时间表","有演出时间表","几点有演出","几点有表演","什么时候有表演"].contains(query){return .show}
        return .standard
    }
}

struct PrintGrid {
    let values:[UInt8]
    init?(_ image:CGImage,rect:CGRect?=nil,size:CGSize?=nil){
        var part=image
        if let r=rect,let size {
            let scaled=r.applying(.init(scaleX:CGFloat(image.width)/size.width,y:CGFloat(image.height)/size.height))
            guard let crop=image.cropping(to:scaled.integral) else{return nil}
            part=crop
        }
        var array=[UInt8](repeating:0,count:16*16*4)
        let ok=array.withUnsafeMutableBytes{buf->Bool in
            guard let c=CGContext(data:buf.baseAddress,width:16,height:16,bitsPerComponent:8,bytesPerRow:64,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue|CGBitmapInfo.byteOrder32Big.rawValue) else{return false}
            c.interpolationQuality = .high
            c.draw(part,in:CGRect(x:0,y:0,width:16,height:16));return true
        }
        guard ok else{return nil}
        values=array
    }
    static let show:PrintGrid?={
        #if STUDIO_TESTS
        let url=URL(fileURLWithPath:"Samples/show.png")
        #else
        guard let url=Bundle.main.url(forResource:"show",withExtension:"webp") else{return nil}
        #endif
        guard let src=CGImageSourceCreateWithURL(url as CFURL,nil),let img=CGImageSourceCreateImageAtIndex(src,0,nil) else{return nil}
        return PrintGrid(img)
    }()
    func distance(_ other:PrintGrid)->Double {
        Double(zip(values,other.values).reduce(0){$0+abs(Int($1.0)-Int($1.1))})/768
    }
    var distinctive:Bool {
        let l=(0..<256).map{Int(values[$0*4+1])}
        let avg=l.reduce(0,+)/256
        return l.reduce(0){$0+abs($1-avg)}>256*14
    }
}

struct DutyRow {
    let title:String, label:String
    let point:CGPoint
    let avatar:PrintGrid
    func same(_ row:Self)->Bool {title==row.title && avatar.distance(row.avatar)<12}
}
extension WeNode { var center:CGPoint {CGPoint(x:bounds.midX,y:bounds.midY)} }
struct DutyScreen {
    let page:WeScreen
    let image:CGImage
    var width:CGFloat {page.size.width}
    var height:CGFloat {page.size.height}
    var nodes:[WeNode]{page.nodes}
    var isList:Bool {
        page.editors.isEmpty && ["消息","通讯录"].allSatisfy{word in nodes.contains{$0.value==word && $0.bounds.midY>height*0.85}} &&
        !nodes.contains{["选择联系人","选择会话","多选","发送给","取消转发"].contains($0.value)}
    }
    func avatar(_ n:WeNode)->WeNode? {
        let icons=nodes.filter{a in
            a.picture && a.bounds.width>width*0.072 && a.bounds.width<width*0.185 &&
            abs(a.bounds.width-a.bounds.height)<width*0.02 && a.bounds.maxX<=n.bounds.minX+5 &&
            a.bounds.midX<width*0.21 && abs(a.bounds.midY-n.bounds.midY)<a.bounds.height*0.55
        }
        return icons.count==1 ? icons.first:nil
    }
    func external(_ n:WeNode)->Bool {
        n.value.hasSuffix("@微信") || n.value.hasSuffix("＠微信") || nodes.contains{
            ["@微信","＠微信","微信"].contains($0.value) && $0.bounds.minX>=n.bounds.maxX-4 &&
            abs($0.bounds.midY-n.bounds.midY)<height*0.012
        }
    }
    static func name(_ text:String)->String {
        for s in ["@微信","＠微信"] where text.hasSuffix(s){return String(text.dropLast(s.count)).neat}
        return text.neat
    }
    func rows(_ unread:Bool,exclude:String) throws->[DutyRow] {
        if unread && !isList {throw Issue("请回到企微消息列表")}
        let map=unread ? BadgeMap(image):nil
        var result=[DutyRow]()
        for n in nodes where n.active && !n.editor && !n.value.isEmpty && n.bounds.midY>height*0.10 && n.bounds.midY<height*0.91 && n.bounds.minX>width*0.13 && n.bounds.midX<width*0.75 {
            let title=Self.name(n.value)
            guard title != exclude,WeScreen.fullName(title),!["微信","本人","微信团队","服务通知","文件传输助手"].contains(title),
                  !WeScreen.timestamp(title),external(n),let icon=avatar(n) else{continue}
            if unread {
                let badge=nodes.contains{b in
                    b.value.range(of:"^[1-9][0-9]{0,2}[+]?([条]未读消息)?$",options:.regularExpression) != nil &&
                    abs(b.bounds.midX-icon.bounds.maxX)<width*0.035 && abs(b.bounds.midY-icon.bounds.minY)<width*0.034
                }
                guard badge || map?.red(icon.bounds.maxX/width,icon.bounds.minY/height)==true else{continue}
                if nodes.contains(where:{$0.value.contains("撤回了一条消息") && $0.bounds.midY>n.bounds.midY && $0.bounds.midY<icon.bounds.maxY+8}) {continue}
            }
            guard let grid=PrintGrid(image,rect:icon.bounds.insetBy(dx:icon.bounds.width*0.10,dy:icon.bounds.height*0.10),size:page.size),grid.distinctive else{continue}
            result.append(DutyRow(title:title,label:n.value,point:n.center,avatar:grid))
        }
        return result
    }
    func match(_ row:DutyRow,list:Bool,source:String)throws->CGPoint {
        let matches=try rows(list,exclude:source).filter{$0.title==row.title}
        guard matches.count==1,row.same(matches[0]),nodes.filter({Self.name($0.value)==row.title}).count==1 else{throw Issue("收件人同名、头像不符或未找到唯一外部联系人")}
        return matches[0].point
    }
    func target(_ row:DutyRow,expected:String="")throws->String {
        let title=try page.header()
        guard Self.name(title)==row.title, nodes.contains(where:{$0.bounds.midY<height*0.113 && ($0.value.hasSuffix("@微信") || $0.value.hasSuffix("＠微信") || $0.value=="微信")}),
              !nodes.contains(where:{["群成员","群公告","发送失败","未发送","重发","重新发送","对方拒收"].contains($0.value)}) else{throw Issue("会话身份不符、群聊或存在失败标志")}
        _=try page.field(title,expect:expected)
        return title
    }
    func question(_ row:DutyRow,expected:String="")throws->String {
        let h=try target(row,expected:expected)
        guard let q=try page.latestInbound(h,expected:expected),let input=page.editors.first,
              let line=nodes.last(where:{$0.value==q && !$0.editor && $0.bounds.maxY<input.bounds.minY}),
              !nodes.contains(where:{$0.picture && $0.bounds.width>width*0.20 && $0.bounds.midY>line.bounds.midY && $0.bounds.midY<input.bounds.minY}) else{throw Issue("无法确认末条为游客新文字，可能已处理")}
        return q
    }
    var invited:Bool {
        guard let box=page.editors.first else{return false}
        let last=nodes.filter{!$0.editor && !$0.value.isEmpty && $0.bounds.maxX>width*0.69 && $0.bounds.minY>height*0.12 && $0.bounds.maxY<box.bounds.minY}.max{$0.bounds.maxY<$1.bounds.maxY}
        return last?.value.contains("抽奖")==true && last?.value.contains("核销")==false
    }
    func shows()->[WeNode] {
        guard let ref=PrintGrid.show else{return []}
        return nodes.filter{n in
            let r=n.bounds
            guard (n.picture || ["图片","[图片]"].contains(n.value)),r.width>width*0.20,r.minY>height*0.115,
                  abs(r.width/r.height-1.574)<0.09,let grid=PrintGrid(image,rect:r,size:page.size) else{return false}
            return ref.distance(grid)<11
        }
    }
    func asset(_ action:ServiceAction,source:String)throws->CGPoint {
        _=try page.field(source)
        if action == .card {return try page.cardPoint(HangzhouService.cardTitle)}
        let hits=shows()
        guard action == .show,hits.count==1 else{throw Issue("本人会话未显示唯一匹配的演出原图")}
        return hits[0].center
    }
    var hasCard:Bool {nodes.contains{$0.value.folded==HangzhouService.cardTitle.folded}}
    func receipt(_ row:DutyRow,action:ServiceAction,note:String="",draft:String="")throws {
        let title=try target(row,expected:draft)
        let box=try page.field(title,expect:draft)
        let media:WeNode
        if action == .card {
            _=try page.cardPoint(HangzhouService.cardTitle,expected:draft)
            guard let card=nodes.first(where:{$0.value.folded==HangzhouService.cardTitle.folded}) else{throw Issue("未见原卡")}
            media=card
        }else{
            let hits=shows()
            guard hits.count==1 else{throw Issue("未回读到演出图")}
            media=hits[0]
        }
        guard media.bounds.midX>width*0.50,media.bounds.maxX>width*0.69,media.bounds.maxY<box.bounds.minY else{throw Issue("未确认本方发出素材")}
        if !note.isEmpty {
            try page.echo(title:title,text:note)
            guard nodes.contains(where:{$0.value==note && $0.bounds.minY>media.bounds.maxY}) else{throw Issue("配文顺序不符")}
        }
        guard !nodes.contains(where:{n in
            !n.editor && n.bounds.minY>media.bounds.maxY && n.bounds.maxY<box.bounds.minY && ((!n.value.isEmpty && !["小程序","抽奖助手",note].contains(n.value)) || (n.picture && n.bounds.width>width*0.22))
        }) else{throw Issue("素材下方有新消息，请人工核对")}
    }
    func recipient(_ row:DutyRow,source:String)throws->CGPoint {
        guard nodes.contains(where:{["选择联系人","选择会话","选择一个聊天","选择聊天","转发给"].contains($0.value) && $0.bounds.midY<height*0.15}),
              !nodes.contains(where:{$0.value.hasPrefix("已选择") || $0.value=="发送"}) else{throw Issue("未确认单选转发列表")}
        return try match(row,list:false,source:source)
    }
    func confirm(_ row:DutyRow,action:ServiceAction)throws->CGPoint {
        let labels=nodes.filter{["发送给","发送给：","发送给:","转发给","转发给："].contains($0.value)}
        let buttons=nodes.filter{$0.value=="发送" && $0.active && !$0.editor}
        guard labels.count==1,buttons.count==1,let l=labels.first,let b=buttons.first,
              l.bounds.midY<b.bounds.midY,b.bounds.midX>width*0.5 else{throw Issue("未确认单人转发弹窗")}
        let body=nodes.filter{$0.bounds.midY>l.bounds.midY && $0.bounds.midY<b.bounds.midY && !$0.value.isEmpty}
        let names=body.filter{Self.name($0.value)==row.title}
        guard names.count==1,let recipient=names.first,
              !body.contains(where:{n in
                guard !n.editor,n.bounds.midY <= recipient.bounds.maxY+height*0.01 else{return false}
                return n.bounds != recipient.bounds && !["@微信","＠微信","微信","头像"].contains(n.value)
              }),
              !body.contains(where:{$0.value.contains("人）") || $0.value.contains("人)") || $0.value.contains("位联系人")}),
              !body.contains(where:{n in n.value.hasPrefix("已选择") || (n.editor && !n.value.isEmpty && !["给朋友留言","留言","给对方留言","给朋友留言…","给朋友留言..."].contains(n.value)) || (n.value.hasSuffix("@微信") && n.value != "@微信" && Self.name(n.value) != row.title)}) else{throw Issue("转发对象或留言不符")}
        let payload=body.filter{!$0.editor && $0.bounds.midY>recipient.bounds.maxY && !["取消","发送","留言","给朋友留言","给对方留言","小程序图标"].contains($0.value)}
        if action == .card {
            let titles=payload.filter{$0.value.contains("小程序") || $0.value.folded.contains(HangzhouService.cardTitle.folded)}
            guard !titles.isEmpty,titles.allSatisfy({n in
                let compact=n.value.folded
                return compact=="小程序" || compact.contains(HangzhouService.cardTitle.folded) || compact.contains("卡皮巴拉互动免费体验")
            }),!payload.contains(where:{$0.value=="[图片]"}) else{throw Issue("弹窗未确认本期小程序")}
        }else{
            guard action == .show,!payload.contains(where:{$0.value.contains("小程序")}),
                  (payload.contains(where:{["图片","[图片]"].contains($0.value)}) || shows().count==1) else{throw Issue("弹窗未确认演出图")}
        }
        return b.center
    }
}
