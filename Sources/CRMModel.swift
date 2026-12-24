import Foundation
import SwiftUI

enum CRMStage:String,Codable,CaseIterable {
    case fresh="新咨询", serving="接待中", returning="待回访", resolved="已结案", archived="已归档"
}
struct CRMTask:Codable,Identifiable,Equatable {
    var id=UUID(), at=Date()
    var title:String
    var owner:String
    var due:Date
    var closed:Date?
    var result=""
    var ticket:UUID?
}
struct CRMLog:Codable,Identifiable,Equatable {
    var id=UUID(), at=Date()
    var content:String
}
struct Customer:Codable,Identifiable,Equatable {
    var id=UUID()
    var thread:String
    var code:String
    var name=""
    var owner=""
    var tags=""
    var stage=CRMStage.fresh
    var starred=false
    var phone=false
    var since=Date()
    var notes=[CRMLog]()
    var tasks=[CRMTask]()
    var title:String {name.neat.isEmpty ? code:name}
    var open:[CRMTask]{tasks.filter{$0.closed==nil}.sorted{$0.due<$1.due}}
    var labels:[String] {tags.components(separatedBy:CharacterSet(charactersIn:"、,，;；")).map(\.neat).filter{!$0.isEmpty}}
    var summary:String {[title,code,owner,tags,stage.rawValue].joined(separator:" ")}
    static func manual(_ code:String)->Customer {Customer(thread:FlowEngine.phoneThread(nil,code.neat),code:code.neat)}
    static func validCode(_ s:String)->Bool{
        !s.folded.isEmpty && s==s.redacted && s.count<=48 && !s.contains("[号码]") && !s.contains("[邮箱]") && !s.contains("\n")
    }
    func clean() -> Customer? {
        guard !thread.isEmpty, !code.neat.isEmpty, name.count<=40,owner.count<=32,tags.count<=120,
              [name,owner,tags].allSatisfy({$0==$0.redacted && !$0.contains("\n")}) else{return nil}
        var c=self
        c.name=name.neat;c.owner=owner.neat
        var seen=Set<String>()
        c.tags=labels.filter{seen.insert($0).inserted}.joined(separator:"、")
        return c
    }
}
extension Ticket {
    var crmKey:String {threadID ?? flow?.thread ?? (fromPhone || !Customer.validCode(alias) ? "legacy-"+id.uuidString:FlowEngine.phoneThread(nil,alias))}
    var equipmentOnly:Bool {method=="手机任务中止" || (alias.hasSuffix(" 设备任务") && fromPhone && question.hasPrefix("请检查设备"))}
}
extension Park {
    var clients:[Customer]{customers ?? []}
    func profile(_ t:Ticket)->Customer? {clients.first{$0.thread==t.crmKey}}
    func history(_ c:Customer)->[Ticket] {items.filter{$0.crmKey==c.thread}}
    mutating func prepareCRM(){
        var all=clients
        var seen=Set(all.map(\.thread))
        for t in items.reversed() where !t.equipmentOnly && seen.insert(t.crmKey).inserted {
            all.append(Customer(thread:t.crmKey,code:t.alias,owner:t.claimed==nil ? "":t.owner,stage:.serving,phone:t.fromPhone,since:t.created))
        }
        customers=all
    }
    mutating func attach(_ t:Ticket){
        if customers==nil {prepareCRM()}
        if let i=customers?.firstIndex(where:{$0.thread==t.crmKey}){
            if let stage=customers?[i].stage,[CRMStage.resolved,.archived].contains(stage) {
                customers?[i].stage = .serving
                customers?[i].notes.insert(CRMLog(content:"收到新咨询，重新接待"),at:0)
            }
        } else if !t.equipmentOnly {
            customers?.append(Customer(thread:t.crmKey,code:t.alias,phone:t.fromPhone,since:t.created))
        }
    }
}
struct CRMRow:Identifiable {
    var c:Customer
    var tickets:[Ticket]
    var id:UUID{c.id}
    var last:Date{tickets.first?.created ?? c.since}
    var human:Int{tickets.filter{$0.stage == .human}.count}
    var active:Int{tickets.filter{$0.stage != .done}.count}
    var flow:Ticket?{tickets.first{$0.flow != nil}}
    var fact:Ticket?{tickets.first{$0.fact != nil || $0.flow?.cardSnapshot != nil}}
    var status:String {human>0 ? "待人工":active>0 ? "待处理":c.stage.rawValue}
}
enum Segment:String,CaseIterable { case all="在管客户",human="待人工",due="跟进到期",star="重点客户",unassigned="未分配",archive="已归档" }
enum ProfilePane:String,CaseIterable {case history="会话记录",tasks="跟进与备注",material="知识与 SOP"}
struct CRMNav {
    var selected:UUID?
    var pane=ProfilePane.history
    var segment=Segment.all
    var search="",owner="",tag=""
    var stage:CRMStage?
    var fromTasks=false
    var linked:UUID?
    var source:UUID?
    var backTo:CareTab?
    var sop:UUID?
    var knowledge:UUID?
}
extension Park {
    var directory:[CRMRow] {
        let grouped=Dictionary(grouping:items,by:\.crmKey)
        return clients.map{CRMRow(c:$0,tickets:grouped[$0.thread] ?? [])}.sorted{$0.last>$1.last}
    }
    func detail(_ id:UUID?)->CRMRow? {
        guard let c=clients.first(where:{$0.id==id}) else{return nil}
        return CRMRow(c:c,tickets:history(c))
    }
}
extension CRMRow {
    func matches(_ state:CRMNav,_ now:Date)->Bool {
        guard (c.stage == .archived)==(state.segment == .archive),
              state.owner.isEmpty || c.owner==state.owner, state.tag.isEmpty || c.labels.contains(state.tag),
              state.stage==nil || c.stage==state.stage else{return false}
        switch state.segment {
        case .human:if human==0{return false}
        case .due:if !c.open.contains(where:{$0.due<=now}){return false}
        case .star:if !c.starred{return false}
        case .unassigned:if !c.owner.isEmpty{return false}
        default:break
        }
        let q=state.search.neat
        return q.isEmpty || c.summary.localizedCaseInsensitiveContains(q) || tickets.contains{$0.question.localizedCaseInsensitiveContains(q)} || c.notes.contains{$0.content.localizedCaseInsensitiveContains(q)}
    }
}
struct CRMFollow:Identifiable {
    var c:Customer
    var task:CRMTask
    var id:UUID{task.id}
}
extension CareStore {
    var agenda:[CRMFollow] {
        park.clients.flatMap{c in c.tasks.map{CRMFollow(c:c,task:$0)}}.sorted{$0.task.due<$1.task.due}
    }
    @discardableResult func commitCRM(_ rows:[Customer])->Bool {
        guard !locked, Set(rows.map(\.thread)).count==rows.count, Set(rows.map(\.id)).count==rows.count else{alert="存储被占用或客户代号重复";return false}
        let i=index,prior=file.parks[i].customers
        file.parks[i].customers=rows
        guard save() else{file.parks[i].customers=prior;return false}
        return true
    }
    @discardableResult func putClient(_ value:Customer)->Bool {
        guard var c=value.clean() else{alert="请使用脱敏文字，并检查字段长度";return false}
        var all=park.clients
        if let i=all.firstIndex(where:{$0.id==c.id}){
            let old=all[i]
            guard old.thread==c.thread,old.code==c.code else{return false}
            c.tasks=old.tasks;c.notes=old.notes
            if c.stage == .archived || c.stage == .resolved {
                guard old.open.isEmpty,!park.history(old).contains(where:{$0.stage != .done}) else{
                    alert="仍有未完成的咨询或跟进，请先处理再结案或归档";return false
                }
            }
            var changes=[String]()
            if old.owner != c.owner {changes.append("负责人改为 "+(c.owner.isEmpty ? "未分配":c.owner))}
            if old.stage != c.stage {changes.append(old.stage.rawValue+" → "+c.stage.rawValue)}
            if old.tags != c.tags {changes.append("更新标签")}
            if old.name != c.name {changes.append("修改备注名")}
            if !changes.isEmpty {c.notes.insert(CRMLog(content:changes.joined(separator:" · ")),at:0)}
            all[i]=c
        }else{
            guard Customer.validCode(c.code),c.thread==Customer.manual(c.code).thread,!all.contains(where:{$0.thread==c.thread}) else{alert="访客代号重复或无效，请使用唯一的脱敏代号";return false}
            all.append(c)
        }
        return commitCRM(all)
    }
    @discardableResult func note(_ id:UUID,_ text:String)->Bool {
        var all=park.clients
        guard let i=all.firstIndex(where:{$0.id==id}),!text.neat.isEmpty,text.count<=500,text.redacted==text else{alert="请填写 1–500 字的脱敏备注";return false}
        all[i].notes.insert(CRMLog(content:text.neat),at:0)
        return commitCRM(all)
    }
    @discardableResult func schedule(_ id:UUID,_ value:CRMTask)->Bool {
        var all=park.clients
        guard let i=all.firstIndex(where:{$0.id==id}),!value.title.neat.isEmpty,value.title.count<=140,
              !value.owner.neat.isEmpty,value.owner.count<=32,value.owner.redacted==value.owner,value.title.redacted==value.title,
              value.ticket==nil || park.history(all[i]).contains(where:{$0.id==value.ticket}) else{alert="请检查客户、负责人和跟进内容，避免填写敏感信息";return false}
        if let j=all[i].tasks.firstIndex(where:{$0.id==value.id}){
            guard all[i].tasks[j].closed==nil else{return false}
            all[i].tasks[j]=value
        }else{all[i].tasks.append(value)}
        all[i].stage = .returning
        return commitCRM(all)
    }
    @discardableResult func complete(_ id:UUID,_ taskID:UUID,_ outcome:String)->Bool {
        var all=park.clients
        guard let i=all.firstIndex(where:{$0.id==id}),let j=all[i].tasks.firstIndex(where:{$0.id==taskID && $0.closed==nil}),
              !outcome.neat.isEmpty,outcome.count<=500,outcome.redacted==outcome else{alert="请填写脱敏的跟进结果，最多 500 字";return false}
        all[i].tasks[j].closed=Date();all[i].tasks[j].result=outcome.neat
        if all[i].open.isEmpty && all[i].stage == .returning {all[i].stage = .serving}
        return commitCRM(all)
    }
    func openCustomer(_ id:UUID,pane:ProfilePane = .history,fromTasks:Bool=false){
        guard park.clients.contains(where:{$0.id==id}) else{return}
        crm.selected=id;crm.linked=nil;crm.pane=pane;crm.fromTasks=fromTasks;crm.backTo=nil;crm.source=nil
        tab = .crm;alert=""
    }
    func openTicket(_ ticket:Ticket,client:UUID?=nil){
        crm.linked=client;crm.source=nil;crm.backTo=nil;selection=ticket.id;tab=ticket.stage == .human ? .manual:.inbox;alert=""
    }
    func resource(_ page:CareTab,_ ticket:Ticket?,_ id:UUID?){
        crm.backTo=tab;crm.source=ticket?.id;crm.knowledge=page == .library ? id:nil;crm.sop=page == .sop ? id:nil
        tab=page;alert=""
    }
    func returnToWork(){
        guard let dest=crm.backTo else{return}
        if dest != .crm,let id=crm.source {selection=id}
        tab=dest;crm.backTo=nil;crm.source=nil;crm.knowledge=nil;crm.sop=nil;alert=""
    }
    func navigate(_ dest:CareTab){
        crm.selected=nil;crm.linked=nil;crm.source=nil;crm.backTo=nil;crm.knowledge=nil;crm.sop=nil
        tab=dest;selection=nil;alert=""
    }
}
struct CRMBuffer {
    var original:Ticket
    var text:String,owner:String,remark:String,method:String
    var ai:Bool
}
enum CRMSeed {
    static func entries()throws->[Fact]{
        guard let url=Bundle.main.url(forResource:"hangzhou",withExtension:"csv") else{throw Issue("未找到示例知识库，请从 Samples 手动导入。")}
        return try Intake.read(url).map{f in
            var x=f;x.source="杭动 · 历史问答 2026-12-19 · 需对照园方资料";x.enabled=false;return x
        }
    }
}

extension CareStore {
    @discardableResult func batchAssign(_ ids:Set<UUID>,owner:String,tag:String,expected:UUID)->Bool {
        let agent=owner.neat, label=tag.neat
        var list=park.clients
        guard expected==park.id,!ids.isEmpty,!agent.isEmpty || !label.isEmpty,agent.count<=32,label.count<=40,
              agent.redacted==agent,label.redacted==label,Set(list.filter{ids.contains($0.id)}.map(\.id))==ids else{
            alert="请核对园区、客户范围与脱敏字段";return false
        }
        for i in list.indices where ids.contains(list[i].id){
            let original=list[i]
            if !agent.isEmpty {list[i].owner=agent}
            if !label.isEmpty {list[i].tags+=", "+label}
            guard var c=list[i].clean() else{alert="标签合计超过 120 字或内容无效，整批未修改";return false}
            var summary=[String]()
            if original.owner != c.owner {summary.append("负责人改为 "+agent)}
            if original.tags != c.tags {summary.append("添加标签 "+label)}
            if !summary.isEmpty {c.notes.insert(CRMLog(content:"批量更新 · "+summary.joined(separator:" · ")),at:0)}
            list[i]=c
        }
        return commitCRM(list)
    }
}
