//
//  PlayerWatch.m
//  Cutout
//
//  macOS names one player as current, and an app opened paused in the background can take that
//  place from one that is playing. This lists every player macOS knows of, so that Cutout can show
//  the right one and switch between them. It only reads: commands addressed to a particular player
//  still reach the current one. MediaRemote only answers Apple's own programs, so, like the now playing
//  adapter, it is loaded into /usr/bin/perl (see players.pl). It uses private API.
//

#import <Foundation/Foundation.h>
#import <AppKit/AppKit.h>
#import <dlfcn.h>
#import <objc/message.h>
#import <unistd.h>

static void *mediaRemote(void) {
    return dlopen("/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote", RTLD_NOW);
}

static id localOrigin(void) {
    return ((id (*)(id, SEL))objc_msgSend)(NSClassFromString(@"MROrigin"), NSSelectorFromString(@"localOrigin"));
}

static id pathTo(id client) {
    return ((id (*)(id, SEL, id, id, id))objc_msgSend)([NSClassFromString(@"MRPlayerPath") alloc],
        NSSelectorFromString(@"initWithOrigin:client:player:"), localOrigin(), client, nil);
}

static NSArray *clients(dispatch_queue_t queue) {
    void (*get)(dispatch_queue_t, void (^)(CFArrayRef)) = dlsym(mediaRemote(), "MRMediaRemoteGetNowPlayingClients");
    if (!get) return @[];
    __block NSArray *list = @[];
    dispatch_semaphore_t done = dispatch_semaphore_create(0);
    get(queue, ^(CFArrayRef array) {
        list = [(__bridge NSArray *)array copy] ?: @[];
        dispatch_semaphore_signal(done);
    });
    dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC));
    return list;
}

/// Asks one of a request's questions and waits for the answer, which is nil if none comes.
static id ask(id request, NSString *selector, dispatch_queue_t queue) {
    __block id answer = nil;
    dispatch_semaphore_t done = dispatch_semaphore_create(0);
    ((void (*)(id, SEL, id, id))objc_msgSend)(request, NSSelectorFromString(selector), queue, ^(id value, id error) {
        answer = value;
        dispatch_semaphore_signal(done);
    });
    dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC));
    return answer;
}

static BOOL isPlaying(id request, dispatch_queue_t queue) {
    __block unsigned state = 0;
    dispatch_semaphore_t done = dispatch_semaphore_create(0);
    ((void (*)(id, SEL, id, id))objc_msgSend)(request, NSSelectorFromString(@"requestPlaybackStateOnQueue:completion:"),
                                              queue, ^(unsigned value, id error) {
        state = value;
        dispatch_semaphore_signal(done);
    });
    dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC));
    return state == 1;
}

/// One player, in the shape the adapter's TrackInfo decodes.
static NSDictionary *describe(id client, dispatch_queue_t queue, NSMutableDictionary *artworkCache) {
    NSString *(*bundleOf)(id) = dlsym(mediaRemote(), "MRNowPlayingClientGetBundleIdentifier");
    NSString *bundle = bundleOf ? bundleOf(client) : nil;
    if (!bundle) return nil;

    id request = ((id (*)(id, SEL, id))objc_msgSend)([NSClassFromString(@"MRNowPlayingRequest") alloc],
        NSSelectorFromString(@"initWithPlayerPath:"), pathTo(client));

    NSDictionary *info = ask(request, @"requestNowPlayingInfoOnQueue:completion:", queue);
    BOOL playing = isPlaying(request, queue);
    id (^value)(NSString *) = ^id(NSString *key) {
        return info[[@"kMRMediaRemoteNowPlayingInfo" stringByAppendingString:key]];
    };

    NSMutableDictionary *payload = [NSMutableDictionary dictionary];
    payload[@"bundleIdentifier"] = bundle;
    payload[@"isPlaying"] = @(playing);
    // Some players report a rate of 1 while paused.
    payload[@"playbackRate"] = playing ? (value(@"PlaybackRate") ?: @1) : @0;
    for (NSArray *pair in @[@[@"title", @"Title"], @[@"artist", @"Artist"], @[@"album", @"Album"]]) {
        if ([value(pair[1]) isKindOfClass:NSString.class]) payload[pair[0]] = value(pair[1]);
    }
    if (value(@"Duration")) payload[@"durationMicros"] = @([value(@"Duration") doubleValue] * 1e6);
    if (value(@"ElapsedTime")) payload[@"elapsedTimeMicros"] = @([value(@"ElapsedTime") doubleValue] * 1e6);
    NSDate *timestamp = value(@"Timestamp");
    if (timestamp) payload[@"timestampEpochMicros"] = @(timestamp.timeIntervalSince1970 * 1e6);

    NSRunningApplication *app = [NSRunningApplication runningApplicationsWithBundleIdentifier:bundle].firstObject;
    if (app) {
        payload[@"applicationName"] = app.localizedName ?: bundle;
        payload[@"PID"] = @(app.processIdentifier);
    }

    // Artwork is large, so it is fetched once for each song. It can arrive a little late, and some
    // songs never have any, so it is asked for a few times and then left.
    NSString *song = [NSString stringWithFormat:@"%@|%@|%@", bundle, payload[@"title"], payload[@"artist"]];
    id cached = artworkCache[song];
    NSString *artwork = [cached isKindOfClass:NSString.class] ? cached : nil;
    NSInteger tries = [cached isKindOfClass:NSNumber.class] ? [cached integerValue] : 0;
    if (!artwork && tries < 3) {
        id item = ask(request, @"requestNowPlayingItemArtworkOnQueue:completion:", queue);
        NSData *data = [item respondsToSelector:NSSelectorFromString(@"imageData")] ? [item valueForKey:@"imageData"] : nil;
        artwork = [data base64EncodedStringWithOptions:0];
        artworkCache[song] = artwork ?: @(tries + 1);
    }
    if (artwork) payload[@"artworkDataBase64"] = artwork;

    return @{@"payload": payload};
}

/// The app that media commands go to, which may have nothing loaded at all.
static NSString *currentBundle(dispatch_queue_t queue) {
    void (*get)(dispatch_queue_t, void (^)(id)) = dlsym(mediaRemote(), "MRMediaRemoteGetNowPlayingClient");
    NSString *(*bundleOf)(id) = dlsym(mediaRemote(), "MRNowPlayingClientGetBundleIdentifier");
    if (!get || !bundleOf) return nil;
    __block NSString *bundle = nil;
    dispatch_semaphore_t done = dispatch_semaphore_create(0);
    get(queue, ^(id client) {
        if (client) bundle = [bundleOf(client) copy];
        dispatch_semaphore_signal(done);
    });
    dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC));
    return bundle;
}

/// Prints every player as a line of JSON.
static void report(dispatch_queue_t queue, NSMutableDictionary *artworkCache, NSData **last) {
    NSMutableArray *players = [NSMutableArray array];
    NSString *current = currentBundle(queue);
    for (id client in clients(queue)) {
        NSDictionary *player = describe(client, queue, artworkCache);
        if (!player) continue;
        if ([player[@"payload"][@"bundleIdentifier"] isEqual:current]) {
            NSMutableDictionary *payload = [player[@"payload"] mutableCopy];
            payload[@"isCurrent"] = @YES;
            player = @{@"payload": payload};
        }
        [players addObject:player];
    }
    if (artworkCache.count > 20) [artworkCache removeAllObjects];

    NSData *json = [NSJSONSerialization dataWithJSONObject:players options:NSJSONWritingSortedKeys error:nil];
    if (!json || [json isEqualToData:*last]) return;
    *last = json;
    fwrite(json.bytes, 1, json.length, stdout);
    fputc('\n', stdout);
    if (fflush(stdout) != 0) exit(0);
}

/// Lists the players once, then again each time MediaRemote says something about one has changed,
/// until Cutout ends it. Between changes it does nothing.
void watch(void) {
    @autoreleasepool {
        dispatch_queue_t answers = dispatch_queue_create("com.swondi.cutout.players", DISPATCH_QUEUE_CONCURRENT);
        dispatch_queue_t work = dispatch_queue_create("com.swondi.cutout.players.report", DISPATCH_QUEUE_SERIAL);
        NSMutableDictionary *artworkCache = [NSMutableDictionary dictionary];
        __block NSData *last = nil;
        __block BOOL isDue = NO;

        // One change sends a burst of notifications, so they are gathered into one report.
        void (^changed)(void) = ^{
            dispatch_async(work, ^{
                if (isDue) return;
                isDue = YES;
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 4), work, ^{
                    isDue = NO;
                    @autoreleasepool {
                        NSData *previous = last;
                        report(answers, artworkCache, &previous);
                        last = previous;
                    }
                });
            });
        };

        [NSNotificationCenter.defaultCenter addObserverForName:nil object:nil queue:nil
                                                    usingBlock:^(NSNotification *notification) {
            NSString *name = notification.name;
            if ([name containsString:@"MRMediaRemote"] || [name containsString:@"MRPlayer"]) changed();
        }];
        void (*subscribe)(dispatch_queue_t) = dlsym(mediaRemote(), "MRMediaRemoteRegisterForNowPlayingNotifications");
        if (!subscribe) return;
        subscribe(dispatch_get_main_queue());

        // Ends with Cutout, however Cutout ends.
        dispatch_source_t parent = dispatch_source_create(DISPATCH_SOURCE_TYPE_PROC, getppid(),
                                                          DISPATCH_PROC_EXIT, dispatch_get_main_queue());
        dispatch_source_set_event_handler(parent, ^{ exit(0); });
        dispatch_resume(parent);

        changed();
        [NSRunLoop.mainRunLoop run];
    }
}
