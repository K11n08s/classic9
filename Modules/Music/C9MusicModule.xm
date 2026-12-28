// Music module: iOS 9 style player on the lock screen.
// Track info and commands come straight from MediaRemote; the player is drawn
// by C9MusicPlayerView. While music is loaded the stock player and the big
// clock are hidden, like on iOS 9.

#import "C9Core.h"
#import "C9MusicPlayerView.h"
#import <notify.h>

extern "C" {
    void MRMediaRemoteRegisterForNowPlayingNotifications(dispatch_queue_t queue);
    void MRMediaRemoteGetNowPlayingInfo(dispatch_queue_t queue, void (^completion)(CFDictionaryRef info));
    void MRMediaRemoteGetNowPlayingApplicationIsPlaying(dispatch_queue_t queue, void (^completion)(Boolean playing));
    Boolean MRMediaRemoteSendCommand(int command, CFDictionaryRef options);
    extern CFStringRef kMRMediaRemoteNowPlayingInfoTitle;
    extern CFStringRef kMRMediaRemoteNowPlayingInfoArtist;
    extern CFStringRef kMRMediaRemoteNowPlayingInfoAlbum;
    extern CFStringRef kMRMediaRemoteNowPlayingInfoArtworkData;
    extern CFStringRef kMRMediaRemoteNowPlayingInfoDuration;
    extern CFStringRef kMRMediaRemoteNowPlayingInfoElapsedTime;
    extern CFStringRef kMRMediaRemoteNowPlayingInfoTimestamp;
    extern CFStringRef kMRMediaRemoteNowPlayingInfoPlaybackRate;
}

// MediaRemote command values.
static const int kMRTogglePlayPause = 2;
static const int kMRNextTrack = 4;
static const int kMRPreviousTrack = 5;

static BOOL showArtwork;
static BOOL showVolume;
static BOOL hideClock;
static BOOL blurBackground;

static __weak CSMainPageView *mainPage;
static C9MusicPlayerView *player;
static UIVisualEffectView *backdrop;
static NSTimer *progressTimer;

static BOOL hasTrack = NO;
static BOOL isPlaying = NO;
static NSTimeInterval duration = 0;
static NSTimeInterval elapsedAtTimestamp = 0;
static NSDate *timestamp;
static double playbackRate = 0;
static NSData *artworkData;
static UIImage *artworkImage;
static BOOL screenOn = YES;

static void C9MusicReadSettings(void) {
    showArtwork = C9SettingBool(@"musicShowArtwork", YES);
    showVolume = C9SettingBool(@"musicShowVolume", YES);
    hideClock = C9SettingBool(@"musicHideClock", YES);
    blurBackground = C9SettingBool(@"musicBlur", YES);
}

#pragma mark - Presentation

static BOOL C9PlayerShouldShow(void) {
    return hasTrack && C9IsUILocked();
}

static void C9SetClockHidden(BOOL hidden) {
    CSMainPageView *page = mainPage;
    if (!page.window) return;
    UIView *time = nil, *date = nil;
    C9FindLockScreenClock(page.window, &time, &date);
    CGFloat alpha = hidden ? 0.0 : 1.0;
    time.alpha = alpha;
    date.alpha = alpha;
}

static void C9UpdateProgress(void) {
    NSTimeInterval elapsed = elapsedAtTimestamp;
    if (timestamp && playbackRate > 0) elapsed += [[NSDate date] timeIntervalSinceDate:timestamp] * playbackRate;
    [player setElapsed:elapsed duration:duration];
}

static void C9UpdateStockPlayer(UIView *root);

// Tells the Notifications module, which may live in another package, where the
// player ends. Without a player the object is nil.
static void C9AnnouncePlayer(BOOL shown) {
    static CGFloat lastBottom = -1.0;
    CGFloat bottom = shown ? player.controlsBottom : 0.0;
    if (bottom == lastBottom) return;
    lastBottom = bottom;
    [[NSNotificationCenter defaultCenter] postNotificationName:@"C9MusicPlayerDidChangeNotification"
                                                        object:shown ? player : nil
                                                      userInfo:@{@"bottom": @(bottom)}];
}

// iOS 9 dropped the artwork while notifications were listed.
static void C9UpdateArtworkVisibility(void) {
    player.showsArtwork = showArtwork && !C9NotificationsAreVisible();
}

static void C9StopProgressTimer(void) {
    [progressTimer invalidate];
    progressTimer = nil;
}

static void C9MusicRefresh(void) {
    CSMainPageView *page = mainPage;
    if (!page) return;

    if (!player) {
        player = [[C9MusicPlayerView alloc] initWithFrame:page.bounds];
        player.commandHandler = ^(C9MusicCommand command) {
            int value = command == C9MusicCommandNextTrack ? kMRNextTrack
                      : command == C9MusicCommandPreviousTrack ? kMRPreviousTrack : kMRTogglePlayPause;
            MRMediaRemoteSendCommand(value, NULL);
        };
        backdrop = [[UIVisualEffectView alloc] initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleDark]];
        backdrop.userInteractionEnabled = NO;
    }

    BOOL show = C9PlayerShouldShow();
    if (page.window) C9UpdateStockPlayer(page.window);
    if (!show) {
        [player removeFromSuperview];
        [backdrop removeFromSuperview];
        C9StopProgressTimer();
        if (hideClock) C9SetClockHidden(NO);
        C9AnnouncePlayer(NO);
        return;
    }

    backdrop.frame = page.bounds;
    player.frame = page.bounds;
    C9UpdateArtworkVisibility();
    player.showsVolume = showVolume;
    [player setPlaying:isPlaying];
    [player setArtwork:artworkImage];

    if (blurBackground) {
        if (backdrop.superview != page) [page insertSubview:backdrop atIndex:0];
    } else {
        [backdrop removeFromSuperview];
    }
    if (player.superview != page) [page addSubview:player];
    [player setNeedsLayout];
    C9SetClockHidden(hideClock);

    C9AnnouncePlayer(YES);

    // The timer only runs while the player can be seen.
    C9UpdateProgress();
    if (isPlaying && screenOn && !progressTimer) {
        progressTimer = [NSTimer scheduledTimerWithTimeInterval:0.5 repeats:YES block:^(NSTimer *timer) {
            if (!player.window || !C9PlayerShouldShow()) {
                C9StopProgressTimer();
                return;
            }
            C9UpdateProgress();
            C9AnnouncePlayer(YES);
        }];
    } else if (!isPlaying || !screenOn) {
        C9StopProgressTimer();
    }
}

#pragma mark - Stock player

static NSHashTable<UIView *> *hiddenStockViews;

static BOOL C9IsStockPlayerClass(NSString *name) {
    if ([name hasPrefix:@"C9"]) return NO;
    return [name hasPrefix:@"MRU"] || [name containsString:@"NowPlaying"] || [name containsString:@"MediaControls"];
}

// The stock player lives in the lock screen's adjunct list (a stack view owned
// by CSNotificationAdjunctListViewController), next to Live Activities. That
// whole list is hidden while the iOS 9 player is showing. Stray media views
// outside it are collected too.
static void C9CollectStockPlayers(UIView *view, NSInteger depth, NSMutableArray<UIView *> *found) {
    if (!view || depth > 34 || view == player) return;
    UIViewController *owner = C9OwningController(view);
    if (owner.view == view && [NSStringFromClass([owner class]) containsString:@"AdjunctList"]) {
        [found addObject:view];
        return;
    }
    if (C9IsStockPlayerClass(NSStringFromClass([view class]))) {
        [found addObject:view];
        return;
    }
    for (UIView *subview in view.subviews) C9CollectStockPlayers(subview, depth + 1, found);
}

// Hides the stock player with the platter around it, so no empty box is left.
// Live Activities in the same list stay visible.
static void C9UpdateStockPlayer(UIView *root) {
    if (!hiddenStockViews) hiddenStockViews = [NSHashTable weakObjectsHashTable];
    if (!C9PlayerShouldShow()) {
        for (UIView *view in hiddenStockViews) view.hidden = NO;
        [hiddenStockViews removeAllObjects];
        return;
    }
    NSMutableArray<UIView *> *found = [NSMutableArray array];
    C9CollectStockPlayers(root, 0, found);
    for (UIView *media in found) {
        UIViewController *owner = C9OwningController(media);
        if (owner.view == media) {
            if (!media.hidden) {
                media.hidden = YES;
                [hiddenStockViews addObject:media];
            }
            continue;
        }
        // Climb to the list item holding the player: stop at lists, scroll views
        // and anything clearly larger than the player.
        UIView *item = media;
        for (UIView *parent = media.superview; parent && parent != root; parent = parent.superview) {
            NSString *name = NSStringFromClass([parent class]);
            if ([parent isKindOfClass:[UIScrollView class]] || [parent isKindOfClass:[UIStackView class]] ||
                [name containsString:@"ListView"] || [name isEqualToString:@"CSMainPageView"]) break;
            if (parent.bounds.size.width > item.bounds.size.width + 40.0 ||
                parent.bounds.size.height > item.bounds.size.height + 120.0) break;
            item = parent;
        }
        if (!item.hidden) {
            item.hidden = YES;
            [hiddenStockViews addObject:item];
        }
    }
}

#pragma mark - Now playing data

static void C9FetchNowPlaying(void) {
    MRMediaRemoteGetNowPlayingInfo(dispatch_get_main_queue(), ^(CFDictionaryRef information) {
        NSDictionary *info = (__bridge NSDictionary *)information;
        NSString *title = [info[(__bridge NSString *)kMRMediaRemoteNowPlayingInfoTitle] description];
        hasTrack = title.length > 0;
        duration = [info[(__bridge NSString *)kMRMediaRemoteNowPlayingInfoDuration] doubleValue];
        elapsedAtTimestamp = [info[(__bridge NSString *)kMRMediaRemoteNowPlayingInfoElapsedTime] doubleValue];
        id stamp = info[(__bridge NSString *)kMRMediaRemoteNowPlayingInfoTimestamp];
        timestamp = [stamp isKindOfClass:[NSDate class]] ? stamp : [NSDate date];
        playbackRate = [info[(__bridge NSString *)kMRMediaRemoteNowPlayingInfoPlaybackRate] doubleValue];
        id artwork = info[(__bridge NSString *)kMRMediaRemoteNowPlayingInfoArtworkData];
        NSData *newArtwork = [artwork isKindOfClass:[NSData class]] ? artwork : nil;
        // Decoded once per track, not on every play or pause.
        if (newArtwork != artworkData && ![newArtwork isEqualToData:artworkData]) {
            artworkData = newArtwork;
            artworkImage = newArtwork ? [UIImage imageWithData:newArtwork] : nil;
        }

        [player setTitle:title
                  artist:[info[(__bridge NSString *)kMRMediaRemoteNowPlayingInfoArtist] description]
                   album:[info[(__bridge NSString *)kMRMediaRemoteNowPlayingInfoAlbum] description]];

        MRMediaRemoteGetNowPlayingApplicationIsPlaying(dispatch_get_main_queue(), ^(Boolean playing) {
            isPlaying = playing;
            C9MusicRefresh();
        });
    });
}

%group C9Music

%hook CSMainPageView
- (void)layoutSubviews {
    %orig;
    mainPage = self;
    if (player.superview == self) {
        player.frame = self.bounds;
        backdrop.frame = self.bounds;
        [self bringSubviewToFront:player];
        if (C9PlayerShouldShow()) C9AnnouncePlayer(YES); // the safe area is known now
    }
}
%end

// The stock player sits in the adjunct stack inside the notification list and
// can be (re)built at any time, so check again whenever that list lays out.
%hook NCNotificationListView
- (void)layoutSubviews {
    %orig;
    if (!C9PlayerShouldShow()) return;
    static CFAbsoluteTime lastCheck = 0;
    CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
    if (now - lastCheck < 0.3) return;
    lastCheck = now;
    UIView *page = mainPage;
    if (page.window) C9UpdateStockPlayer(page.window);
}
%end

%hook CSCoverSheetViewController
- (void)viewWillAppear:(BOOL)animated {
    %orig;
    // Drops a player left over from before the unlock right away.
    C9MusicRefresh();
    C9FetchNowPlaying();
}
- (void)viewDidLayoutSubviews {
    %orig;
    C9UpdateStockPlayer(self.view);
}
%end

%end

%ctor {
    if (!C9IsSpringBoard() || !C9TweakEnabled() || !C9SettingBool(@"musicEnabled", YES)) return;
    C9MusicReadSettings();
    C9StartNotificationTracker();
    %init(C9Music);

    MRMediaRemoteRegisterForNowPlayingNotifications(dispatch_get_main_queue());
    NSNotificationCenter *center = [NSNotificationCenter defaultCenter];
    for (NSString *name in @[@"kMRMediaRemoteNowPlayingInfoDidChangeNotification",
                             @"kMRMediaRemoteNowPlayingApplicationIsPlayingDidChangeNotification",
                             @"kMRMediaRemoteNowPlayingApplicationDidChangeNotification"]) {
        [center addObserverForName:name object:nil queue:[NSOperationQueue mainQueue] usingBlock:^(NSNotification *note) {
            C9FetchNowPlaying();
        }];
    }
    [center addObserverForName:C9SettingsDidChangeNotification object:nil queue:[NSOperationQueue mainQueue] usingBlock:^(NSNotification *note) {
        C9MusicReadSettings();
        C9MusicRefresh();
    }];
    [center addObserverForName:C9NotificationVisibilityDidChangeNotification object:nil queue:[NSOperationQueue mainQueue] usingBlock:^(NSNotification *note) {
        C9UpdateArtworkVisibility();
    }];
    int token = 0;
    notify_register_dispatch("com.apple.iokit.hid.displayStatus", &token, dispatch_get_main_queue(), ^(int changed) {
        uint64_t state = 1;
        if (notify_get_state(changed, &state) != NOTIFY_STATUS_OK) state = 1;
        screenOn = state != 0;
        if (screenOn) C9FetchNowPlaying();
        else C9StopProgressTimer();
    });
}
