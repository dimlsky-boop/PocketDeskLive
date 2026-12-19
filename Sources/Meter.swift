import Foundation

struct Bill:Codable,Identifiable {
    var id=UUID(),at=Date()
    var device:String,job:String,model:String,amount:Double
    var input=0,output=0
    var status="预留"
    var held=true
}
struct Memo {
    var at=Date()
    var answer:String
    var sources:[Fact]
}
struct Completion {
    var answer:String
    var usage:(Int,Int)?
    static func parse(_ bytes:Data,kind:EndpointType)throws->Completion {
        let failure=Issue("模型返回异常")
        guard bytes.count<=1_048_576,let data=try JSONSerialization.jsonObject(with:bytes) as? [String:Any] else{throw failure}
        let answer:String?
        if kind == .responses {
            guard data["status"] as? String=="completed",let list=data["output"] as? [[String:Any]] else{throw failure}
            let parts=list.filter{$0["type"] as? String=="message"}.flatMap{$0["content"] as? [[String:Any]] ?? []}
            answer=parts.filter{$0["type"] as? String=="output_text"}.compactMap{$0["text"] as? String}.joined()
        } else {
            guard let choice=(data["choices"] as? [[String:Any]])?.first,choice["finish_reason"] as? String=="stop" else{throw failure}
            answer=(choice["message"] as? [String:Any])?["content"] as? String
        }
        var usage:(Int,Int)?
        if let info=data["usage"] as? [String:Any],
           let a=(info["input_tokens"] ?? info["prompt_tokens"]) as? Int,
           let b=(info["output_tokens"] ?? info["completion_tokens"]) as? Int,
           a>0,b>0,a<=100000000,b<=100000000 {usage=(a,b)}
        return Completion(answer:answer?.neat ?? "",usage:usage)
    }
}
private final class NoRedirect:NSObject,URLSessionTaskDelegate {
    func urlSession(_ session:URLSession,task:URLSessionTask,willPerformHTTPRedirection response:HTTPURLResponse,newRequest request:URLRequest,completionHandler:@escaping (URLRequest?)->Void){completionHandler(nil)}
}
enum ModelHTTP {
    static func send(_ request:URLRequest,kind:EndpointType) async throws->Completion {
        let config=URLSessionConfiguration.ephemeral
        config.urlCache=nil;config.httpCookieStorage=nil;config.urlCredentialStorage=nil;config.timeoutIntervalForResource=35
        let session=URLSession(configuration:config,delegate:NoRedirect(),delegateQueue:nil)
        defer{session.invalidateAndCancel()}
        let (data,res)=try await session.data(for:request)
        guard (res as? HTTPURLResponse)?.statusCode==200 else{throw Issue("请求失败")}
        return try Completion.parse(data,kind:kind)
    }
}
extension CareStore {
    func cached(_ packet:TextPacket,now:Date=Date())->String?{
        let c=park.config
        guard c.cache,let v=cache[packet.cacheID],v.sources==packet.references,
              v.sources.allSatisfy({park.facts.contains($0) && $0.active}),
              Calendar.current.isDate(v.at,inSameDayAs:now),now>=v.at,
              now.timeIntervalSince(v.at)<Double(c.ttl)*60 else{return nil}
        return v.answer
    }
    @MainActor func generate(_ item:Ticket,_ packet:TextPacket,allowRequest:Bool,
         credential:(String)throws->String=KeyVault.read,
         send:(URLRequest,EndpointType)async throws->Completion=ModelHTTP.send) async ->(String,String)? {
        let pid=park.id,config=park.config,r=packet.route
        func current()->Bool{
            park.id==pid && park.items.contains(item) && park.config==config && DeskRouter.plan(item,park)==packet &&
            (item.fact==nil || stillValid(item))
        }
        guard !running.contains(item.id),current() else{alert="问题、资料或设置发生变化，请重新核对。";return nil}
        running.insert(item.id);defer{running.remove(item.id)}
        func stop(_ reason:String)->(String,String)? {
            guard current() else{return nil}
            var t=item;t.stage = .human;t.reason=reason+" · 已转人工";update(t);alert=t.reason
            return nil
        }
        if r.kind == .offline {return (packet.local,"本地规则")}
        var bill=Bill(device:item.origin,job:packet.job.rawValue,model:r.model,amount:packet.reserve)
        func insert(){
            if file.parks[index].bills==nil {file.parks[index].bills=[]}
            file.parks[index].bills?.append(bill)
        }
        if let hit=cached(packet) {
            bill.amount=0;bill.status="复用";bill.held=false;insert();save()
            return (hit,"缓存复用")
        }
        guard allowRequest else{return nil}
        guard !locked,r.valid,(r.isLoop && bill.amount==0) || (config.daily>0 && park.spent+bill.amount<=config.daily) else{return stop("预算不足或配置无效，未请求")}
        let request:URLRequest
        do{request=try r.request(packet,credential(r.account(pid)))}catch{return stop("密钥或接口不可用，未请求")}
        guard current(),bill.amount==0 || park.spent+bill.amount<=config.daily else{return stop("配置变化或超预算，未请求")}
        insert()
        guard save() else{
            file.parks[index].bills?.removeAll{$0.id==bill.id}
            return stop("无法保存费用，未请求")
        }
        let res=try? await send(request,r.kind)
        guard let pi=file.parks.firstIndex(where:{$0.id==pid}),let bi=file.parks[pi].bills?.firstIndex(where:{$0.id==bill.id}) else{return nil}
        let valid=current() && Calendar.current.isDateInToday(bill.at)
        let ok=res.map{DeskRouter.suitable($0.answer,packet)} ?? false
        if let (a,b)=res?.usage {
            bill.input=a;bill.output=b;bill.amount=r.cost(a,b);bill.held=false
        }
        bill.status=res==nil ? "失败" : !valid ? "已丢弃" : ok ? "已返回":"已拦截"
        file.parks[pi].bills?[bi]=bill;save()
        guard valid else {alert="咨询、日期、资料或配置已改变，未采用模型结果。";return nil}
        guard let result=res,ok else{return stop(res==nil ? "模型请求失败，保留预留额":"回复未通过检查")}
        if config.cache {
            if cache.count>=256 {cache.removeAll()}
            cache[packet.cacheID]=Memo(answer:result.answer,sources:packet.references)
        }
        return (result.answer,"模型草稿 · "+r.model)
    }
}
