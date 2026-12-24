import Foundation
import SwiftUI
import AppKit

struct PatrolPlan: Codable, Equatable {
    var enabled = false
    var seconds = 30
    var chatSeconds = 5
    var allDay = true
    var start = 9 * 60
    var end = 18 * 60
    var expires: Date?
    static var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        return c
    }
    static func time(_ value: Int) -> String { String(format:"%02d:%02d", value/60, value%60) }
    static func clock(_ date:Date, seconds:Bool = true) -> String {
        let c = calendar.dateComponents([.hour,.minute,.second], from: date)
        return time((c.hour ?? 0)*60 + (c.minute ?? 0)) + (seconds ? String(format:":%02d", c.second ?? 0) : "")
    }
    var valid:Bool {
        (5...3600).contains(seconds) && (5...3600).contains(chatSeconds) &&
        (0..<1440).contains(start) && (0..<1440).contains(end) && (allDay || start != end)
    }
    var summary:String {
        allDay ? "全天" : Self.time(start)+" – "+(start > end ? "次日 " : "")+Self.time(end)
    }
    func open(_ date:Date) -> Bool {
        guard enabled, valid, expires.map({date < $0}) ?? true else {return false}
        if allDay {return true}
        let c = Self.calendar
        let m = c.component(.hour, from:date)*60 + c.component(.minute, from:date)
        return start < end ? (start..<end).contains(m) : m >= start || m < end
    }
    func next(_ date:Date) -> Date? {
        guard enabled, valid, expires.map({date < $0}) ?? true else {return nil}
        if open(date) {return date}
        guard let d = Self.calendar.nextDate(after:date, matching:DateComponents(hour:start/60, minute:start%60, second:0), matchingPolicy:.nextTime),open(d) else{return nil}
        return d
    }
}

struct PatrolDevice: Codable, Identifiable, Equatable {
    let id:String
    var model:String
    var plan:PatrolPlan
}

struct PatrolRead:Equatable {
    var unread:Set<String> = []
    var reason:String?
    static func unavailable(_ message:String) -> Self { Self(reason:message) }
    var text:String {
        if let reason {return reason}
        return unread.isEmpty ? "可见列表未发现外部未读" : "外部未读候选 · \(unread.count) 个会话"
    }
}

// Per-device deadlines advance from start times, not from the end of the previous read.
// Skip missed slots on sleep, retries or slow I/O. Never queue a burst of old reads.
struct PatrolClock {
    // A nil deadline can mean "not started" or "no more slots before expiry".
    private var exhausted = false
    var due:Date?
    var started:Date?
    var completed:Date?
    var count = 0
    var version = UUID()
    var busy:UUID?
    var result:PatrolRead?
    var previous = Set<String>()
    var suspension:String?
    mutating func reset() {
        version = UUID()
        due = nil
        exhausted = false
        result = nil
        suspension = nil
    }
    mutating func tick(_ plan:PatrolPlan, at now:Date, blocked:String? = nil) -> UUID? {
        guard plan.open(now), blocked == nil else {
            if busy == version {version = UUID()}
            due = blocked == nil ? plan.next(now) : nil
            suspension = blocked
            result = nil
            return nil
        }
        suspension = nil
        if let last=started,now < last {due=nil;started=nil;exhausted=false}
        guard !exhausted, busy == nil, due.map({$0 <= now}) ?? true else{return nil}
        let step = TimeInterval(plan.seconds)
        let base = due ?? now
        let delay = now.timeIntervalSince(base)
        let next = (delay >= step ? now : base).addingTimeInterval(step)
        due = plan.next(next)
        exhausted = due == nil
        started = now
        version = UUID()
        busy = version
        return version
    }
    mutating func finish(_ token:UUID, _ read:PatrolRead, _ plan:PatrolPlan, at now:Date) -> Bool {
        guard busy == token else {return false}
        busy = nil
        guard version == token, plan.open(now), suspension == nil else{return false}
        if let d=due, d < now {
            let step = Double(plan.seconds)
            due = plan.next(d.addingTimeInterval(ceil(now.timeIntervalSince(d)/step)*step))
            exhausted = due == nil
        }
        completed = now
        count += 1
        let alert:Bool
        if let reason=read.reason {alert = result?.reason != reason}
        else {
            alert = !read.unread.subtracting(previous).isEmpty
            previous = read.unread
        }
        result = read
        return alert
    }
}

struct PatrolPhone:Equatable {
    var id:String
    var serial:String
    var model:String
    var slot:String
}

@MainActor final class PatrolHub:ObservableObject {
    @Published var plans = [String:PatrolDevice]()
    @Published var phones = [String:PatrolPhone]()
    @Published var clocks = [String:PatrolClock]()
    @Published var failure = ""
    @Published var now = Date()
    @Published var paused = false
    @Published var duties=[String:Duty]()
    var chat = Set<String>()
    var connected = Set<String>()
    private var discovering = Set<String>()
    private var retry = [String:Date]()
    private var lease:NSObjectProtocol?
    private let file:URL
    var identities:[String] {Set(phones.keys).union(plans.keys).sorted { name($0)<name($1) }}
    var enabled:[String] {identities.filter{plans[$0]?.plan.enabled == true}}
    var running:[String] {enabled.filter{plans[$0]?.plan.open(now) == true}}
    func name(_ id:String)->String {
        (phones[id]?.slot ?? "离线")+"  "+(phones[id]?.model ?? plans[id]?.model ?? "Android")
    }
    func key(_ serial:String)->String? {phones.values.first{$0.serial==serial}?.id}
    func plan(_ id:String)->PatrolPlan {plans[id]?.plan ?? PatrolPlan()}
    init(file:URL=Kit.root.appendingPathComponent("patrol-v1.json")) {
        self.file=file
        guard FileManager.default.fileExists(atPath:file.path) else{return}
        do {
            let saved=try JSONDecoder().decode([String:PatrolDevice].self,from:Data(contentsOf:file))
            guard saved.allSatisfy({$0.key==$0.value.id && $0.value.plan.valid}) else{throw Issue("设置值不正确")}
            plans=saved
        } catch {failure="无法加载巡查设置，已停用，请检查 patrol-v1.json"}
    }
    deinit {if let lease {ProcessInfo.processInfo.endActivity(lease)}}
    func save(_ id:String, _ p:PatrolPlan) throws {
        guard failure.isEmpty,p.valid,let model=phones[id]?.model ?? plans[id]?.model else{throw Issue("请检查间隔、时段或设备身份")}
        var next=plans
        next[id]=PatrolDevice(id:id,model:model,plan:p)
        try FileManager.default.createDirectory(at:file.deletingLastPathComponent(),withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        try JSONEncoder().encode(next).write(to:file,options:.atomic)
        duties[id]?.stop("排班已修改，请重新启动")
        plans=next
        if enabled.isEmpty,let lease {ProcessInfo.processInfo.endActivity(lease);self.lease=nil}
        clocks[id,default:PatrolClock()].reset()
        now=Date()
    }
    func status(_ id:String)->String {
        let p=plan(id), c=clocks[id]
        if let d=duties[id], d.active {return "自动 · "+d.status}
        if !p.enabled {return "未开启"}
        if p.expires.map({now >= $0}) == true {return "已到期"}
        if !p.open(now) {return "非值班时间"}
        if paused {return "巡查已暂停"}
        if phones[id]==nil {return "离线 · 无法检查"}
        if let s=c?.suspension {return s}
        if c?.busy != nil {return "正在检查"}
        return c?.result?.text ?? "等待首次检查"
    }
    func discover(_ desk:Desk, at time:Date) {
        guard let kit=desk.kit else {phones=[:];return}
        let cards=desk.cards.filter{$0.phone?.ready==true}
        connected=Set(cards.map(\.id))
        for (id,phone) in phones where !connected.contains(phone.serial) {
            phones[id]=nil
            clocks[id,default:PatrolClock()].reset()
        }
        for card in cards {
            let serial=card.id, slot=card.key, model=card.phone?.model ?? "Android"
            guard key(serial)==nil,!discovering.contains(serial),time >= (retry[serial] ?? .distantPast) else{continue}
            discovering.insert(serial)
            Task {
                let id=await Task.detached(priority:.utility){PatrolProbe.identity(kit,serial)}.value
                self.discovering.remove(serial)
                guard self.connected.contains(serial),let id,self.phones[id]==nil else{
                    self.retry[serial]=Date().addingTimeInterval(15);return
                }
                self.phones[id]=PatrolPhone(id:id,serial:serial,model:model,slot:slot)
            }
        }
    }
    func pulse(_ desk:Desk, blocked:Bool, at time:Date=Date()) {
        now=time
        discover(desk,at:time)
        for d in duties.values where d.active && (blocked || !d.eligible) {
            if d.plan.open(time),time<d.shift.until,!paused,!blocked,!d.busy {
                d.recordFailure("连接、账号页面或控制权改变，已停止发送")
            }else{d.stop("已停止 · 排班到期、人工操作、页面或设备变化")}
        }
        let active = !running.isEmpty && !blocked && !paused
        if active && lease==nil {lease=ProcessInfo.processInfo.beginActivity(options:[.userInitiatedAllowingIdleSystemSleep], reason:"企微列表巡查")}
        if !active,let lease {ProcessInfo.processInfo.endActivity(lease);self.lease=nil}
        for id in enabled {
            let device=phones[id]
            let reason:String? = paused || blocked ? "巡查已暂停" : device==nil ? "离线 · 无法检查" : chat.contains(id) ? "当前单聊接待中" : nil
            var c=clocks[id] ?? PatrolClock()
            let token=c.tick(plan(id),at:time,blocked:reason)
            clocks[id]=c
            guard let token,let device,let kit=desk.kit else{continue}
            if let duty=duties[id],duty.active {
                duty.start{[weak self] result in
                    guard let self,var current=self.clocks[id] else{return}
                    _=current.finish(token,result,self.plan(id),at:Date())
                    self.clocks[id]=current
                }
                continue
            }
            Task {
                let result=await Task.detached(priority:.utility){PatrolProbe.run(kit,device)}.value
                guard var current=self.clocks[id] else{return}
                if self.phones[id] != device || self.paused || !desk.cards.contains(where:{$0.id==device.serial && $0.phone?.ready==true}) {current.reset()}
                let alert=current.finish(token,result,self.plan(id),at:Date())
                self.clocks[id]=current
                if result.reason==PatrolProbe.changed {self.phones[id]=nil}
                if alert {
                    if UserDefaults.standard.object(forKey:"alertSound55") as? Bool ?? true {NSSound.beep()}
                    if !NSApp.isActive {NSApp.requestUserAttention(.informationalRequest)}
                }
            }
        }
    }
}
