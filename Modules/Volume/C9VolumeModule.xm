// Volume module: the iOS 9 volume HUD.
// iOS 17 shows volume as a slim slider next to the buttons. iOS 9 showed a
// rounded square in the middle of the screen with a title, a speaker (or bell)
// icon and a bar of 16 segments. Volume changes are read from
// AVSystemController; the stock HUD is hidden.

#import "C9Core.h"

static const NSInteger kSegments = 16;
static const CGFloat kHUDSize = 155.0;
static const NSTimeInterval kVisibleTime = 1.5;

static NSString *volumeTitle;
static NSString *ringerTitle;
static BOOL showTitle;

static void C9VolumeReadSettings(void) {
    volumeTitle = C9SettingString(@"volumeTitle", @"Volume");
    ringerTitle = C9SettingString(@"ringerTitle", @"Ringer");
    showTitle = C9SettingBool(@"volumeShowTitle", YES);
}

@interface AVSystemController : NSObject
+ (instancetype)sharedAVSystemController;
- (BOOL)setAttribute:(id)value forKey:(NSString *)key error:(NSError **)error;
- (BOOL)getActiveCategoryVolume:(float *)volume andName:(NSString **)name;
@end

@interface SBVolumeControl : NSObject
@end

#pragma mark - HUD

@interface C9VolumeHUDView : UIView
- (void)showVolume:(float)volume ringer:(BOOL)ringer;
@end

@implementation C9VolumeHUDView {
    UIVisualEffectView *_background;
    UILabel *_title;
    UIImageView *_icon;
    NSArray<UIView *> *_segments;
}

- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.userInteractionEnabled = NO;
        self.layer.cornerRadius = 12.0;
        self.clipsToBounds = YES;

        _background = [[UIVisualEffectView alloc] initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemThickMaterialLight]];
        [self addSubview:_background];

        _title = [[UILabel alloc] init];
        _title.font = [UIFont systemFontOfSize:16 weight:UIFontWeightSemibold];
        _title.textAlignment = NSTextAlignmentCenter;
        _title.textColor = [UIColor colorWithWhite:0.15 alpha:1.0];
        [self addSubview:_title];

        _icon = [[UIImageView alloc] init];
        _icon.contentMode = UIViewContentModeCenter;
        _icon.tintColor = [UIColor colorWithWhite:0.15 alpha:1.0];
        [self addSubview:_icon];

        NSMutableArray *segments = [NSMutableArray array];
        for (NSInteger i = 0; i < kSegments; i++) {
            UIView *segment = [[UIView alloc] init];
            [self addSubview:segment];
            [segments addObject:segment];
        }
        _segments = segments;
    }
    return self;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat width = self.bounds.size.width, height = self.bounds.size.height;
    _background.frame = self.bounds;
    _title.frame = CGRectMake(8, 14, width - 16, 20);
    _icon.frame = CGRectMake(0, showTitle ? 36 : 24, width, 80);

    CGFloat barWidth = width - 32.0;
    CGFloat gap = 1.0;
    CGFloat segmentWidth = (barWidth - gap * (kSegments - 1)) / kSegments;
    CGFloat y = height - 24.0;
    for (NSInteger i = 0; i < kSegments; i++) {
        _segments[i].frame = CGRectMake(16.0 + i * (segmentWidth + gap), y, segmentWidth, 6.0);
    }
}

- (void)showVolume:(float)volume ringer:(BOOL)ringer {
    _title.hidden = !showTitle;
    _title.text = ringer ? ringerTitle : volumeTitle;
    NSString *symbol = ringer ? (volume <= 0.001 ? @"bell.slash.fill" : @"bell.fill")
                              : (volume <= 0.001 ? @"speaker.slash.fill" : @"speaker.wave.3.fill");
    UIImageSymbolConfiguration *config = [UIImageSymbolConfiguration configurationWithPointSize:52 weight:UIImageSymbolWeightRegular];
    _icon.image = [UIImage systemImageNamed:symbol withConfiguration:config];

    NSInteger filled = (NSInteger)lroundf(volume * kSegments);
    for (NSInteger i = 0; i < kSegments; i++) {
        _segments[i].backgroundColor = i < filled ? [UIColor colorWithWhite:0.15 alpha:1.0] : [UIColor colorWithWhite:0.15 alpha:0.18];
    }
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

static void C9ShowHUD(float volume, BOOL ringer) {
    if (!hudWindow) {
        UIWindowScene *scene = C9MainScene();
        if (!scene) return;
        hudWindow = [[UIWindow alloc] initWithWindowScene:scene];
        hudWindow.windowLevel = 10000.0;
        hudWindow.userInteractionEnabled = NO;
        hudWindow.backgroundColor = [UIColor clearColor];
        hudWindow.rootViewController = [[UIViewController alloc] init];
        hudWindow.rootViewController.view.userInteractionEnabled = NO;
        hudView = [[C9VolumeHUDView alloc] initWithFrame:CGRectMake(0, 0, kHUDSize, kHUDSize)];
        [hudWindow.rootViewController.view addSubview:hudView];
    }
    hudWindow.frame = hudWindow.windowScene.coordinateSpace.bounds;
    hudView.center = CGPointMake(CGRectGetMidX(hudWindow.bounds), CGRectGetMidY(hudWindow.bounds));
    [hudView showVolume:volume ringer:ringer];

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

// Reads the volume of whatever the buttons control right now and shows it.
static void C9ShowCurrentVolume(void) {
    AVSystemController *controller = [NSClassFromString(@"AVSystemController") respondsToSelector:@selector(sharedAVSystemController)]
        ? [NSClassFromString(@"AVSystemController") sharedAVSystemController] : nil;
    float volume = 0.0;
    NSString *category = nil;
    if (![controller respondsToSelector:@selector(getActiveCategoryVolume:andName:)] ||
        ![controller getActiveCategoryVolume:&volume andName:&category]) return;
    BOOL ringer = [category isEqualToString:@"Ringtone"];
    C9ShowHUD(volume, ringer);
}

// The same change can arrive from several sources within a few milliseconds.
static CFAbsoluteTime lastShown = 0;

static void C9VolumeDidChange(void) {
    CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
    if (now - lastShown < 0.03) return;
    lastShown = now;
    // Let the new value settle before reading it.
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.03 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        C9ShowCurrentVolume();
    });
}

static void C9VolumeChanged(NSNotification *note) {
    NSDictionary *info = note.userInfo;
    NSString *reason = info[@"AVSystemController_AudioVolumeChangeReasonNotificationParameter"];
    if (reason && ![reason isEqualToString:@"ExplicitVolumeChange"]) return;
    dispatch_async(dispatch_get_main_queue(), ^{ C9VolumeDidChange(); });
}

#pragma mark - Stock HUD

static void C9HideStockHUD(UIViewController *controller) {
    controller.view.alpha = 0.0;
    controller.view.hidden = YES;
    // The stock HUD only lays out when the volume buttons are used.
    C9VolumeDidChange();
}

%group C9Volume

// SpringBoard's own volume handling; called for every button press.
%hook SBVolumeControl
- (void)increaseVolume {
    %orig;
    C9VolumeDidChange();
}
- (void)decreaseVolume {
    %orig;
    C9VolumeDidChange();
}
- (void)_effectiveVolumeChanged:(NSNotification *)note {
    %orig;
    C9VolumeDidChange();
}
%end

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
    if (!C9IsSpringBoard() || !C9TweakEnabled() || !C9SettingBool(@"volumeEnabled", YES)) return;
    C9VolumeReadSettings();
    %init(C9Volume);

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
    [[NSNotificationCenter defaultCenter] addObserverForName:C9SettingsDidChangeNotification object:nil queue:[NSOperationQueue mainQueue] usingBlock:^(NSNotification *note) {
        C9VolumeReadSettings();
    }];
}
