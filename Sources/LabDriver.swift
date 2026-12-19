import AppKit
import Foundation

@MainActor protocol LabIO:AnyObject {
    var binding:String {get}
    func capture() async throws->LabFrame
    func perform(_ move:TapeMove,frame:LabFrame) async throws
}
@MainActor final class FarmBoard:LabIO {
    let binding="demo"
    var stage:FarmStage = .ripe
    var readyAt:TimeInterval?
    var now:()->TimeInterval={ProcessInfo.processInfo.systemUptime}
    var frame:LabFrame {
        if let due=readyAt,now()>=due {stage = .ripe;readyAt=nil}
        return LabFrame(binding:binding,app:"练习农场",width:720,height:540,farm:stage)
    }
    func capture()async throws->LabFrame {frame}
    func perform(_ move:TapeMove,frame:LabFrame)async throws{
        guard frame.farm==stage else{throw Issue("农场状态已改变")}
        stage=try stage.next(move)
        if stage == .growing {readyAt=now()+3}
    }
    func reset(){stage = .ripe;readyAt=nil}
}

// Bind the demonstration to a single Android target, user and foreground activity.
// No text from the foreground app, recording or model is interpolated into a shell command.
final class AndroidBoard:LabIO {
    var maySend:()->Bool = {true}
    let kit:Kit
    let serial:String
    let binding:String
    init(_ kit:Kit,_ serial:String){self.kit=kit;self.serial=serial;binding=tokenDigest("lab|"+serial)}
    nonisolated static func foreground(_ dump:String)throws->String{
        let rows=dump.components(separatedBy:.newlines).filter{$0.contains("mCurrentFocus=")}
        guard rows.count==1,let row=rows.first,
              let match=row.range(of:#"\bu\d+ [a-zA-Z0-9_.]+/[a-zA-Z0-9_.$]+"#,options:.regularExpression)
        else{throw Issue("无法核实前台应用，请先打开目标应用并解锁。")}
        let focus=String(row[match])
        let blocked=["com.android.systemui/","com.android.settings/","com.android.permissioncontroller/","com.google.android.permissioncontroller/","com.android.vending/","com.tencent.wework/","com.tencent.mm/","com.eg.android.AlipayGphone/","packageinstaller/"]
        guard !blocked.contains(where:focus.contains) else{throw Issue("系统、通讯或支付页面不用于循环回放。请切换到练习应用。")}
        return focus
    }
    nonisolated static func focus(_ kit:Kit,_ serial:String)throws->String {
        guard let data=PhoneFeed.call(kit,serial,["shell","dumpsys","window","windows"]) else{throw Issue("设备未响应，已停下。")}
        let text=String(decoding:data,as:UTF8.self)
        if text.contains("mCurrentFocus=") {return try foreground(text)}
        guard let other=PhoneFeed.call(kit,serial,["shell","dumpsys","window","displays"]) else{throw Issue("无法核实前台窗口。")}
        return try foreground(String(decoding:other,as:UTF8.self))
    }
    func capture()async throws->LabFrame {
        let k=kit,s=serial,key=binding
        return try await Task.detached(priority:.userInitiated){
            let activity=try Self.focus(k,s)
            guard let data=PhoneFeed.call(k,s,["exec-out","screencap","-p"]),
                let source=CGImageSourceCreateWithData(data as CFData,nil),CGImageSourceGetStatus(source) == .statusComplete,
                let img=CGImageSourceCreateImageAtIndex(source,0,[kCGImageSourceShouldCacheImmediately:true] as CFDictionary),
                !PhoneFeed.blank(img),img.width>=100,img.height>=100 else{throw Issue("未取得可验证的新画面，已停止。")}
            return LabFrame(binding:key,app:activity,width:img.width,height:img.height,picture:img)
        }.value
    }
    func perform(_ move:TapeMove,frame:LabFrame)async throws {
        guard frame.binding==binding else{throw Issue("设备不符")}
        let k=kit,s=serial
        let args=try move.arguments(CGSize(width:frame.width,height:frame.height))
        let current=try await Task.detached(priority:.userInitiated){try Self.focus(k,s)}.value
        try Task.checkCancellation()
        guard maySend() else{throw Issue("手势发出前已暂停，未发送。请核对页面后重新开始。")}
        guard current==frame.app else{throw Issue("应用已切换，不执行手势。")}
        let ok=await Task.detached(priority:.userInitiated){
            PhoneFeed.call(k,s,["shell","input"]+args) != nil
        }.value
        guard ok else{throw Issue("手势执行未确认，检查设备后再继续。")}
    }
}
