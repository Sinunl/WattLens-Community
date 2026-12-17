import Foundation

// Synthetic time, real archive and journal. No system power or preferences calls.
// This is a retention/backfill regression test, not a measured 72-hour soak.
@main struct Replay {
    static func main() throws {
        let root=FileManager.default.temporaryDirectory.appendingPathComponent("WattLens-Replay-"+UUID().uuidString)
        defer {try? FileManager.default.removeItem(at:root)}
        let end=Date(timeIntervalSince1970:floor(Date().timeIntervalSince1970/2)*2-1)
        let start=end.addingTimeInterval(-72*3600)
        let count=129601
        let db=Archive(),h=History(),j=Journal(db)
        db.open(root,history:h);j.open(h)
        for i in 0..<count {
            let t=start.addingTimeInterval(Double(i*2))
            let r=Reading(time:t,measured:true,external:false,percent:60,flow:.unknown,battery:-8,load:8,livePower:"fixture",temperature:32)
            h.record(r,now:t)
            db.record(r,now:t)
            j.record(r,nil,label:nil,clock:t)
            if i%1800==1799 {j.flush();db.flush();db.waitForWrites();precondition(db.problem==nil)}
        }
        precondition(h.rows.count==43201)
        j.close();db.close()
        precondition(db.problem==nil)
        func near(_ a:Double,_ b:Double)->Bool {abs(a-b)<0.000001}
        for pass in 1...2 {
            let reopened=Archive(),rows=History()
            let before=Date()
            reopened.open(root,history:rows)
            let restored=Journal(reopened)
            restored.open(rows)
            let days=restored.days
            precondition(reopened.problem==nil && rows.rows.count>42000 && rows.rows.count<=43201)
            precondition(rows.rows.first!.time>=before.addingTimeInterval(-86400) && rows.rows.last!.time==end)
            precondition(days.reduce(0){$0+$1.thermalCount}==count)
            precondition(near(days.reduce(0){$0+$1.active},259200))
            for day in days {
                let next=Calendar.current.date(byAdding:.day,value:1,to:day.id)!
                let seconds=min(end,next).timeIntervalSince(max(start,day.id))
                precondition(near(day.active,seconds) && near(day.drain,8*seconds/3600) && near(day.load,day.drain) && day.charge==0)
            }
            for span in [7,30,365] {
                let net=TrendStore.plot(reopened,signal:.battery,days:span,now:end).summary
                precondition(net.n==count && net.average == -8)
                precondition(TrendStore.plot(reopened,signal:.input,days:span,now:end).summary.n==0)
            }
            precondition(reopened.usage.count==1 && near(reopened.usage.first!.outgoing,576))
            print("synthetic 72h, reopen",pass,"count",count,"retained",rows.rows.count,"days",days.count,"active 259200s, 576Wh, 7/30/365-day counts exact")
            restored.close();reopened.close()
        }
    }
}
