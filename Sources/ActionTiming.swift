import Foundation

// Values are milliseconds. Extra delays never shorten a minimum or replace a readiness check.
struct PaceRange:Codable,Equatable {
    var low:Int
    var high:Int
    init(_ a:Int,_ b:Int){low=a;high=b}
    func valid(in allowed:ClosedRange<Int>)->Bool{
        low<=high && allowed.contains(low) && allowed.contains(high)
    }
    func draw()->Int{Int.random(in:low...high)}
    var label:String{low==high ? "\(low)":"\(low)–\(high)"}
}
enum ActionScope:String,CaseIterable,Identifiable{
    case service="企微任务",playback="示范回放",manual="手动投屏"
    var id:String {rawValue}
}
struct ActionTiming:Codable,Equatable {
    var enabled=true
    var service=true
    var playback=true
    var manual=true
    var pause=PaceRange(150,650)
    var hold=PaceRange(750,1050)
    var drag=PaceRange(300,500)
    var between=PaceRange(0,1800)
    static let regular=ActionTiming()
    static let gentle=ActionTiming(pause:PaceRange(400,1200),hold:PaceRange(850,1250),drag:PaceRange(420,760),between:PaceRange(1000,4000))
    static let fixed=ActionTiming(enabled:false)
    static let prefKey="ActionTiming-v2"
    static let oldPrefKey="ActionTiming-v1"
    mutating func selectAll(){enabled=true;service=true;playback=true;manual=true}
    var allSelected:Bool{enabled && service && playback && manual}
    static let prefs=UserDefaults(suiteName:"local.pocketdesk.timing") ?? .standard
    static func load(_ defaults:UserDefaults=prefs)->Self{
        if let bytes=defaults.data(forKey:prefKey){
            guard let result=try? JSONDecoder().decode(Self.self,from:bytes),result.valid else{return fixed}
            return result
        }
        guard let bytes=defaults.data(forKey:oldPrefKey) else{return regular}
        guard var legacy=try? JSONDecoder().decode(Self.self,from:bytes),legacy.valid else{return fixed}
        legacy.selectAll()
        return legacy
    }
    @discardableResult func save(_ defaults:UserDefaults=Self.prefs)->Bool{
        guard valid,let bytes=try? JSONEncoder().encode(self) else{return false}
        defaults.set(bytes,forKey:Self.prefKey)
        return Self.load(defaults)==self
    }
    var valid:Bool{
        pause.valid(in:0...5000) && hold.valid(in:600...2000) &&
        drag.valid(in:120...1500) && between.valid(in:0...30000)
    }
    func active(_ scope:ActionScope)->Bool{
        guard valid && enabled else{return false}
        switch scope{case .service:return service;case .playback:return playback;case .manual:return manual}
    }
    var mode:String{
        if !enabled{return "固定"}
        if !service && !playback && !manual{return "未应用"}
        if pause==Self.regular.pause && hold==Self.regular.hold && drag==Self.regular.drag && between==Self.regular.between{return "标准"}
        if pause==Self.gentle.pause && hold==Self.gentle.hold && drag==Self.gentle.drag && between==Self.gentle.between{return "舒缓"}
        return "自定义"
    }
    func extra(_ scope:ActionScope)->Int{
        guard active(scope) else{return 0}
        return pause.draw()
    }
    // InputGate normally blocks back-to-back actions for one second.
    // Never schedule an input for later. This duration only gates the next request.
    func interactivePause(_ scope:ActionScope)->Int{
        guard active(scope) else{return 0}
        return InputGate.minimumMS+extra(scope)
    }
    func afterAction(_ ns:UInt64,scope:ActionScope = .service)->UInt64 {
        guard ns>0 else{return 0}
        let add=UInt64(extra(scope))*1_000_000
        return ns>UInt64.max-add ? ns:ns+add
    }
    func roundExtra()->Int{active(.playback) ? between.draw():0}
    func duration(_ kind:MoveKind,base:Int,scope:ActionScope)->Int{
        guard active(scope) else{return base}
        switch kind{
        case .hold:return hold.draw()
        case .drag:return drag.draw()
        default:return base
        }
    }
    func adjusted(_ move:TapeMove)->TapeMove{
        guard move.valid else{return move}
        var result=move
        result.ms=duration(move.kind,base:move.ms,scope:.playback)
        return result
    }
    struct Sample:Identifiable{
        let id:Int
        let pause:Int,hold:Int,drag:Int,round:Int
    }
    func preview(_ scope:ActionScope)->[Sample]{
        (1...4).map{i in
            Sample(id:i,pause:extra(scope),hold:duration(.hold,base:840,scope:scope),
                   drag:duration(.drag,base:350,scope:scope),round:scope == .playback ? roundExtra():0)
        }
    }
}
