// AntigravityBar now-playing adapter.
//
// macOS 15.4+ only lets Apple-signed processes read the system "Now Playing" info (the same data
// Control Center shows for Spotify, YouTube Music, YouTube in any browser, Podcasts, VLC…).
// AntigravityBar therefore runs this tiny library inside the system's own /usr/bin/perl
// (see nowplaying.pl). It prints one JSON line whenever the track or play state changes,
// and accepts "toggle" / "next" / "prev" / "play" / "pause" commands on stdin.
// It reads nothing else and never touches the network.

#import <Foundation/Foundation.h>
#import <dlfcn.h>
#import <objc/message.h>

typedef void (^MRInfoBlock)(CFDictionaryRef info);
typedef void (^MRBoolBlock)(Boolean value);
typedef void (^MRClientBlock)(id client);

static void (*MRGetInfo)(dispatch_queue_t, MRInfoBlock);
static void (*MRGetIsPlaying)(dispatch_queue_t, MRBoolBlock);
static void (*MRGetClient)(dispatch_queue_t, MRClientBlock);
static void (*MRRegister)(dispatch_queue_t);
static Boolean (*MRSendCommand)(int, CFDictionaryRef);

static NSUInteger lastArtHash = 0;
static NSString *lastLine = nil;
static BOOL pending = NO;

static id val(NSDictionary *d, NSString *key) { return d[[@"kMRMediaRemoteNowPlayingInfo" stringByAppendingString:key]]; }

static void emitNow(void) {
    dispatch_queue_t q = dispatch_get_main_queue();
    MRGetClient(q, ^(id client) {
        NSString *bundle = nil;
        // Ask the client object directly (safer than the C accessors, whose signatures vary by OS).
        for (NSString *selName in @[@"parentApplicationBundleIdentifier", @"bundleIdentifier"]) {
            SEL sel = NSSelectorFromString(selName);
            if (!bundle.length && client && [client respondsToSelector:sel]) {
                id v = ((id (*)(id, SEL))objc_msgSend)(client, sel);
                if ([v isKindOfClass:[NSString class]]) bundle = v;
            }
        }
        MRGetInfo(q, ^(CFDictionaryRef cfInfo) {
            // Retain the info now — MediaRemote frees it when this block returns.
            NSDictionary *info = cfInfo ? [(__bridge NSDictionary *)cfInfo copy] : @{};
            MRGetIsPlaying(q, ^(Boolean playing) {
                NSMutableDictionary *out = [NSMutableDictionary dictionary];
                if (getenv("ANTIGRAVITYBAR_DEBUG")) fprintf(stderr, "keys=%s bundle=%s playing=%d\n", [[info.allKeys componentsJoinedByString:@","] UTF8String], bundle.UTF8String, playing);
                NSString *title = val(info, @"Title");
                if (!title.length) {   // some players (QuickTime, a few web players) only publish a URL
                    id asset = val(info, @"AssetURL");
                    NSString *path = [asset isKindOfClass:[NSURL class]] ? [asset path] : ([asset isKindOfClass:[NSString class]] ? asset : nil);
                    title = path.lastPathComponent.stringByDeletingPathExtension;
                }
                if (title.length) {
                    out[@"title"] = title;
                    out[@"artist"] = val(info, @"Artist") ?: @"";
                    out[@"album"] = val(info, @"Album") ?: @"";
                    out[@"duration"] = val(info, @"Duration") ?: @0;
                    double elapsed = [val(info, @"ElapsedTime") doubleValue];
                    double rate = [val(info, @"PlaybackRate") doubleValue];
                    NSDate *ts = val(info, @"Timestamp");
                    if (playing && ts && rate > 0) elapsed += -[ts timeIntervalSinceNow] * rate;
                    out[@"elapsed"] = @(elapsed);
                    out[@"playing"] = @(playing ? YES : NO);
                    out[@"bundle"] = bundle ?: @"";
                    NSData *art = val(info, @"ArtworkData");
                    NSUInteger h = art.length ? (art.hash ^ art.length) : 0;
                    if (h != lastArtHash && art.length < 2000000) {
                        lastArtHash = h;
                        out[@"artwork"] = art.length ? [art base64EncodedStringWithOptions:0] : @"";
                    }
                }
                NSData *json = [NSJSONSerialization dataWithJSONObject:out options:0 error:nil];
                NSString *line = [[NSString alloc] initWithData:json encoding:NSUTF8StringEncoding];
                // Skip duplicates (ignoring elapsed drift) to keep the pipe quiet.
                NSMutableDictionary *cmp = [out mutableCopy]; [cmp removeObjectForKey:@"elapsed"];
                NSString *key = [cmp description];
                if (out[@"artwork"] || ![key isEqualToString:lastLine]) {
                    lastLine = key;
                    printf("%s\n", line.UTF8String);
                    fflush(stdout);
                }
            });
        });
    });
}

static void scheduleEmit(void) {
    if (pending) return;
    pending = YES;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 150 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
        pending = NO;
        emitNow();
    });
}

static dispatch_source_t stdinSource;

static void readCommands(void) {
    dispatch_source_t src = dispatch_source_create(DISPATCH_SOURCE_TYPE_READ, STDIN_FILENO, 0, dispatch_get_main_queue());
    static NSMutableString *buffer;
    buffer = [NSMutableString string];
    dispatch_source_set_event_handler(src, ^{
        char buf[256];
        ssize_t n = read(STDIN_FILENO, buf, sizeof buf - 1);
        if (n <= 0) exit(0);   // AntigravityBar went away — so do we
        buf[n] = 0;
        [buffer appendString:[NSString stringWithUTF8String:buf] ?: @""];
        NSRange r;
        while ((r = [buffer rangeOfString:@"\n"]).location != NSNotFound) {
            NSString *cmd = [buffer substringToIndex:r.location];
            [buffer deleteCharactersInRange:NSMakeRange(0, r.location + 1)];
            int code = -1;
            if ([cmd isEqualToString:@"play"]) code = 0;
            else if ([cmd isEqualToString:@"pause"]) code = 1;
            else if ([cmd isEqualToString:@"toggle"]) code = 2;
            else if ([cmd isEqualToString:@"next"]) code = 4;
            else if ([cmd isEqualToString:@"prev"]) code = 5;
            else if ([cmd isEqualToString:@"refresh"]) { lastLine = nil; emitNow(); continue; }   // always re-send, so a guessed state gets corrected
            if (code >= 0 && MRSendCommand) MRSendCommand(code, NULL);
            scheduleEmit();
        }
    });
    stdinSource = src;   // keep it alive
    dispatch_resume(src);
}

// Called from perl via DynaLoader::dl_install_xsub — never returns.
void antigravitybar_stream(void *perl, void *cv) {
    void *mr = dlopen("/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote", RTLD_LAZY);
    if (!mr) { printf("{\"error\":\"no MediaRemote\"}\n"); fflush(stdout); exit(1); }
    MRGetInfo = dlsym(mr, "MRMediaRemoteGetNowPlayingInfo");
    MRGetIsPlaying = dlsym(mr, "MRMediaRemoteGetNowPlayingApplicationIsPlaying");
    MRGetClient = dlsym(mr, "MRMediaRemoteGetNowPlayingClient");
    MRRegister = dlsym(mr, "MRMediaRemoteRegisterForNowPlayingNotifications");
    MRSendCommand = dlsym(mr, "MRMediaRemoteSendCommand");
    if (!MRGetInfo || !MRGetIsPlaying || !MRGetClient || !MRRegister) { printf("{\"error\":\"symbols\"}\n"); fflush(stdout); exit(1); }

    MRRegister(dispatch_get_main_queue());
    for (NSString *name in @[@"kMRMediaRemoteNowPlayingInfoDidChangeNotification",
                             @"kMRMediaRemoteNowPlayingApplicationIsPlayingDidChangeNotification",
                             @"kMRMediaRemoteNowPlayingApplicationDidChangeNotification",
                             @"kMRMediaRemoteNowPlayingApplicationClientStateDidChange"]) {
        [[NSNotificationCenter defaultCenter] addObserverForName:name object:nil queue:nil usingBlock:^(NSNotification *n) { scheduleEmit(); }];
    }
    // Safety net for players that don't post every change (e.g. seeking in a browser),
    // and exit if AntigravityBar disappears without closing the pipe.
    [NSTimer scheduledTimerWithTimeInterval:5 repeats:YES block:^(NSTimer *t) {
        if (getppid() == 1) exit(0);
        emitNow();
    }];
    readCommands();
    emitNow();
    CFRunLoopRun();
}
