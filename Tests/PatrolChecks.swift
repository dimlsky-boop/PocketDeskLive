import Foundation
import AppKit

@MainActor func checkPatrol()throws {
    let cal=PatrolPlan.calendar
    let day=cal.date(from:DateComponents(year:2026,month:12,day:20))!
    func at(_ h:Int,_ m:Int=0,_ s:Int=0)->Date {day.addingTimeInterval(Double(h*3600+m*60+s))}
    var first=PatrolPlan(enabled:true,seconds:30,allDay:false)
    var second=PatrolPlan(enabled:true,seconds:11,allDay:false,start:22*60,end:6*60)
    precondition(!first.open(at(8,59,59)) && first.open(at(9)) && !first.open(at(18)))
    precondition(second.open(at(23)) && second.open(at(2)) && !second.open(at(6)))
    precondition(second.next(at(7))==at(22) && first.next(at(18))==at(33))
    first.expires=at(18)
    precondition(first.next(at(18))==nil && first.open(at(17,59,59)))
    var edge=PatrolClock()
    let finalSlot=edge.tick(first,at:at(17,59,30))!
    _ = edge.finish(finalSlot,PatrolRead(),first,at:at(17,59,31))
    precondition(edge.due==nil)
    for s in 31...60 {precondition(edge.tick(first,at:at(17,59,s))==nil)}
    edge.reset()
    let slow=edge.tick(first,at:at(17,59,10))!
    _ = edge.finish(slow,PatrolRead(),first,at:at(17,59,43))
    precondition(edge.due==nil && edge.tick(first,at:at(17,59,44))==nil)
    edge.reset()
    precondition(edge.tick(first,at:at(17,59,45)) != nil)
    second.allDay=true
    var a=PatrolClock(),b=PatrolClock(),x=[Int](),y=[Int]()
    for s in 0...120 {
        let t=at(12,0,s)
        if let id=a.tick(first,at:t) {x.append(s);_ = a.finish(id,PatrolRead(),first,at:t.addingTimeInterval(2))}
        if let id=b.tick(second,at:t) {y.append(s);_ = b.finish(id,PatrolRead(),second,at:t.addingTimeInterval(1))}
    }
    precondition(x==[0,30,60,90,120] && y==Array(stride(from:0,through:120,by:11)))
    let old=a.tick(first,at:at(13))!
    precondition(a.tick(first,at:at(13,1))==nil)
    a.reset()
    precondition(!a.finish(old,PatrolRead(unread:["old"]),first,at:at(13,1)))
    precondition(a.result==nil)
    let new=a.tick(first,at:at(13,1))!
    precondition(a.finish(new,PatrolRead(unread:["new"]),first,at:at(13,2,5)))
    precondition(a.due==at(13,2,30))
    let again=a.tick(first,at:at(13,2,30))!
    precondition(!a.finish(again,PatrolRead(unread:["new"]),first,at:at(13,2,31)))
    precondition(a.tick(first,at:at(13,3),blocked:"离线")==nil && a.result==nil)
    let last=a.tick(first,at:at(17,59,59))!
    precondition(!a.finish(last,PatrolRead(unread:["late"]),first,at:at(18)))
    precondition(a.tick(first,at:at(18))==nil)
    var invalid=first;invalid.start=invalid.end;precondition(!invalid.valid)
    invalid=first;invalid.seconds=4;precondition(!invalid.valid)
    invalid.seconds=3601;precondition(!invalid.valid)
    let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer{try? FileManager.default.removeItem(at:root)}
    let file=root.appendingPathComponent("check.json")
    let hub=PatrolHub(file:file)
    hub.phones["x"]=PatrolPhone(id:"x",serial:"one",model:"same",slot:"A01")
    hub.phones["y"]=PatrolPhone(id:"y",serial:"two",model:"same",slot:"A02")
    try hub.save("x",first);try hub.save("y",second)
    let restored=PatrolHub(file:file)
    restored.phones["x"]=PatrolPhone(id:"x",serial:"different",model:"same",slot:"A02")
    precondition(restored.plan(restored.key("different")!)==first && restored.plan("y")==second)
    precondition(restored.plan("z").enabled==false)
    func line(_ t:String,_ x:Double,_ y:Double)->Line {Line(text:t,rect:CGRect(x:x-0.04,y:y-0.01,width:0.08,height:0.02))}
    let basic=[line("消息",0.5,0.07),line("通讯录",0.8,0.96),line("客户朋友圈",0.33,0.27)]
    let active=basic+[line("访客@微信",0.33,0.19),line("现在抽",0.3,0.22)]
    precondition(PatrolProbe.classify([],red:{_,_ in false}).reason != nil)
    precondition(PatrolProbe.classify(basic,red:{_,_ in true}).unread.isEmpty)
    precondition(PatrolProbe.classify(active,red:{_,_ in false}).unread.isEmpty)
    precondition(PatrolProbe.classify(active,red:{_,_ in true}).unread.count==1)
    precondition(PatrolProbe.classify(active+[line("撤回了一条消息",0.4,0.22)],red:{_,_ in true}).unread.isEmpty)
    let ctx=CGContext(data:nil,width:360,height:800,bitsPerComponent:8,bytesPerRow:1440,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.setFillColor(CGColor(red:1,green:1,blue:1,alpha:1));ctx.fill(CGRect(x:0,y:0,width:360,height:800))
    ctx.setFillColor(CGColor(red:1,green:0.36,blue:0.4,alpha:1));ctx.fillEllipse(in:CGRect(x:53,y:654,width:17,height:17))
    let raster=BadgeMap(ctx.makeImage()!)!
    precondition(PatrolProbe.classify(active,red:raster.red).unread.count==1)
    precondition(!raster.red(0.17,0.80))
    print("巡查通过 · 双设备",x,y,"跨日/到期/跳过积压/丢弃过期回调/断线/去重/保存/未读标记")
}
