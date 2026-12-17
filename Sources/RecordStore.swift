import Foundation
import SQLite3

// This queue owns the connection, encoding, retry buffer and recovery file.
// The main thread only submits value-type snapshots. Never synchronously call
// back to the main thread from the writer.
final class RecordStore {
    private let queue = DispatchQueue(label:"local.wattlens.archive",qos:.utility)
    private var db:OpaquePointer?
    private struct Entry:Codable {
        var kind:Int, id:String, time:Double, payload:Data?
        var key:String { "\(kind)/\(id)" }
    }
    private var pending=[String:Entry]()
    private var recovery:URL?
    private var retry:DispatchWorkItem?
    private var attempts=0
    private let encoder=JSONEncoder()
    private let lock=NSLock()
    private var failure:String?, warning:String?, dismissed:String?
    var problem:String? {
        lock.lock();defer {lock.unlock()}
        let message=failure ?? warning
        return message==dismissed ? nil:message
    }
    func acknowledge(){
        lock.lock();dismissed=failure ?? warning;lock.unlock()
    }
    private func issue(_ value:String?,permanent:Bool=false){
        lock.lock();defer {lock.unlock()}
        if permanent {warning=value}
        else {if failure != value {dismissed=nil};failure=value}
    }
    private struct Failure:Error,LocalizedError {
        let message:String
        var errorDescription:String? {message}
    }
    private func check(_ code:Int32,_ success:Int32=SQLITE_OK)throws{
        if code != success {throw Failure(message:String(cString:sqlite3_errmsg(db)))}
    }
    private func execute(_ sql:String)throws {
        try check(sqlite3_exec(db,sql,nil,nil,nil))
    }
    func open(_ dir:URL)->Bool {
        queue.sync {
            do {
                try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
                let file=dir.appendingPathComponent("Readings.sqlite3")
                try check(sqlite3_open_v2(file.path,&db,SQLITE_OPEN_CREATE|SQLITE_OPEN_READWRITE|SQLITE_OPEN_FULLMUTEX,nil))
                try check(sqlite3_busy_timeout(db,250))
                try execute("PRAGMA journal_mode=WAL")
                try execute("PRAGMA synchronous=NORMAL")
                try execute("CREATE TABLE IF NOT EXISTS samples(t REAL PRIMARY KEY,v BLOB)")
                try execute("CREATE TABLE IF NOT EXISTS log(kind INTEGER,k TEXT,t REAL,v BLOB,PRIMARY KEY(kind,k))")
                // Building an optional index must not prevent reads under contention.
                try? execute("CREATE INDEX IF NOT EXISTS log_time ON log(kind,t DESC)")
                let url=dir.appendingPathComponent("Pending-v1.json")
                if FileManager.default.fileExists(atPath:url.path) {
                    // A truncated retry buffer must not disable the healthy
                    // SQLite store. Keep the original bytes for manual recovery.
                    let values=try url.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey])
                    guard values.isRegularFile==true,values.isSymbolicLink != true else {throw Failure(message:"待写记录文件不可用")}
                    let data=try Data(contentsOf:url)
                    if let entries=try? JSONDecoder().decode([Entry].self,from:data),
                       entries.allSatisfy({ entry in
                           guard (0...11).contains(entry.kind),!entry.id.isEmpty,entry.time.isFinite else {return false}
                           if let payload=entry.payload {return (try? JSONSerialization.jsonObject(with:payload)) is [String:Any]}
                           return entry.kind==2
                       }) {
                        for entry in entries {pending[entry.key]=entry}
                    } else {
                        let copy=dir.appendingPathComponent("Unreadable-"+UUID().uuidString+".json")
                        try FileManager.default.moveItem(at:url,to:copy)
                        issue("待写记录损坏，原文件已单独保留。已保存的历史仍可读取。",permanent:true)
                    }
                }
                recovery=url
                if !pending.isEmpty {commit()}
                else {try? execute("DELETE FROM samples WHERE t < \(Date().timeIntervalSince1970-History.retention)")}
                return true
            } catch {
                issue("无法打开本地记录 · "+error.localizedDescription,permanent:true)
                if let db {sqlite3_close(db)}
                db=nil
                return false
            }
        }
    }
    func read<T:Decodable>(_ sql:String,_ type:T.Type)->[T] {
        queue.sync {
            guard let db else {return []}
            var statement:OpaquePointer?
            var result=[T]()
            let decoder=JSONDecoder()
            defer {sqlite3_finalize(statement)}
            do {
                try check(sqlite3_prepare_v2(db,sql,-1,&statement,nil))
                while true {
                    let step=sqlite3_step(statement)
                    if step==SQLITE_DONE {break}
                    try check(step,SQLITE_ROW)
                    guard let bytes=sqlite3_column_blob(statement,0) else {continue}
                    let data=Data(bytes:bytes,count:Int(sqlite3_column_bytes(statement,0)))
                    if let value=try? decoder.decode(type,from:data) {result.append(value)}
                    else {issue("部分旧记录无法读取，原始数据仍在本机。",permanent:true)}
                }
            } catch {issue("读取失败 · "+error.localizedDescription,permanent:true)}
            return result
        }
    }
    private func stage<T:Encodable>(_ kind:Int,_ id:String,_ date:Date,_ value:T){
        do {
            let e=Entry(kind:kind,id:id,time:date.timeIntervalSince1970,payload:try encoder.encode(value))
            pending[e.key]=e
        } catch {issue("有无效读数无法编码 · "+error.localizedDescription,permanent:true)}
    }
    func save<T:Encodable>(_ kind:Int,_ id:String,_ date:Date,_ value:T){
        queue.async { [self] in
            guard db != nil else {return}
            stage(kind,id,date,value)
            if kind==3 || kind==5 || kind==6 {schedule(0.3)}
        }
    }
    func removeCable(_ id:String){
        queue.async { [self] in
            guard db != nil else {return}
            pending=pending.filter{!($0.value.kind==7 && $0.value.id.hasPrefix(id+"."))}
            let e=Entry(kind:2,id:id,time:0,payload:nil)
            pending[e.key]=e
            commit()
        }
    }
    func submit(_ samples:[Reading],usage:Usage?,cables:[KnownCable]){
        queue.async { [self] in
            guard db != nil else {return}
            for var r in samples {
                r.adapter?.options=[];r.adapter?.brick=[];r.heatSensors=nil
                stage(0,String(r.time.timeIntervalSince1970.bitPattern),r.time,r)
            }
            if let u=usage {stage(1,u.id.uuidString,u.start,u)}
            for var c in cables {
                let v=c.visits.first
                if let v {stage(7,c.id+"."+v.id.uuidString,v.start,v)}
                c.visits=[]
                stage(2,c.id,v?.end ?? Date(),c)
            }
            commit()
        }
    }
    private func write(_ e:Entry)throws {
        var stmt:OpaquePointer?
        defer {sqlite3_finalize(stmt)}
        let transient=unsafeBitCast(-1,to:sqlite3_destructor_type.self)
        guard let value=e.payload else {
            guard e.kind==2 else {throw Failure(message:"未知的删除类型")}
            try check(sqlite3_prepare_v2(db,"DELETE FROM log WHERE (kind=2 AND k=?1) OR (kind=7 AND substr(k,1,length(?1)+1)=(?1 || '.'))",-1,&stmt,nil))
            try check(sqlite3_bind_text(stmt,1,e.id,-1,transient))
            try check(sqlite3_step(stmt),SQLITE_DONE)
            return
        }
        let sql=e.kind==0 ? "INSERT OR REPLACE INTO samples(t,v) VALUES(?,?)" : "INSERT OR REPLACE INTO log(t,v,kind,k) VALUES(?,?,?,?)"
        try check(sqlite3_prepare_v2(db,sql,-1,&stmt,nil))
        try check(sqlite3_bind_double(stmt,1,e.time))
        try check(value.withUnsafeBytes {sqlite3_bind_blob64(stmt,2,$0.baseAddress,UInt64($0.count),transient)})
        if e.kind != 0 {
            try check(sqlite3_bind_int64(stmt,3,Int64(e.kind)))
            try check(sqlite3_bind_text(stmt,4,e.id,-1,transient))
        }
        try check(sqlite3_step(stmt),SQLITE_DONE)
    }
    private func schedule(_ seconds:Double){
        guard retry==nil else {return}
        let work=DispatchWorkItem{ [weak self] in self?.retry=nil;self?.commit() }
        retry=work
        queue.asyncAfter(deadline:.now()+seconds,execute:work)
    }
    private func commit(final:Bool=false){
        guard let db,!pending.isEmpty else {return}
        do {
            try execute("BEGIN IMMEDIATE")
            for e in pending.values {try write(e)}
            try execute("DELETE FROM samples WHERE t < \(Date().timeIntervalSince1970-History.retention)")
            try execute("DELETE FROM log WHERE kind=3 AND k NOT IN (SELECT k FROM log WHERE kind=3 ORDER BY t DESC LIMIT 200)")
            for (kind,days) in [(8,8),(9,366)] {
                let cutoff=Date().timeIntervalSince1970-Double(days*86400)
                try execute("DELETE FROM log WHERE kind=\(kind) AND t < \(cutoff)")
            }
            try execute("COMMIT")
            pending.removeAll(keepingCapacity:true)
            retry?.cancel();retry=nil;attempts=0
            if let url=recovery,FileManager.default.fileExists(atPath:url.path) {
                do {try FileManager.default.removeItem(at:url)}
                catch {issue("写入已完成，待重试文件未能清理。",permanent:true)}
            }
            issue(nil)
        } catch {
            let message=error.localizedDescription
            if sqlite3_get_autocommit(db)==0 {try? execute("ROLLBACK")}
            var extra="已保留待写记录。"
            if let url=recovery {
                do {
                    let data=try encoder.encode(Array(pending.values))
                    try data.write(to:url,options:.atomic)
                    try? FileManager.default.setAttributes([.posixPermissions:0o600],ofItemAtPath:url.path)
                } catch {extra="仅保留在内存中，请勿退出。"}
            }
            issue("保存未完成 · "+message+" · "+extra)
            if !final && attempts<4 {schedule([1.0,3,10,30][attempts]);attempts+=1}
        }
    }
    func drain(){queue.sync {}}
    func close(){
        queue.sync {
            retry?.cancel();retry=nil
            commit(final:true)
            if let db {sqlite3_close(db)}
            db=nil
        }
    }
    deinit {if let db {sqlite3_close(db)}}
}
