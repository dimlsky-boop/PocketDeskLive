import Foundation
import SwiftUI
import FoundationModels

@MainActor final class TapeRunner:ObservableObject {
    @Published var frame:LabFrame?
    @Published var tape=FarmStage.example
    @Published var recording=false
    @Published var working=false
    @Published var playing=false
    @Published var paused=false
    @Published var failed=false
    @Published var dirty=false
    @Published var index=0
    @Published var completed=0
    @Published var actions=0
    @Published var checks=0
    @Published var note="试跑一轮，或点「录制」亲自示范。"
    @Published var log=[String]()
    @Published var advice=""
    @Published var countdown=0
    @Published var reporting=false
    private var pending:Task<Void,Never>?
    private var version=UUID()
    private var lastStep:TimeInterval?
    private var board:LabIO
    var demo:Bool {board.binding=="demo"}
    var device:String {board.binding}
    var occupied:Bool {playing || working}
    var timingProvider:()->ActionTiming={ActionTiming.load()}
    var waitClock:(UInt64)async throws->Void={try await Task.sleep(nanoseconds:$0)}
    var onReport:((TapeReport)->Void)?
    var canRun:Bool { !occupied && !recording && tape.runnable && frame.map(tape.accepts)==true }
    init(){
        let farm=FarmBoard();board=farm;frame=farm.frame
    }
    func tickFarm(){
        guard let farm=board as? FarmBoard,!playing,!working,farm.stage == .growing else{return}
        let next=farm.frame
        if frame?.farm != next.farm{frame=next;note="作物已成熟，可以继续。"}
    }
    func resetFarm(){
        guard !occupied,let farm=board as? FarmBoard else{return}
        farm.reset();frame=farm.frame;failed=false;note="已恢复到收获前。"
    }
    func attach(_ connection:LabIO) {
        stop();board=connection;frame=nil;dirty=false;recording=false
        log=[];failed=false;advice="";completed=0;index=0;actions=0;checks=0
        if let android=connection as? AndroidBoard{
            android.maySend={ [weak self,weak android] in
                guard let self=self,let android=android,self.board === android else{return false}
                return self.recording || (self.playing && !self.paused)
            }
        }
        if let farm=connection as? FarmBoard{frame=farm.frame;tape=FarmStage.example;note="已载入农场范例。"}
        else{tape=ActionTape(binding:device,app:"",width:0,height:0);note="请先在目标应用中准备起始页面，再刷新画面。"}
    }
    func load(_ copy:ActionTape){
        guard !occupied,!recording,device==copy.binding else{return}
        tape=copy;dirty=false;failed=false;index=0;completed=0;actions=0;checks=0;log=[];advice="";resetFarm()
        note="已载入「"+copy.name+"」，请核对起始页面。"
    }
    func refresh(){
        guard !occupied else{return}
        working=true;let id=version
        pending=Task{
            defer{if id==version{working=false}}
            do{
                let shot=try await board.capture();try check(id)
                if recording && !tape.accepts(shot){throw Issue("设备、分辨率或前台应用变化，请结束录制。")}
                frame=shot;note="画面已刷新。";failed=false
            }catch{if id==version{frame=nil;fail(error)}}
        }
    }
    private func check(_ id:UUID)throws{
        try Task.checkCancellation()
        guard id==version else{throw CancellationError()}
    }
    func record(){
        guard let f=frame,!occupied,!recording else{return}
        if let farm=board as? FarmBoard{farm.reset();frame=farm.frame}
        tape=ActionTape(name:demo ? "农场示范":"操作示范",binding:f.binding,app:f.app,width:f.width,height:f.height)
        index=0;actions=0;checks=0;completed=0;log=[];advice="";lastStep=nil
        recording=true;failed=false;dirty=true;note="录制中 · 在左侧示范手势，每步完成后再继续。"
    }
    func waitStep(_ seconds:Int){
        guard recording,!occupied,(1...86400).contains(seconds),tape.steps.count<200 else{return}
        tape.steps.append(TapeStep(move:TapeMove(kind:.wait,ms:seconds*1000),label:"等待"))
        lastStep=nil;dirty=true;note="回放时将在这里等待 \(seconds) 秒。"
    }
    func finishRecord(){
        guard !occupied,recording else{return}
        recording=false;lastStep=nil
        if !tape.runnable {note="需要有效手势和名称，请删除标为橙色的无效步骤。";return}
        resetFarm();note="录制结束 · 可调整间隔和轮数，保存后可重复使用。"
    }
    func captureGesture(_ move:TapeMove){
        guard recording,!occupied,let shown=frame,move.valid,move.kind != .wait else{return}
        guard tape.steps.count<=198 else{note="步骤已达录制上限，请结束录制。";return}
        working=true;let id=version
        let captureWait=demo ? UInt64(120_000_000):timingProvider().afterAction(1_000_000_000,scope:.manual)
        let idle=lastStep.map{min(86400,Int(max(0,ProcessInfo.processInfo.systemUptime-$0)))}
        pending=Task{
            defer{if id==version{working=false}}
            do{
                index=tape.steps.count
                let initial=try await observe(id)
                let before=try initial.mark(move.from)
                guard try shown.mark(move.from).same(before) else{throw Issue("画面有变化，已刷新，未点击。请重新示范。")}
                try await board.perform(move,frame:initial)
                try check(id);actions+=1
                try await waitClock(captureWait)
                try check(id)
                let after=try await observe(id)
                let post=try after.mark(move.from)
                if let n=idle,n>=2{waitStepInternal(n)}
                index=tape.steps.count
                let label=initial.farm.map{["收获","播种","滑动浇水","等待成熟"][$0.rawValue]} ?? move.kind.rawValue
                tape.steps.append(TapeStep(move:move,label:label,before:before,after:post))
                lastStep=ProcessInfo.processInfo.systemUptime;dirty=true;failed=false
                note=before.same(post) ? "未检测到明显变化，请核实手势结果。":"已记录「"+label+"」及前后状态。"
            }catch{if id==version{fail(error)}}
        }
    }
    private func waitStepInternal(_ n:Int){
        tape.steps.append(TapeStep(move:TapeMove(kind:.wait,ms:n*1000),label:"示范间隔"))
    }
    private func observe(_ id:UUID) async throws->LabFrame{
        try check(id)
        let shot=try await board.capture()
        try check(id);checks+=1;frame=shot
        guard tape.accepts(shot) else{throw Issue("设备、前台应用或画面尺寸发生变化。")}
        return shot
    }
    func stop(){
        let wasPlaying=playing
        version=UUID();pending?.cancel();pending=nil;reporting=false
        paused=false;playing=false;working=false;recording=false;countdown=0
        if wasPlaying{write("已停止后续步骤，已发出的手势无法撤回。");report("手动停止")}
        else{note="已停止"}
    }
    func pause(){guard playing else{return};paused.toggle();note=paused ? "暂停中 · 已发出的手势可能仍在完成":"已恢复，即将核对页面。"}
    private func write(_ s:String){note=s;log.insert(s,at:0);if log.count>40{log.removeLast()}}
    private func fail(_ error:Error){failed=true;advice="";write(error.localizedDescription)}
    private func report(_ status:String){
        onReport?(TapeReport(name:tape.name,rounds:completed,actions:actions,checks:checks,status:status))
    }
    func start(once:Bool){
        guard canRun else{return}
        working=true
        let id=version
        pending=Task{
            guard id==version,!Task.isCancelled else{return}
            working=false
            await execute(once:once)
        }
    }
    private func gate(_ id:UUID)async throws{
        try check(id)
        while paused{try await waitClock(200_000_000);try check(id)}
    }
    private func sleep(_ seconds:Int,_ id:UUID,extra:Int=0)async throws{
        for remaining in (0..<seconds).reversed() {
            try await gate(id);countdown=remaining+1
            try await waitClock(1_000_000_000)
        }
        var left=extra
        while left>0{
            try await gate(id)
            countdown=(left+999)/1000
            let part=min(200,left)
            try await waitClock(UInt64(part)*1_000_000)
            left-=part
        }
        countdown=0;try await gate(id)
    }
    private func expect(_ signature:ScreenMark,at point:TapSpot,id:UUID,post:Bool)async throws->LabFrame{
        for tick in 0...tape.timeout {
            try await gate(id)
            let shot=try await observe(id)
            if !paused,try signature.same(shot.mark(point)){return shot}
            if tick==tape.timeout {break}
            note=post ? "等待操作结果，未重复点击":"等待目标就绪"
            try await sleep(1,id)
        }
        throw Issue(post ? "结果未通过校验，已停止，不会重发动作。":"等待超时，目标区域与示范不符，未执行该步。")
    }
    func execute(once:Bool)async {
        guard canRun,!Task.isCancelled else{return}
        let id=version,total=once ? 1:tape.rounds,timing=timingProvider()
        playing=true;paused=false;failed=false;actions=0;completed=0;checks=0;log=[];advice=""
        defer{if id==version {playing=false;paused=false;countdown=0;pending=nil}}
        do{
            for round in 1...total {
                for (i,step) in tape.steps.enumerated(){
                    try await gate(id);index=i
                    note="第 \(round) 轮 · \(i+1) / \(tape.steps.count)   "+step.label
                    if step.move.kind == .wait {
                        try await sleep(step.move.ms/1000,id)
                        if let farm=board as? FarmBoard {frame=farm.frame}
                        continue
                    }
                    guard let pre=step.before,let post=step.after else{throw Issue("步骤缺少核对条件。")}
                    let shot=try await expect(pre,at:step.move.from,id:id,post:false)
                    try check(id)
                    let move=timing.adjusted(step.move)
                    try await board.perform(move,frame:shot)
                    try check(id);actions+=1
                    let extra=timing.extra(.playback)
                    try await sleep(step.settle,id,extra:extra)
                    _=try await expect(post,at:step.move.from,id:id,post:true)
                    var detail=""
                    if timing.active(.playback) {
                        detail=" · 等待 \(step.settle*1000+extra) ms"
                        if move.ms>0 {detail+=" · \(move.kind.rawValue) \(move.ms) ms"}
                    }
                    write("第 \(round) 轮 · "+step.label+detail+" · 校验通过")
                }
                completed=round
                if round<total {
                    let extra=timing.roundExtra()
                    note="等待下一轮 · \(tape.gap*1000+extra) ms"
                    try await sleep(tape.gap,id,extra:extra)
                }
            }
            write("已完成 \(completed) 轮，共 \(actions) 个手势。");report("完成")
        }catch{
            if id==version{fail(error);report("第 \(index+1) 步中止")}
        }
    }
    var brief:String {
        let step=tape.steps.indices.contains(index) ? tape.steps[index].move.kind.rawValue:"未执行"
        return "本地操作回放已中止。第 \(index+1) 步，类型 \(step)，已完成 \(completed) 轮。提示为「\(note)」。请只分析如何人工检查并重新示范。不要操作设备、重发手势、处理支付或跳过验证。"
    }
    func diagnose(){
        guard failed,!occupied,!reporting else{return}
        guard SystemLanguageModel.default.isAvailable else{advice="本机模型不可用，可复制下方说明向 Skydive 求助。";return}
        let id=version,prompt=brief
        reporting=true
        Task{
            defer{if id==version {reporting=false}}
            do{
                let model=LanguageModelSession(instructions:"用中文给出两项简短的排错建议。不得尝试操作设备。")
                let reply=try await model.respond(to:prompt)
                if id==version && failed && prompt==brief {advice=reply.content}
            }catch{if id==version{advice="本机分析未完成，请人工核对。"}}
        }
    }
}
