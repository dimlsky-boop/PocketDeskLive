import AppKit
import CoreText

enum DemoExport {
    // Only frames the operator has individually checked during this session may leave memory.
    static func pdf(_ draft:DemoReview,_ pictures:[UUID:Data],_ selection:Set<UUID>)throws->Data{
        let chosen=draft.steps.filter{selection.contains($0.id) && $0.scene != .blocked}
        guard !chosen.isEmpty else{throw Issue("请先勾选需要导出的画面")}
        let data=NSMutableData()
        var page=CGRect(x:0,y:0,width:540,height:900)
        guard let consumer=CGDataConsumer(data:data),let ctx=CGContext(consumer:consumer,mediaBox:&page,nil) else{throw Issue("无法创建复盘文件")}
        for (i,step) in chosen.enumerated(){
            try autoreleasepool{
                guard let bytes=pictures[step.id],let image=DemoFrame(time:step.time,data:bytes).image else{throw Issue("关键帧已失效，请重新采集")}
                ctx.beginPDFPage(nil)
                ctx.setFillColor(CGColor(gray:1,alpha:1));ctx.fill(page)
                func caption(_ value:String,_ y:CGFloat,_ size:CGFloat) {
                    let line=NSAttributedString(string:value,attributes:[.font:NSFont.systemFont(ofSize:size),.foregroundColor:NSColor.black])
                    ctx.textPosition=CGPoint(x:24,y:y)
                    CTLineDraw(CTLineCreateWithAttributedString(line),ctx)
                }
                caption("PocketDesk    /    操作复盘     \(i+1) / \(chosen.count)                  "+step.stamp,863,14)
                caption(step.scene.rawValue+"   ·   画面分类待核实",831,18)
                let scale=min(492/CGFloat(image.width),750/CGFloat(image.height))
                let w=CGFloat(image.width)*scale,h=CGFloat(image.height)*scale
                ctx.draw(image,in:CGRect(x:(540-w)/2,y:64+(750-h)/2,width:w,height:h))
                caption("仅供复盘  ·  不能据此确认触点、收件人或发送结果",26,12)
                ctx.endPDFPage()
            }
        }
        ctx.closePDF()
        return data as Data
    }
}
