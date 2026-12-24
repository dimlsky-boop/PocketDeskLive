import Foundation
import CryptoKit
import CoreGraphics

struct PairTicket {
    let name:String
    let password:String
    let deadline:TimeInterval
    static var now:TimeInterval {Date().timeIntervalSinceReferenceDate}
    init(at time:TimeInterval=Self.now) {
        let alphabet=Array("ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz23456789")
        func token(_ count:Int)->String {String((0..<count).map{_ in alphabet.randomElement()!})}
        name="studio-"+token(10)
        password=token(18)
        deadline=time+120
    }
    var payload:String {"WIFI:T:ADB;S:"+name+";P:"+password+";;"}
    func valid(at t:TimeInterval)->Bool{t>=deadline-120 && t<deadline}
    func qrImage()->CGImage? {PairSymbol.draw(payload)}
    func endpoint(in output:String,at t:TimeInterval=Self.now)throws->String? {
        guard valid(at:t) else{throw Issue("二维码已过期，请刷新后再扫。")}
        var matches=Set<String>()
        for line in output.split(whereSeparator:{$0.isNewline}){
            let fields=line.split(whereSeparator:{$0.isWhitespace}).map(String.init)
            guard fields.count>=3,fields[0]==name,["_adb-tls-pairing._tcp","_adb-tls-pairing._tcp."].contains(fields[1]),
                  LAN.endpoint(fields[2]) else{continue}
            matches.insert(fields[2])
        }
        guard matches.count<=1 else{throw Issue("多台手机同时扫码，请刷新并一次只扫一台。")}
        return matches.first
    }
}

struct SavedPhone:Codable,Equatable,Identifiable {
    let id:String
    var name:String
    static let suffix="._adb-tls-connect._tcp"
    static func identifier(_ service:String)->String?{
        guard service.range(of:"^adb-[A-Za-z0-9_.-]{1,120}$",options:.regularExpression) != nil else{return nil}
        return SHA256.hash(data:Data(service.utf8)).map{String(format:"%02x",$0)}.joined()
    }
    static func pairedID(_ reply:String)->String?{
        guard let part=reply.range(of:"[guid="),let end=reply[part.upperBound...].firstIndex(of:"]") else{return nil}
        return identifier(String(reply[part.upperBound..<end]))
    }
    static func namedID(_ serial:String)->String?{
        guard serial.hasSuffix(suffix) else{return nil}
        return identifier(String(serial.dropLast(suffix.count)))
    }
    static func load(_ prefs:UserDefaults=store)->[Self]{
        guard let bytes=prefs.data(forKey:"phones-v1"),let items=try? JSONDecoder().decode([Self].self,from:bytes) else{return []}
        return items
    }
    static let store=UserDefaults(suiteName:"local.pocketdesk.wireless") ?? .standard
    static func save(_ list:[Self],to prefs:UserDefaults=store){
        if let data=try? JSONEncoder().encode(list){prefs.set(data,forKey:"phones-v1")}
    }
    func address(_ beacons:[Beacon])->String? {
        let hits=Set(beacons.filter{Self.identifier($0.name)==id}.map(\.address))
        guard hits.count==1,let a=hits.first,!beacons.contains(where:{$0.address==a && Self.identifier($0.name) != id}) else{return nil}
        return a
    }
    func online(_ phones:[Phone],_ beacons:[Beacon])->Phone? {
        let addr=address(beacons)
        return phones.first{ $0.ready && (Self.namedID($0.serial)==id || $0.serial==addr) }
    }
    static func reconnect(_ list:[Self],_ phones:[Phone],_ beacons:[Beacon])->[(String,String)]{
        list.compactMap{item in
            guard item.online(phones,beacons)==nil,let fresh=item.address(beacons) else{return nil}
            return (item.id,fresh)
        }
    }
}

extension Kit {
    func pair(_ ticket:PairTicket,endpoint:String)throws->SavedPhone{
        guard ticket.valid(at:PairTicket.now) else{throw Issue("二维码已过期，请刷新后再扫。")}
        let raw=try performWireless("pair",endpoint,code:ticket.password,qr:true)
        guard let id=SavedPhone.pairedID(raw) else{throw Issue("已配对，但 ADB 未返回设备标识，请刷新设备核对。")}
        return SavedPhone(id:id,name:"安卓手机")
    }
}

extension Desk {
    func saveBinding(_ device:SavedPhone){
        var item=device
        if let prior=bindings.first(where:{$0.id==device.id}),item.name=="安卓手机"{item.name=prior.name}
        bindings.removeAll{$0.id==device.id}
        bindings.append(item)
        SavedPhone.save(bindings)
        destination="";serviceID="";discoveryDue=0
        retryByID[item.id]=nil
    }
    func forgetBinding(_ device:SavedPhone){
        bindings.removeAll{$0.id==device.id}
        SavedPhone.save(bindings)
        retryByID[device.id]=nil
        destination="";serviceID=""
        diagnosis="已移除重连记录。撤销授权请在手机无线调试中忘记此电脑。"
    }
    func retryBindings(){
        discoveryDue=0;retryByID=[:];plan.success()
        diagnosis="正在查找已绑定手机…"
        scan()
    }
    func recoverBindings(_ phones:[Phone],_ k:Kit){
        let now=ProcessInfo.processInfo.systemUptime
        guard now>=discoveryDue else{return}
        let saved=bindings
        if saved.allSatisfy({$0.online(phones,[]) != nil}) {
            retryByID=[:];diagnosis="已绑定的 \(saved.count) 台手机均在线";return
        }
        discoveryDue=now+5
        recovering=true
        DispatchQueue.global(qos:.utility).async{
            let records=k.beacons()
            DispatchQueue.main.async{
                self.recovering=false
                guard self.auto,!self.busy,!self.hold,!self.pairingOpen,self.bindings==saved else{return}
                let online=saved.filter{$0.online(phones,records) != nil}
                for item in online {self.retryByID[item.id]=nil}
                self.diagnosis="已绑定 \(saved.count) 台 · 在线 \(online.count) 台"+(online.count<saved.count ? " · 等待无线调试广播":"")
                for (id,addr) in SavedPhone.reconnect(saved,phones,records) {
                    var retry=self.retryByID[id] ?? RetryPlan()
                    if retry.exhausted && now>=retry.due {retry.success()}
                    guard retry.take(now) else{continue}
                    self.retryByID[id]=retry
                    self.diagnosis="已发现绑定手机，正在重连…"
                    self.recovering=true
                    DispatchQueue.global(qos:.utility).async{
                        let result=Result{try k.wireless("connect",addr)}
                        DispatchQueue.main.async{
                            self.recovering=false
                            guard self.auto,!self.hold,self.bindings.contains(where:{$0.id==id}) else{return}
                            switch result{
                            case .success:self.diagnosis="正在核对手机授权…";self.scan()
                            case .failure:self.diagnosis="连接未完成，将重新查找。请保持无线调试开启。"
                            }
                        }
                    }
                    break
                }
            }
        }
    }
}
