import Network
import SwiftUI

final class LinkProbe {
    private var conn:NWConnection?
    private let queue=DispatchQueue(label:"studio.endpoint.test")
    private var detail="未收到响应，请核对当前无线调试端口和网络隔离。"
    private var callback:((String)->Void)?
    func run(_ address:String,done:@escaping(String)->Void) {
        guard LAN.endpoint(address),let number=UInt16(address.split(separator:":")[1]),let port=NWEndpoint.Port(rawValue:number) else{done("请填写无线调试主页的连接地址。");return}
        let host=NWEndpoint.Host(String(address.split(separator:":")[0]))
        let link=NWConnection(host:host,port:port,using:.tcp)
        conn=link;callback=done
        link.stateUpdateHandler={ [weak self] state in
            guard let me=self else{return}
            switch state {
            case .ready: me.finish("端口可达。若 ADB 报不可达，在连接设备中重启空闲 ADB 服务。")
            case .waiting(let e),.failed(let e):
                if link.currentPath?.unsatisfiedReason == .localNetworkDenied {
                    me.detail="macOS 暂未允许本地网络，请核对权限后再测。"
                    if case .failed=state {me.finish(me.detail)}
                    return
                }
                switch e {
                case .posix(.ECONNREFUSED):me.finish("手机拒绝了这个端口。请核对无线调试主页当前端口。");return
                case .posix(.EHOSTUNREACH),.posix(.ENETUNREACH):me.detail="网络不可达。请检查同一 Wi-Fi 及设备隔离。"
                default:me.detail="网络检查未成功 · "+e.localizedDescription
                }
                if case .failed=state {me.finish(me.detail)}
            default:break
            }
        }
        link.start(queue:queue)
        queue.asyncAfter(deadline:.now()+5){[self] in finish(detail)}
    }
    private func finish(_ message:String) {
        guard let action=callback else{return}
        callback=nil;conn?.stateUpdateHandler=nil;conn?.cancel();conn=nil
        DispatchQueue.main.async{action(message)}
    }
}
struct LinkPanel:View {
    @ObservedObject var desk:Desk
    @Binding var address:String
    @Binding var paused:Bool
    @State private var probing=false
    @State private var detail=""
    @State private var services=[Beacon]()
    @State private var discovering=false
    var body:some View {
        VStack(alignment:.leading,spacing:6) {
            HStack(spacing:10){
                Image(systemName:"wifi").foregroundStyle(Color.mint)
                TextField(desk.destination.isEmpty ? "手机 IP:连接端口":desk.destination,text:$address)
                    .textFieldStyle(.roundedBorder).frame(width:183)
                Button("立即连接"){
                    let a=address.trimmingCharacters(in:.whitespacesAndNewlines)
                    if !a.isEmpty {
                        guard LAN.endpoint(a) else {desk.diagnosis="请核对内网 IP 和连接端口";return}
                        desk.remember(a);address=""
                    }
                    detail="";desk.retryNow()
                }.disabled(paused || desk.busy || desk.scanning || desk.recovering || probing)
                Toggle("自动恢复",isOn:$desk.auto).toggleStyle(.switch).controlSize(.small)
                    .onChange(of:desk.auto){_,on in if on {desk.plan.success()} }
                Button(probing ? "检查中…":"检测网络"){
                    let target=address.isEmpty ? desk.destination:address.trimmingCharacters(in:.whitespacesAndNewlines)
                    probing=true
                    LinkProbe().run(target){s in detail=s;probing=false}
                }.disabled(probing || paused)
                if !desk.all.contains(where:{$0.phone?.ready==true}) {
                    Button(discovering ? "查找中…":"找手机"){
                        guard let k=desk.kit else{detail="未找到 ADB";return}
                        discovering=true
                        DispatchQueue.global(qos:.utility).async {
                            let found=k.beacons()
                            DispatchQueue.main.async {
                                discovering=false;services=found
                                detail=found.isEmpty ? "未发现无线调试广播，请检查同一 Wi-Fi 或用 USB 连接。":"仅选择与手机无线调试主页一致的地址，再点立即连接。"
                            }
                        }
                    }.disabled(discovering || paused)
                }
                Spacer()
                Text(paused ? "预览与新重连请求已暂停":desk.auto ? desk.diagnosis:"自动恢复已关")
                    .foregroundStyle(.secondary).font(.callout).lineLimit(1).help(desk.diagnosis)
            }
            if !services.isEmpty {
                ScrollView(.horizontal){
                    HStack{
                        ForEach(services,id:\.address){s in Button(s.address){address=s.address;services=[];detail=""}}
                    }
                }
            }
            if !detail.isEmpty {
                HStack{Text(detail).font(.callout).foregroundStyle(Color.mint);Spacer();Button("收起"){detail=""}.controlSize(.small)}
            }
        }.onChange(of:desk.all.filter{$0.phone?.ready==true}.count){_,n in
            if n>0 {services=[];detail=""}
        }.padding(.horizontal,20).padding(.vertical,10)
    }
}
