import CoreGraphics
import Foundation

// Direct bitmap rendering without relying on Core Image or GPU support. QR version 4,
// byte mode, level M, mask 0. Two 32-byte blocks each carry 18 parity bytes.
enum PairSymbol {
    private static func multiply(_ x:Int,_ y:Int)->Int{
        var a=x,b=y,out=0
        while b>0 {
            if b & 1 != 0 {out ^= a}
            b >>= 1;a <<= 1
            if a & 256 != 0 {a ^= 0x11d}
        }
        return out
    }
    private static func parity(_ data:[Int])->[Int]{
        var generator=[1],root=1
        for _ in 0..<18 {
            var next=generator+[0]
            for j in generator.indices {next[j+1] ^= multiply(root,generator[j])}
            generator=next;root=multiply(root,2)
        }
        var rest=data+Array(repeating:0,count:18)
        for i in data.indices {
            let factor=rest[i]
            for j in generator.indices {rest[i+j] ^= multiply(factor,generator[j])}
        }
        return Array(rest.suffix(18))
    }
    static func draw(_ value:String)->CGImage? {
        let input=value.utf8.map(Int.init)
        guard input.count<=62 else{return nil}
        var data=[0x40 | (input.count>>4)],carry=(input.count & 15)<<4
        for byte in input {data.append(carry | (byte>>4));carry=(byte & 15)<<4}
        data.append(carry)
        var filler=0xec
        while data.count<64{data.append(filler);filler ^= 0xfd}
        var a=Array(data.prefix(32)),b=Array(data.suffix(32))
        a+=parity(a);b+=parity(b)
        let stream=zip(a,b).flatMap{[$0.0,$0.1]}
        let n=33
        var cells=[Int](repeating:-1,count:n*n)
        func put(_ x:Int,_ y:Int,_ dark:Bool) {
            if x>=0,y>=0,x<n,y<n {cells[y*n+x]=dark ? 1:0}
        }
        for v in 0..<n {put(6,v,v%2==0);put(v,6,v%2==0)}
        for (cx,cy) in [(3,3),(29,3),(3,29)] {
            for dx in -4...4 {for dy in -4...4{
                let d=max(abs(dx),abs(dy))
                put(cx+dx,cy+dy,d==3 || d<=1)
            }}
        }
        for dx in -2...2 {for dy in -2...2{put(26+dx,26+dy,max(abs(dx),abs(dy)) != 1)}}
        func format(_ i:Int)->Bool { (0x5412 >> i) & 1 != 0 }
        for i in 0..<6 {put(8,i,format(i))}
        put(8,7,format(6));put(8,8,format(7));put(7,8,format(8))
        for i in 9..<15 {put(14-i,8,format(i))}
        for i in 0..<8 {put(32-i,8,format(i))}
        for i in 8..<15 {put(8,18+i,format(i))}
        put(8,25,true)
        var col=32,up=true,bit=0
        while col>0 {
            if col==6 {col=5}
            for r in 0..<n {
                let y=up ? 32-r:r
                for x in [col,col-1] where cells[y*n+x]<0 {
                    let dark=bit<stream.count*8 && (stream[bit/8] >> (7-bit%8)) & 1 != 0
                    put(x,y,dark != ((x+y)%2==0))
                    bit+=1
                }
            }
            up.toggle();col-=2
        }
        guard bit==807,!cells.contains(-1) else{return nil}
        let size=328
        var pixels=Data(repeating:255,count:size*size)
        for y in 0..<n {for x in 0..<n where cells[y*n+x]==1 {
            for row in 0..<8{
                let start=((y+4)*8+row)*size+(x+4)*8
                pixels.resetBytes(in:start..<(start+8))
            }
        }}
        guard let provider=CGDataProvider(data:pixels as CFData) else{return nil}
        return CGImage(width:size,height:size,bitsPerComponent:8,bitsPerPixel:8,bytesPerRow:size,space:CGColorSpaceCreateDeviceGray(),bitmapInfo:CGBitmapInfo(rawValue:0),provider:provider,decode:nil,shouldInterpolate:false,intent:.defaultIntent)
    }
}
