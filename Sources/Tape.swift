import AppKit
import Foundation

struct TapSpot:Codable,Equatable {
    var x:Double,y:Double
    var valid:Bool {x>=0 && x<1 && y>=0 && y<1}
    func pixels(_ size:CGSize)->[String] { [String(Int(x*size.width)),String(Int(y*size.height))] }
    func distance(_ p:Self)->Double {hypot(x-p.x,y-p.y)}
}
enum MoveKind:String,Codable {case tap="点击",hold="长按",drag="滑动",wait="等待"}
struct TapeMove:Codable,Equatable {
    var kind:MoveKind
    var from:TapSpot=TapSpot(x:0,y:0)
    var to:TapSpot=TapSpot(x:0,y:0)
    var ms=0
    var valid:Bool {
        guard from.valid,to.valid else{return false}
        switch kind{
        case .tap:return ms==0
        case .hold:return (450...4000).contains(ms)
        case .drag:return (120...4000).contains(ms)
        case .wait:return (1...86400).contains(ms/1000) && ms<=86400000
        }
    }
    func arguments(_ size:CGSize)throws->[String]{
        guard valid,kind != .wait,size.width>=100,size.height>=100,size.width<=16384,size.height<=16384 else{throw Issue("无效手势")}
        let start=from.pixels(size)
        if kind == .tap{return ["tap"]+start}
        let end=kind == .hold ? start:to.pixels(size)
        return ["swipe"]+start+end+[String(ms)]
    }
    static func gesture(_ a:TapSpot,_ b:TapSpot,duration:Double)->Self {
        if a.distance(b)>0.018 {return Self(kind:.drag,from:a,to:b,ms:Int(min(4000,max(120,duration*1000))))}
        return duration>=0.5 ? Self(kind:.hold,from:a,to:a,ms:Int(min(4000,duration*1000))):Self(kind:.tap,from:a,to:a)
    }
}
struct ScreenMark:Codable,Equatable {
    var scene:[UInt8],target:[UInt8]
    static func sample(_ image:CGImage,at p:TapSpot)throws->Self{
        guard p.valid else{throw Issue("定位超出画面")}
        func colors(_ img:CGImage,_ w:Int,_ h:Int)throws->[UInt8] {
            guard let ctx=CGContext(data:nil,width:w,height:h,bitsPerComponent:8,bytesPerRow:w*4,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.noneSkipLast.rawValue),
                  let data=ctx.data?.assumingMemoryBound(to:UInt8.self) else{throw Issue("无法计算局部颜色")}
            ctx.interpolationQuality = .high
            ctx.draw(img,in:CGRect(x:0,y:0,width:w,height:h))
            var result=[UInt8]()
            for i in 0..<(w*h){for c in 0...2 {result.append(data[i*4+c] & 0xf8)}}
            return result
        }
        let size=Double(min(image.width,image.height))*0.13
        let box=CGRect(x:p.x*Double(image.width)-size/2,y:p.y*Double(image.height)-size/2,width:size,height:size)
        guard let part=image.cropping(to:box.integral) else{throw Issue("无法定位目标区域")}
        return try Self(scene:colors(image,10,14),target:colors(part,8,8))
    }
    func same(_ other:Self)->Bool{
        func near(_ a:[UInt8],_ b:[UInt8],_ limit:Int)->Bool{
            guard a.count==b.count,!a.isEmpty else{return false}
            var sum=0,big=0
            for i in a.indices{let diff=abs(Int(a[i])-Int(b[i]));sum+=diff;if diff>50 {big+=1}}
            return sum<=limit*a.count && big*10<=a.count
        }
        return near(scene,other.scene,13) && near(target,other.target,16)
    }
}
struct TapeStep:Identifiable,Codable,Equatable {
    var id=UUID()
    var move:TapeMove
    var label:String
    var before:ScreenMark?
    var after:ScreenMark?
    var settle=1
    var valid:Bool {
        guard move.valid,(1...60).contains(settle) else{return false}
        if move.kind == .wait{return true}
        guard let before=before,let after=after else{return false}
        return !before.same(after)
    }
}
struct ActionTape:Identifiable,Codable,Equatable {
    var id=UUID(),name="我的示范",created=Date()
    var binding:String
    var app:String
    var width:Int,height:Int
    var steps=[TapeStep]()
    var gap=10,rounds=1,timeout=6
    var runnable:Bool{
        (1...10000).contains(rounds) && (1...86400).contains(gap) && (1...60).contains(timeout) &&
        (1...200).contains(steps.count) && steps.contains{$0.move.kind != .wait} && steps.allSatisfy(\.valid) &&
        !app.isEmpty && !name.neat.isEmpty && width>0 && height>0
    }
    func accepts(_ f:LabFrame)->Bool{binding==f.binding && app==f.app && width==f.width && height==f.height}
}
struct TapeReport:Codable,Identifiable {
    var id=UUID(),date=Date()
    var name:String,rounds:Int,actions:Int,checks:Int,status:String
}
struct LabFrame {
    var binding:String,app:String,width:Int,height:Int
    var picture:CGImage?
    var farm:FarmStage?
    func mark(_ spot:TapSpot)throws->ScreenMark{
        if let farm=farm {return farm.stamp}
        guard let img=picture else{throw Issue("没有可验证的页面")}
        return try ScreenMark.sample(img,at:spot)
    }
}
enum FarmStage:Int,CaseIterable {
    case ripe,bare,sown,growing
    var stamp:ScreenMark{ScreenMark(scene:[UInt8(rawValue*72)],target:[UInt8(rawValue*72)])}
    var title:String{["可以收获","等待播种","需要浇水","生长中"][rawValue]}
    var instruction:String {["点击「收获」，收起成熟的胡萝卜","点击「播种」，种下新一批种子","在田地上从左往右滑动浇水","等待 3 秒后成熟"][rawValue]}
    var move:TapeMove {
        switch self {
        case .ripe:return TapeMove(kind:.tap,from:TapSpot(x:0.25,y:0.85))
        case .bare:return TapeMove(kind:.tap,from:TapSpot(x:0.75,y:0.85))
        case .sown:return TapeMove(kind:.drag,from:TapSpot(x:0.2,y:0.50),to:TapSpot(x:0.82,y:0.53),ms:420)
        case .growing:return TapeMove(kind:.wait,ms:3000)
        }
    }
    func next(_ input:TapeMove)throws->Self {
        let p=input.from
        if self == .ripe,input.kind == .tap,(0.06...0.48).contains(p.x),(0.76...0.95).contains(p.y){return .bare}
        if self == .bare,input.kind == .tap,(0.52...0.94).contains(p.x),(0.76...0.95).contains(p.y){return .sown}
        if self == .sown,input.kind == .drag,p.x<0.42,input.to.x>0.62,(0.25...0.74).contains(p.y),(0.25...0.74).contains(input.to.y){return .growing}
        throw Issue(instruction)
    }
    static var example:ActionTape {
        var tape=ActionTape(name:"胡萝卜 · 收种浇水",binding:"demo",app:"练习农场",width:720,height:540)
        for (stage,label) in zip(allCases,["收获","播种","滑动浇水","等待成熟"]){
            let next=allCases[(stage.rawValue+1)%4]
            tape.steps.append(TapeStep(move:stage.move,label:label,before:stage.stamp,after:next.stamp))
        }
        tape.gap=2;tape.rounds=2;return tape
    }
}
