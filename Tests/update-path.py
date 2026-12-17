"""Exercise a real Sparkle download, rejection and relaunch on a disposable app.

python3 Tests/update-path.py /path/to/pinned/SparkleKit
This script has no access to release keys or merchant credentials. No test
configuration is included in the product. Only the test driver is compiled.
"""
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
import hashlib
import os
import plistlib
import shutil
import subprocess
import sys
import tempfile
import threading
import time
import uuid

def require(value, label):
    if not value:
        raise RuntimeError(label)

def run(*cmd):
    return subprocess.run(cmd,check=True,capture_output=True,timeout=80).stdout.decode().strip()

class Handler(BaseHTTPRequestHandler):
    def log_message(self,*args):
        pass
    def do_GET(self):
        name=self.path.split("?")[0]
        if name not in self.server.files:
            self.send_error(404)
            return
        self.server.seen.append(name)
        data=self.server.files[name]
        self.send_response(200)
        self.send_header("Content-Type","application/xml" if name.endswith(".xml") else "application/zip")
        self.send_header("Content-Length",str(len(data)))
        self.send_header("Cache-Control","no-store")
        self.end_headers()
        if self.server.interrupted and name=="/update.zip":
            self.wfile.write(data[:4096])
            self.close_connection=True
        else:
            self.wfile.write(data)

def check(directory,kit,case):
    # Only serve in-memory artifacts listed below. No key, directory or device information.
    directory.mkdir()
    name="local.wattlens.laboratory."+uuid.uuid4().hex
    server=ThreadingHTTPServer(("127.0.0.1",0),Handler)
    server.seen=[]
    server.interrupted=(case=="interrupted")
    server.files={}
    url="http://127.0.0.1:"+str(server.server_port)+"/"
    public=run("node","--input-type=module","-e","""
        import {generateKeyPairSync} from 'node:crypto';
        import {writeFileSync} from 'node:fs';
        const {privateKey,publicKey}=generateKeyPairSync('ed25519');
        writeFileSync(process.argv[1],privateKey.export({type:'pkcs8',format:'der'}).subarray(-32).toString('base64'),{mode:0o600});
        console.log(publicKey.export({type:'spki',format:'der'}).subarray(-32).toString('base64'));
    """,directory/"update.key")
    source=kit/"Sparkle.xcframework/macos-arm64_x86_64"
    require(plistlib.loads((source/"Sparkle.framework/Resources/Info.plist").read_bytes())["CFBundleShortVersionString"]=="2.11.0","Sparkle version")
    bundle=directory/"Probe.app"
    contents=bundle/"Contents"
    framework=contents/"Frameworks/Sparkle.framework"
    (contents/"MacOS").mkdir(parents=True)
    exe=contents/"MacOS/Probe"
    run("clang","-fobjc-arc","-Werror","-framework","Cocoa","-F",source,"-framework","Sparkle",
        "-Wl,-rpath,@executable_path/../Frameworks",Path(__file__).with_name("UpdateDriver.m"),"-o",exe)
    run("ditto","--norsrc","--noextattr",source/"Sparkle.framework",framework)
    version=framework/"Versions/B"
    for sub in [*(version/"XPCServices").glob("*.xpc"),version/"Autoupdate",version/"Updater.app"]:
        run("codesign","--force","--sign","-","--timestamp=none","--preserve-metadata=entitlements",sub)
    run("codesign","--force","--sign","-","--timestamp=none",framework)
    site=directory/"feed"
    site.mkdir()
    plist=contents/"Info.plist"
    for build in ["2","1"]:
        plist.write_bytes(plistlib.dumps(dict(CFBundleIdentifier=(name+".other" if case=="wrong-channel" and build=="2" else name),CFBundleName="Probe",
            CFBundleShortVersionString="1.0."+build, CFBundleVersion=build,CFBundleExecutable="Probe",
            CFBundlePackageType="APPL",LSMinimumSystemVersion="13.0",LSUIElement=True,WLCancelAfterOffer=(case=="cancelled"),
            SURequireFeedBundleIdentifier=True,SUVerifyUpdateBeforeExtraction=True,SUEnableAutomaticChecks=False,SURequireSignedFeed=True,SUSendProfileInfo=False,
            SUFeedURL=url+"appcast.xml",SUPublicEDKey=public,
            NSAppTransportSecurity={"NSAllowsLocalNetworking":True})))
        run("codesign","--force","--sign","-","--timestamp=none",bundle)
        if build=="2":
            run("ditto","-c","-k","--keepParent","--norsrc","--noextattr",bundle,site/"update.zip")
    run(kit/"bin/generate_appcast","--ed-key-file",directory/"update.key","--maximum-deltas","0","--download-url-prefix",url,site)
    xml=(site/"appcast.xml").read_bytes()
    archive=(site/"update.zip").read_bytes()
    if case=="bad-feed":
        # Valid XML, modified signed content.
        require(b"</title>" in xml,"appcast format")
        xml=xml.replace(b"</title>",b" changed</title>",1)
    if case=="bad-zip":
        # Flip one bit of the ZIP timestamp. It remains an extractable ZIP.
        archive=archive[:10]+bytes([archive[10]^1])+archive[11:]
    server.files={"/appcast.xml":xml,"/update.zip":archive}
    result=directory/"result.txt"
    result.touch()
    initial=hashlib.sha256((contents/"_CodeSignature/CodeResources").read_bytes()).digest()
    threading.Thread(target=server.serve_forever,daemon=True).start()
    proc=None
    try:
        proc=subprocess.Popen([exe],stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL)
        limit=time.monotonic()+42
        while time.monotonic()<limit:
            events=result.read_text().splitlines()
            if any(s.startswith(("error ","configuration ","start 2","not found","declined")) for s in events):
                break
            time.sleep(0.2)
        print(case,server.seen,events,flush=True)
        require(proc.wait(timeout=5)==0,"test host did not exit")
        run("codesign","--verify","--deep","--strict",bundle)
        build=plistlib.loads(plist.read_bytes())["CFBundleVersion"]
        require("/appcast.xml" in server.seen,"no feed request")
        if case=="good":
            require(build=="2" and "ready" in events and "start 2" in events,"did not install and relaunch")
        else:
            rejected=("declined" in events) if case=="cancelled" else any(s.startswith("error ") for s in events)
            require(build=="1" and "ready" not in events and rejected,"bad delivery accepted")
            require(hashlib.sha256((contents/"_CodeSignature/CodeResources").read_bytes()).digest()==initial,"old installation changed")
            require(("/update.zip" in server.seen)==(case in ("bad-zip","interrupted")),"unexpected verification stage")
    finally:
        if proc and proc.poll() is None:
            proc.terminate()
            proc.wait(timeout=5)
        server.shutdown()
        server.server_close()
        # Limit cleanup to this freshly created random ID.
        subprocess.run(["defaults","delete",name],capture_output=True)
        cached=Path.home()/"Library/Caches"/name
        if cached.is_dir() and not cached.is_symlink():
            shutil.rmtree(cached)

if __name__=="__main__":
    os.umask(0o077)
    with tempfile.TemporaryDirectory(prefix="wattlens-updater-") as temp:
        for case in ["bad-feed","wrong-channel","bad-zip","interrupted","cancelled","good"]:
            try:
                check(Path(temp)/case,Path(sys.argv[1]).resolve(),case)
            except subprocess.CalledProcessError as error:
                print(error.stderr.decode()[:600],file=sys.stderr)
                raise
    print("Signed appcast, archive and isolated relaunch OK")
