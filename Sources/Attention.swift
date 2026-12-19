import SwiftUI
import AppKit

struct Takeover:Identifiable {
    var park:UUID
    var name:String
    var ticket:Ticket
    var id:UUID{ticket.id}
}
extension CareStore {
    func rehearseHelpDesk(){
        guard park.sandbox else{return}
        let a="接待演练 "+String(UUID().uuidString.prefix(6))
        var count=0
        for q in ["水豚在哪里？","表演几点？","森林课堂","今天","我想投诉"]{
            guard let id=receive(q,alias:a,deviceKey:"本机演练"),
                  var t=park.items.first(where:{$0.id==id}) else{break}
            guard t.stage != .human,stillValid(t),!t.answer.neat.isEmpty else{break}
            t.mock=true;t.stage = .done;t.closed=Date();update(t);count+=1
        }
        alert="本机演练完成 \(count) 次模拟回复。请检查人工接管提示，未操作手机。"
    }
    var pendingTakeovers:[Takeover]{
        file.parks.flatMap{p in
            p.items.filter{$0.stage == .human && $0.claimed == nil}.map{
                Takeover(park:p.id,name:(p.sandbox ? "演练 · ":"")+p.name,ticket:$0)
            }
        }.sorted{$0.ticket.created>$1.ticket.created}
    }
    func showTakeover(_ notice:Takeover){
        guard pendingTakeovers.contains(where:{$0.id==notice.id}) else{return}
        if notice.park != park.id {switchPark(notice.park)}
        navigate(.manual);selection=notice.id
    }
    func incident(key:String,reason:String,thread:String,parkID:UUID){
        guard let i=file.parks.firstIndex(where:{$0.id==parkID}) else{return}
        if file.parks[i].items.contains(where:{$0.stage == .human && $0.threadID==thread && $0.claimed==nil && $0.reason==reason}){return}
        let t=Ticket(alias:key+" 设备任务",question:"请检查设备和当前会话，核对最近一条消息后再决定是否继续。",answer:"",stage:.human,reason:reason,score:0,fromPhone:true,method:"手机任务中止",threadID:thread,deviceKey:key)
        file.parks[i].items.insert(t,at:0);save()
    }
}
struct AttentionBar:View {
    @ObservedObject var db:CareStore
    @AppStorage("alertSound55") var sound=true
    @State private var seen=Set<UUID>()
    var body:some View{
        let notices=db.pendingTakeovers
        let ids=notices.map(\.id)
        VStack(spacing:0){
            if let n=notices.first {
                HStack(spacing:12){
                    Image(systemName:"bell.badge.fill").foregroundStyle(.orange)
                    VStack(alignment:.leading,spacing:3){
                        Text("请人工接管 · \(notices.count) 条待认领   \(n.name)   \(n.ticket.origin)").font(.headline).lineLimit(1)
                        Text(n.ticket.reason).lineLimit(1).foregroundStyle(.secondary).help(n.ticket.reason)
                    }
                    Spacer()
                    Button{sound.toggle()}label:{Image(systemName:sound ? "speaker.wave.2.fill":"speaker.slash.fill")}.help(sound ? "关闭接管提示音":"打开接管提示音")
                    Button("查看并接管"){db.showTakeover(n)}.buttonStyle(.borderedProminent).tint(.orange)
                }.padding(.horizontal,18).frame(height:58).background(.orange.opacity(0.12))
            }
            if db.locked || db.alert.contains("保存失败") {Text("存储异常，记录可能未保存。请先人工核对。").foregroundStyle(.orange)}
        }.onChange(of:ids,initial:true){old,updated in
            NSApp.dockTile.badgeLabel=updated.isEmpty ? nil:String(updated.count)
            if old != updated && !Set(updated).subtracting(seen).isEmpty{
                if sound{NSSound.beep()}
                if !NSApp.isActive {NSApp.requestUserAttention(.informationalRequest)}
            }
            seen=Set(updated)
        }
    }
}
