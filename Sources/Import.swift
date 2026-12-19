import AppKit
import PDFKit

private final class SheetReader:NSObject, XMLParserDelegate {
    var shared=[String](), rows=[[String]]()
    var kind="", cellType="", column=0, row=[String](), val="", capture=false,formula=false
    func load(_ data:Data)throws {
        let parser=XMLParser(data:data)
        parser.shouldResolveExternalEntities=false;parser.delegate=self
        guard parser.parse() else{throw Issue("无法读取工作表，请另存为 CSV。")}
    }
    func parser(_ parser:XMLParser,didStartElement elementName:String,namespaceURI:String?,qualifiedName:String?,attributes a:[String:String]=[:]){
        let name=elementName.components(separatedBy:":").last!
        switch name {
        case "si":kind="shared";val=""
        case "row":row=[]
        case "c":
            kind="cell";val="";cellType=a["t"] ?? "";formula=false
            let letters=(a["r"] ?? "").utf8.prefix(3).prefix{$0>=65 && $0<=90}
            column=letters.isEmpty ? row.count:letters.reduce(0){$0*26+Int($1)-64}-1
        case "f":formula=true
        case "v","t":capture=true
        default:break
        }
    }
    func parser(_ parser:XMLParser,foundCharacters string:String){if capture {val+=string}}
    func parser(_ parser:XMLParser,didEndElement elementName:String,namespaceURI:String?,qualifiedName:String?){
        switch elementName.components(separatedBy:":").last {
        case "t","v":capture=false
        case "si":shared.append(val)
        case "c":
            if column>=0,column<32 {
                while row.count<=column {row.append("")}
                if cellType=="s",let n=Int(val),shared.indices.contains(n){val=shared[n]}
                row[column]=formula ? "":val
            }
        case "row": if !row.isEmpty {rows.append(row)};if rows.count>5001{parser.abortParsing()}
        default:break
        }
    }
}
enum Intake {
    static func split(_ s:String,separator:Character)->[[String]]{
        var output=[[String]](),row=[String](),text="",quoted=false
        let chars=Array(s.replacingOccurrences(of:"\r\n",with:"\n").replacingOccurrences(of:"\r",with:"\n"))
        var i=0
        while i<chars.count {
            let c=chars[i]
            if c=="\"" {
                if quoted && i+1<chars.count && chars[i+1]=="\"" {text.append("\"");i+=1}
                else {quoted.toggle()}
            }else if !quoted && c==separator {row.append(text.neat);text=""}
            else if !quoted && c=="\n"{row.append(text.neat);output.append(row);row=[];text=""}
            else{text.append(c)}
            i+=1
        }
        if !row.isEmpty || !text.isEmpty {row.append(text.neat);output.append(row)}
        return output
    }
    static func table(_ rows:[[String]],_ label:String)throws->[Fact] {
        guard rows.count<=5001 else{throw Issue("表格超过 5000 条，请拆分导入。")}
        let fmt=DateFormatter();fmt.locale=Locale(identifier:"en_US_POSIX");fmt.dateFormat="yyyy-MM-dd";fmt.isLenient=false
        var out=[Fact]()
        for (i,row) in rows.enumerated() {
            let cells=row.map{$0.neat}
            if cells.allSatisfy({$0.isEmpty}){continue}
            if i==0,["问题","问","question","标题","游客问题"].contains(cells[0].lowercased()){continue}
            guard cells.count>=2 else{throw Issue("第 \(i+1) 行缺少答案列。")}
            var f=Fact(question:cells[0].redacted,answer:cells[1].redacted,tags:cells.count>2 ? cells[2].redacted:"",source:label+" · 第 \(i+1) 行")
            if cells.count>3,!cells[3].isEmpty {
                if let n=Int(cells[3]),(30000...100000).contains(n){f.until=Calendar.current.date(byAdding:.day,value:n,to:fmt.date(from:"1899-12-30")!)}
                else {f.until=fmt.date(from:cells[3])}
                if f.until==nil {throw Issue("第 \(i+1) 行的有效期请使用 yyyy-MM-dd。")}
            }
            if cells.count>4,!cells[4].isEmpty {
                guard let kind=Kind(rawValue:cells[4]) else{throw Issue("第 \(i+1) 行的业务类型不匹配，请检查模板。")}
                f.kind=kind
            }
            guard f.valid else {throw Issue("第 \(i+1) 行问题或答案为空、过长或为公式，请使用纯文本值。")}
            out.append(f)
        }
        return out
    }
    static func article(_ s:String,_ label:String)->[Fact] {
        var out=[Fact](),q="",a="",heading="",plain=[String]()
        func finish(){
            if !q.isEmpty && !a.isEmpty {out.append(Fact(question:q.redacted,answer:a.redacted,source:label))}
            q="";a=""
        }
        func paragraph(){
            let t=plain.joined(separator:" ").neat
            if !t.isEmpty {
                let title=heading.isEmpty ? String(t.prefix(36)):heading
                out.append(Fact(question:title.redacted,answer:t.redacted,source:label))
            }
            plain=[]
        }
        for line in s.components(separatedBy:.newlines) {
            let l=line.neat
            if l.isEmpty {paragraph();continue}
            if l.hasPrefix("#") {finish();paragraph();heading=l.trimmingCharacters(in:CharacterSet(charactersIn:"# "));continue}
            let parts=l.split(maxSplits:1,omittingEmptySubsequences:false,whereSeparator:{$0=="：" || $0==":"})
            let kind=parts.count==2 ? String(parts[0]).neat.lowercased():""
            if ["问","问题","游客","客户","用户","q","顾客"].contains(kind) {
                finish();paragraph();q=String(parts[1]).neat
            }else if ["答","答案","客服","回复","a","工作人员"].contains(kind) {
                if !q.isEmpty{a+=(a.isEmpty ? "":" ")+String(parts[1]).neat}
            }else if !q.isEmpty {
                if a.isEmpty {q+=l}else{a+=" "+l}
            }else{plain.append(l)}
        }
        finish();paragraph()
        return out.filter{$0.valid}
    }
    static func xml(_ url:URL,_ name:String)throws->Data? {
        let p=Process(),pipe=Pipe()
        p.executableURL=URL(fileURLWithPath:"/usr/bin/unzip")
        p.arguments=["-p",url.path,name];p.standardOutput=pipe;p.standardError=FileHandle.nullDevice
        try p.run()
        var bytes=Data()
        defer {if p.isRunning {p.terminate()};try? pipe.fileHandleForReading.close()}
        while let chunk=try pipe.fileHandleForReading.read(upToCount:65536),!chunk.isEmpty {
            bytes.append(chunk)
            if bytes.count>16000000 {throw Issue("展开后的内容过大，请拆分文件。")}
        }
        p.waitUntilExit()
        return p.terminationStatus==0 ? bytes:nil
    }
    static func read(_ url:URL)throws->[Fact]{
        let ext=url.pathExtension.lowercased(),name=url.lastPathComponent
        let bytes=try url.resourceValues(forKeys:[.fileSizeKey]).fileSize ?? 0
        guard bytes>0,bytes<=12000000 else{throw Issue("请选择不超过 12 MB 的非空文件。")}
        var out=[Fact]()
        switch ext {
        case "xlsx":
            let parser=SheetReader()
            if let shared=try xml(url,"xl/sharedStrings.xml"){try parser.load(shared)}
            guard let sheet=try xml(url,"xl/worksheets/sheet1.xml") else{throw Issue("找不到第一个工作表，请另存为 CSV。")}
            try parser.load(sheet)
            out=try table(parser.rows,name)
        case "docx","doc":
            let s=try NSAttributedString(url:url,options:[.documentType:ext=="docx" ? NSAttributedString.DocumentType.officeOpenXML:.docFormat],documentAttributes:nil)
            out=article(s.string,name)
        case "pdf":
            guard let pdf=PDFDocument(url:url),!pdf.isLocked,pdf.pageCount<=250 else{throw Issue("PDF 被锁定、损坏或超过 250 页。")}
            for i in 0..<pdf.pageCount {out+=article(pdf.page(at:i)?.string ?? "",name+" · 页 \(i+1)")}
        case "txt","md","csv","tsv":
            let s=try String(contentsOf:url,encoding:.utf8).trimmingCharacters(in:CharacterSet(charactersIn:"\u{feff}"))
            if ext=="txt" || ext=="md" {out=article(s,name)}
            else{out=try table(split(s,separator:ext=="csv" ? ",":"\t"),name)}
        default:throw Issue("请使用 DOCX、DOC、XLSX、CSV、TSV、PDF、TXT 或 Markdown。")
        }
        guard !out.isEmpty,out.count<=5000 else{throw Issue("没有可用文本或超过 5000 条。扫描件请先识别文字，问答需成对。")}
        return out
    }
}
