import SwiftUI
import CryptoKit

enum VisitorGate {
    static func candidate(_ page:Reading)->String? {
        let title=page.title.neat
        guard title.count>=2,title.count<=48,!title.contains("群聊"),
              title.range(of:"[（(][0-9]+[）)]",options:.regularExpression)==nil,
              let last=page.lines.last,last.rect.midX<0.49,last.rect.minX<0.32,
              last.rect.midY<0.89,last.rect.height>0.009,
              (last.text.folded.count>=2 || last.text.neat=="抽"),!last.text.contains("按住"),
              last.text != title,last.text.count<=200 else{return nil}
        return last.text.neat
    }
    static func signature(_ img:CGImage)->Data? {
        guard let c=CGContext(data:nil,width:96,height:180,bitsPerComponent:8,bytesPerRow:96,space:CGColorSpaceCreateDeviceGray(),bitmapInfo:CGImageAlphaInfo.none.rawValue),
              let crop=img.cropping(to:CGRect(x:0,y:img.height/25,width:img.width,height:img.height-img.height/25)) else{return nil}
        c.draw(crop,in:CGRect(x:0,y:0,width:96,height:180))
        guard let bytes=c.data else{return nil}
        return Data(SHA256.hash(data:Data(bytes:bytes,count:96*180)))
    }
    static func identity(_ device:String,_ name:String)->String {
        SHA256.hash(data:Data((device+"|"+Reading.normalize(name)).utf8)).prefix(8).map{String(format:"%02x",$0)}.joined()
    }
}
struct VisitorBridge:View{
    @ObservedObject var db:CareStore
    @ObservedObject var feed:PhoneFeed
    let device:String
    let key:String
    @State var page:Reading?
    @State var busy=false
    @State var generation=UUID()
    @State var watch=false
    @State var signed=false
    @State var pending=""
    @State var prior:Data?
    @State var lastScan=Date.distantPast
    @State var handled=""
    @State var hint=""
    @State var topic=""
    let ticker=Timer.publish(every:9,on:.main,in:.common).autoconnect()
    func stop(_ msg:String){
        if watch && signed && !msg.isEmpty && !topic.isEmpty {
            db.incident(key:key,reason:msg,thread:FlowEngine.phoneThread(topic,""),parkID:db.park.id)
        }
        generation=UUID();prior=nil;busy=false;page=nil;pending="";handled="";watch=false;signed=false;topic="";hint=msg
    }
    func queue(_ text:String,_ id:String){
        if db.receive(text,alias:"访客 "+String(id.prefix(8)),phone:id,deviceKey:key+" · "+String(tokenDigest(device).prefix(8))) != nil {hint="已送到会话中心，等待人工核对。"}
        else {hint="近期已入队，未重复添加。"}
        handled=text;pending=""
        if let t=db.park.items.first(where:{$0.id==db.selection}),t.stage == .human {
            watch=false;signed=false;hint="已暂停检测，等待人工接管。"
        }
    }
    func capture(){
        guard !busy,feed.fresh,!db.park.sandbox else{return}
        let token=generation,epoch=feed.epoch,park=db.park.id
        busy=true
        feed.readingImage{pic in
            guard generation==token else{return}
            guard let img=pic else{stop("未取得画面，检测已停。");return}
            let signature=VisitorGate.signature(img)
            if watch && pending.isEmpty && signature != nil && prior==signature && Date().timeIntervalSince(lastScan)<55 && feed.epoch==epoch && feed.fresh && db.park.id==park {
                busy=false;hint="画面未变，跳过重复识别。";return
            }
            prior=watch ? signature:nil;lastScan=Date()
            DispatchQueue.global(qos:.utility).async{
                let r=Result{try Reading.recognize(img)}
                DispatchQueue.main.async{
                    guard generation==token else{return}
                    guard db.park.id==park,feed.epoch==epoch,feed.fresh else{stop("画面中断，检测已停。");return}
                    busy=false
                    switch r {
                    case .failure(let e):stop(e.localizedDescription)
                    case .success(let data):
                        let key=VisitorGate.identity(device,data.title)
                        if watch && key != topic {stop("会话已改变，检测已停。");return}
                        page=data
                        if !watch {signed=false;topic=key}
                        guard let q=VisitorGate.candidate(data) else{pending="";hint="没有明确的左侧末条消息，不会入队。";return}
                        if watch && signed {
                            if q==handled {hint="没有新的咨询。";pending=""}
                            else if pending==q {queue(q,key)}
                            else {pending=q;hint="等待下一次识别确认。"}
                        }else {hint="请核对标题和原文，仅用于获准接待的单聊。"}
                    }
                }
            }
        }
    }
    var body:some View{
        VStack(alignment:.leading,spacing:9){
            if db.park.sandbox {
                Text("请切换到正式园区。演练知识不接入手机。").foregroundStyle(.orange)
            }else{
                Text("手机 "+String(tokenDigest(device).prefix(8))+" · 本机识别").font(.caption).foregroundStyle(.mint)
                Text("打开已获准处理的单聊并收起键盘。仅处理当前屏幕最后一条左侧文字，入队内容在本机保存。").font(.caption)
                if !watch {Button(busy ? "识别中…":"识别游客问题"){capture()}.disabled(!feed.fresh || busy)}
                if let p=page {
                    Text(p.title).bold()
                    if let q=VisitorGate.candidate(p){Text(q).lineLimit(5)}
                    if !watch {
                        Toggle("已核对为授权单聊",isOn:$signed).toggleStyle(.checkbox)
                        if let q=VisitorGate.candidate(p){
                            Button("加入会话中心"){queue(q,topic)}.disabled(!signed || busy || handled==q || !feed.fresh)
                        }
                        Button("开始检测当前单聊"){watch=true;hint="相同问题连续识别两次才入队。"}
                            .disabled(!signed || busy || !feed.fresh || p.title.range(of:"[（(][0-9]+[）)]",options:.regularExpression) != nil || p.title.contains("群聊"))
                    }
                    Button(watch ? "停止检测":"清空识别"){stop("")}
                }
                Text(hint).font(.callout).foregroundStyle(watch ? .mint:.orange)
                if !topic.isEmpty,let t=db.park.items.first(where:{db.phoneKeys[$0.id]==topic}) {
                    Text(t.stage.rawValue+" · "+t.question).lineLimit(3)
                    if let f=t.flow {Text("SOP · "+f.name+" / "+f.result).font(.caption).foregroundStyle(.mint)}
                    if (t.stage == .review || t.stage == .approved) && db.stillValid(t) {Text(t.answer).lineLimit(6).textSelection(.enabled)}
                    Button("打开会话中心"){db.openTicket(t)}
                }
            }
        }.onReceive(ticker){_ in if watch {if feed.fresh {capture()}else {stop("连接不稳定，检测已停。")}}}
        .onChange(of:feed.epoch){_,_ in stop("画面已切换，请重新核对。")}
        .onDisappear{stop("")}
    }
}
