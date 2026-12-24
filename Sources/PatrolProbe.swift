import AppKit
import ImageIO

// All calls in this reader are observational. No navigation, focus changes, clipboard or message entry.
enum PatrolProbe {
    static let changed="设备身份已变化，重新核对中"
    static let notList="未看到企微消息列表"
    static func identity(_ kit:Kit,_ serial:String)->String? {
        if Phone.virtual(serial) {return tokenDigest("emulator|"+serial)}
        for (prefix,args) in [("device",["shell","getprop","ro.serialno"]),("android",["shell","settings","get","secure","android_id"])] {
            guard let data=PhoneFeed.call(kit,serial,args) else{continue}
            let s=String(decoding:data,as:UTF8.self).neat
            if s.range(of:"^[A-Za-z0-9_-]{6,80}$",options:.regularExpression) != nil,
               !["unknown","0123456789abcdef","1234567890abcdef","9774d56d682e549c"].contains(s.lowercased()),Set(s).count>1 {
                return tokenDigest(prefix+"|"+s)
            }
        }
        return nil
    }
    static func focus(_ kit:Kit,_ serial:String)->Bool {
        for section in ["windows","displays"] {
            guard let data=PhoneFeed.call(kit,serial,["shell","dumpsys","window",section]) else{return false}
            let rows=String(decoding:data,as:UTF8.self).split(separator:"\n").filter{$0.contains("mCurrentFocus=")}
            if !rows.isEmpty {return rows.count==1 && rows[0].contains(" com.tencent.wework/")}
        }
        return false
    }
    static func run(_ kit:Kit,_ phone:PatrolPhone)->PatrolRead {
        autoreleasepool {
            let s=phone.serial
            guard let key=identity(kit,s) else{return .unavailable("设备未响应或授权失效")}
            guard key==phone.id else{return .unavailable(changed)}
            guard focus(kit,s) else{return .unavailable("锁屏或企微不在前台")}
            for ext in ["-j","-p"] {
                guard let bytes=PhoneFeed.call(kit,s,["exec-out","screencap",ext]),
                      let source=CGImageSourceCreateWithData(bytes as CFData,nil),
                      CGImageSourceGetStatus(source) == .statusComplete,
                      let image=CGImageSourceCreateImageAtIndex(source,0,nil) else{continue}
                guard image.width<image.height,!PhoneFeed.blank(image),let badges=BadgeMap(image) else{return .unavailable("黑屏或非竖屏")}
                do {
                    let lines=try Reading.scan(image,region:CGRect(x:0,y:0,width:1,height:1))
                    try Reading.checkSafety(lines)
                    return classify(lines,red:badges.red)
                } catch {return .unavailable(error.localizedDescription)}
            }
            return .unavailable("未取得新画面，请检查连接")
        }
    }
    static func classify(_ lines:[Line],red:(CGFloat,CGFloat)->Bool)->PatrolRead {
        let title=lines.contains{$0.text.folded.hasPrefix("消息") && abs($0.rect.midX-0.5)<0.17 && $0.rect.midY<0.124}
        let nav=lines.contains{$0.rect.midY>0.89 && ["工作台","通讯录","邮件","文档","消息"].contains(where:$0.text.contains)}
        let filters=lines.contains{$0.rect.midY<0.2 && ["未读","日程","待办","会议","全部"].contains(where:$0.text.contains)}
        guard title && (nav || filters),!lines.contains(where:{["选择联系人","选择聊天","发送给：","已选择"].contains($0.text.neat)}) else{return .unavailable(notList)}
        let body=lines.filter{$0.rect.midY>0.12 && $0.rect.midY<0.935}
        guard !body.isEmpty || lines.contains(where:{$0.text.contains("暂无") || $0.text.contains("没有未读")}) else{return .unavailable("列表内容无法辨认")}
        var result=PatrolRead()
        for tag in body where tag.text.contains("微信") && tag.rect.minX<0.78 {
            let y=tag.rect.midY
            let head=body.filter{abs($0.rect.midY-y)<0.012 && $0.rect.midX<0.82}.sorted{$0.rect.minX<$1.rect.minX}.map(\.text).joined()
            guard !["群聊","外部群","客户群","本人自聊","我的企业","企业微信","微信团队","微信支付","服务通知","文件传输助手"].contains(where:head.contains),
                  head.range(of:"[（(][0-9]+[）)]",options:.regularExpression)==nil,
                  red(0.171,y-0.018) else{continue}
            let summary=body.filter{$0.rect.midY>y+0.012 && $0.rect.midY<y+0.055 && $0.rect.minX>0.14}.map(\.text).joined()
            guard !summary.contains("撤回了一条消息") else{continue}
            result.unread.insert(tokenDigest(head.folded+"|"+summary.folded))
        }
        return result
    }
}

// A WeCom unread marker is a compact red area overlapping the top right of an avatar.
// Work on a small in-memory bitmap. Coordinates are fractions of the full portrait frame.
struct BadgeMap {
    let width=360
    let height:Int
    var pixels:[UInt8]
    init?(_ image:CGImage) {
        let w=360,h=Int((Double(image.height)*360/Double(image.width)).rounded())
        guard (361...1480).contains(h) else{return nil}
        height=h
        var bytes=[UInt8](repeating:0,count:w*h*4)
        let ok=bytes.withUnsafeMutableBytes { raw -> Bool in
            guard let context=CGContext(data:raw.baseAddress,width:w,height:h,bitsPerComponent:8,bytesPerRow:w*4,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue) else{return false}
            context.draw(image,in:CGRect(x:0,y:0,width:w,height:h));return true
        }
        guard ok else{return nil}
        pixels=bytes
    }
    func red(_ x:CGFloat,_ y:CGFloat)->Bool {
        let px=Int(CGFloat(width)*x),py=Int(CGFloat(height)*y)
        guard px>13,px<width-14,py>13,py<height-14 else{return false}
        var n=0,outer=0
        for row in (py-12)...(py+12) {
            for col in (px-12)...(px+12) {
                let i=(row*width+col)*4
                let r=Int(pixels[i]),g=Int(pixels[i+1]),b=Int(pixels[i+2])
                if r>192 && r>g+72 && r>b+66 && abs(g-b)<75 {
                    n+=1
                    if row<py-2 || col>px+2 {outer+=1}
                }
            }
        }
        return n>=30 && outer>=15
    }
}
