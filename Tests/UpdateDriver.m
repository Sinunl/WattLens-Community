// Local, disposable integration fixture only. Never linked into WattLens.
// Act only on the loopback feed and the throwaway host produced by update-path.py.
#import <Cocoa/Cocoa.h>
#import <Sparkle/Sparkle.h>

static void mark(NSString *line) {
    NSURL *path = [[[NSBundle.mainBundle bundleURL] URLByDeletingLastPathComponent] URLByAppendingPathComponent:@"result.txt"];
    NSFileHandle *h=[NSFileHandle fileHandleForWritingAtPath:path.path];
    if (!h) exit(70);
    [h seekToEndOfFile];
    [h writeData:[[line stringByAppendingString:@"\n"] dataUsingEncoding:NSUTF8StringEncoding]];
    [h closeFile];
}

@interface UpdateDriver : NSObject <NSApplicationDelegate,SPUUserDriver>
@property (strong) SPUUpdater *updater;
@end
@implementation UpdateDriver
- (void)applicationDidFinishLaunching:(NSNotification *)notification {
    NSBundle *b=NSBundle.mainBundle;
    NSURL *url=[NSURL URLWithString:[b objectForInfoDictionaryKey:@"SUFeedURL"]];
    if (![b.bundleIdentifier hasPrefix:@"local.wattlens.laboratory."] ||
        ![url.host isEqualToString:@"127.0.0.1"] || ![url.scheme isEqualToString:@"http"] ||
        ![b.bundleURL.lastPathComponent isEqualToString:@"Probe.app"]) exit(71);
    NSString *build=[b objectForInfoDictionaryKey:@"CFBundleVersion"];
    mark([@"start " stringByAppendingString:build]);
    if ([build isEqualToString:@"2"]) { [NSApp terminate:nil];return; }
    self.updater=[[SPUUpdater alloc] initWithHostBundle:b applicationBundle:b userDriver:self delegate:nil];
    NSError *error=nil;
    if (![self.updater startUpdater:&error]) {
        mark([@"configuration " stringByAppendingString:error.localizedDescription]); exit(72);
    }
    dispatch_async(dispatch_get_main_queue(), ^{[self.updater checkForUpdates];});
}
- (void)showUpdatePermissionRequest:(SPUUpdatePermissionRequest *)request reply:(void (^)(SUUpdatePermissionResponse *))reply {mark(@"unexpected permission");exit(73);}
- (void)showUserInitiatedUpdateCheckWithCancellation:(void (^)(void))cancellation {mark(@"check");}
- (void)showUpdateFoundWithAppcastItem:(SUAppcastItem *)item state:(SPUUserUpdateState *)state reply:(void (^)(SPUUserUpdateChoice))reply {
    if (![item.versionString isEqualToString:@"2"] || ![item.fileURL.host isEqualToString:@"127.0.0.1"]) exit(74);
    mark(@"found 2");
    if ([[NSBundle.mainBundle objectForInfoDictionaryKey:@"WLCancelAfterOffer"] boolValue]) {
        mark(@"declined");
        reply(SPUUserUpdateChoiceDismiss);
        dispatch_async(dispatch_get_main_queue(), ^{[NSApp terminate:nil];});
        return;
    }
    reply(SPUUserUpdateChoiceInstall);
}
- (void)showUpdateReleaseNotesWithDownloadData:(SPUDownloadData *)data {}
- (void)showUpdateReleaseNotesFailedToDownloadWithError:(NSError *)error {mark(@"notes error");}
- (void)showUpdateNotFoundWithError:(NSError *)error acknowledgement:(void (^)(void))ack {mark(@"not found");ack();[NSApp terminate:nil];}
- (void)showUpdaterError:(NSError *)error acknowledgement:(void (^)(void))ack {
    mark([NSString stringWithFormat:@"error %@ %ld",error.domain,(long)error.code]);
    ack();[NSApp terminate:nil];
}
- (void)showDownloadInitiatedWithCancellation:(void (^)(void))cancel {mark(@"download");}
- (void)showDownloadDidReceiveExpectedContentLength:(uint64_t)length {}
- (void)showDownloadDidReceiveDataOfLength:(uint64_t)length {}
- (void)showDownloadDidStartExtractingUpdate {mark(@"extract");}
- (void)showExtractionReceivedProgress:(double)progress {}
- (void)showReadyToInstallAndRelaunch:(void (^)(SPUUserUpdateChoice))reply {mark(@"ready");reply(SPUUserUpdateChoiceInstall);}
- (void)showInstallingUpdateWithApplicationTerminated:(BOOL)terminated retryTerminatingApplication:(void (^)(void))retry {mark(@"installing");}
- (void)showUpdateInstalledAndRelaunched:(BOOL)relaunched acknowledgement:(void (^)(void))ack {mark(@"installed");ack();}
- (void)dismissUpdateInstallation {}
@end

int main(void) {
    @autoreleasepool {
        NSApplication *app=[NSApplication sharedApplication];
        [app setActivationPolicy:NSApplicationActivationPolicyAccessory];
        __attribute__((objc_precise_lifetime)) UpdateDriver *driver=[UpdateDriver new];
        app.delegate=driver;
        [app run];
    }
    return 0;
}
