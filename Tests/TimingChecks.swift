import SwiftUI
import AppKit

@MainActor func checkTiming()async throws {
    let key="test.pace."+UUID().uuidString
    guard let prefs=UserDefaults(suiteName:key) else{throw Issue("无法创建测试设置")}
    defer{prefs.removePersistentDomain(forName:key)}
    var config=ActionTiming.regular
    precondition(ActionTiming.load(prefs)==config && config.allSelected)
    var old=ActionTiming.gentle
    old.manual=false;old.service=false
    prefs.set(try JSONEncoder().encode(old),forKey:ActionTiming.oldPrefKey)
    let migrated=ActionTiming.load(prefs)
    precondition(migrated.allSelected && migrated.hold==old.hold && migrated.pause==old.pause)
    precondition(old.save(prefs) && ActionTiming.load(prefs)==old)
    old.selectAll();precondition(old.allSelected)
    precondition(ActionTiming.fixed.interactivePause(.manual)==0)
    let a=PhoneFeed(),b=PhoneFeed(),readonly=PhoneFeed(observeOnly:true)
    var hits=0
    func send()->Bool{hits+=1;return true}
    var settings=ActionTiming.regular
    settings.pause=PaceRange(150,150)
    precondition(!a.interactive(timing:settings,{false}) && !a.cooling)
    precondition(!readonly.interactive(timing:settings,send) && hits==0)
    precondition(a.interactive(timing:settings,send) && a.cooldownMS==1150)
    precondition(!a.interactive(timing:settings,send) && hits==1)
    precondition(b.interactive(.service,timing:settings,send) && hits==2)
    b.stop()
    precondition(!b.cooling && a.cooling)
    settings.pause=PaceRange(2000,2000)
    precondition(b.interactive(timing:settings,send) && hits==3)
    try await Task.sleep(nanoseconds:1_350_000_000)
    precondition(!a.cooling && b.cooldownMS==3000 && hits==3)
    b.stop()
    precondition(a.interactive(timing:.fixed,send) && !a.cooling && hits==4)
    let testFeed=PhoneFeed()
    precondition(!testFeed.userPaste("sample") && !testFeed.cooling)
    testFeed.launchFromPanel()
    precondition(!testFeed.cooling && !testFeed.userInput(["tap","2","3"]))
    print("全部范围通过 · 升级沿用参数、多机独立、旧计时器隔离、只读保护、等待期不排队、失败不锁定")
    let drag=FarmStage.sown.move
    let hold=TapeMove(kind:.hold,from:drag.from,to:drag.from,ms:920)
    let wait=FarmStage.growing.move
    let tap=FarmStage.ripe.move
    var waits=Set<Int>(),holds=Set<Int>(),drags=Set<Int>(),intervals=Set<Int>()
    for _ in 0..<300{
        let dt=Int(config.afterAction(1_300_000_000)/1_000_000)
        let h=config.adjusted(hold),g=config.adjusted(drag)
        let extra=config.roundExtra()
        precondition((1450...1950).contains(dt) && (750...1050).contains(h.ms) && (300...500).contains(g.ms) && (0...1800).contains(extra))
        precondition(g.from==drag.from && g.to==drag.to && g.valid && h.valid && h.from==hold.from && h.to==hold.to)
        precondition(config.adjusted(wait)==wait && config.adjusted(tap)==tap)
        precondition((750...1050).contains(config.duration(.hold,base:840,scope:.manual)))
        precondition((1150...1650).contains(config.interactivePause(.manual)))
        precondition((150...650).contains(config.extra(.manual)))
        waits.insert(dt);holds.insert(h.ms);drags.insert(g.ms);intervals.insert(extra)
    }
    precondition([waits,holds,drags,intervals].allSatisfy{$0.count>1})
    precondition(config.afterAction(0)==0)
    precondition(ActionTiming.fixed.adjusted(hold)==hold && ActionTiming.fixed.roundExtra()==0 && ActionTiming.fixed.afterAction(1_300_000_000)==1_300_000_000)
    config.service=false;config.manual=true;config.hold=PaceRange(900,900)
    precondition(config.save(prefs) && ActionTiming.load(prefs)==config)
    precondition(config.duration(.hold,base:840,scope:.manual)==900 && config.duration(.hold,base:840,scope:.service)==840)
    precondition(config.afterAction(1_300_000_000)==1_300_000_000)
    config.pause=PaceRange(900,500)
    precondition(!config.valid && !config.save(prefs) && config.adjusted(hold)==hold)
    prefs.set(try JSONEncoder().encode(config),forKey:ActionTiming.prefKey)
    precondition(ActionTiming.load(prefs) == .fixed)
    var gate=InputGate()
    precondition(gate.accept(["swipe","2","3","2","3","810"],now:0))
    precondition(!gate.accept(["swipe","2","3","2","3","900"],now:1.1))
    precondition(gate.accept(["swipe","2","3","2","3","900"],now:2.1))
    let farm=FarmBoard(),runner=TapeRunner()
    var elapsed:UInt64=0
    farm.now={Double(elapsed)/1e9}
    runner.attach(farm)
    runner.waitClock={elapsed+=$0}
    config.pause=PaceRange(250,250);config.between=PaceRange(500,500);config.drag=PaceRange(520,520)
    runner.timingProvider={config}
    let original=runner.tape
    await runner.execute(once:false)
    precondition(runner.completed==2 && runner.actions==6 && runner.checks==12 && !runner.failed,runner.note)
    precondition(elapsed==16_000_000_000,"\(elapsed)")
    precondition(runner.tape==original && runner.log.contains{$0.contains("滑动 520 ms")})
    farm.reset();runner.load(original)
    var halted=false
    runner.waitClock={n in
        elapsed+=n
        if n==200_000_000 && !halted {halted=true;runner.stop()}
    }
    await runner.execute(once:true)
    precondition(halted && runner.actions==1 && !runner.playing)
    print("动作节奏通过 · 300 次抽样、开关隔离、等待下限、时长变化、坐标不变、持久化、错误配置回退、防重复、回放时钟与中断")
}

@MainActor func renderTiming(_ url:URL)throws{
    _=NSApplication.shared
    let host=NSHostingView(rootView:TimingEditor())
    let size=host.fittingSize
    let window=NSWindow(contentRect:NSRect(origin:.zero,size:size),styleMask:[.borderless],backing:.buffered,defer:false)
    window.appearance=NSAppearance(named:.darkAqua)
    window.contentView=host
    host.layoutSubtreeIfNeeded()
    RunLoop.current.run(until:Date().addingTimeInterval(0.35))
    guard let rep=host.bitmapImageRepForCachingDisplay(in:host.bounds) else{throw Issue("无法生成节奏预览")}
    host.cacheDisplay(in:host.bounds,to:rep)
    guard let data=rep.representation(using:.png,properties:[:]) else{throw Issue("无法生成 PNG")}
    try data.write(to:url)
    print("节奏设置窗口",host.bounds)
}
