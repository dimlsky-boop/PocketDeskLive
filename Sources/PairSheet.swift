import SwiftUI

@MainActor final class PairSession:ObservableObject {
    enum Phase {case waiting,pairing,connecting,ready,expired,failed,paired}
    @Published var phase=Phase.waiting
    @Published var image:CGImage?
    @Published var status="正在生成二维码"
    @Published var expires:TimeInterval=0
    var working:Bool {phase == .pairing || phase == .connecting}
    var title:String{
        switch phase{
        case .waiting:return "等待手机扫码"
        case .pairing:return "正在配对"
        case .connecting:return "正在连接手机"
        case .ready:return "已绑定并连接"
        case .expired:return "二维码已过期"
        case .failed:return "未完成绑定"
        case .paired:return "已绑定，等待上线"
        }
    }
    private var task:Task<Void,Never>?
    func close(){
        task?.cancel();task=nil;image=nil
    }
    func start(_ desk:Desk) {
        guard !working else{return}
        close()
        guard let kit=desk.kit else{phase = .failed;status="请先在设备管理中安装安卓组件。";return}
        let ticket=PairTicket()
        expires=ticket.deadline
        guard let bitmap=ticket.qrImage() else{phase = .failed;status="二维码生成失败，请刷新或改用配对码。";return}
        image=bitmap;phase = .waiting;status="只用你要绑定的手机扫码，请勿分享二维码。"
        task=Task{[weak self] in
            guard let self=self else{return}
            do{
                while ticket.valid(at:PairTicket.now) {
                    try Task.checkCancellation()
                    let output=try await Task.detached(priority:.utility){try kit.mdnsOutput()}.value
                    try Task.checkCancellation()
                    if let endpoint=try ticket.endpoint(in:output){
                        if desk.busy || desk.recovering {try await Task.sleep(nanoseconds:350_000_000);continue}
                        image=nil;phase = .pairing;status="已发现扫码手机，正在核对本次授权。"
                        desk.busy=true
                        defer{desk.busy=false;desk.scan()}
                        var binding=try await Task.detached(priority:.userInitiated){try kit.pair(ticket,endpoint:endpoint)}.value
                        desk.saveBinding(binding)
                        phase = .connecting;status="配对成功，正在查找连接端口。"
                        var attempted=Set<String>()
                        for n in 0..<10{
                            try Task.checkCancellation()
                            let (list,records)=await Task.detached(priority:.utility){((try? kit.phones()) ?? [],kit.beacons())}.value
                            try Task.checkCancellation()
                            if let phone=binding.online(list,records){
                                binding.name=phone.model;desk.saveBinding(binding)
                                phase = .ready;status=phone.model+" 已授权，可返回工作台查看画面。"
                                desk.diagnosis=status
                                return
                            }
                            if n>0,let addr=binding.address(records),addr != endpoint,attempted.insert(addr).inserted{
                                _=await Task.detached(priority:.utility){try? kit.wireless("connect",addr)}.value
                            }
                            try await Task.sleep(nanoseconds:800_000_000)
                        }
                        phase = .paired
                        status="未看到这台手机上线。保持无线调试开启，回到工作台点「重新查找」，无需再扫码。"
                        return
                    }
                    if PairTicket.now>ticket.deadline-102 {status="若已扫码仍无响应，请检查 Mac 的本地网络权限，以及 Wi-Fi 是否允许设备互相发现。"}
                    try await Task.sleep(nanoseconds:1_100_000_000)
                }
                try Task.checkCancellation()
                image=nil;phase = .expired;status="刷新二维码后再用手机扫码。"
            } catch{
                guard !Task.isCancelled else{return}
                image=nil;phase = ticket.valid(at:PairTicket.now) ? .failed:.expired
                status=error.localizedDescription
            }
        }
    }
}

struct PairSheet:View {
    @ObservedObject var desk:Desk
    @StateObject private var session=PairSession()
    @Environment(\.dismiss) private var dismiss
    var code:some View {
        VStack(spacing:10){
            ZStack{
                if let pic=session.image {
                    Image(decorative:pic,scale:1).interpolation(.none).resizable().scaledToFit()
                        .accessibilityLabel("安卓无线调试配对二维码")
                }else if session.working {ProgressView().controlSize(.large)}
                else{
                    Image(systemName:session.phase == .ready ? "checkmark.circle.fill":"qrcode")
                        .font(.system(size:80)).foregroundStyle(session.phase == .ready ? Color.teal:Color.gray)
                }
            }.frame(width:205,height:205).padding(5).background(.white,in:RoundedRectangle(cornerRadius:14))
            if session.image != nil {
                TimelineView(.periodic(from:.now,by:1)){time in
                    Text("有效期剩余 \(max(0,Int(ceil(session.expires-time.date.timeIntervalSinceReferenceDate)))) 秒")
                        .font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                }
            }
        }
    }
    func line(_ index:Int,_ label:String)->some View{
        HStack(alignment:.top,spacing:10){
            Text(String(index)).font(.callout.bold()).foregroundStyle(accent).frame(width:22,height:22).background(accent.opacity(0.13),in:Circle())
            Text(label).fixedSize(horizontal:false,vertical:true).lineSpacing(3)
        }
    }
    var body:some View{
        VStack(alignment:.leading,spacing:18){
            HStack{
                Label("扫码绑定安卓手机",systemImage:"qrcode.viewfinder").font(.title2.bold())
                Spacer()
                Text("局域网").tagStyle(accent)
            }
            Divider()
            HStack(alignment:.top,spacing:26){
                code
                VStack(alignment:.leading,spacing:15){
                    Text(session.title).font(.headline).foregroundStyle(accent)
                    line(1,"手机和 Mac 连接同一 Wi-Fi。")
                    line(2,"手机打开「开发者选项」里的「无线调试」。")
                    line(3,"点「使用二维码配对设备」，扫描左侧二维码。")
                    Text("请使用系统无线调试扫码，普通相机和微信扫一扫无法配对。").font(.callout).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                }.frame(maxWidth:.infinity,alignment:.leading)
            }
            Text(session.status).font(.callout).foregroundStyle(session.phase == .failed ? Color.orange:Color.secondary)
                .frame(maxWidth:.infinity,minHeight:38,alignment:.leading).fixedSize(horizontal:false,vertical:true)
            HStack{
                Button(session.phase == .ready || session.phase == .paired ? "再绑定一台":"刷新二维码"){session.start(desk)}
                    .disabled(session.working || desk.kit==nil)
                Spacer()
                Button(session.phase == .ready ? "完成":"关闭"){dismiss()}.keyboardShortcut(.cancelAction).disabled(session.working)
            }
        }.padding(24).frame(width:590).background(Color(red:0.066,green:0.082,blue:0.11))
        .preferredColorScheme(.dark).interactiveDismissDisabled(session.working)
        .onAppear{desk.pairingOpen=true;session.start(desk)}.onDisappear{session.close();desk.pairingOpen=false;desk.scan()}
    }
}

struct BindButton:View {
    @ObservedObject var desk:Desk
    @State private var show=false
    var body:some View{
        Button{show=true}label:{Label("扫码绑定",systemImage:"qrcode.viewfinder")}
            .buttonStyle(.borderedProminent).tint(.indigo).disabled(desk.busy || desk.kit==nil)
            .sheet(isPresented:$show){PairSheet(desk:desk)}
    }
}
