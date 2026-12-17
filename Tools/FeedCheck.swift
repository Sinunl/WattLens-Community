import Foundation
import CryptoKit

// Verify a one-release feed using the public key actually shipped in the
// app. No access to a Keychain, private credentials or running app required.
struct Invalid:Error {}
func require(_ ok:Bool)throws {if !ok {throw Invalid()}}
func inspect()throws {
    guard CommandLine.arguments.count==3 else {throw Invalid()}
    let dir=URL(fileURLWithPath:CommandLine.arguments[1])
    let app=URL(fileURLWithPath:CommandLine.arguments[2])
    let feed=try Data(contentsOf:dir.appendingPathComponent("appcast.xml"))
    let plist=try Data(contentsOf:app.appendingPathComponent("Contents/Info.plist"))
    guard let p=try PropertyListSerialization.propertyList(from:plist,format:nil) as? [String:Any],
          let raw=p["SUPublicEDKey"] as? String,let pub=Data(base64Encoded:raw),
          let origin=p["WLOrigin"] as? String,let channel=p["WLChannel"] as? String,
          let build=p["CFBundleVersion"] as? String,let version=p["CFBundleShortVersionString"] as? String,
          let minimum=p["LSMinimumSystemVersion"] as? String,let id=p["CFBundleIdentifier"] as? String,
          p["SUVerifyUpdateBeforeExtraction"] as? Bool==true,
          p["SUEnableAutomaticChecks"] as? Bool==false,
          p["SUSendProfileInfo"] as? Bool==false,
          p["SURequireFeedBundleIdentifier"] as? Bool==true,
          p["SURequireSignedFeed"] as? Bool==true else {throw Invalid()}
    let base=origin+"/releases/"+channel+"/"
    try require((p["SUFeedURL"] as? String)==base+"appcast.xml")
    let key=try Curve25519.Signing.PublicKey(rawRepresentation:pub)
    let marker=Data("<!-- sparkle-signatures:".utf8)
    guard let range=feed.range(of:marker,options:.backwards) else {throw Invalid()}
    let proof=String(decoding:feed[range.upperBound...],as:UTF8.self).split(whereSeparator:{$0.isWhitespace})
    guard proof.count==5,proof[0]=="edSignature:",proof[2]=="length:",proof[4]=="-->",
          let size=Int(proof[3]),size==range.lowerBound,let signature=Data(base64Encoded:String(proof[1])) else {throw Invalid()}
    let suffix="\nedSignature: \(signature.base64EncodedString())\nlength: \(size)\n-->\n"
    try require(Data(feed[range.upperBound...])==Data(suffix.utf8))
    try require(key.isValidSignature(signature,for:feed.prefix(size)))
    let xml=try XMLDocument(data:feed,options:[.nodeLoadExternalEntitiesNever])
    let nodes=try xml.nodes(forXPath:"/rss/channel/item")
    guard nodes.count==1,let item=nodes[0] as? XMLElement,
          let file=item.elements(forName:"enclosure").first,
          let url=file.attribute(forName:"url")?.stringValue,let filename=URL(string:url)?.lastPathComponent,
          url==base+filename,filename.hasPrefix("WattLens-"),filename.hasSuffix(".zip"),
          let signed=file.attribute(forName:"sparkle:edSignature")?.stringValue,
          let archiveSig=Data(base64Encoded:signed) else {throw Invalid()}
    try require(item.elements(forName:"sparkle:version").first?.stringValue==build)
    try require(item.elements(forName:"sparkle:shortVersionString").first?.stringValue==version)
    try require(item.elements(forName:"sparkle:minimumSystemVersion").first?.stringValue==minimum)
    try require(item.elements(forName:"sparkle:hardwareRequirements").first?.stringValue=="arm64")
    try require((item.parent as? XMLElement)?.elements(forName:"sparkle:bundleIdentifier").first?.stringValue==id)
    let archive=try Data(contentsOf:dir.appendingPathComponent(filename),options:.mappedIfSafe)
    try require(file.attribute(forName:"length")?.stringValue==String(archive.count))
    try require(key.isValidSignature(archiveSig,for:archive))
    print("Feed and update verified",channel,version,"build",build,minimum,archive.count)
}
do {try inspect()} catch {fputs("Feed or archive verification failed\n",stderr);exit(1)}
