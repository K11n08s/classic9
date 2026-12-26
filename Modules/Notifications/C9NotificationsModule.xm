// Notifications module: iOS 9 look for lock screen and Notification Center items.
//   - no frosted platter and no shadow behind each notification
//   - a hairline separator under each notification
//   - square banners
//   - optional blur behind the list
//   - optional: never group notifications into stacks
// Also provides test notifications and a layout dump for development.

#import "C9Core.h"
#import <objc/runtime.h>
#import <dlfcn.h>
#import <notify.h>
#import <AudioToolbox/AudioServices.h>

static BOOL bannersSquare;
static BOOL separatorsEnabled;
static CGFloat separatorOpacity;
static BOOL blurEnabled;

static __weak CSCoverSheetViewController *coverSheet;
static UIVisualEffectView *listBlur;

static const void *kSeparatorKey = &kSeparatorKey;

static void C9NotificationsReadSettings(void) {
    bannersSquare = C9SettingBool(@"bannersEnabled", YES);
    separatorsEnabled = C9SettingBool(@"separatorsEnabled", YES);
    separatorOpacity = C9SettingDouble(@"separatorAlpha", 0.45);
    blurEnabled = C9SettingBool(@"notificationBlur", NO);
}

#pragma mark - Styling

// The frosted platter is drawn by material views; content stays untouched.
static void C9ClearPlatter(UIView *view, NSInteger depth) {
    if (depth > 4) return;
    for (UIView *subview in view.subviews) {
        NSString *name = NSStringFromClass([subview class]);
        if ([name containsString:@"MaterialView"] || [name containsString:@"ShadowView"]) {
            subview.alpha = 0.0;
        } else {
            C9ClearPlatter(subview, depth + 1);
        }
    }
}

static UIView *C9SeparatorFor(UIView *view) {
    UIView *line = objc_getAssociatedObject(view, kSeparatorKey);
    if (!line) {
        line = [[UIView alloc] init];
        line.userInteractionEnabled = NO;
        objc_setAssociatedObject(view, kSeparatorKey, line, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    return line;
}

static void C9StyleNotificationView(UIView *view) {
    if (C9NotificationViewIsBanner(view)) {
        if (bannersSquare && [view respondsToSelector:@selector(backgroundView)]) {
            UIView *platter = [(NCNotificationShortLookView *)view backgroundView];
            platter.layer.cornerRadius = 0.0;
            platter.layer.cornerCurve = kCACornerCurveCircular;
        }
        [objc_getAssociatedObject(view, kSeparatorKey) removeFromSuperview];
        return;
    }

    C9ClearPlatter(view, 0);
    view.layer.shadowOpacity = 0.0;

    // Cards peeking out behind the top card of a stack are narrower; iOS 9 had
    // no stacks, so those get no separator.
    CGFloat width = [view convertRect:view.bounds toView:nil].size.width;
    CGFloat screenWidth = view.window ? view.window.bounds.size.width : UIScreen.mainScreen.bounds.size.width;
    BOOL behindInStack = width < screenWidth * 0.88;

    UIView *line = C9SeparatorFor(view);
    if (!separatorsEnabled || behindInStack) {
        [line removeFromSuperview];
        return;
    }
    CGFloat thickness = 1.0 / UIScreen.mainScreen.scale;
    line.backgroundColor = [UIColor colorWithWhite:1.0 alpha:separatorOpacity];
    line.frame = CGRectMake(0, view.bounds.size.height - thickness, view.bounds.size.width, thickness);
    if (line.superview != view) [view addSubview:line];
    [view bringSubviewToFront:line];
}

static void C9UpdateListBlur(void) {
    CSCoverSheetViewController *controller = coverSheet;
    if (!controller.isViewLoaded) return;
    if (!listBlur) {
        listBlur = [[UIVisualEffectView alloc] initWithEffect:nil];
        listBlur.userInteractionEnabled = NO;
        listBlur.alpha = 0.0;
    }
    BOOL dark = controller.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark;
    listBlur.effect = [UIBlurEffect effectWithStyle:dark ? UIBlurEffectStyleDark : UIBlurEffectStyleLight];
    listBlur.frame = controller.view.bounds;
    if (listBlur.superview != controller.view) [controller.view insertSubview:listBlur atIndex:0];

    CGFloat target = (blurEnabled && C9NotificationsAreVisible()) ? 1.0 : 0.0;
    if (listBlur.alpha != target) {
        [UIView animateWithDuration:0.2 animations:^{ listBlur.alpha = target; }];
    }
}

%group C9Notifications

%hook NCNotificationShortLookView
- (void)layoutSubviews {
    %orig;
    C9StyleNotificationView(self);
}
%end

%hook NCNotificationListCellActionButton
- (void)_configureBackgroundViewIfNecessary {
    %orig;
    if ([self respondsToSelector:@selector(backgroundView)]) self.backgroundView.alpha = 0.0;
}
%end

%hook CSCoverSheetViewController
- (void)viewDidLayoutSubviews {
    %orig;
    coverSheet = self;
    C9UpdateListBlur();
}
%end

%end

%group C9NoStacks

%hook NCNotificationGroupList
- (BOOL)isGrouped {
    return NO;
}
- (void)setGrouped:(BOOL)grouped {
    %orig(NO);
}
%end

%hook NCToggleControlPair
- (void)layoutSubviews {
    %orig;
    self.hidden = YES;
}
%end

%hook NCNotificationListCoalescingHeaderCell
- (void)layoutSubviews {
    %orig;
    self.hidden = YES;
}
%end

%hook NCNotificationListCoalescingControlsCell
- (void)layoutSubviews {
    %orig;
    self.hidden = YES;
}
%end

%end

#pragma mark - Test notifications

static __weak BBServer *bulletinServer;

// iOS 17 fills the lock screen list from the bottom. iOS 9 started it right
// under the clock.
%group C9NotificationsTop
%hook NCNotificationListView
- (BOOL)layoutFromBottom {
    return NO;
}
- (void)setLayoutFromBottom:(BOOL)fromBottom {
    %orig(NO);
}
- (BOOL)_isLayoutFromBottomUp {
    return NO;
}
%end
%end

%group C9BulletinCapture
%hook BBServer
- (id)initWithQueue:(id)queue {
    id server = %orig;
    bulletinServer = server;
    return server;
}
- (id)initWithQueue:(id)queue dataProviderManager:(id)a2 syncService:(id)a3 dismissalSyncCache:(id)a4 observerListener:(id)a5 utilitiesListener:(id)a6 conduitListener:(id)a7 systemStateListener:(id)a8 settingsListener:(id)a9 {
    id server = %orig;
    bulletinServer = server;
    return server;
}
%end
%end

static dispatch_queue_t C9BulletinQueue(void) {
    static dispatch_queue_t queue;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        void *symbol = dlsym(RTLD_DEFAULT, "__BBServerQueue");
        if (symbol) queue = *(__unsafe_unretained dispatch_queue_t *)symbol;
    });
    return queue;
}

static void C9SendTestBulletin(NSString *app, NSString *text, BOOL banner) {
    BBServer *server = bulletinServer;
    dispatch_queue_t queue = C9BulletinQueue();
    Class bulletinClass = %c(BBBulletin);
    if (!server || !queue || !bulletinClass) return;

    BBBulletin *bulletin = [[bulletinClass alloc] init];
    NSDate *now = [NSDate date];
    NSString *identifier = [[NSUUID UUID] UUIDString];
    bulletin.title = @"classic9";
    bulletin.message = text;
    bulletin.sectionID = app;
    bulletin.bulletinID = identifier;
    bulletin.recordID = identifier;
    bulletin.publisherBulletinID = identifier;
    bulletin.date = now;
    bulletin.publicationDate = now;
    bulletin.lastInterruptDate = now;
    bulletin.clearable = YES;
    bulletin.showsMessagePreview = YES;
    if ([%c(BBAction) respondsToSelector:@selector(actionWithLaunchBundleID:callblock:)]) {
        bulletin.defaultAction = [%c(BBAction) actionWithLaunchBundleID:app callblock:nil];
    }

    unsigned long long destinations = banner ? 15 : 4;
    dispatch_async(queue, ^{
        if (!banner && [server respondsToSelector:@selector(publishBulletin:destinations:alwaysToLockScreen:)]) {
            [server publishBulletin:bulletin destinations:destinations alwaysToLockScreen:YES];
        } else if ([server respondsToSelector:@selector(publishBulletin:destinations:)]) {
            [server publishBulletin:bulletin destinations:destinations];
        }
    });
}

static void C9TestListCallback(CFNotificationCenterRef center, void *observer, CFStringRef name, const void *object, CFDictionaryRef userInfo) {
    dispatch_async(dispatch_get_main_queue(), ^{
        SBLockScreenManager *manager = [%c(SBLockScreenManager) sharedInstance];
        if ([manager respondsToSelector:@selector(lockUIFromSource:withOptions:)]) [manager lockUIFromSource:1 withOptions:nil];
        C9SendTestBulletin(@"com.apple.mobilephone", @"Missed call", NO);
        C9SendTestBulletin(@"com.apple.MobileSMS", @"Hello from the lock screen.", NO);
        C9SendTestBulletin(@"com.apple.MobileSMS", @"A second message in the same app.", NO);
        C9SendTestBulletin(@"com.apple.AppStore", @"Notifications look like iOS 9 now.", NO);
    });
}

static void C9TestBannerCallback(CFNotificationCenterRef center, void *observer, CFStringRef name, const void *object, CFDictionaryRef userInfo) {
    dispatch_async(dispatch_get_main_queue(), ^{
        C9SendTestBulletin(@"com.apple.MobileSMS", @"This is a banner.", YES);
    });
}

#pragma mark - Layout dump

// Writes the notification view tree and related selectors to a text file so the
// iOS 9 layout can be matched to the exact iOS build on the device.

static NSString *const kDumpPath = @"/var/mobile/Documents/classic9-layout.txt";
static BOOL dumpArmed = NO;

static void C9DumpTree(UIView *view, NSInteger depth, NSInteger maxDepth, NSMutableString *out) {
    if (!view || depth > maxDepth) return;
    NSMutableString *line = [NSMutableString string];
    for (NSInteger i = 0; i < depth; i++) [line appendString:@"  "];
    CGRect f = view.frame;
    [line appendFormat:@"%@ (%.0f,%.0f,%.0f,%.0f)", NSStringFromClass([view class]), f.origin.x, f.origin.y, f.size.width, f.size.height];
    if (view.hidden) [line appendString:@" hidden"];
    if (view.alpha < 0.99) [line appendFormat:@" alpha=%.2f", view.alpha];
    if (view.clipsToBounds) [line appendString:@" clips"];
    if ([view isKindOfClass:[UILabel class]]) {
        UILabel *label = (UILabel *)view;
        [line appendFormat:@" text=\"%@\" font=%@/%.1f", label.text ?: @"", label.font.fontName, label.font.pointSize];
    } else if ([view isKindOfClass:[UIImageView class]]) {
        CGSize size = ((UIImageView *)view).image.size;
        [line appendFormat:@" image=%.0fx%.0f", size.width, size.height];
    }
    UIViewController *controller = C9OwningController(view);
    if (controller.view == view) [line appendFormat:@" <%@>", NSStringFromClass([controller class])];
    [out appendFormat:@"%@\n", line];
    for (UIView *subview in view.subviews) C9DumpTree(subview, depth + 1, maxDepth, out);
}

static void C9DumpSelectors(NSString *className, NSMutableString *out) {
    Class cls = NSClassFromString(className);
    if (!cls) {
        [out appendFormat:@"\n## %@ (not present)\n", className];
        return;
    }
    [out appendFormat:@"\n## %@ : %@\n", className, NSStringFromClass(class_getSuperclass(cls))];
    NSArray *words = @[@"nset", @"ottom", @"op", @"ayout", @"roup", @"ount", @"osition", @"ffset", @"ollaps",
                       @"tack", @"isplay", @"eader", @"ate", @"con", @"itle", @"ext", @"abel", @"lign", @"ize"];
    unsigned int count = 0;
    Method *methods = class_copyMethodList(cls, &count);
    NSMutableArray *names = [NSMutableArray array];
    for (unsigned int i = 0; i < count; i++) {
        NSString *name = NSStringFromSelector(method_getName(methods[i]));
        for (NSString *word in words) {
            if ([name containsString:word]) { [names addObject:name]; break; }
        }
    }
    free(methods);
    [names sortUsingSelector:@selector(compare:)];
    [out appendFormat:@"%@\n", [names componentsJoinedByString:@"\n"]];
}

static void C9WriteDump(void) {
    NSMutableString *out = [NSMutableString string];
    [out appendFormat:@"classic9 layout dump\niOS %@\n%@\n\n", UIDevice.currentDevice.systemVersion, [NSDate date]];

    NSArray<UIView *> *views = C9TrackedNotificationViews();
    UIView *first = nil;
    for (UIView *view in views) if (view.window) { first = view; break; }

    if (first) {
        [out appendString:@"# Ancestors of the first notification\n"];
        for (UIView *view = first; view; view = view.superview) {
            CGRect f = view.frame;
            UIViewController *controller = C9OwningController(view);
            [out appendFormat:@"%@ (%.0f,%.0f,%.0f,%.0f)%@ vc=%@\n", NSStringFromClass([view class]), f.origin.x, f.origin.y,
                f.size.width, f.size.height, view.hidden ? @" hidden" : @"", controller ? NSStringFromClass([controller class]) : @"-"];
        }
        NSInteger index = 0;
        for (UIView *view in views) {
            if (index++ >= 3) break;
            [out appendFormat:@"\n# Notification %ld (window: %@)\n", (long)index, view.window ? @"yes" : @"no"];
            C9DumpTree(view, 0, 10, out);
        }
        UIView *container = first;
        for (NSInteger i = 0; i < 4 && container.superview; i++) container = container.superview;
        [out appendString:@"\n# List container\n"];
        C9DumpTree(container, 0, 5, out);
    } else {
        [out appendString:@"No notification views found. Show some notifications on the lock screen and try again.\n"];
    }

    UIView *clockTime = nil, *clockDate = nil;
    C9FindLockScreenClock(coverSheet.view.window ?: coverSheet.view, &clockTime, &clockDate);
    [out appendString:@"\n# Clock\n"];
    for (UIView *view in @[clockTime ?: [NSNull null], clockDate ?: [NSNull null]]) {
        if ([view isKindOfClass:[NSNull class]]) { [out appendString:@"(not found)\n"]; continue; }
        for (UIView *current = view; current; current = current.superview) {
            CGRect f = current.frame;
            [out appendFormat:@"%@ (%.0f,%.0f,%.0f,%.0f)  <- ", NSStringFromClass([current class]), f.origin.x, f.origin.y, f.size.width, f.size.height];
        }
        [out appendString:@"\n"];
        C9DumpTree(view, 0, 3, out);
    }

    [out appendString:@"\n# Cover sheet\n"];
    C9DumpTree(coverSheet.view, 0, 4, out);

    for (NSString *name in @[@"NCNotificationShortLookView", @"NCNotificationSeamlessContentView", @"NCNotificationListView",
                             @"NCNotificationListCell", @"NCNotificationGroupList", @"NCNotificationStructuredListViewController",
                             @"NCNotificationStructuredSectionList", @"NCNotificationMasterList", @"NCNotificationListCountIndicatorView",
                             @"CSCombinedListViewController", @"NCNotificationListSectionHeaderView"]) {
        C9DumpSelectors(name, out);
    }
    [out writeToFile:kDumpPath atomically:YES encoding:NSUTF8StringEncoding error:nil];
}

static BOOL C9ScreenIsOn(void) {
    static int token = 0;
    if (token == 0 && notify_register_check("com.apple.iokit.hid.displayStatus", &token) != NOTIFY_STATUS_OK) return YES;
    uint64_t state = 1;
    notify_get_state(token, &state);
    return state != 0;
}

static void C9DumpArmCallback(CFNotificationCenterRef center, void *observer, CFStringRef name, const void *object, CFDictionaryRef userInfo) {
    dumpArmed = YES;
}

static void C9DisplayCallback(CFNotificationCenterRef center, void *observer, CFStringRef name, const void *object, CFDictionaryRef userInfo) {
    if (!dumpArmed || !C9ScreenIsOn()) return;
    dumpArmed = NO;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(3 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        C9WriteDump();
        AudioServicesPlaySystemSound(1520);
    });
}

%ctor {
    if (!C9IsSpringBoard() || !C9TweakEnabled() || !C9SettingBool(@"notificationsEnabled", YES)) return;
    C9NotificationsReadSettings();
    C9StartNotificationTracker();
    %init(C9Notifications);
    %init(C9BulletinCapture);
    if (C9SettingBool(@"groupingDisabled", NO)) %init(C9NoStacks);
    if (C9SettingBool(@"notificationsAtTop", YES)) %init(C9NotificationsTop);

    NSNotificationCenter *center = [NSNotificationCenter defaultCenter];
    [center addObserverForName:C9SettingsDidChangeNotification object:nil queue:[NSOperationQueue mainQueue] usingBlock:^(NSNotification *note) {
        C9NotificationsReadSettings();
        for (UIView *view in C9TrackedNotificationViews()) [view setNeedsLayout];
        C9UpdateListBlur();
    }];
    [center addObserverForName:C9NotificationVisibilityDidChangeNotification object:nil queue:[NSOperationQueue mainQueue] usingBlock:^(NSNotification *note) {
        C9UpdateListBlur();
    }];

    CFNotificationCenterRef darwin = CFNotificationCenterGetDarwinNotifyCenter();
    CFNotificationCenterAddObserver(darwin, NULL, C9TestListCallback, CFSTR(C9_NOTIFY_TEST_LIST), NULL, CFNotificationSuspensionBehaviorDeliverImmediately);
    CFNotificationCenterAddObserver(darwin, NULL, C9TestBannerCallback, CFSTR(C9_NOTIFY_TEST_BANNER), NULL, CFNotificationSuspensionBehaviorDeliverImmediately);
    CFNotificationCenterAddObserver(darwin, NULL, C9DumpArmCallback, CFSTR(C9_NOTIFY_DEBUG_ARM), NULL, CFNotificationSuspensionBehaviorDeliverImmediately);
    CFNotificationCenterAddObserver(darwin, NULL, C9DisplayCallback, CFSTR("com.apple.iokit.hid.displayStatus"), NULL, CFNotificationSuspensionBehaviorDeliverImmediately);
}
