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
#import <rootless.h>
#import "C9ClassicIcons.h"

static const NSInteger kSegments = 16;
static const CGFloat kHUDSize = 155.0;
static const NSTimeInterval kVisibleTime = 1.5;
static const NSTimeInterval kFadeTime = 1.0;
static const NSTimeInterval kSegmentFadeTime = 0.75;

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
- (BOOL)getVolume:(float *)volume forCategory:(NSString *)category;
@end

@interface SBVolumeControl : NSObject
@end

@interface SBVolumeHardwareButton : NSObject
@end


#pragma mark - Icons

// Images are PNGs named speaker, mute, ringer and ringer-silence, black on
// transparent. They are taken from
//   /var/mobile/Library/classic9/Volume/                              (your own)
//   /var/jb/Library/Application Support/classic9/iOS9/Volume/  (from the package)
// in that order. Without an image the icon is drawn in code. Looked up again
// after every settings change.
static NSMutableDictionary<NSString *, UIImage *> *iconCache;

static UIImage *C9HUDIcon(NSString *name) {
    if (!iconCache) iconCache = [NSMutableDictionary dictionary];
    UIImage *icon = iconCache[name];
    if (icon) return icon;
    BOOL bell = [name hasPrefix:@"ringer"];
    NSArray<NSString *> *folders = @[@"/var/mobile/Library/classic9/Volume",
                                     ROOT_PATH_NS(@"/Library/Application Support/classic9/iOS9/Volume")];
    for (NSString *folder in folders) {
        NSData *data = [NSData dataWithContentsOfFile:[NSString stringWithFormat:@"%@/%@.png", folder, name]];
        UIImage *file = data ? [UIImage imageWithData:data] : nil;
        CGImageRef image = file.CGImage;
        if (!image) continue;
        // Whatever its resolution, the image is shown at the size of the original.
        CGFloat scale = CGImageGetWidth(image) / (bell ? 69.0 : 77.0);
        if (CGImageGetHeight(image) / scale > 90.0) continue;
        icon = [[UIImage imageWithCGImage:image scale:scale orientation:UIImageOrientationUp] imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
        break;
    }
    if (!icon) icon = bell ? C9HUDBellIcon([name isEqualToString:@"ringer-silence"]) : C9HUDSpeakerIcon([name isEqualToString:@"mute"]);
    iconCache[name] = icon;
    return icon;
}

#pragma mark - HUD

@interface C9VolumeHUDView : UIView
- (void)showVolume:(float)volume ringer:(BOOL)ringer;
// ringerVolume below zero: not known, so no bar.
- (void)showRingerSwitch:(BOOL)silent ringerVolume:(float)ringerVolume;
// Shown at once, as on iOS 9.
- (void)appear;
// Animates everything away, then calls the block.
- (void)fadeWithCompletion:(void (^)(void))completion;
@end

static UIColor *C9HUDInk(void) {
    return [UIColor colorWithRed:0.07 green:0.09 blue:0.16 alpha:1.0];
}

static void C9StopAnimations(UIView *view) {
    [view.layer removeAllAnimations];
    for (UIView *subview in view.subviews) C9StopAnimations(subview);
}

// Without group opacity every layer fades on its own, so the blur keeps seeing
// the screen behind it. As a group it would be cut off from it while fading.
static void C9FadeLayersSeparately(UIView *view) {
    view.layer.allowsGroupOpacity = NO;
    for (UIView *subview in view.subviews) C9FadeLayersSeparately(subview);
}

// Sizes, positions and timing are those of the iOS 9.3.5 HUD: a 155 pt light
// blur with 9 pt corners, a bold 16 pt title, the icon 3 pt below the middle, a
// 129 x 7 pt track holding 16 white cells of 7 x 5 pt, and a 14 pt second line.
@implementation C9VolumeHUDView {
    UIVisualEffectView *_background;
    UIView *_content;
    UILabel *_title;
    UILabel *_subtitle;
    UIImageView *_icon;
    UIView *_track;
    UIView *_segmentHolder;
    NSArray<UIView *> *_segments;
}

- (UILabel *)addLabelWithFont:(UIFont *)font {
    UILabel *label = [[UILabel alloc] init];
    label.font = font;
    label.textAlignment = NSTextAlignmentCenter;
    label.textColor = C9HUDInk();
    label.adjustsFontSizeToFitWidth = YES;
    label.minimumScaleFactor = 0.6;
    [_content addSubview:label];
    return label;
}

- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.userInteractionEnabled = NO;

        // The plain light blur lets the colors behind it through, as iOS 9 did.
        // The corners are cut on the effect view itself.
        _background = [[UIVisualEffectView alloc] initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleLight]];
        _background.layer.cornerRadius = 9.0;
        _background.clipsToBounds = YES;
        [self addSubview:_background];

        _content = [[UIView alloc] init];
        [_background.contentView addSubview:_content];

        _title = [self addLabelWithFont:[UIFont systemFontOfSize:16.0 weight:UIFontWeightSemibold]];
        _subtitle = [self addLabelWithFont:[UIFont systemFontOfSize:14.0]];

        _icon = [[UIImageView alloc] init];
        _icon.tintColor = C9HUDInk();
        [_content addSubview:_icon];

        _track = [[UIView alloc] init];
        _track.backgroundColor = C9HUDInk();
        [_content addSubview:_track];

        _segmentHolder = [[UIView alloc] init];
        [_content addSubview:_segmentHolder];
        NSMutableArray *segments = [NSMutableArray array];
        for (NSInteger i = 0; i < kSegments; i++) {
            UIView *segment = [[UIView alloc] init];
            segment.backgroundColor = [UIColor whiteColor];
            [_segmentHolder addSubview:segment];
            [segments addObject:segment];
        }
        _segments = segments;
    }
    return self;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    _background.frame = self.bounds;
    _content.frame = self.bounds;
    _title.frame = CGRectMake(8, 10, kHUDSize - 16, 19);
    _subtitle.frame = CGRectMake(8, 126, kHUDSize - 16, 17);
    CGFloat scale = UIScreen.mainScreen.scale;
    _track.frame = CGRectMake(13, 148.0 - round(15.5 * scale) / scale, 129, 7);
    _segmentHolder.frame = _track.frame;
    for (NSInteger i = 0; i < kSegments; i++) _segments[i].frame = CGRectMake(1 + i * 8, 1, 7, 5);
}

- (void)setTitle:(NSString *)title subtitle:(NSString *)subtitle icon:(NSString *)icon {
    _title.hidden = !showTitle;
    _title.text = title;
    _subtitle.hidden = !showTitle || !subtitle;
    _subtitle.text = subtitle;
    UIImage *image = C9HUDIcon(icon);
    CGSize size = image.size;
    _icon.image = image;
    _icon.frame = CGRectMake(floor((kHUDSize - size.width) / 2.0), round((kHUDSize - size.height) / 2.0) + 3.0, size.width, size.height);
}

// Below zero: no bar.
- (void)setProgress:(float)progress {
    _track.hidden = progress < 0.0f;
    _segmentHolder.hidden = _track.hidden;
    NSInteger filled = [self filledSegments:progress];
    for (NSInteger i = 0; i < kSegments; i++) _segments[i].hidden = i >= filled;
}

// Only full steps count. The small extra covers rounding in the volume value.
- (NSInteger)filledSegments:(float)volume {
    return (NSInteger)floorf(volume * kSegments + 0.05f);
}

- (void)showVolume:(float)volume ringer:(BOOL)ringer {
    // iOS 9 crossed the speaker out below the first step, but never the bell.
    NSString *icon = ringer ? @"ringer" : ([self filledSegments:volume] < 1 ? @"mute" : @"speaker");
    [self setTitle:ringer ? ringerTitle : volumeTitle subtitle:nil icon:icon];
    [self setProgress:volume];
}

// The Ring/Silent switch. Ring shows the ringer volume; Silent shows a second
// line in place of the bar.
- (void)showRingerSwitch:(BOOL)silent ringerVolume:(float)ringerVolume {
    [self setTitle:ringerTitle subtitle:silent ? silentTitle : nil icon:silent ? @"ringer-silence" : @"ringer"];
    [self setProgress:silent ? -1.0f : ringerVolume];
}

- (void)appear {
    if (self.alpha == 1.0 && _segmentHolder.alpha == 1.0) return;
    C9StopAnimations(self);
    [UIView performWithoutAnimation:^{
        self.alpha = 1.0;
        self->_segmentHolder.alpha = 1.0;
    }];
}

// The whole box turns transparent while its blur stays as strong as it was.
// Weakening the blur instead leaves a slowly sharpening patch behind.
- (void)fadeWithCompletion:(void (^)(void))completion {
    C9FadeLayersSeparately(self);
    [UIView animateWithDuration:kFadeTime animations:^{
        self.alpha = 0.0;
    } completion:^(BOOL finished) {
        completion();
    }];
    // The white cells go a little faster than the rest.
    [UIView animateWithDuration:kSegmentFadeTime animations:^{
        self->_segmentHolder.alpha = 0.0;
    }];
}

@end

static UIWindow *hudWindow;
static C9VolumeHUDView *hudView;
static NSUInteger showToken = 0;

// SpringBoard has several scenes (other displays among them); the HUD belongs
// on the main one.
static UIWindowScene *C9MainScene(void) {
    UIWindowScene *best = nil;
    NSInteger bestScore = -1;
    SEL isMain = NSSelectorFromString(@"isMainDisplayWindowScene");
    for (UIScene *scene in [UIApplication sharedApplication].connectedScenes) {
        if (![scene isKindOfClass:[UIWindowScene class]] || scene.activationState == UISceneActivationStateUnattached) continue;
        UIWindowScene *candidate = (UIWindowScene *)scene;
        NSInteger score = 0;
        if (candidate.screen == UIScreen.mainScreen) score += 2;
        if ([candidate respondsToSelector:isMain] && ((BOOL (*)(id, SEL))objc_msgSend)(candidate, isMain)) score += 4;
        if (candidate.activationState == UISceneActivationStateForegroundActive) score += 1;
        if (score > bestScore) {
            best = candidate;
            bestScore = score;
        }
    }
    return best;
}

static CGFloat C9AngleOfOrientation(long long orientation) {
    switch (orientation) {
        case UIInterfaceOrientationLandscapeLeft: return -M_PI_2;
        case UIInterfaceOrientationLandscapeRight: return M_PI_2;
        case UIInterfaceOrientationPortraitUpsideDown: return M_PI;
        default: return 0.0;
    }
}

static long long C9ActiveOrientation(void) {
    UIApplication *app = [UIApplication sharedApplication];
    SEL active = NSSelectorFromString(@"activeInterfaceOrientation");
    if (![app respondsToSelector:active]) return UIInterfaceOrientationPortrait;
    return ((long long (*)(id, SEL))objc_msgSend)(app, active);
}

// How far UIKit has already turned `view` on the physical screen. SpringBoard
// turns the HUD's window along with the app, but its scene does not report that
// orientation, so it is measured instead of asked for.
static CGFloat C9AngleOnScreen(UIView *view) {
    id<UICoordinateSpace> fixed = UIScreen.mainScreen.fixedCoordinateSpace;
    CGPoint a = [view convertPoint:CGPointZero toCoordinateSpace:fixed];
    CGPoint b = [view convertPoint:CGPointMake(100, 0) toCoordinateSpace:fixed];
    return atan2(b.y - a.y, b.x - a.x);
}

// The turn the HUD still needs on top of its window's, from -pi to pi.
static CGFloat C9MissingAngle(void) {
    CGFloat angle = C9AngleOfOrientation(C9ActiveOrientation()) - C9AngleOnScreen(hudView.superview);
    return atan2(sin(angle), cos(angle));
}

static CGFloat placedAngle = 0.0;

static void C9PlaceHUD(void) {
    placedAngle = C9MissingAngle();
    hudView.transform = CGAffineTransformMakeRotation(placedAngle);
}

// Keeps the HUD in the middle (5 pt higher in portrait, as on iOS 9). UIKit lays
// this view out inside its rotation animation, so the HUD turns on the spot
// instead of drifting to an edge.
@interface C9HUDContainerView : UIView
@end

@implementation C9HUDContainerView
- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat raise = self.bounds.size.height > self.bounds.size.width ? 5.0 : 0.0;
    hudView.center = CGPointMake(CGRectGetMidX(self.bounds), CGRectGetMidY(self.bounds) - raise);
}
@end

@interface C9HUDController : UIViewController
@end

@implementation C9HUDController
- (void)loadView {
    self.view = [[C9HUDContainerView alloc] initWithFrame:UIScreen.mainScreen.bounds];
    self.view.userInteractionEnabled = NO;
}
@end

// While the HUD is up, the window and the app do not always turn at the same
// moment. A difference is corrected only once it has lasted, so that the
// system's own rotation is left alone.
static NSTimer *angleTimer;
static NSInteger angleOffTicks = 0;

static void C9CheckAngle(void) {
    CGFloat difference = C9MissingAngle() - placedAngle;
    if (fabs(sin(difference / 2.0)) < 0.01) {
        angleOffTicks = 0;
        return;
    }
    if (++angleOffTicks < 4) return;
    angleOffTicks = 0;
    [UIView animateWithDuration:0.25 animations:^{ C9PlaceHUD(); }];
}

static BOOL C9PrepareHUD(void) {
    UIWindowScene *scene = hudWindow.windowScene;
    if (!scene || scene.activationState == UISceneActivationStateUnattached) {
        scene = C9MainScene();
        if (!scene) return NO;
        if (hudWindow) {
            hudWindow.windowScene = scene;
        } else {
            hudWindow = [[UIWindow alloc] initWithWindowScene:scene];
            hudWindow.windowLevel = 10000.0;
            hudWindow.userInteractionEnabled = NO;
            hudWindow.backgroundColor = [UIColor clearColor];
            hudView = [[C9VolumeHUDView alloc] initWithFrame:CGRectMake(0, 0, kHUDSize, kHUDSize)];
            hudWindow.rootViewController = [[C9HUDController alloc] init];
            [hudWindow.rootViewController.view addSubview:hudView];
        }
    }
    return YES;
}

// Takes the HUD off the screen at once.
static void C9RemoveHUD(void) {
    if (!hudWindow || hudWindow.hidden) return;
    showToken++;
    hudWindow.hidden = YES;
    [angleTimer invalidate];
    angleTimer = nil;
}

static void C9PresentHUD(void) {
    // The token changes first: stopping a fade runs its completion.
    NSUInteger token = ++showToken;
    BOOL wasHidden = hudWindow.hidden;
    if (wasHidden) {
        [UIView performWithoutAnimation:^{
            hudWindow.hidden = NO;
            // Showing the window can turn it, so the angle is measured after.
            [hudWindow layoutIfNeeded];
            C9PlaceHUD();
        }];
        angleOffTicks = 0;
        // Once more when SpringBoard is done with the window.
        dispatch_async(dispatch_get_main_queue(), ^{
            if (!hudWindow.hidden) [UIView performWithoutAnimation:^{ C9PlaceHUD(); }];
        });
    }
    [hudView appear];
    if (!angleTimer) {
        angleTimer = [NSTimer timerWithTimeInterval:0.1 repeats:YES block:^(NSTimer *timer) { C9CheckAngle(); }];
        [[NSRunLoop mainRunLoop] addTimer:angleTimer forMode:NSRunLoopCommonModes];
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(kVisibleTime * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (token != showToken) return;
        [hudView fadeWithCompletion:^{
            if (token == showToken) C9RemoveHUD();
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
    float ringerVolume = -1.0f;
    AVSystemController *controller = [NSClassFromString(@"AVSystemController") respondsToSelector:@selector(sharedAVSystemController)]
        ? [NSClassFromString(@"AVSystemController") sharedAVSystemController] : nil;
    if ([controller respondsToSelector:@selector(getVolume:forCategory:)] &&
        ![controller getVolume:&ringerVolume forCategory:@"Ringtone"]) ringerVolume = -1.0f;
    [hudView showRingerSwitch:silent ringerVolume:ringerVolume];
    C9PresentHUD();
}

// Volume and category last seen. Opening an app or Siri switches the audio
// category (and with it the volume the buttons control); that is not a change
// made by the user, so it must not show the HUD.
static float lastVolume = -1.0f;
static NSString *lastCategory;
static CFAbsoluteTime lastUserAction = 0;

#pragma mark - Screenshots

// Volume up + side button takes a screenshot; that press is not about volume.
static CFAbsoluteTime quietUntil = 0;

static BOOL C9SideButtonIsDown(void) {
    UIApplication *app = [UIApplication sharedApplication];
    SEL lockButton = NSSelectorFromString(@"lockHardwareButton"), isDown = NSSelectorFromString(@"isButtonDown");
    id button = [app respondsToSelector:lockButton] ? ((id (*)(id, SEL))objc_msgSend)(app, lockButton) : nil;
    return [button respondsToSelector:isDown] && ((BOOL (*)(id, SEL))objc_msgSend)(button, isDown);
}

// Removes the HUD and keeps it away for a moment. Flushed, so that it is gone
// before the screen is captured.
static void C9StayOutOfScreenshot(void) {
    if (!hudOn) return;
    quietUntil = CFAbsoluteTimeGetCurrent() + 1.0;
    if (!hudWindow || hudWindow.hidden) return;
    C9RemoveHUD();
    [CATransaction flush];
}

#pragma mark - Volume changes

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
    if (CFAbsoluteTimeGetCurrent() < quietUntil || C9SideButtonIsDown()) return;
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

// iOS shows the Ring/Silent state in the Dynamic Island (SBRingerAlertElement)
// or as a pill at the top (SBRingerHUDViewController). Both ask SBRingerControl
// to be presented; that request is dropped while the iOS 9 HUD replaces them.
// Nothing else is touched, so the switch in Settings works right away. The hooks
// found are written to Documents/classic9-ringer-hooks.txt.
static void C9DropWhileHidingRinger(const char *className, NSString *name, NSMutableArray<NSString *> *log) {
    Class cls = objc_getClass(className);
    SEL selector = NSSelectorFromString(name);
    Method method = cls ? class_getInstanceMethod(cls, selector) : NULL;
    // Only a method that takes one object or number and returns nothing.
    char ret[8] = {0}, arg[8] = {0};
    if (method) {
        method_getReturnType(method, ret, sizeof(ret));
        method_getArgumentType(method, 2, arg, sizeof(arg));
    }
    BOOL usable = method && method_getNumberOfArguments(method) == 3 && ret[0] == 'v' && arg[0] && strchr("@BcqQ", arg[0]);
    [log addObject:[NSString stringWithFormat:@"%@  -[%s %@]", usable ? @"hooked " : @"missing", className, name]];
    if (!usable) return;
    __block IMP original = NULL;
    id block = ^(id me, long argument) {
        if (hideIslandRinger) return;
        ((void (*)(id, SEL, long))original)(me, selector, argument);
    };
    MSHookMessageEx(cls, selector, imp_implementationWithBlock(block), &original);
}

static void C9HookRingerIndicator(void) {
    NSMutableArray<NSString *> *log = [NSMutableArray array];
    C9DropWhileHidingRinger("SBRingerControl", @"ringerAlertElementWantsToBePresented:", log);
    C9DropWhileHidingRinger("SBRingerControl", @"ringerHUDViewControllerWantsToBePresented:", log);
    C9DropWhileHidingRinger("SBRingerAlertElement", @"presentForMuteChange:", log);
    C9DropWhileHidingRinger("SBRingerHUDViewController", @"presentForMuteChange:", log);
    NSString *text = [NSString stringWithFormat:@"classic9 ringer indicator hooks (iOS %@)\n%@\n",
                      UIDevice.currentDevice.systemVersion, [log componentsJoinedByString:@"\n"]];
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

// The side button right after a volume button starts a screenshot.
%hook SBLockHardwareButton
- (void)buttonDown:(id)recognizer {
    if (CFAbsoluteTimeGetCurrent() - lastUserAction < 0.4) C9StayOutOfScreenshot();
    %orig;
}
%end

// Every screenshot, also one taken with AssistiveTouch.
%hook SBCombinationHardwareButtonActions
- (void)performTakeScreenshotAction {
    C9StayOutOfScreenshot();
    %orig;
}
%end

%hook SpringBoard
- (void)_takeScreenshotWithOptionsCollection:(id)options presentationOptions:(id)presentation {
    C9StayOutOfScreenshot();
    %orig;
}
- (void)takeScreenshot {
    C9StayOutOfScreenshot();
    %orig;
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
    C9HookRingerIndicator();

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
        [iconCache removeAllObjects];
        C9VolumeReadSettings();
    }];
}
