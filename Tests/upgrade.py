"""Run against an explicit *copy* and the two validation executables.

python3 Tests/upgrade.py SNAPSHOT OLD_CHECK NEW_CHECK
Only a fresh, private temporary directory is opened for writes. No row
contents are logged or included with the results. Requires Python 3.10+.
"""
import hashlib
import json
import pathlib
import sqlite3
import subprocess
import tempfile
import time
import sys

def require(ok, label):
    if not ok:
        raise RuntimeError(label)

def main(source, old, new):
    source = pathlib.Path(source).resolve(strict=True)
    # An active WAL is not an immutable snapshot.
    require(not pathlib.Path(str(source)+"-wal").exists(), "Make an offline SQLite backup first")
    sha = hashlib.sha256(source.read_bytes()).digest()
    with tempfile.TemporaryDirectory(prefix="wl-upgrade-") as folder:
        folder = pathlib.Path(folder)
        (folder / "test-copy").touch()
        target = folder / "Readings.sqlite3"
        before = sqlite3.connect(source.as_uri() + "?mode=ro&immutable=1", uri=True)
        after = sqlite3.connect(target)
        before.backup(after)
        after.close()
        original = before.execute("select count(*) from samples").fetchone()[0]
        reference = before.execute("select count(*) from log").fetchone()[0]
        print("baseline", original, "samples,", reference, "log", flush=True)
        before.close()
        start=time.time()
        for step, reader in [("before",old),("upgrade",new),("reopen",new),("rollback",old)]:
            subprocess.run([reader, folder, step],check=True,timeout=120)
            end=time.time()
            check=sqlite3.connect(target.as_uri(),uri=True)
            check.execute("pragma query_only=on")
            check.execute("attach database ? as previous", (source.as_uri()+"?mode=ro&immutable=1",))
            def scalar(sql, *args):
                return check.execute(sql,args).fetchone()[0]
            require(scalar("pragma main.integrity_check")=="ok","integrity")
            missed=scalar("""select count(*) from previous.samples s where t>=? and not exists
              (select 1 from main.samples c where c.t=s.t and c.v=s.v)""",end-86400)
            require(missed==0, "unexpired sample lost or changed")
            require(not scalar("select count(*) from main.samples where t<?",start-86400), "expired samples retained")
            matched=scalar("select count(*) from previous.samples s join main.samples c on c.t=s.t and c.v=s.v")
            require(scalar("select count(*) from main.samples")==matched+int(step!="before"),"new sample missing or duplicated")
            delta=check.execute("""select p.kind,p.v,c.v from previous.log p
              left join main.log c on c.kind=p.kind and c.k=p.k and c.t=p.t
              where not (p.kind=8 and p.t<? or p.kind=9 and p.t<?)
              and c.v is not p.v""", (end-8*86400,end-366*86400)).fetchall()
            # The injected reading is intentionally written *without* a journal
            # commit. Restart must backfill the two rolling buckets exactly once.
            if step in ("reopen","rollback"):
                probe=json.loads((folder / "probe.json").read_text())
                for kind,width in [(8,60),(9,3600)]:
                    tick=int(probe+978307200)//width*width
                    buckets=check.execute("select k,v from main.log where kind=? and t=?",(kind,tick)).fetchall()
                    require(len(buckets)==1,"backfill duplicate or absent")
                    key,raw=buckets[0]
                    item=json.loads(raw)
                    require(item["latest"]==probe and item["start"]==tick,"backfill time")
                    prev=check.execute("select v from previous.log where kind=? and k=?",(kind,key)).fetchone()
                    if prev:
                        expected=json.loads(prev[0])
                        expected["latest"]=probe
                        m=expected["values"][0]
                        m["lo"]=min(m["lo"],17.625) if m["n"] else 17.625
                        m["hi"]=max(m["hi"],17.625) if m["n"] else 17.625
                        m["sum"]+=17.625
                        m["n"]+=1
                        require(item==expected,"unrelated metric changed")
                    else:
                        require(item["values"][0]==dict(n=1,sum=17.625,lo=17.625,hi=17.625)
                                and not any(v["n"] for v in item["values"][1:]),"new bucket wrong")
                for kind,old_blob,new_blob in delta:
                    require(kind in (8,9) and new_blob is not None and json.loads(new_blob)["latest"]==probe,
                            "unrelated log changed")
                require(len(delta)<=2,"unexpected edits")
            else:
                require(not delta,"unexpected initial log change")
            print(step, "retained", matched,"expired",original-matched,"lost",missed,"updated trends",len(delta),flush=True)
            check.close()
    require(hashlib.sha256(source.read_bytes()).digest()==sha,"input snapshot changed")
    print("old -> new -> restart -> old OK, snapshot unchanged")

if __name__=="__main__":
    main(*sys.argv[1:])
