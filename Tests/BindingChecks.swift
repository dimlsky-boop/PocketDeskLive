import AppKit
import CoreImage

// Read the version 4 bitmap independently from its final pixels, checking both
// format copies, all parity syndromes, byte mode and the recovered text.
private func readPairBitmap(_ image:CGImage)throws->String {
    guard image.width==328,image.height==328,let bytes=image.dataProvider?.data else{throw Issue("二维码尺寸错误")}
    let colors=bytes as Data
    func bit(_ x:Int,_ y:Int)->Int {colors[(y*8+36)*328+x*8+36]<128 ? 1:0}
    for i in 0..<33 {precondition(bit(-1,i)+bit(33,i)+bit(i,-1)+bit(i,33)==0)}
    let fc1=(0...5).map{bit(8,$0)}+[bit(8,7),bit(8,8),bit(7,8)]+(0...5).reversed().map{bit($0,8)}
    let fc2=(25...32).reversed().map{bit($0,8)}+(26...32).map{bit(8,$0)}
    precondition(fc1==fc2 && fc1.reversed().map(String.init).joined()=="101010000010010")
    func reserved(_ x:Int,_ y:Int)->Bool{
        if x==6 || y==6 {return true}
        if x<=8 && y<=8 || x>=25 && y<=8 || x<=8 && y>=25 {return true}
        return (24...28).contains(x) && (24...28).contains(y)
    }
    var raw=[Int]()
    for stripe in 0..<16{
        let right=32-2*stripe-(stripe>=13 ? 1:0)
        for j in 0..<33{
            let y=stripe%2==0 ? 32-j:j
            for x in [right,right-1] where !reserved(x,y){raw.append(bit(x,y) ^ (1-((x+y)&1)))}
        }
    }
    guard raw.count==807,raw.suffix(7).allSatisfy({$0==0}) else{throw Issue("二维码数据区与预期不符")}
    let words=stride(from:0,to:800,by:8).map{p in raw[p..<p+8].reduce(0){2*$0+$1}}
    var data=[Int]()
    for block in [0,1] {
        let seq=stride(from:block,to:100,by:2).map{words[$0]}
        for power in 0..<18{
            var sum=0
            for word in seq{
                for _ in 0..<power{sum*=2;if sum>255{sum ^= 285}}
                sum ^= word
            }
            guard sum==0 else{throw Issue("二维码纠错校验失败")}
        }
        data+=seq.prefix(32)
    }
    let length=(data[0]&15)*16+data[1]/16
    guard data[0]/16==4,length<=62 else{throw Issue("二维码不是预期字节模式")}
    var text=[UInt8]()
    for i in 0..<length {
        let hi=data[i+1]%16
        let lo=data[i+2]/16
        text.append(UInt8(hi*16+lo))
    }
    return String(decoding:text,as:UTF8.self)
}

@MainActor func checkBindings()async throws {
    let qr=PairTicket(),second=PairTicket()
    precondition(qr.name != second.name && qr.password != second.password)
    precondition(qr.payload.hasPrefix("WIFI:T:ADB;S:studio-") && qr.payload.hasSuffix(";;"))
    guard let generated=qr.qrImage(),let backup=PairSymbol.draw(qr.payload) else{throw Issue("二维码生成失败")}
    let value=try readPairBitmap(backup)
    precondition(value==qr.payload)
    if generated.width==328 {let decoded=try readPairBitmap(generated);precondition(decoded==qr.payload)}
    print("二维码验证通过 · 图像反读、格式与纠错、载荷一致、每次刷新独立")
    let response="""
    List of discovered mdns services
    \(second.name) _adb-tls-pairing._tcp. 192.168.4.8:44123
    \(qr.name) _adb-tls-connect._tcp. 192.168.4.3:32100
    \(qr.name) _adb-tls-pairing._tcp 8.8.8.8:46111
    \(qr.name) _adb-tls-pairing._tcp. 192.168.4.3:44111
    \(qr.name) _adb-tls-pairing._tcp 192.168.4.3:44111
    """
    let addr=try qr.endpoint(in:response)
    precondition(addr=="192.168.4.3:44111")
    do{_=try qr.endpoint(in:response,at:qr.deadline);preconditionFailure()}catch{}
    do{_=try qr.endpoint(in:response+"\n"+qr.name+" _adb-tls-pairing._tcp 192.168.4.4:44111");preconditionFailure()}catch{}
    let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
    defer{try? FileManager.default.removeItem(at:root)}
    let adb=root.appendingPathComponent("stub")
    let script="""
    #!/bin/sh
    if [ "$1" = pair ] && [ "$2" = "192.168.4.3:44111" ] && [ "$#" -eq 2 ]; then
        read secret
        [ "${#secret}" = "18" ] || exit 2
        echo 'Successfully paired to 192.168.4.3:44111 [guid=adb-TestONE-Pq7R]'
    elif [ "$1" = mdns ] && [ "$2" = services ]; then
        echo 'adb-TestONE-Pq7R  _adb-tls-connect._tcp. 192.168.4.55:32000'
        echo 'adb-Other  _adb-tls-connect._tcp. 192.168.4.3:32100'
    elif [ "$1" = connect ]; then
        [ "$2" = "192.168.4.55:32000" ] || exit 3
        echo 'connected to 192.168.4.55:32000'
    else exit 1; fi
    """
    try Data(script.utf8).write(to:adb)
    try FileManager.default.setAttributes([.posixPermissions:0o700],ofItemAtPath:adb.path)
    let kit=Kit(scrcpy:adb,adb:adb)
    let device=try kit.pair(qr,endpoint:addr!)
    let records=kit.beacons()
    precondition(records.count==2 && device.address(records)=="192.168.4.55:32000")
    precondition(device.address(records+[Beacon(name:"adb-TestONE-Pq7R",address:"192.168.4.55:42000")])==nil)
    let key="test."+UUID().uuidString,prefs=UserDefaults(suiteName:key)!
    defer{prefs.removePersistentDomain(forName:key)}
    SavedPhone.save([device],to:prefs)
    let serialized=String(decoding:prefs.data(forKey:"phones-v1")!,as:UTF8.self)
    precondition(!serialized.contains(qr.password) && !serialized.contains("192.168") && !serialized.contains("TestONE"))
    let saved=SavedPhone.load(prefs)
    precondition(saved==[device])
    let choices=SavedPhone.reconnect(saved,[],records)
    precondition(choices.count==1 && choices[0].1=="192.168.4.55:32000")
    _=try kit.wireless("connect",choices[0].1)
    for serial in ["adb-TestONE-Pq7R._adb-tls-connect._tcp","192.168.4.55:32000"]{
        let list=[Phone(serial:serial,model:"demo",state:"device")]
        precondition(SavedPhone.reconnect(saved,list,records).isEmpty)
        precondition(device.online(list,records) != nil)
    }
    let two=SavedPhone(id:SavedPhone.identifier("adb-Other")!,name:"另一台")
    let offline=[Phone(serial:"192.168.4.55:32000",model:"demo",state:"offline")]
    precondition(SavedPhone.reconnect([two,device],offline,records).count==2)
    precondition(SavedPhone.reconnect(saved,[],[]).isEmpty)
    precondition(device.online(offline,records)==nil)
    precondition((try? kit.wireless("pair",addr!,code:qr.password))==nil)
    print("扫码测试通过 · 过期、重复广播、同名冲突、模拟配对、换地址与端口、已授权核对、多机重连、本机持久化")
}
