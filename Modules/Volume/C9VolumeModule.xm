// Volume module: the iOS 9 volume HUD.
// iOS 17 shows volume as a slim slider next to the buttons. iOS 9 showed a
// rounded square in the middle of the screen with a title, a speaker (or bell)
// icon and a bar of 16 segments. Volume changes are read from
// AVSystemController; the stock HUD is hidden.

#import "C9Core.h"
#import <objc/message.h>
#import <objc/runtime.h>
#import <substrate.h>
#import <notify.h>
#import "C9ClassicIcons.h"

static const NSInteger kSegments = 16;
static const CGFloat kHUDSize = 155.0;
static const NSTimeInterval kVisibleTime = 1.5;

static NSString *volumeTitle;
static NSString *ringerTitle;
static NSString *silentTitle;
static BOOL showTitle;
static BOOL ringerSwitchHUD;
static BOOL hudOn;
static BOOL hideIslandRinger;

static void C9VolumeReadSettings(void) {
    volumeTitle = C9SettingString(@"volumeTitle", @"Volume");
    ringerTitle = C9SettingString(@"ringerTitle", @"Ringer");
    silentTitle = C9SettingString(@"silentTitle", @"Silent");
    showTitle = C9SettingBool(@"volumeShowTitle", YES);
    // Read on every settings change, so the switch works without a respring.
    hudOn = C9TweakEnabled() && C9SettingBool(@"volumeEnabled", YES);
    ringerSwitchHUD = hudOn && C9SettingBool(@"volumeRingerSwitch", YES);
    hideIslandRinger = ringerSwitchHUD && C9SettingBool(@"volumeHideIslandRinger", YES);
}

@interface AVSystemController : NSObject
+ (instancetype)sharedAVSystemController;
- (BOOL)setAttribute:(id)value forKey:(NSString *)key error:(NSError **)error;
- (BOOL)getActiveCategoryVolume:(float *)volume andName:(NSString **)name;
@end

@interface SBVolumeControl : NSObject
@end

@interface SBVolumeHardwareButton : NSObject
@end


#pragma mark - HUD

@interface C9VolumeHUDView : UIView
- (void)showVolume:(float)volume ringer:(BOOL)ringer;
- (void)showRingerSwitch:(BOOL)silent;
@end

// Proportions and colors measured from the iOS 9 HUD: a 155 pt light blur
// with small rounded corners, a semibold title near the top, a filled navy
// speaker with three thin waves in the middle, and a bar of 16 white squares
// on a dark track near the bottom.
static UIColor *C9HUDInk(void) {
    return [UIColor colorWithRed:0.10 green:0.11 blue:0.20 alpha:1.0];
}

@implementation C9VolumeHUDView {
    UIVisualEffectView *_background;
    UILabel *_title;
    UIImageView *_icon;
    UIView *_track;
    NSArray<UIView *> *_segments;
    BOOL _barHidden;
}

- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.userInteractionEnabled = NO;
        self.layer.cornerRadius = round(kHUDSize * 0.065);
        self.layer.cornerCurve = kCACornerCurveContinuous;
        self.clipsToBounds = YES;

        // The plain light blur lets the colors behind it through, as iOS 9 did.
        _background = [[UIVisualEffectView alloc] initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleLight]];
        [self addSubview:_background];

        _title = [[UILabel alloc] init];
        _title.font = [UIFont systemFontOfSize:round(kHUDSize * 0.106) weight:UIFontWeightSemibold];
        _title.textAlignment = NSTextAlignmentCenter;
        _title.textColor = C9HUDInk();
        [self addSubview:_title];

        _icon = [[UIImageView alloc] init];
        _icon.contentMode = UIViewContentModeCenter;
        _icon.tintColor = C9HUDInk();
        [self addSubview:_icon];

        _track = [[UIView alloc] init];
        _track.backgroundColor = [UIColor colorWithRed:0.06 green:0.11 blue:0.12 alpha:0.92];
        [self addSubview:_track];

        NSMutableArray *segments = [NSMutableArray array];
        for (NSInteger i = 0; i < kSegments; i++) {
            UIView *segment = [[UIView alloc] init];
            segment.backgroundColor = [UIColor whiteColor];
            [_track addSubview:segment];
            [segments addObject:segment];
        }
        _segments = segments;
    }
    return self;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat w = self.bounds.size.width, h = self.bounds.size.height;
    _background.frame = self.bounds;
    _title.frame = CGRectMake(6, round(h * 0.155 - 11), w - 12, 22);
    CGSize iconSize = CGSizeMake(round(w * 0.44), round(h * 0.38));
    _icon.frame = CGRectMake(round((w - iconSize.width) / 2.0 + w * 0.02), round(h * 0.515 - iconSize.height / 2.0), iconSize.width, iconSize.height);

    CGFloat trackWidth = round(w * 0.77), trackHeight = round(w * 0.04);
    _track.frame = CGRectMake(round((w - trackWidth) / 2.0), round(h * 0.845 - trackHeight / 2.0), trackWidth, trackHeight);
    _track.hidden = _barHidden;
    CGFloat inset = 1.0;
    CGFloat cell = (trackWidth - inset) / kSegments;
    for (NSInteger i = 0; i < kSegments; i++) {
        _segments[i].frame = CGRectMake(inset + i * cell, inset, cell - inset, trackHeight - inset * 2.0);
    }
}

- (void)showVolume:(float)volume ringer:(BOOL)ringer {
    _title.hidden = !showTitle;
    _title.text = ringer ? ringerTitle : volumeTitle;
    [self layoutIfNeeded];
    if (ringer) _icon.image = C9HUDBellIcon(_icon.bounds.size, volume <= 0.001);
    else _icon.image = C9HUDSpeakerIcon(_icon.bounds.size, volume <= 0.001 ? 0 : 3);

    NSInteger filled = (NSInteger)lroundf(volume * kSegments);
    for (NSInteger i = 0; i < kSegments; i++) _segments[i].hidden = i >= filled;
    _barHidden = NO;
    [self setNeedsLayout];
}

// The Ring/Silent switch: a bell (crossed out when silent) and a title, no bar.
- (void)showRingerSwitch:(BOOL)silent {
    _title.hidden = !showTitle;
    _title.text = silent ? silentTitle : ringerTitle;
    [self layoutIfNeeded];
    _icon.image = C9HUDBellIcon(_icon.bounds.size, silent);
    _barHidden = YES;
    [self setNeedsLayout];
}

@end

static UIWindow *hudWindow;
static C9VolumeHUDView *hudView;
static NSUInteger showToken = 0;

static UIWindowScene *C9MainScene(void) {
    for (UIScene *scene in [UIApplication sharedApplication].connectedScenes) {
        if ([scene isKindOfClass:[UIWindowScene class]] && scene.activationState != UISceneActivationStateUnattached) {
            return (UIWindowScene *)scene;
        }
    }
    return nil;
}

// The angle of the app in front, relative to SpringBoard's portrait windows.
static CGFloat C9ActiveRotation(UIWindow *window) {
    UIApplication *app = [UIApplication sharedApplication];
    long long orientation = 1;
    SEL active = NSSelectorFromString(@"activeInterfaceOrientation");
    if ([app respondsToSelector:active]) orientation = ((long long (*)(id, SEL))objc_msgSend)(app, active);
    long long own = window.windowScene.interfaceOrientation;
    CGFloat (^angle)(long long) = ^CGFloat(long long o) {
        switch (o) {
            case UIInterfaceOrientationLandscapeLeft: return -M_PI_2;
            case UIInterfaceOrientationLandscapeRight: return M_PI_2;
            case UIInterfaceOrientationPortraitUpsideDown: return M_PI;
            default: return 0.0;
        }
    };
    return angle(orientation) - angle(own);
}

static BOOL C9PrepareHUD(void) {
    if (!hudWindow) {
        UIWindowScene *scene = C9MainScene();
        if (!scene) return NO;
        hudWindow = [[UIWindow alloc] initWithWindowScene:scene];
        hudWindow.windowLevel = 10000.0;
        hudWindow.userInteractionEnabled = NO;
        hudWindow.backgroundColor = [UIColor clearColor];
        hudWindow.rootViewController = [[UIViewController alloc] init];
        hudWindow.rootViewController.view.userInteractionEnabled = NO;
        hudView = [[C9VolumeHUDView alloc] initWithFrame:CGRectMake(0, 0, kHUDSize, kHUDSize)];
        [hudWindow.rootViewController.view addSubview:hudView];
    }
    // SpringBoard's windows stay in portrait while an app is turned sideways.
    // The HUD is put in the middle of the screen and turned to match the app.
    CGRect screen = UIScreen.mainScreen.bounds;
    hudWindow.frame = screen;
    hudView.transform = CGAffineTransformIdentity;
    hudView.bounds = CGRectMake(0, 0, kHUDSize, kHUDSize);
    hudView.center = CGPointMake(CGRectGetMidX(screen), CGRectGetMidY(screen));
    hudView.transform = CGAffineTransformMakeRotation(C9ActiveRotation(hudWindow));
    return YES;
}

static void C9PresentHUD(void) {
    if (hudWindow.hidden || hudView.alpha < 1.0) {
        hudWindow.hidden = NO;
        [UIView animateWithDuration:0.15 animations:^{ hudView.alpha = 1.0; }];
    }
    NSUInteger token = ++showToken;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(kVisibleTime * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (token != showToken) return;
        [UIView animateWithDuration:0.3 animations:^{ hudView.alpha = 0.0; } completion:^(BOOL finished) {
            if (token == showToken) hudWindow.hidden = YES;
        }];
    });
}

static void C9ShowHUD(float volume, BOOL ringer) {
    if (!C9PrepareHUD()) return;
    [hudView showVolume:volume ringer:ringer];
    C9PresentHUD();
}

static void C9ShowRingerSwitch(BOOL silent) {
    if (!C9PrepareHUD()) return;
    [hudView showRingerSwitch:silent];
    C9PresentHUD();
}

// Volume and category last seen. Opening an app or Siri switches the audio
// category (and with it the volume the buttons control); that is not a change
// made by the user, so it must not show the HUD.
static float lastVolume = -1.0f;
static NSString *lastCategory;
static CFAbsoluteTime lastUserAction = 0;

// Reads the volume of whatever the buttons control right now and shows it:
// always after a button press, otherwise only when the value really changed
// within the same category.
static void C9ShowCurrentVolume(BOOL userAction) {
    AVSystemController *controller = [NSClassFromString(@"AVSystemController") respondsToSelector:@selector(sharedAVSystemController)]
        ? [NSClassFromString(@"AVSystemController") sharedAVSystemController] : nil;
    float volume = 0.0;
    NSString *category = nil;
    if (![controller respondsToSelector:@selector(getActiveCategoryVolume:andName:)] ||
        ![controller getActiveCategoryVolume:&volume andName:&category]) return;
    BOOL sameCategory = lastCategory && [category isEqualToString:lastCategory];
    BOOL changed = sameCategory && fabsf(volume - lastVolume) > 0.001f;
    lastVolume = volume;
    lastCategory = category;
    BOOL recentPress = CFAbsoluteTimeGetCurrent() - lastUserAction < 0.6;
    if (!userAction && !recentPress && !changed) return;
    BOOL ringer = [category isEqualToString:@"Ringtone"];
    C9ShowHUD(volume, ringer);
}

// The same change can arrive from several sources within a few milliseconds.
static CFAbsoluteTime lastShown = 0;

static void C9VolumeDidChange(BOOL userAction) {
    if (!hudOn) return;
    CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
    if (userAction) lastUserAction = now;
    if (now - lastShown < 0.03 && !userAction) return;
    lastShown = now;
    // Let the new value settle before reading it.
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.03 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        C9ShowCurrentVolume(userAction);
    });
}

static void C9VolumeChanged(NSNotification *note) {
    NSDictionary *info = note.userInfo;
    NSString *reason = info[@"AVSystemController_AudioVolumeChangeReasonNotificationParameter"];
    if (reason && ![reason isEqualToString:@"ExplicitVolumeChange"]) return;
    dispatch_async(dispatch_get_main_queue(), ^{ C9VolumeDidChange(NO); });
}

#pragma mark - Stock HUD

static void C9HideStockHUD(UIViewController *controller) {
    if (!hudOn) {
        // Module switched off: let the stock HUD show again.
        if (controller.view.hidden) {
            controller.view.hidden = NO;
            controller.view.alpha = 1.0;
        }
        return;
    }
    controller.view.alpha = 0.0;
    controller.view.hidden = YES;
    C9VolumeDidChange(NO);
}

#pragma mark - Dynamic Island ringer indicator

// iOS 17 shows the Ring/Silent state in the Dynamic Island (or at the top).
// The classes behind it have changed names between versions, so they are
// found at run time: every SpringBoard class with "Ringer" in its name. Their
// methods that present something (activate..., present..., show...) are
// skipped while the iOS 9 HUD replaces them, and their views stay hidden. What
// was found is written to Documents/classic9-ringer-hooks.txt.
static NSMutableArray<NSString *> *ringerHookLog;

static BOOL C9SimpleArguments(Method method) {
    unsigned int count = method_getNumberOfArguments(method);
    if (count > 6) return NO;
    for (unsigned int i = 2; i < count; i++) {
        char type[16] = {0};
        method_getArgumentType(method, i, type, sizeof(type));
        if (!strchr("@qQiIlLBcCsSfd#:", type[0])) return NO;
    }
    char ret[16] = {0};
    method_getReturnType(method, ret, sizeof(ret));
    return ret[0] == 'v';
}

static void C9SkipWhenHidingRinger(Class cls, SEL selector) {
    __block IMP original = NULL;
    id block = ^(id me, long a, long b, long c, long d) {
        if (hideIslandRinger) return;
        ((void (*)(id, SEL, long, long, long, long))original)(me, selector, a, b, c, d);
    };
    MSHookMessageEx(cls, selector, imp_implementationWithBlock(block), &original);
}

static void C9HideWhenHidingRinger(Class cls, SEL selector) {
    __block IMP original = NULL;
    id block = ^(id me, long a) {
        ((void (*)(id, SEL, long))original)(me, selector, a);
        if (!hideIslandRinger) return;
        UIView *view = [me isKindOfClass:[UIViewController class]] ? [(UIViewController *)me viewIfLoaded] : (UIView *)me;
        view.alpha = 0.0;
    };
    MSHookMessageEx(cls, selector, imp_implementationWithBlock(block), &original);
}

static void C9FindRingerIndicator(void) {
    ringerHookLog = [NSMutableArray array];
    unsigned int count = 0;
    Class *classes = objc_copyClassList(&count);
    for (unsigned int i = 0; i < count; i++) {
        const char *name = class_getName(classes[i]);
        if (!strstr(name, "Ringer") || strstr(name, "C9")) continue;
        Class cls = classes[i];
        BOOL isController = [cls isSubclassOfClass:[UIViewController class]];
        BOOL isView = [cls isSubclassOfClass:[UIView class]];
        unsigned int methodCount = 0;
        Method *methods = class_copyMethodList(cls, &methodCount);
        for (unsigned int m = 0; m < methodCount; m++) {
            SEL selector = method_getName(methods[m]);
            const char *sel = sel_getName(selector);
            const char *bare = sel[0] == '_' ? sel + 1 : sel;
            BOOL presents = strncmp(bare, "activate", 8) == 0 || strncmp(bare, "present", 7) == 0 || strncmp(bare, "show", 4) == 0;
            if (presents && C9SimpleArguments(methods[m])) {
                C9SkipWhenHidingRinger(cls, selector);
                [ringerHookLog addObject:[NSString stringWithFormat:@"skip  -[%s %s]", name, sel]];
            } else if ((isController && strcmp(sel, "viewWillAppear:") == 0) || (isView && strcmp(sel, "didMoveToWindow") == 0)) {
                C9HideWhenHidingRinger(cls, selector);
                [ringerHookLog addObject:[NSString stringWithFormat:@"hide  -[%s %s]", name, sel]];
            }
        }
        free(methods);
    }
    free(classes);
    NSString *text = [NSString stringWithFormat:@"classic9 ringer indicator hooks (iOS %@)\n%@\n",
                      UIDevice.currentDevice.systemVersion, [ringerHookLog componentsJoinedByString:@"\n"]];
    [text writeToFile:@"/var/mobile/Documents/classic9-ringer-hooks.txt" atomically:YES encoding:NSUTF8StringEncoding error:nil];
}

%group C9Volume

// SpringBoard's own volume handling; called for every button press.
%hook SBVolumeControl
- (void)increaseVolume {
    %orig;
    C9VolumeDidChange(YES);
}
- (void)decreaseVolume {
    %orig;
    C9VolumeDidChange(YES);
}
- (void)_effectiveVolumeChanged:(NSNotification *)note {
    %orig;
    C9VolumeDidChange(NO);
}
%end

// The physical volume buttons.
%hook SBVolumeHardwareButton
- (void)volumeIncreasePress:(id)event {
    %orig;
    C9VolumeDidChange(YES);
}
- (void)volumeDecreasePress:(id)event {
    %orig;
    C9VolumeDidChange(YES);
}
%end

// The Ring/Silent switch: the stock indicator (at the top, or in the Dynamic
// Island) is not shown; the iOS 9 HUD appears in the middle instead. The new
// state is read from the public "ringerstate" notification.

%hook SBElasticVolumeViewController
- (void)viewWillLayoutSubviews {
    %orig;
    C9HideStockHUD(self);
}
%end

%hook SBElasticHUDViewController
- (void)viewWillLayoutSubviews {
    %orig;
    C9HideStockHUD(self);
}
%end

%hook SBVolumeHUDViewController
- (void)viewWillLayoutSubviews {
    %orig;
    C9HideStockHUD(self);
}
%end

%end

%ctor {
    if (!C9IsSpringBoard()) return;
    C9VolumeReadSettings();
    %init(C9Volume);
    C9FindRingerIndicator();

    NSString *notification = @"AVSystemController_SystemVolumeDidChangeNotification";
    dispatch_async(dispatch_get_main_queue(), ^{
        AVSystemController *controller = [NSClassFromString(@"AVSystemController") respondsToSelector:@selector(sharedAVSystemController)]
            ? [NSClassFromString(@"AVSystemController") sharedAVSystemController] : nil;
        if ([controller respondsToSelector:@selector(setAttribute:forKey:error:)]) {
            [controller setAttribute:@[notification] forKey:@"AVSystemController_SubscribeToNotificationsAttribute" error:nil];
        }
    });
    [[NSNotificationCenter defaultCenter] addObserverForName:notification object:nil queue:nil usingBlock:^(NSNotification *note) {
        C9VolumeChanged(note);
    }];
    int ringerToken = 0;
    notify_register_dispatch("com.apple.springboard.ringerstate", &ringerToken, dispatch_get_main_queue(), ^(int token) {
        if (!ringerSwitchHUD) return;
        uint64_t state = 1;
        notify_get_state(token, &state);
        C9ShowRingerSwitch(state == 0);
    });
    [[NSNotificationCenter defaultCenter] addObserverForName:C9SettingsDidChangeNotification object:nil queue:[NSOperationQueue mainQueue] usingBlock:^(NSNotification *note) {
        C9VolumeReadSettings();
    }];
}
