#import "C9Core.h"
#import <objc/message.h>
#import <objc/runtime.h>
#import <AudioToolbox/AudioServices.h>

NSString *const C9PrefsDomain = @"com.classic9.prefs";
NSString *const C9SettingsDidChangeNotification = @"C9SettingsDidChangeNotification";
NSString *const C9NotificationVisibilityDidChangeNotification = @"C9NotificationVisibilityDidChangeNotification";

#pragma mark - Settings

static NSDictionary *settingsCache;
static NSString *settingsSource = @"preferences";

// InCallService is not allowed to read the preferences of the tweak: it got
// none at all. SpringBoard writes a copy where the call screen can read it.
static NSString *const kSharedSettingsFile = @"classic9-call-settings.plist";
#define C9_NOTIFY_SHARED_SETTINGS "com.classic9/callSettings"

static NSString *C9CallTemporaryFolder(void) {
    Class proxyClass = NSClassFromString(@"LSApplicationProxy");
    SEL factory = NSSelectorFromString(@"applicationProxyForIdentifier:");
    if (![proxyClass respondsToSelector:factory]) return nil;
    id proxy = ((id (*)(id, SEL, NSString *))objc_msgSend)(proxyClass, factory, @"com.apple.InCallService");
    NSURL *container = [proxy respondsToSelector:NSSelectorFromString(@"dataContainerURL")] ? [proxy valueForKey:@"dataContainerURL"] : nil;
    return container.path ? [container.path stringByAppendingPathComponent:@"tmp"] : nil;
}

static NSDictionary *C9Settings(void) {
    if (!settingsCache) {
        CFStringRef domain = (__bridge CFStringRef)C9PrefsDomain;
        CFPreferencesAppSynchronize(domain);
        NSArray *keys = CFBridgingRelease(CFPreferencesCopyKeyList(domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost));
        NSDictionary *values = keys.count
            ? CFBridgingRelease(CFPreferencesCopyMultiple((__bridge CFArrayRef)keys, domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost))
            : nil;
        if (!values.count && C9IsInCallService()) {
            settingsSource = @"nowhere, defaults used";
            for (NSString *folder in @[NSTemporaryDirectory(), @"/var/mobile/tmp", @"/var/mobile/Library/classic9"]) {
                values = [NSDictionary dictionaryWithContentsOfFile:[folder stringByAppendingPathComponent:kSharedSettingsFile]];
                if (!values) continue;
                settingsSource = folder;
                break;
            }
        }
        settingsCache = values ?: @{};
    }
    return settingsCache;
}

BOOL C9SettingBool(NSString *key, BOOL fallback) {
    id value = C9Settings()[key];
    return [value respondsToSelector:@selector(boolValue)] ? [value boolValue] : fallback;
}

double C9SettingDouble(NSString *key, double fallback) {
    id value = C9Settings()[key];
    return [value respondsToSelector:@selector(doubleValue)] ? [value doubleValue] : fallback;
}

NSString *C9SettingString(NSString *key, NSString *fallback) {
    id value = C9Settings()[key];
    if ([value isKindOfClass:[NSString class]]) return value;
    if ([value respondsToSelector:@selector(stringValue)]) return [value stringValue];
    return fallback;
}

NSData *C9SettingData(NSString *key) {
    id value = C9Settings()[key];
    return [value isKindOfClass:[NSData class]] ? value : nil;
}

void C9ReloadSettings(void) {
    settingsCache = nil;
    C9Settings();
    [[NSNotificationCenter defaultCenter] postNotificationName:C9SettingsDidChangeNotification object:nil];
}

NSString *C9SettingsSource(void) {
    C9Settings();
    return settingsSource;
}

// Runs in SpringBoard, at its start and after every change.
static void C9ShareSettings(void) {
    static NSDictionary *shared;
    NSDictionary *settings = C9Settings();
    if (!settings.count || [settings isEqualToDictionary:shared]) return;
    shared = settings;
    NSString *own = @"/var/mobile/Library/classic9";
    [[NSFileManager defaultManager] createDirectoryAtPath:own withIntermediateDirectories:YES attributes:nil error:nil];
    NSMutableArray<NSString *> *folders = [NSMutableArray arrayWithObjects:own, @"/var/mobile/tmp", nil];
    NSString *temporary = C9CallTemporaryFolder();
    if (temporary) [folders addObject:temporary];
    for (NSString *folder in folders) [settings writeToFile:[folder stringByAppendingPathComponent:kSharedSettingsFile] atomically:YES];
    CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(), CFSTR(C9_NOTIFY_SHARED_SETTINGS), NULL, NULL, YES);
}

BOOL C9TweakEnabled(void) {
    return C9SettingBool(@"enabled", YES);
}

#pragma mark - Process

BOOL C9IsSpringBoard(void) {
    static BOOL value;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ value = [[NSBundle mainBundle].bundleIdentifier isEqualToString:@"com.apple.springboard"]; });
    return value;
}

BOOL C9IsSpotlight(void) {
    static BOOL value;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ value = [[NSBundle mainBundle].bundleIdentifier isEqualToString:@"com.apple.Spotlight"]; });
    return value;
}

BOOL C9IsInCallService(void) {
    static BOOL value;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ value = [[NSBundle mainBundle].bundleIdentifier isEqualToString:@"com.apple.InCallService"]; });
    return value;
}

#pragma mark - Helpers

UIColor *C9ColorFromHex(NSString *hex, UIColor *fallback) {
    NSString *digits = [[hex ?: @"" stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]]
                        stringByReplacingOccurrencesOfString:@"#" withString:@""];
    unsigned int rgb = 0;
    if (digits.length != 6 || ![[NSScanner scannerWithString:digits] scanHexInt:&rgb]) return fallback;
    return [UIColor colorWithRed:((rgb >> 16) & 0xFF) / 255.0
                           green:((rgb >> 8) & 0xFF) / 255.0
                            blue:(rgb & 0xFF) / 255.0
                           alpha:1.0];
}

id C9ObjectIvar(id object, const char *name) {
    if (!object) return nil;
    Ivar ivar = class_getInstanceVariable(object_getClass(object), name);
    return ivar ? object_getIvar(object, ivar) : nil;
}

BOOL C9UIntegerIvar(id object, const char *name, NSUInteger *outValue) {
    if (!object || !outValue) return NO;
    Ivar ivar = class_getInstanceVariable(object_getClass(object), name);
    if (!ivar) return NO;
    *outValue = *(NSUInteger *)((uint8_t *)(__bridge void *)object + ivar_getOffset(ivar));
    return YES;
}

UIViewController *C9OwningController(UIView *view) {
    return [view respondsToSelector:@selector(_viewControllerForAncestor)] ? [view _viewControllerForAncestor] : nil;
}

BOOL C9ViewIsOnScreen(UIView *view) {
    UIWindow *window = view.window;
    if (!window) return NO;
    CGRect visible = [view convertRect:view.bounds toView:nil];
    CGFloat opacity = 1.0;
    for (UIView *current = view; current && current != window; current = current.superview) {
        if (current.hidden) return NO;
        opacity *= current.alpha;
        if (current != view && (current.clipsToBounds || current.layer.masksToBounds || current.layer.mask)) {
            visible = CGRectIntersection(visible, [current convertRect:current.bounds toView:nil]);
        }
    }
    visible = CGRectIntersection(visible, window.bounds);
    return opacity > 0.05 && !CGRectIsNull(visible) && visible.size.width > 8.0 && visible.size.height > 8.0;
}

BOOL C9IsUILocked(void) {
    Class managerClass = NSClassFromString(@"SBLockScreenManager");
    SBLockScreenManager *manager = [managerClass respondsToSelector:@selector(sharedInstance)] ? [managerClass sharedInstance] : nil;
    return [manager respondsToSelector:@selector(isUILocked)] ? [manager isUILocked] : NO;
}

#pragma mark - Lock screen clock

// iOS 16-17: CSProminentDisplayView > ... > UIView holding CSProminentTimeView
// and CSProminentSubtitleDateView side by side. SBFLockScreenDateView is the
// outer container of both and must not be taken for the date line.
static void C9CollectClockCandidates(UIView *view, NSInteger depth, NSMutableArray<UIView *> *times, NSMutableArray<UIView *> *dates) {
    if (!view || depth > 30) return;
    NSString *name = NSStringFromClass([view class]);
    if ([name hasPrefix:@"CS"] || [name hasPrefix:@"SBF"] || [name hasPrefix:@"SBUI"]) {
        if ([name containsString:@"TimeView"] && ![name containsString:@"Timer"]) [times addObject:view];
        else if ([name containsString:@"SubtitleDate"] || [name containsString:@"DateView"] || [name containsString:@"Subtitle"]) [dates addObject:view];
    }
    for (UIView *subview in view.subviews) C9CollectClockCandidates(subview, depth + 1, times, dates);
}

void C9FindLockScreenClock(UIView *root, UIView **timeView, UIView **dateView) {
    NSMutableArray<UIView *> *times = [NSMutableArray array], *dates = [NSMutableArray array];
    C9CollectClockCandidates(root, 0, times, dates);
    UIView *time = times.firstObject;
    UIView *date = nil;
    for (UIView *candidate in dates) {
        if (time && ([time isDescendantOfView:candidate] || [candidate isDescendantOfView:time])) continue;
        // Prefer the date that shares a parent with the time view.
        if (!date || (time && candidate.superview == time.superview)) date = candidate;
    }
    if (timeView) *timeView = time;
    if (dateView) *dateView = date;
}

#pragma mark - Screen dump

// Ten seconds after "Export Screen Layout" is tapped, every process the tweak
// runs in writes its visible view tree to /var/mobile/Documents. That gives
// time to open the screen in question (lock screen, passcode, a call...).
static const int64_t kScreenDumpDelay = 10;

static void C9DumpScreenTree(UIView *view, NSInteger depth, NSMutableString *out) {
    if (!view || depth > 30) return;
    NSMutableString *line = [NSMutableString string];
    for (NSInteger i = 0; i < depth; i++) [line appendString:@" "];
    CGRect f = view.frame;
    [line appendFormat:@"%@ (%.0f,%.0f,%.0f,%.0f)", NSStringFromClass([view class]), f.origin.x, f.origin.y, f.size.width, f.size.height];
    if (view.hidden) [line appendString:@" hidden"];
    if (view.alpha < 0.99) [line appendFormat:@" alpha=%.2f", view.alpha];
    if (!CGAffineTransformIsIdentity(view.transform)) [line appendString:@" transformed"];
    if ([view isKindOfClass:[UILabel class]]) {
        UILabel *label = (UILabel *)view;
        [line appendFormat:@" text=\"%@\" font=%@/%.1f", label.text ?: @"", label.font.fontName, label.font.pointSize];
    }
    UIViewController *controller = C9OwningController(view);
    if (controller.view == view) [line appendFormat:@" <%@>", NSStringFromClass([controller class])];
    [out appendFormat:@"%@\n", line];
    if (view.hidden) return;
    // For button-sized controls, list the layers that are not views: fills and
    // glyphs are often drawn there.
    if ([view isKindOfClass:[UIControl class]] && view.bounds.size.width >= 50.0 && view.bounds.size.width <= 130.0) {
        NSMutableArray *layers = [NSMutableArray arrayWithObject:view.layer];
        for (UIView *subview in view.subviews) [layers addObject:subview.layer];
        for (CALayer *owner in layers) {
            for (CALayer *sublayer in owner.sublayers) {
                if ([sublayer.delegate isKindOfClass:[UIView class]]) continue;
                CGRect lf = sublayer.frame;
                [out appendFormat:@"%*s  layer %@ (%.0f,%.0f,%.0f,%.0f) contents=%@ bg=%@ filters=%lu comp=%@ opacity=%.2f\n",
                    (int)depth, "", NSStringFromClass([sublayer class]), lf.origin.x, lf.origin.y, lf.size.width, lf.size.height,
                    sublayer.contents ? @"yes" : @"no", sublayer.backgroundColor ? @"yes" : @"no",
                    (unsigned long)sublayer.filters.count, sublayer.compositingFilter ?: @"-", sublayer.opacity];
            }
        }
    }
    for (UIView *subview in view.subviews) C9DumpScreenTree(subview, depth + 1, out);
}

static void C9WriteScreenDump(void) {
    NSString *process = [NSProcessInfo processInfo].processName;
    NSMutableString *out = [NSMutableString string];
    [out appendFormat:@"classic9 screen dump\nprocess %@\niOS %@\n%@\n", process, UIDevice.currentDevice.systemVersion, [NSDate date]];
    for (UIScene *scene in [UIApplication sharedApplication].connectedScenes) {
        if (![scene isKindOfClass:[UIWindowScene class]]) continue;
        for (UIWindow *window in ((UIWindowScene *)scene).windows) {
            if (window.hidden || window.alpha < 0.01) continue;
            [out appendFormat:@"\n=== %@ level=%.0f ===\n", NSStringFromClass([window class]), window.windowLevel];
            C9DumpScreenTree(window, 0, out);
        }
    }
    NSString *path = [NSString stringWithFormat:@"/var/mobile/Documents/classic9-screen-%@.txt", process];
    [out writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:nil];
    if (C9IsSpringBoard()) AudioServicesPlaySystemSound(1520);
}

static void C9ScreenDumpCallback(CFNotificationCenterRef center, void *observer, CFStringRef name, const void *object, CFDictionaryRef userInfo) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, kScreenDumpDelay * (int64_t)NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        C9WriteScreenDump();
    });
}

#pragma mark - Wallpaper snapshot

// The call screen runs in its own process and cannot see the wallpaper. The
// lock screen wallpaper window in SpringBoard keeps a snapshot image of the
// poster (PBUISnapshotReplicaView > UIImageView). A small copy of it is saved
// in the settings, which the call screen can read.
static UIImage *C9ImageInView(UIView *view, NSInteger depth) {
    if (!view || depth > 20) return nil;
    if ([NSStringFromClass([view class]) containsString:@"SnapshotReplica"]) {
        for (UIView *subview in view.subviews) {
            if (![subview isKindOfClass:[UIImageView class]]) continue;
            UIImage *image = ((UIImageView *)subview).image;
            if (image) return image;
            id contents = subview.layer.contents;
            if (contents && CFGetTypeID((__bridge CFTypeRef)contents) == CGImageGetTypeID()) {
                return [UIImage imageWithCGImage:(__bridge CGImageRef)contents];
            }
        }
    }
    for (UIView *subview in view.subviews) {
        UIImage *image = C9ImageInView(subview, depth + 1);
        if (image) return image;
    }
    return nil;
}

static void C9SaveWallpaperSnapshot(void) {
    UIImage *wallpaper = nil;
    for (UIScene *scene in [UIApplication sharedApplication].connectedScenes) {
        if (![scene isKindOfClass:[UIWindowScene class]]) continue;
        for (UIWindow *window in ((UIWindowScene *)scene).windows) {
            if (![NSStringFromClass([window class]) containsString:@"Wallpaper"]) continue;
            wallpaper = C9ImageInView(window, 0);
            if (wallpaper) break;
        }
        if (wallpaper) break;
    }
    if (!wallpaper || wallpaper.size.width <= 0) return;

    CGFloat width = 240.0;
    CGSize size = CGSizeMake(width, round(wallpaper.size.height * width / wallpaper.size.width));
    UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:size];
    UIImage *small = [renderer imageWithActions:^(UIGraphicsImageRendererContext *context) {
        [wallpaper drawInRect:CGRectMake(0, 0, size.width, size.height)];
    }];
    NSData *data = UIImageJPEGRepresentation(small, 0.75);
    if (!data || [data isEqualToData:C9SettingData(@"callWallpaperImage")]) return;

    CFStringRef domain = (__bridge CFStringRef)C9PrefsDomain;
    CFPreferencesSetAppValue(CFSTR("callWallpaperImage"), (__bridge CFDataRef)data, domain);
    CFPreferencesAppSynchronize(domain);
    CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(), CFSTR(C9_NOTIFY_PREFS_CHANGED), NULL, NULL, YES);
}

static void C9DisplayChangedForWallpaper(CFNotificationCenterRef center, void *observer, CFStringRef name, const void *object, CFDictionaryRef userInfo) {
    // Give the wallpaper a moment to be drawn after the screen turns on.
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (C9TweakEnabled() && C9SettingBool(@"callEnabled", YES)) C9SaveWallpaperSnapshot();
    });
}

#pragma mark - Process-wide observers

// Copies the call log and layout from InCallService's temporary folder into
// Documents, where the Files app shows them.
static void C9CopyCallFiles(CFNotificationCenterRef center, void *observer, CFStringRef name, const void *object, CFDictionaryRef userInfo) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        NSMutableArray<NSString *> *folders = [NSMutableArray array];
        NSString *temporary = C9CallTemporaryFolder();
        if (temporary) [folders addObject:temporary];
        [folders addObject:@"/var/mobile/tmp"];
        [folders addObject:@"/tmp"];
        for (NSString *file in @[@"classic9-call-log.txt", @"classic9-call-layout.txt"]) {
            for (NSString *folder in folders) {
                NSString *source = [folder stringByAppendingPathComponent:file];
                NSString *text = [NSString stringWithContentsOfFile:source encoding:NSUTF8StringEncoding error:nil];
                if (!text) continue;
                [text writeToFile:[@"/var/mobile/Documents" stringByAppendingPathComponent:file] atomically:YES encoding:NSUTF8StringEncoding error:nil];
                break;
            }
        }
    });
}

static void C9OpenContactsCallback(CFNotificationCenterRef center, void *observer, CFStringRef name, const void *object, CFDictionaryRef userInfo) {
    dispatch_async(dispatch_get_main_queue(), ^{
        SpringBoard *springBoard = (SpringBoard *)[UIApplication sharedApplication];
        if ([springBoard respondsToSelector:@selector(launchApplicationWithIdentifier:suspended:)]) {
            [springBoard launchApplicationWithIdentifier:@"com.apple.MobileAddressBook" suspended:NO];
        }
    });
}

static void C9SettingsChangedCallback(CFNotificationCenterRef center, void *observer, CFStringRef name, const void *object, CFDictionaryRef userInfo) {
    dispatch_async(dispatch_get_main_queue(), ^{
        C9ReloadSettings();
        if (C9IsSpringBoard()) C9ShareSettings();
    });
}

static void C9RespringCallback(CFNotificationCenterRef center, void *observer, CFStringRef name, const void *object, CFDictionaryRef userInfo) {
    dispatch_async(dispatch_get_main_queue(), ^{
        SpringBoard *springBoard = (SpringBoard *)[UIApplication sharedApplication];
        if ([springBoard respondsToSelector:@selector(_relaunchSpringBoardNow)]) {
            [springBoard _relaunchSpringBoardNow];
        } else {
            exit(0);
        }
    });
}

// Runs once per tweak image and process. Settings reload everywhere; respring
// is only handled in SpringBoard. With several single-module packages each
// image registers, which is harmless.
__attribute__((constructor)) static void C9CoreInit(void) {
    CFNotificationCenterRef darwin = CFNotificationCenterGetDarwinNotifyCenter();
    CFNotificationCenterAddObserver(darwin, NULL, C9SettingsChangedCallback, CFSTR(C9_NOTIFY_PREFS_CHANGED), NULL, CFNotificationSuspensionBehaviorCoalesce);
    CFNotificationCenterAddObserver(darwin, NULL, C9ScreenDumpCallback, CFSTR(C9_NOTIFY_SCREEN_DUMP), NULL, CFNotificationSuspensionBehaviorDeliverImmediately);
    if (C9IsInCallService()) CFNotificationCenterAddObserver(darwin, NULL, C9SettingsChangedCallback, CFSTR(C9_NOTIFY_SHARED_SETTINGS), NULL, CFNotificationSuspensionBehaviorCoalesce);
    if (!C9IsSpringBoard()) return;
    dispatch_async(dispatch_get_main_queue(), ^{ C9ShareSettings(); });
    CFNotificationCenterAddObserver(darwin, NULL, C9DisplayChangedForWallpaper, CFSTR("com.apple.iokit.hid.displayStatus"), NULL, CFNotificationSuspensionBehaviorDeliverImmediately);
    // Also take a snapshot shortly after SpringBoard starts.
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(6.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        C9DisplayChangedForWallpaper(NULL, NULL, NULL, NULL, NULL);
    });
    CFNotificationCenterAddObserver(darwin, NULL, C9CopyCallFiles, CFSTR("com.classic9/callFiles"), NULL, CFNotificationSuspensionBehaviorDeliverImmediately);
    CFNotificationCenterAddObserver(darwin, NULL, C9OpenContactsCallback, CFSTR(C9_NOTIFY_OPEN_CONTACTS), NULL, CFNotificationSuspensionBehaviorDeliverImmediately);
    CFNotificationCenterAddObserver(darwin, NULL, C9RespringCallback, CFSTR(C9_NOTIFY_RESPRING), NULL, CFNotificationSuspensionBehaviorDeliverImmediately);
}
