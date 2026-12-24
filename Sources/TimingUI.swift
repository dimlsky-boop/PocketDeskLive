import SwiftUI

struct TimingButton:View{
    @State private var show=false
    var body:some View{
        Button{show=true}label:{Label("动作节奏",systemImage:"slider.horizontal.3")}
            .help("设置随机等待、长按、滑动和轮间停顿")
            .sheet(isPresented:$show){TimingEditor()}
    }
}
private struct RangeLine:View{
    let name:String,icon:String
    @Binding var range:PaceRange
    let bounds:ClosedRange<Int>
    let step:Int
    @State private var movingLow:Bool?
    func field(_ lower:Bool)->some View{
        let binding=Binding<Int>(get:{lower ? range.low:range.high},set:{value in
            let n=min(bounds.upperBound,max(bounds.lowerBound,value))
            if lower{range.low=n;range.high=max(n,range.high)}
            else{range.high=n;range.low=min(n,range.low)}
        })
        return HStack(spacing:5){
            Text("\(binding.wrappedValue)").monospacedDigit().frame(width:50,alignment:.trailing)
            Stepper("",value:binding,in:bounds,step:step).labelsHidden()
                .accessibilityLabel(name+(lower ? "最短":"最长"))
        }
    }
    var body:some View{
        HStack(spacing:9){
            Label(name,systemImage:icon).frame(width:130,alignment:.leading)
            field(true);Text("至").foregroundStyle(.secondary);field(false)
            GeometryReader{g in
                let width=max(1,g.size.width-12)
                let unit=width/CGFloat(bounds.upperBound-bounds.lowerBound)
                let x1=CGFloat(range.low-bounds.lowerBound)*unit+6
                let x2=CGFloat(range.high-bounds.lowerBound)*unit+6
                ZStack(alignment:.leading){
                    Capsule().fill(Color.white.opacity(0.13)).frame(height:5)
                    Capsule().fill(accent).frame(width:max(1,x2-x1),height:5).offset(x:x1)
                    Circle().fill(accent).frame(width:12,height:12).offset(x:x1-6)
                    Circle().fill(accent).frame(width:12,height:12).offset(x:x2-6)
                }.frame(height:28).contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance:0).onChanged{v in
                    let raw=v.location.x
                    let lower=movingLow ?? (raw<(x1+x2)/2)
                    if x1 != x2 || abs(raw-x1)>1 {movingLow=lower}
                    let value=Int(((raw-6)/(unit*CGFloat(step))).rounded())*step+bounds.lowerBound
                    if lower {range.low=max(bounds.lowerBound,min(range.high,value))}
                    else{range.high=min(bounds.upperBound,max(range.low,value))}
                }.onEnded{_ in movingLow=nil})
                .help("拖动左右圆点调节范围，箭头可微调")
            }.frame(height:28).padding(.horizontal,8)
            Text("毫秒").font(.caption).foregroundStyle(.secondary)
        }.frame(height:30)
    }
}
struct TimingEditor:View{
    @Environment(\.dismiss) private var dismiss
    @State private var draft=ActionTiming.load()
    @State private var scope:ActionScope = .service
    @State private var samples=[ActionTiming.Sample]()
    @State private var issue=""
    func sample(){samples=draft.preview(scope)}
    func preset(_ p:ActionTiming){
        draft.enabled=true;draft.pause=p.pause;draft.hold=p.hold;draft.drag=p.drag;draft.between=p.between
    }
    var form:some View{
        VStack(alignment:.leading,spacing:8){
            HStack(spacing:16){
                Text("应用范围").font(.headline)
                Toggle("企微任务",isOn:$draft.service)
                Toggle("示范回放",isOn:$draft.playback)
                Toggle("手动投屏",isOn:$draft.manual)
                Spacer()
                Button(draft.allSelected ? "已全部启用":"全部启用"){draft.selectAll()}.disabled(draft.allSelected)
            }.toggleStyle(.checkbox)
            Divider()
            RangeLine(name:"动作后额外等待",icon:"hourglass",range:$draft.pause,bounds:0...5000,step:50)
                .disabled(!draft.service && !draft.playback && !draft.manual)
            RangeLine(name:"长按时长",icon:"hand.tap",range:$draft.hold,bounds:600...2000,step:50)
            RangeLine(name:"滑动时长",icon:"hand.draw",range:$draft.drag,bounds:120...1500,step:20)
                .disabled(!draft.playback && !draft.manual)
            RangeLine(name:"轮间额外停顿",icon:"repeat",range:$draft.between,bounds:0...30000,step:100)
                .disabled(!draft.playback)
        }.slab().disabled(!draft.enabled)
    }
    var preview:some View{
        VStack(alignment:.leading,spacing:9){
            HStack{
                Text("节奏试算").font(.headline)
                Spacer()
                Picker("预览",selection:$scope){ForEach(ActionScope.allCases){item in Text(item.rawValue).tag(item)}}
                    .pickerStyle(.segmented).labelsHidden().frame(width:270)
                Button("换一组"){sample()}
            }
            Grid(horizontalSpacing:20,verticalSpacing:6){
                GridRow{
                    Text("样本");Text("额外等待");Text("长按");Text("滑动");Text("轮间增加")
                }.foregroundStyle(.secondary)
                ForEach(samples){s in
                    GridRow{
                        Text("\(s.id)").foregroundStyle(accent)
                        Text("+\(s.pause) ms")
                        Text("\(s.hold) ms")
                        Text(scope == .service ? "—":"\(s.drag) ms")
                        Text(scope == .playback ? "+\(s.round) ms":"—")
                    }
                }
            }.monospacedDigit().frame(maxWidth:.infinity)
            Text(draft.active(scope) ? "每次独立取值，允许出现相同结果。试算不会操作手机。":"此范围使用固定或原录制时长，试算以 840 毫秒长按、350 毫秒滑动为例。")
                .font(.caption).foregroundStyle(.secondary)
        }.slab()
    }
    var body:some View{
        VStack(alignment:.leading,spacing:12){
            HStack{
                Label("动作节奏",systemImage:"slider.horizontal.3").font(.title2.bold())
                Text(draft.mode).tagStyle(accent)
                Spacer()
                Toggle("随机时长",isOn:$draft.enabled).toggleStyle(.switch)
            }
            HStack{
                Button("标准"){preset(.regular)}
                Button("舒缓"){preset(.gentle)}
                Button("恢复默认"){draft = .regular}
                Spacer()
                Text("工作台内所有安卓设备共用，逐台独立计时").foregroundStyle(.secondary)
            }
            form
            preview
            Text("手动投屏覆盖所有应用的触控、导航键、输入、粘贴和打开企微。操作后等待期间不接收新指令。录制保留原手势，回放按设置调整。巡查、暂停和停止不延迟。")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            HStack{
                if !issue.isEmpty{Text(issue).foregroundStyle(.orange)}
                else{Text("保存后对下一次操作、任务或值班轮次生效。").font(.callout).foregroundStyle(.secondary)}
                Spacer()
                Button("取消"){dismiss()}.keyboardShortcut(.cancelAction)
                Button("保存设置"){
                    guard draft.save() else{issue="保存失败，请检查时长。";return}
                    dismiss()
                }.buttonStyle(.borderedProminent).disabled(draft.enabled && !draft.service && !draft.playback && !draft.manual)
            }
        }.padding(20).frame(width:618).background(Color(red:0.065,green:0.08,blue:0.105))
        .preferredColorScheme(.dark).tint(accent).onAppear{sample()}
        .onChange(of:draft){_,_ in issue="";sample()}.onChange(of:scope){_,_ in sample()}
    }
}
