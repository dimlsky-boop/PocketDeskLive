import SwiftUI
import Security

func dollars(_ amount:Double)->String {String(format:"$%.6f",amount)}
struct CostCenter:View {
    @ObservedObject var db:CareStore
    @State var job=TextJob.complex
    @State var draft=CostPolicy()
    @State var secret=""
    @State var notice=""
    @State var confirm=false
    var route:Binding<Route> {Binding(get:{draft[job]},set:{draft[job]=$0})}
    var protocolChoice:Binding<EndpointType>{
        Binding(get:{draft[job].kind},set:{new in
            secret=""
            var r=draft[job]
            r.kind=new
            let chat="https://api.openai.com/v1/chat/completions"
            if r.endpoint==Route().endpoint && new == .chat {r.endpoint=chat}
            else if r.endpoint==chat && new == .responses {r.endpoint=Route().endpoint}
            draft[job]=r
        })
    }
    var body:some View {
        ScrollView {
            VStack(alignment:.leading,spacing:15) {
                UsageView(park:db.park)
                VStack(alignment:.leading,spacing:12){
                    HStack{
                        Label("本园区策略",systemImage:"switch.2").font(.headline)
                        Spacer()
                        Button("保存设置"){saveConfig()}.buttonStyle(.borderedProminent)
                            .disabled(db.locked || !draft.daily.isFinite || !(0...100000).contains(draft.daily) || !TextJob.allCases.allSatisfy{draft[$0].valid})
                    }
                    HStack{
                        Text("每日预算  USD")
                        TextField("0",value:$draft.daily,format:.number.precision(.fractionLength(0...6))).frame(width:96)
                        Spacer()
                        Toggle("复用相同问题",isOn:$draft.cache)
                        if draft.cache {
                            Picker("",selection:$draft.ttl){ForEach([5,15,30,60,120],id:\.self){n in Text("\(n) 分钟")}}.labelsHidden().frame(width:100)
                        }
                    }
                    Text("预算为 0 时禁止计费请求。本机规则始终优先，模型仅按次确认调用。不同园区、不同日期和已失效的资料不会共用缓存。").font(.callout).foregroundStyle(.secondary)
                    Picker("任务",selection:$job){ForEach(TextJob.allCases,id:\.self){j in Text(j.rawValue)}}.pickerStyle(.segmented).labelsHidden()
                    Text(job.tip).foregroundStyle(accent)
                    Picker("接口协议",selection:protocolChoice){ForEach(EndpointType.allCases,id:\.self){k in Text(k.rawValue)}}.pickerStyle(.radioGroup).horizontalRadioGroupLayout()
                    if draft[job].kind != .offline {editor}
                    if !notice.isEmpty {Text(notice).foregroundStyle(.orange)}
                }.slab().textFieldStyle(.roundedBorder)
            }.padding(.trailing,5)
        }.onAppear{draft=db.park.config}
        .onChange(of:job){_,_ in secret="";notice=""}
        .onChange(of:draft[job].endpoint){_,_ in secret=""}
        .confirmationDialog("移除当前园区这个接口的密钥？同一地址的其他任务也会停用该密钥。",isPresented:$confirm) {
            Button("移除密钥",role:.destructive){
                let result=SecItemDelete(KeyVault.attributes(draft[job].account(db.park.id)) as CFDictionary)
                secret="";notice=(result==errSecSuccess || result==errSecItemNotFound) ? "已移除密钥":"未能移除，请检查钥匙串。"
            }
        }
    }
    @ViewBuilder var editor:some View {
        Grid(alignment:.leading,horizontalSpacing:14,verticalSpacing:10){
            GridRow{Text("完整接口地址");TextField("https://…",text:route.endpoint)}
            GridRow{Text("模型 ID");TextField("服务商提供的模型名",text:route.model)}
            GridRow{Text("接口密钥");HStack{SecureField("留空沿用此地址的钥匙串记录",text:$secret);Button("移除"){confirm=true}.disabled(draft[job].url==nil)}}
            GridRow{Text("每百万 Token");HStack{Text("输入 $");TextField("",value:route.input,format:.number.precision(.fractionLength(0...6)));Text("输出 $");TextField("",value:route.output,format:.number.precision(.fractionLength(0...6)))}}
            GridRow{Text("输出上限");Stepper("\(draft[job].limit) Token",value:route.limit,in:64...512,step:8)}
        }
        Text("请核实模型、协议和实际单价。只允许 HTTPS 或本机回环地址。密钥随设置保存至 Mac 钥匙串，同一园区同一地址共用，切换任务前请保存。").font(.caption).foregroundStyle(.secondary)
        if !draft[job].valid {Text("请检查完整路径、模型 ID 和单价。外部接口两项单价均需大于零。").foregroundStyle(.orange)}
    }
    func saveConfig(){
        do{
            if !secret.isEmpty && draft[job].kind != .offline {try KeyVault.write(secret,for:draft[job].account(db.park.id))}
            secret="";db.cache.removeAll()
            let previous=db.park.policy
            db.file.parks[db.index].policy=draft
            if db.save(){notice="已保存并清空缓存，未发送请求。"}
            else {db.file.parks[db.index].policy=previous;notice="设置保存失败。"}
        }catch{notice=error.localizedDescription}
    }
}
struct UsageView:View {
    var park:Park
    var today:[Bill]{park.today}
    var items:[Ticket]{park.items.filter{Calendar.current.isDateInToday($0.created)}}
    var names:[String]{Array(Set(items.map(\.origin)+today.map(\.device))).sorted()}
    var body:some View {
        VStack(alignment:.leading,spacing:11){
            HStack{
                Label("今日用量",systemImage:"chart.bar.fill").font(.headline)
                Spacer()
                Text(park.config.daily==0 ? "付费已关闭":"预算 $"+String(park.config.daily)).tagStyle()
            }
            HStack(alignment:.firstTextBaseline){
                Text(dollars(park.spent)).font(.title.bold().monospacedDigit()).foregroundStyle(accent)
                Text("含待核对 "+dollars(today.filter{$0.held}.reduce(0){$0+$1.amount})).foregroundStyle(.secondary)
                Spacer()
                Text("\(items.count) 条咨询   ·   \(today.filter{$0.status=="复用"}.count) 次复用")
            }
            if park.config.daily>0 {ProgressView(value:min(park.spent/park.config.daily,1)).tint(accent)}
            if names.isEmpty {Text("暂无用量。可在会话中心试试「位置和场次」。").foregroundStyle(.secondary)}
            else {
                Grid(alignment:.leading,horizontalSpacing:17,verticalSpacing:8){
                    GridRow {Text("来源");Text("单条命中");Text("请求");Text("复用");Text("输入 / 输出");Text("估算 USD")}.foregroundStyle(.secondary)
                    ForEach(names,id:\.self){name in
                        let rows=today.filter{$0.device==name}
                        let reused=rows.filter{$0.status=="复用"}.count
                        GridRow{
                            Text(name)
                            Text(String(items.filter{$0.origin==name && $0.fact != nil}.count))
                            Text(String(rows.count-reused));Text(String(reused))
                            Text("\(rows.reduce(0){$0+$1.input}) / \(rows.reduce(0){$0+$1.output})")
                            Text(dollars(rows.reduce(0){$0+$1.amount}))
                        }
                    }
                }.monospacedDigit()
            }
            if !today.isEmpty {
                DisclosureGroup("最近 20 条记录"){
                    ForEach(today.reversed().prefix(20)){b in
                        HStack{
                            Text(b.at,style:.time);Text(b.device);Text(b.job);Text(b.model).lineLimit(1)
                            Spacer();Text(b.status+(b.held ? " · 待核对":""));Text(dollars(b.amount))
                        }.font(.caption)
                    }
                }
            }
            Text("仅统计工作台发起的模型 API 请求。Skydive 看屏、规划和操控所用 Token 未接入。按本机日期统计。预留按文字字节和输出上限估算，超时或无用量时暂不释放。实际账单以服务商为准。").font(.caption).foregroundStyle(.secondary)
        }.slab()
    }
}

struct ModelAction:View {
    @ObservedObject var db:CareStore
    let item:Ticket
    @Binding var text:String
    @Binding var working:Bool
    @Binding var ai:Bool
    @Binding var hint:String
    @Binding var method:String
    @State var preview:TextPacket?
    @State var approved=false
    func run(_ p:TextPacket,network:Bool){
        working=true;preview=nil
        Task{@MainActor in
            defer{working=false}
            guard network || p.route.kind == .offline || db.cached(p) != nil else{hint="缓存已过期，请重新预览。";return}
            if let result=await db.generate(item,p,allowRequest:network){
                text=result.0;method=result.1;ai=false
                hint=result.1+" · 仅更新草稿，请复核内容和时效。"
            }
        }
    }
    var body:some View{
        if let p=DeskRouter.plan(item,db.park),item.fact==nil || db.stillValid(item) {
            let offline=p.route.kind == .offline
            let hit=db.cached(p) != nil
            VStack(alignment:.leading,spacing:8){
                if p.job == .complex {
                    DisclosureGroup("查看 \(p.references.count) 条本地依据"){
                        ForEach(p.references){f in Text(f.question+" · "+f.answer).frame(maxWidth:.infinity,alignment:.leading)}
                    }
                }
                HStack {
                    Text(p.job.rawValue).tagStyle()
                    Text(offline ? "仅本地":p.route.model).font(.callout).lineLimit(1)
                    Spacer()
                    if !offline && p.local != text {
                        Button("用本地答案"){text=p.local;method="本地规则";ai=false;hint="仅使用本地依据，请复核。"}
                            .disabled(working || db.running.contains(item.id))
                    }
                    Button(offline ? (p.job == .rewrite ? "恢复标准回答":p.job == .complex ? "合并本地答案":"使用本地追问"):hit ? "复用草稿 · $0":"预览模型请求"){
                        if offline || hit {run(p,network:false)}else{approved=false;preview=p}
                    }.disabled(working || db.running.contains(item.id) || (offline && p.local==text))
                }
            }.sheet(isPresented:Binding(get:{preview != nil},set:{if !$0 {preview=nil}})){
                if let v=preview {
                    VStack(alignment:.leading,spacing:14) {
                        HStack{Text("核对请求").font(.title2.bold());Spacer();Text(v.job.rawValue).tagStyle()}
                        Text(v.route.endpoint+"\n"+v.route.model).textSelection(.enabled)
                        Text("以下为传给模型的全部正文").bold()
                        ScrollView{Text(v.instruction+"\n\n"+v.text).textSelection(.enabled).frame(maxWidth:.infinity,alignment:.leading)}.frame(height:170).slab()
                        Text("预留 "+dollars(v.reserve)+"   ·   当日剩余 "+dollars(max(0,db.park.config.daily-db.park.spent)))
                        if v.reserve>max(0,db.park.config.daily-db.park.spent) {Text("预算不足，本次只转人工。").foregroundStyle(.orange)}
                        Toggle("已核实没有私人信息，并允许将正文发到此接口",isOn:$approved)
                        HStack{Button("取消"){preview=nil};Spacer();Button(v.reserve>max(0,db.park.config.daily-db.park.spent) ? "转人工":"确认请求一次"){run(v,network:true)}.buttonStyle(.borderedProminent).disabled(!approved || working)}
                    }.padding(24).frame(width:565)
                }
            }
        }
    }
}
