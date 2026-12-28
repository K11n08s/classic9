// Call module: iOS 9 style in-call screen.
//
// The call screen runs in InCallService. On iOS 17 the status line sits above
// the name and the six round buttons (End included) fill the bottom of the
// screen. iOS 9 shows:
//   - the name first, centered in a light font, with the status line underneath
//   - thin white ring buttons in the middle of the screen:
//       Mute     Keypad    Speaker
//       Add      FaceTime  Contacts
//   - the red End button on its own at the bottom
// Buttons are recognized by their SF Symbol, so any language works.
// Everything is moved with transforms; the system layout is left alone.
// Sizes come from the iOS 9.3.5 call screen (PHAudioCallControlsView,
// PHAudioControlsButton, PHRingView and PHSingleCallParticipantLabelView).

#import "C9Core.h"
#import "C9RingButton.h"
#import "C9ClassicIcons.h"
#import <objc/runtime.h>
#import <rootless.h>
#import <objc/message.h>

typedef NS_ENUM(NSInteger, C9CallRole) {
    C9CallRoleUnknown = 0,
    C9CallRoleMute,
    C9CallRoleKeypad,
    C9CallRoleSpeaker,
    C9CallRoleAdd,
    C9CallRoleFaceTime,
    C9CallRoleContacts,
    C9CallRoleEnd,
    // A button of the app that placed the call (WhatsApp and the like). On
    // iOS 16 it took the place of Contacts.
    C9CallRoleApp,
    // Only shown with two calls, or a call on hold.
    C9CallRoleMerge,
    C9CallRoleSwap,
    C9CallRoleHold,
};

static BOOL classicButtons;
static BOOL classicLayout;
static BOOL nameFirst;
static const CGFloat kCallRingLine = 1.5;

// 0 = keep the system background, 1 = iOS 9 blur, 2 = black.
static NSInteger backgroundMode;
static BOOL contactsButtonEnabled;
static BOOL classicIcons;
static BOOL moduleOn;
static BOOL dumpArmed;

#pragma mark - Log

// A short log of what the module did, so a call screen that does not show up
// can be traced: /var/mobile/Documents/classic9-call-log.txt
static NSString *const kCallLogPath = @"/var/mobile/Documents/classic9-call-log.txt";

// InCallService may not be allowed to write to Documents. Every file is then
// also written to its own temporary folder and SpringBoard copies it over.
static void C9CallFilesChanged(void) {
    CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(), CFSTR("com.classic9/callFiles"), NULL, NULL, YES);
}

static void C9WriteCallFile(NSString *text, NSString *path) {
    [text writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:nil];
    [text writeToFile:[NSTemporaryDirectory() stringByAppendingPathComponent:path.lastPathComponent] atomically:YES encoding:NSUTF8StringEncoding error:nil];
    C9CallFilesChanged();
}

static NSMutableString *callLogText;

static void C9CallLog(NSString *format, ...) {
    va_list args;
    va_start(args, format);
    NSString *message = [[NSString alloc] initWithFormat:format arguments:args];
    va_end(args);
    static NSDateFormatter *formatter;
    if (!formatter) {
        formatter = [[NSDateFormatter alloc] init];
        formatter.dateFormat = @"HH:mm:ss.SSS";
    }
    NSString *line = [NSString stringWithFormat:@"%@ %@\n", [formatter stringFromDate:[NSDate date]], message];
    if (!callLogText) callLogText = [NSMutableString string];
    if (callLogText.length > 64 * 1024) [callLogText deleteCharactersInRange:NSMakeRange(0, 32 * 1024)];
    [callLogText appendString:line];
    C9WriteCallFile(callLogText, kCallLogPath);
}

static void C9CallReadSettings(void) {
    classicButtons = C9SettingBool(@"callRingButtons", YES);
    classicLayout = C9SettingBool(@"callClassicLayout", YES);
    nameFirst = C9SettingBool(@"callNameFirst", YES);
    backgroundMode = (NSInteger)C9SettingDouble(@"callBackground", 1);
    contactsButtonEnabled = C9SettingBool(@"callContactsButton", YES);
    classicIcons = C9SettingBool(@"callClassicIcons", YES);
    moduleOn = C9TweakEnabled() && C9SettingBool(@"callEnabled", YES);
}

// Icon images found on the device, stored in the settings by SpringBoard.
static NSString *const kIconImagesKey = @"callIconImages";

// The settings that change how the screen looks. The wallpaper is not one of
// them: a new one only replaces the backdrop.
static NSString *C9CallSettingsSignature(void) {
    return [NSString stringWithFormat:@"%d%d%d%d%d%d%ld/%lu", moduleOn, classicButtons, classicLayout, nameFirst,
            contactsButtonEnabled, classicIcons, (long)backgroundMode, (unsigned long)(C9SettingData(kIconImagesKey).hash + C9SettingData(kIconImagesKey).length)];
}

#pragma mark - Finding things

static NSString *C9FirstSymbol(UIView *view, NSInteger depth) {
    if (!view || depth > 6) return nil;
    if ([view isKindOfClass:[UIImageView class]]) {
        NSString *name = C9SymbolName(((UIImageView *)view).image);
        if (name) return name;
    }
    if ([view isKindOfClass:[UIButton class]]) {
        NSString *name = C9SymbolName([(UIButton *)view imageForState:UIControlStateNormal]);
        if (name) return name;
    }
    for (UIView *subview in view.subviews) {
        NSString *name = C9FirstSymbol(subview, depth + 1);
        if (name) return name;
    }
    return nil;
}

static BOOL C9LooksRed(UIView *view, NSInteger depth) {
    if (!view || depth > 3) return NO;
    CGFloat r = 0, g = 0, b = 0, a = 0;
    if ([view.backgroundColor getRed:&r green:&g blue:&b alpha:&a] && a > 0.5 && r > 0.75 && g < 0.45 && b < 0.45) return YES;
    for (UIView *subview in view.subviews) if (C9LooksRed(subview, depth + 1)) return YES;
    return NO;
}

static C9CallRole C9RoleForButton(UIControl *button) {
    NSString *symbol = C9FirstSymbol(button, 0).lowercaseString ?: @"";
    if ([symbol containsString:@"phone.down"] || C9LooksRed(button, 0)) return C9CallRoleEnd;
    if ([symbol containsString:@"merge"]) return C9CallRoleMerge;
    if (![symbol containsString:@"camera"] && ([symbol containsString:@"swap"] || [symbol containsString:@"arrow.up.arrow.down"] ||
        [symbol containsString:@"arrow.left.arrow.right"] || [symbol containsString:@"arrow.triangle.2.circlepath"])) return C9CallRoleSwap;
    if ([symbol containsString:@"pause"]) return C9CallRoleHold;
    if ([symbol containsString:@"mic"]) return C9CallRoleMute;
    if ([symbol containsString:@"circle.grid"] || [symbol containsString:@"keypad"] || [symbol containsString:@"number"]) return C9CallRoleKeypad;
    if ([symbol containsString:@"speaker"] || [symbol containsString:@"airplayaudio"] || [symbol containsString:@"airpods"] ||
        [symbol containsString:@"headphones"] || [symbol containsString:@"hifispeaker"]) return C9CallRoleSpeaker;
    if ([symbol containsString:@"video"]) return C9CallRoleFaceTime;
    if ([symbol containsString:@"person"] && [symbol containsString:@"plus"]) return C9CallRoleAdd;
    if ([symbol containsString:@"person"]) return C9CallRoleContacts;
    return C9CallRoleUnknown;
}

// True when a view shows a picture that is not an SF Symbol: an app's own icon.
static BOOL C9HasPicture(UIView *view, NSInteger depth) {
    if (!view || depth > 6) return NO;
    if ([view isKindOfClass:[UIImageView class]] && ((UIImageView *)view).image) return YES;
    if ([view isKindOfClass:[UIButton class]] && [(UIButton *)view imageForState:UIControlStateNormal]) return YES;
    for (UIView *subview in view.subviews) if (C9HasPicture(subview, depth + 1)) return YES;
    return NO;
}

// Marks the Contacts button made by classic9. It must not be taken for a system
// button: that removed it on every other pass, so it flickered.
static const void *kOwnButtonKey = &kOwnButtonKey;

// Round call buttons: controls at least 56 pt wide whose circle is their width.
static void C9CollectCallButtons(UIView *view, NSInteger depth, NSMutableDictionary<NSNumber *, UIControl *> *buttons) {
    if (!view || depth > 24) return;
    if ([view isKindOfClass:[UIControl class]] && !view.hidden && !objc_getAssociatedObject(view, &kOwnButtonKey)) {
        CGSize size = view.bounds.size;
        if (size.width >= 56.0 && size.width <= 120.0 && size.height >= size.width - 4.0 && size.height <= size.width * 1.8) {
            C9CallRole role = C9RoleForButton((UIControl *)view);
            if (role == C9CallRoleUnknown && !C9FirstSymbol(view, 0) && C9HasPicture(view, 0)) role = C9CallRoleApp;
            if (role != C9CallRoleUnknown && !buttons[@(role)]) {
                buttons[@(role)] = (UIControl *)view;
                return;
            }
        }
    }
    for (UIView *subview in view.subviews) C9CollectCallButtons(subview, depth + 1, buttons);
}

// A caption that sits right under a button but outside it moves with it.
static UILabel *C9CaptionForButton(UIControl *button) {
    if ([C9FirstSymbol(button, 0) length] == 0) return nil;
    for (UIView *sibling in button.superview.subviews) {
        if (![sibling isKindOfClass:[UILabel class]]) continue;
        CGRect b = button.frame, l = sibling.frame;
        BOOL centered = fabs(CGRectGetMidX(l) - CGRectGetMidX(b)) < 12.0;
        CGFloat gap = CGRectGetMinY(l) - CGRectGetMaxY(b);
        if (centered && gap >= -2.0 && gap < 30.0) return (UILabel *)sibling;
    }
    return nil;
}

static void C9CollectLabels(UIView *view, NSInteger depth, CGFloat maxY, UIView *root, NSMutableArray<UILabel *> *labels) {
    if (!view || depth > 16 || view.hidden) return;
    if ([view isKindOfClass:[UILabel class]] && [(UILabel *)view text].length) {
        CGRect frame = [view.superview convertRect:view.frame toView:root];
        if (CGRectGetMidY(frame) < maxY) [labels addObject:(UILabel *)view];
    }
    for (UIView *subview in view.subviews) C9CollectLabels(subview, depth + 1, maxY, root, labels);
}

#pragma mark - Saved state

// What the system had before classic9 changed it, so that turning the module
// off in the middle of a call puts everything back.
static NSMapTable<UIView *, NSDictionary *> *savedViews;
static NSMapTable<CALayer *, NSDictionary *> *savedLayers;
static NSMapTable<UILabel *, UIFont *> *savedFonts;
static NSHashTable<UIView *> *movedLabels;

static id C9OrNull(id value) { return value ?: (id)[NSNull null]; }
static id C9NullToNil(id value) { return value == [NSNull null] ? nil : value; }

// Remembers a button and everything in it. Runs before every styling pass and
// only saves what it has not seen yet.
static void C9SaveButton(UIView *view, NSInteger depth) {
    if (!view || depth > 8 || (depth > 0 && objc_getAssociatedObject(view, &kOwnButtonKey))) return;
    if (!savedViews) {
        savedViews = [NSMapTable weakToStrongObjectsMapTable];
        savedLayers = [NSMapTable weakToStrongObjectsMapTable];
    }
    if (![savedViews objectForKey:view]) {
        UIVisualEffect *effect = [view isKindOfClass:[UIVisualEffectView class]] ? ((UIVisualEffectView *)view).effect : nil;
        // The button's own alpha is the system's business: classic9 never sets it.
        [savedViews setObject:@{@"alpha": depth > 0 ? @(view.alpha) : [NSNull null], @"color": C9OrNull(view.backgroundColor), @"tint": C9OrNull(view.tintColor),
                                @"shadow": @(view.layer.shadowOpacity), @"effect": C9OrNull(effect)} forKey:view];
        for (CALayer *layer in view.layer.sublayers) {
            if ([layer.delegate isKindOfClass:[UIView class]] || [savedLayers objectForKey:layer]) continue;
            id fill = [layer isKindOfClass:[CAShapeLayer class]] ? (__bridge id)((CAShapeLayer *)layer).fillColor : nil;
            [savedLayers setObject:@{@"hidden": @(layer.hidden), @"color": C9OrNull((__bridge id)layer.backgroundColor), @"fill": C9OrNull(fill)} forKey:layer];
        }
    }
    for (UIView *subview in view.subviews) C9SaveButton(subview, depth + 1);
}

static void C9RestoreSavedState(void) {
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    for (UIView *view in savedViews) {
        NSDictionary *saved = [savedViews objectForKey:view];
        if (saved[@"alpha"] != [NSNull null]) view.alpha = [saved[@"alpha"] doubleValue];
        view.backgroundColor = C9NullToNil(saved[@"color"]);
        view.tintColor = C9NullToNil(saved[@"tint"]);
        view.layer.shadowOpacity = [saved[@"shadow"] floatValue];
        UIVisualEffect *effect = C9NullToNil(saved[@"effect"]);
        if (effect && [view isKindOfClass:[UIVisualEffectView class]]) ((UIVisualEffectView *)view).effect = effect;
    }
    for (CALayer *layer in savedLayers) {
        NSDictionary *saved = [savedLayers objectForKey:layer];
        layer.hidden = [saved[@"hidden"] boolValue];
        layer.backgroundColor = (__bridge CGColorRef)C9NullToNil(saved[@"color"]);
        if ([layer isKindOfClass:[CAShapeLayer class]]) ((CAShapeLayer *)layer).fillColor = (__bridge CGColorRef)C9NullToNil(saved[@"fill"]);
    }
    for (UILabel *label in savedFonts) label.font = [savedFonts objectForKey:label];
    for (UIView *label in movedLabels) label.transform = CGAffineTransformIdentity;
    [savedViews removeAllObjects];
    [savedLayers removeAllObjects];
    [savedFonts removeAllObjects];
    [movedLabels removeAllObjects];
    [CATransaction commit];
}

static void C9SetLabelTransform(UIView *label, CGAffineTransform transform) {
    if (!label) return;
    if (!movedLabels) movedLabels = [NSHashTable weakObjectsHashTable];
    [movedLabels addObject:label];
    label.transform = transform;
}

// Center of a view without its transform, in root coordinates.
static CGPoint C9RestingCenter(UIView *view, UIView *root) {
    return [view.superview convertPoint:view.center toView:root];
}

// Buttons moved out of their container keep working: the root view checks them
// first when a touch comes in (see the UIView hitTest hook below).
static const void *kMovedViewsKey = &kMovedViewsKey;

static NSHashTable<UIView *> *C9MovedViews(UIView *root) {
    NSHashTable *views = objc_getAssociatedObject(root, kMovedViewsKey);
    if (!views) {
        views = [NSHashTable weakObjectsHashTable];
        objc_setAssociatedObject(root, kMovedViewsKey, views, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    return views;
}

static void C9MoveCenter(UIView *view, CGPoint target, UIView *root, UILabel *caption) {
    [C9MovedViews(root) addObject:view];
    view.transform = CGAffineTransformIdentity;
    C9SetLabelTransform(caption, CGAffineTransformIdentity);
    CGPoint resting = C9RestingCenter(view, root);
    // Translate in the superview's space; scale between spaces is 1 here.
    CGAffineTransform move = CGAffineTransformMakeTranslation(target.x - resting.x, target.y - resting.y);
    view.transform = move;
    C9SetLabelTransform(caption, move);
}

// Back to where the system has it.
static void C9UnmoveView(UIView *view, UIView *root, UILabel *caption) {
    if (![C9MovedViews(root) containsObject:view]) return;
    [C9MovedViews(root) removeObject:view];
    view.transform = CGAffineTransformIdentity;
    C9SetLabelTransform(caption, CGAffineTransformIdentity);
}

#pragma mark - Background

static const void *kBackgroundKey = &kBackgroundKey;
static NSString *const kCustomBackgroundFolder = @"/var/mobile/Library/classic9";

// True when a view holds part of the call screen: a label or a control.
static BOOL C9HoldsCallContent(UIView *view, NSInteger depth) {
    if (!view || depth > 14) return NO;
    if ([view isKindOfClass:[UIControl class]]) return YES;
    if ([view isKindOfClass:[UILabel class]] && [(UILabel *)view text].length) return YES;
    for (UIView *subview in view.subviews) if (C9HoldsCallContent(subview, depth + 1)) return YES;
    return NO;
}

static UIImage *C9CustomCallBackground(void) {
    // A picture chosen in Settings is stored in the preferences, which this
    // process can always read.
    NSData *stored = C9SettingData(@"callBackgroundImage") ?: C9SettingData(@"callWallpaperImage");
    UIImage *storedImage = stored ? [UIImage imageWithData:stored] : nil;
    if (storedImage) return storedImage;
    for (NSString *name in @[@"call-background.jpg", @"call-background.jpeg", @"call-background.png"]) {
        UIImage *image = [UIImage imageWithContentsOfFile:[kCustomBackgroundFolder stringByAppendingPathComponent:name]];
        if (image) return image;
    }
    return nil;
}

static BOOL C9IsPlainBackground(UIView *view) {
    NSString *name = NSStringFromClass([view class]);
    return [view isKindOfClass:[UIImageView class]] || [view isKindOfClass:[UIVisualEffectView class]] ||
           [name containsString:@"Background"] || [name containsString:@"Gradient"] || [name containsString:@"Poster"] ||
           [name containsString:@"Backdrop"] || [name containsString:@"Wallpaper"] || [name containsString:@"Material"];
}

// The iOS 17 call screen is a stack of full-screen views (see the call log):
// its gray gradient is drawn somewhere inside them, above the backdrop. Inside
// that stack, full-screen views holding the call get a clear background, and
// full-screen pictures, gradients and fills with nothing of the call inside
// are hidden. Everything changed is remembered and put back when the module is
// turned off. Containers are never hidden.
static NSHashTable<UIView *> *hiddenBackgrounds;
static NSHashTable<CALayer *> *hiddenLayers;
static NSMapTable<UIView *, UIColor *> *clearedColors;

static BOOL C9IsFullScreen(UIView *view, CGSize full) {
    return view.bounds.size.width >= full.width * 0.95 && view.bounds.size.height >= full.height * 0.95;
}

// Only the views on the way down to the End button are visited, so a contact
// card or anything else shown in the call screen keeps its own background.
static NSHashTable<UIView *> *callPath;

static void C9UncoverBackdrop(UIView *view, CGSize full, NSInteger depth, UIView *backdrop) {
    if (!view || depth > 14 || view == backdrop) return;
    if (!hiddenBackgrounds) {
        hiddenBackgrounds = [NSHashTable weakObjectsHashTable];
        hiddenLayers = [NSHashTable weakObjectsHashTable];
        clearedColors = [NSMapTable weakToStrongObjectsMapTable];
    }
    if (depth > 0) {
        if (view.backgroundColor && ![view.backgroundColor isEqual:[UIColor clearColor]]) {
            if (![clearedColors objectForKey:view]) [clearedColors setObject:view.backgroundColor forKey:view];
            view.backgroundColor = [UIColor clearColor];
        }
    }
    // Layers that are not views: a gradient, or a full-size fill or picture.
    for (CALayer *layer in view.layer.sublayers) {
        if ([layer.delegate isKindOfClass:[UIView class]] || layer.hidden) continue;
        BOOL big = layer.bounds.size.width >= full.width * 0.95 && layer.bounds.size.height >= full.height * 0.95;
        if (big && ([layer isKindOfClass:[CAGradientLayer class]] || layer.backgroundColor || layer.contents)) {
            layer.hidden = YES;
            if (![hiddenLayers containsObject:layer]) C9CallLog(@"background: hid layer %@ in %@", NSStringFromClass([layer class]), NSStringFromClass([view class]));
            [hiddenLayers addObject:layer];
        }
    }
    for (UIView *subview in view.subviews) {
        if (subview == backdrop || subview.hidden || !C9IsFullScreen(subview, full)) continue;
        if ([callPath containsObject:subview]) {
            C9UncoverBackdrop(subview, full, depth + 1, backdrop);
            continue;
        }
        if (C9HoldsCallContent(subview, 0)) continue;
        NSString *name = NSStringFromClass([subview class]);
        // The picture of a FaceTime call can fill the screen too.
        if ([name containsString:@"Video"] || [name containsString:@"Preview"]) continue;
        BOOL plain = C9IsPlainBackground(subview) || [subview.layer isKindOfClass:[CAGradientLayer class]] || subview.subviews.count == 0;
        if (plain) {
            subview.hidden = YES;
            if (![hiddenBackgrounds containsObject:subview]) C9CallLog(@"background: hid view %@", name);
            [hiddenBackgrounds addObject:subview];
        }
    }
}

static void C9RestoreBackgrounds(void) {
    for (UIView *view in hiddenBackgrounds) view.hidden = NO;
    for (CALayer *layer in hiddenLayers) layer.hidden = NO;
    for (UIView *view in clearedColors) view.backgroundColor = [clearedColors objectForKey:view];
    [hiddenBackgrounds removeAllObjects];
    [hiddenLayers removeAllObjects];
    [clearedColors removeAllObjects];
}

// iOS 9 drew the call over a dark blur of the wallpaper. The backdrop is put
// right under the lowest view that holds call content, so the iOS 17 gray
// gradient or poster below it is covered, while nothing of the system is hidden
// or changed. A picture chosen in Settings replaces the wallpaper.
static void C9ApplyCallBackground(UIView *root, UIView *endButton) {
    UIView *backdrop = objc_getAssociatedObject(root, kBackgroundKey);
    if (backgroundMode == 0) {
        [backdrop removeFromSuperview];
        C9RestoreBackgrounds();
        return;
    }
    NSData *picture = C9SettingData(@"callBackgroundImage") ?: C9SettingData(@"callWallpaperImage");
    NSInteger signature = backgroundMode * 1000003 + (NSInteger)picture.length;
    if (!backdrop || backdrop.tag != signature) {
        [backdrop removeFromSuperview];
        backdrop = [[UIView alloc] init];
        backdrop.tag = signature;
        backdrop.userInteractionEnabled = NO;
        if (backgroundMode == 2) backdrop.backgroundColor = [UIColor blackColor];
        else {
            UIImage *custom = C9CustomCallBackground();
            if (custom) {
                UIImageView *imageView = [[UIImageView alloc] initWithImage:custom];
                imageView.contentMode = UIViewContentModeScaleAspectFill;
                imageView.clipsToBounds = YES;
                [backdrop addSubview:imageView];
            }
            UIVisualEffectView *blur = [[UIVisualEffectView alloc] initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleDark]];
            [backdrop addSubview:blur];
            UIView *tint = [[UIView alloc] init];
            tint.backgroundColor = [UIColor colorWithWhite:0.0 alpha:0.25];
            [backdrop addSubview:tint];
        }
        objc_setAssociatedObject(root, kBackgroundKey, backdrop, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    backdrop.frame = root.bounds;
    for (UIView *child in backdrop.subviews) child.frame = backdrop.bounds;
    if (backdrop.superview != root || root.subviews.firstObject != backdrop) {
        [backdrop removeFromSuperview];
        [root insertSubview:backdrop atIndex:0];
    }
    callPath = [NSHashTable weakObjectsHashTable];
    for (UIView *v = endButton; v && v != root; v = v.superview) [callPath addObject:v];
    C9UncoverBackdrop(root, root.bounds.size, 0, backdrop);
}

#pragma mark - iOS 9 icons

// Icon images are PNGs named mute, keypad, speaker, add, facetime, contacts,
// merge, swap and hold; only their transparency counts. They are taken from
//   /var/mobile/Library/classic9/Call/                              (your own)
//   /var/jb/Library/Application Support/classic9/iOS9/Call/  (the iOS 9 originals)
// in that order, and an icon without an image is drawn in code. The call screen
// may not be allowed to read these folders, so SpringBoard puts the images in
// the settings, which the call screen can always read.
static void C9StoreIconImages(void) {
    NSMutableDictionary<NSString *, NSData *> *images = [NSMutableDictionary dictionary];
    NSArray<NSString *> *folders = @[[kCustomBackgroundFolder stringByAppendingPathComponent:@"Call"],
                                     ROOT_PATH_NS(@"/Library/Application Support/classic9/iOS9/Call")];
    for (NSString *name in @[@"mute", @"keypad", @"speaker", @"add", @"facetime", @"contacts", @"merge", @"swap", @"hold"]) {
        for (NSString *folder in folders) {
            NSData *data = [NSData dataWithContentsOfFile:[NSString stringWithFormat:@"%@/%@.png", folder, name]];
            if (!data.length || data.length > 256 * 1024 || ![UIImage imageWithData:data]) continue;
            images[name] = data;
            break;
        }
    }
    NSData *stored = C9SettingData(kIconImagesKey);
    NSDictionary *before = stored ? [NSPropertyListSerialization propertyListWithData:stored options:0 format:NULL error:nil] : nil;
    if (images.count ? [images isEqual:before] : !stored) return;
    NSData *packed = images.count ? [NSPropertyListSerialization dataWithPropertyList:images format:NSPropertyListBinaryFormat_v1_0 options:0 error:nil] : nil;
    CFStringRef domain = (__bridge CFStringRef)C9PrefsDomain;
    CFPreferencesSetAppValue((__bridge CFStringRef)kIconImagesKey, (__bridge CFDataRef)packed, domain);
    CFPreferencesAppSynchronize(domain);
    CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(), CFSTR(C9_NOTIFY_PREFS_CHANGED), NULL, NULL, YES);
}

static UIImage *C9IconImage(NSString *name, CGFloat diameter) {
    NSData *stored = C9SettingData(kIconImagesKey);
    NSDictionary *images = stored ? [NSPropertyListSerialization propertyListWithData:stored options:0 format:NULL error:nil] : nil;
    NSData *data = [images isKindOfClass:[NSDictionary class]] ? images[name] : nil;
    UIImage *source = [data isKindOfClass:[NSData class]] ? [UIImage imageWithData:data] : nil;
    CGImageRef image = source.CGImage;
    if (!image) return C9CallIcon(name, diameter);
    // Whatever its resolution, it is shown as wide as on iOS 9.
    CGFloat scale = CGImageGetWidth(image) / (diameter * 38.0 / 75.0);
    return [[UIImage imageWithCGImage:image scale:scale orientation:UIImageOrientationUp] imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
}

#pragma mark - Contacts button

static const void *kContactsButtonKey = &kContactsButtonKey;

// The name of the Contacts app in the device language ("Contacts", "Kisiler"...).
static NSString *C9ContactsTitle(void) {
    Class proxyClass = NSClassFromString(@"LSApplicationProxy");
    SEL factory = NSSelectorFromString(@"applicationProxyForIdentifier:");
    if ([proxyClass respondsToSelector:factory]) {
        id proxy = ((id (*)(id, SEL, NSString *))objc_msgSend)(proxyClass, factory, @"com.apple.MobileAddressBook");
        NSString *name = [proxy respondsToSelector:@selector(localizedName)] ? [proxy performSelector:@selector(localizedName)] : nil;
        if (name.length) return name;
    }
    return @"Contacts";
}

@interface C9ContactsTarget : NSObject
@end

@implementation C9ContactsTarget
- (void)open {
    // SpringBoard opens the app; the call keeps running in the status bar.
    CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(), CFSTR(C9_NOTIFY_OPEN_CONTACTS), NULL, NULL, YES);
}
@end

static UILabel *C9CaptionInside(UIView *view, NSInteger depth) {
    if (!view || depth > 6) return nil;
    for (UIView *subview in view.subviews) {
        if ([subview isKindOfClass:[UILabel class]] && [(UILabel *)subview text].length) return (UILabel *)subview;
        UILabel *found = C9CaptionInside(subview, depth + 1);
        if (found) return found;
    }
    return nil;
}

// iOS 17 has no Contacts button; this recreates the iOS 9 one in the sixth slot.
static UIButton *C9ContactsButton(UIView *root, UIControl *sample) {
    UIButton *button = objc_getAssociatedObject(root, kContactsButtonKey);
    if (button) return button;

    CGFloat diameter = sample.bounds.size.width;
    UILabel *sampleCaption = C9CaptionInside(sample, 0) ?: C9CaptionForButton(sample);
    UIFont *captionFont = sampleCaption.font ?: [UIFont systemFontOfSize:15];

    button = [UIButton buttonWithType:UIButtonTypeCustom];
    objc_setAssociatedObject(button, &kOwnButtonKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    button.frame = CGRectMake(0, 0, diameter, diameter + 30.0);
    UIImageView *icon = [[UIImageView alloc] initWithImage:C9IconImage(@"contacts", diameter)];
    icon.tintColor = [UIColor whiteColor];
    icon.center = CGPointMake(diameter / 2.0, diameter / 2.0);
    icon.userInteractionEnabled = NO;
    [button addSubview:icon];

    UILabel *caption = [[UILabel alloc] initWithFrame:CGRectMake(-20.0, diameter + 6.0, diameter + 40.0, 22.0)];
    caption.text = C9ContactsTitle();
    caption.font = captionFont;
    caption.textColor = [UIColor whiteColor];
    caption.textAlignment = NSTextAlignmentCenter;
    caption.userInteractionEnabled = NO;
    [button addSubview:caption];

    C9ContactsTarget *target = [[C9ContactsTarget alloc] init];
    objc_setAssociatedObject(button, &kContactsButtonKey, target, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [button addTarget:target action:@selector(open) forControlEvents:UIControlEventTouchUpInside];
    C9ApplyRingStyleWithLine(button, diameter, kCallRingLine, [UIColor colorWithWhite:1.0 alpha:0.55]);
    C9AddTouchHighlight(button);

    objc_setAssociatedObject(root, kContactsButtonKey, button, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return button;
}

// A view is visible only if neither it nor any view above it (up to root) is
// hidden or transparent. The keypad hides the buttons through a container.
static BOOL C9EffectivelyVisible(UIView *view, UIView *root) {
    if (!view.window) return NO;
    for (UIView *v = view; v && v != root.superview; v = v.superview) {
        if (v.hidden || v.alpha < 0.05) return NO;
    }
    return YES;
}

// The same for touches: a moved button only takes a touch while the user can
// see it. Behind the keypad it would swallow the digits.
static BOOL C9AcceptsTouches(UIView *view, UIView *root) {
    if (!C9EffectivelyVisible(view, root)) return NO;
    for (UIView *v = view; v && v != root; v = v.superview) if (!v.userInteractionEnabled) return NO;
    return [view isDescendantOfView:root];
}

#pragma mark - Name and status

// Where the text of a one-line label has its baseline, from the label's top.
static CGFloat C9BaselineInLabel(UILabel *label) {
    return (label.bounds.size.height - label.font.lineHeight) / 2.0 + label.font.ascender;
}

// Moves a label so its text is centered on the screen and its top sits at
// `top` (root coordinates), whatever alignment the label itself uses.
static CGAffineTransform C9CenteredTransform(UILabel *label, UIView *root, CGFloat top) {
    CGRect frame = [label.superview convertRect:label.frame toView:root];
    CGFloat textWidth = MIN([label sizeThatFits:CGSizeMake(CGFLOAT_MAX, frame.size.height)].width, frame.size.width);
    CGFloat textLeft = frame.origin.x;
    NSTextAlignment alignment = label.textAlignment;
    if (alignment == NSTextAlignmentNatural) {
        alignment = label.effectiveUserInterfaceLayoutDirection == UIUserInterfaceLayoutDirectionRightToLeft ? NSTextAlignmentRight : NSTextAlignmentLeft;
    }
    if (alignment == NSTextAlignmentCenter) textLeft += (frame.size.width - textWidth) / 2.0;
    else if (alignment == NSTextAlignmentRight) textLeft += frame.size.width - textWidth;
    return CGAffineTransformMakeTranslation(root.bounds.size.width / 2.0 - textWidth / 2.0 - textLeft, top - frame.origin.y);
}

#pragma mark - Icon overlay

static UIImageView *C9SymbolImageView(UIView *view, NSInteger depth) {
    if (!view || depth > 6) return nil;
    if ([view isKindOfClass:[UIImageView class]] && C9SymbolName(((UIImageView *)view).image)) return (UIImageView *)view;
    for (UIView *subview in view.subviews) {
        UIImageView *found = C9SymbolImageView(subview, depth + 1);
        if (found) return found;
    }
    return nil;
}

// The iOS 9 icons are drawn in code and laid over the system icon, which is
// only made invisible. The system can change its own icon as often as it
// likes; nothing is replaced, so nothing fights over it.
static const void *kIconOverlayKey = &kIconOverlayKey;

static NSString *C9IconNameForRole(C9CallRole role) {
    switch (role) {
        case C9CallRoleMute: return @"mute";
        case C9CallRoleKeypad: return @"keypad";
        case C9CallRoleSpeaker: return @"speaker";
        case C9CallRoleAdd: return @"add";
        case C9CallRoleFaceTime: return @"facetime";
        case C9CallRoleContacts: return @"contacts";
        case C9CallRoleMerge: return @"merge";
        case C9CallRoleSwap: return @"swap";
        case C9CallRoleHold: return @"hold";
        default: return nil;
    }
}

static void C9ApplyClassicIcon(UIControl *button, C9CallRole role) {
    UIImageView *glyph = C9SymbolImageView(button, 0);
    NSString *name = C9IconNameForRole(role);
    UIImageView *overlay = objc_getAssociatedObject(button, kIconOverlayKey);
    if (!glyph || !name || !classicIcons) {
        if (overlay.superview) {
            [overlay removeFromSuperview];
            glyph.alpha = 1.0;
        }
        return;
    }
    CGFloat size = round(button.bounds.size.width);
    if (!overlay || overlay.tag != (NSInteger)size * 100 + role) {
        [overlay removeFromSuperview];
        overlay = [[UIImageView alloc] initWithImage:C9IconImage(name, size)];
        overlay.tag = (NSInteger)size * 100 + role;
        overlay.userInteractionEnabled = NO;
        objc_setAssociatedObject(overlay, &kOwnButtonKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(button, kIconOverlayKey, overlay, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (overlay.superview != button) [button addSubview:overlay];
    else if (button.subviews.lastObject != overlay) [button bringSubviewToFront:overlay];
    // Centered on the circle, which is the top part of a button with a caption.
    overlay.center = CGPointMake(button.bounds.size.width / 2.0, button.bounds.size.width / 2.0);
    overlay.tintColor = button.isSelected ? [UIColor blackColor] : [UIColor whiteColor];
    if (glyph.alpha > 0.0) glyph.alpha = 0.0;
}

// The first levels of the call screen, for the log.
static NSString *C9OutlineTree(UIView *view, NSInteger depth) {
    NSMutableString *out = [NSMutableString string];
    CGRect f = view.frame;
    [out appendFormat:@"%*s%@ (%.0f,%.0f,%.0f,%.0f)%@%@ layer=%@\n", (int)(depth * 2), "", NSStringFromClass([view class]),
        f.origin.x, f.origin.y, f.size.width, f.size.height, view.hidden ? @" hidden" : @"",
        view.backgroundColor ? @" bg" : @"", NSStringFromClass([view.layer class])];
    if (depth < 5) for (UIView *subview in view.subviews) [out appendString:C9OutlineTree(subview, depth + 1)];
    return out;
}

#pragma mark - Ring buttons

// The iOS 17 call buttons are frosted discs. Everything between the button and
// its icon is made see-through: blurs lose their effect, plain fills and
// backdrop layers are hidden, and views next to that path that hold neither
// the icon nor a caption are hidden. Only the icon and caption are left, for
// the thin ring to go around.
static UIImageView *C9PictureView(UIView *view, NSInteger depth) {
    if (!view || depth > 6 || objc_getAssociatedObject(view, &kOwnButtonKey)) return nil;
    if ([view isKindOfClass:[UIImageView class]] && ((UIImageView *)view).image) return (UIImageView *)view;
    for (UIView *subview in view.subviews) {
        UIImageView *found = C9PictureView(subview, depth + 1);
        if (found) return found;
    }
    return nil;
}

static void C9ClearButtonDisc(UIControl *button) {
    UIImageView *glyph = C9SymbolImageView(button, 0) ?: C9PictureView(button, 0);
    if (!glyph) return;
    for (UIView *v = glyph; v && v != button.superview; v = v.superview) {
        if (v != glyph) {
            v.backgroundColor = [UIColor clearColor];
            v.layer.backgroundColor = [UIColor clearColor].CGColor;
            v.layer.shadowOpacity = 0.0;
            if ([v isKindOfClass:[UIVisualEffectView class]] && ((UIVisualEffectView *)v).effect) ((UIVisualEffectView *)v).effect = nil;
            for (CALayer *layer in v.layer.sublayers) {
                if ([layer.delegate isKindOfClass:[UIView class]] || layer.zPosition >= 50.0) continue; // views, and our ring
                if ([NSStringFromClass([layer class]) containsString:@"Backdrop"] || layer.backgroundColor) layer.hidden = YES;
            }
        }
        if (v == button) break;
        for (UIView *sibling in v.superview.subviews) {
            if (sibling == v || [sibling isKindOfClass:[UILabel class]] || objc_getAssociatedObject(sibling, &kOwnButtonKey)) continue;
            if (C9SymbolImageView(sibling, 0) || C9CaptionInside(sibling, 0)) continue;
            if (sibling.alpha > 0.0) sibling.alpha = 0.0;
        }
    }
}

#pragma mark - Styling

static void C9StyleCallScreen(UIView *root) {
    if (!root.window) return;
    CGFloat width = root.bounds.size.width;
    CGFloat height = root.bounds.size.height;

    NSMutableDictionary<NSNumber *, UIControl *> *buttons = [NSMutableDictionary dictionary];
    C9CollectCallButtons(root, 0, buttons);
    UIControl *end = buttons[@(C9CallRoleEnd)];
    if (buttons.count < 3 || !end) return; // not the in-call screen
    // The first passes of every call are logged.
    static __weak UIView *loggedEnd;
    static NSUInteger styled = 0;
    static CFAbsoluteTime lastPass = 0;
    if (loggedEnd != end || CFAbsoluteTimeGetCurrent() - lastPass > 60.0) styled = 0;
    loggedEnd = end;
    lastPass = CFAbsoluteTimeGetCurrent();
    if (styled++ < 5) {
        NSMutableArray *found = [NSMutableArray array];
        for (NSNumber *role in buttons) {
            CGRect f = buttons[role].bounds;
            [found addObject:[NSString stringWithFormat:@"%@=%@ %.0fx%.0f", role, C9FirstSymbol(buttons[role], 0) ?: @"-", f.size.width, f.size.height]];
        }
        C9CallLog(@"styling %@ (%.0fx%.0f), buttons %@", NSStringFromClass([root class]), width, height, [found componentsJoinedByString:@", "]);
        if (styled == 1) {
            C9CallLog(@"top of the call screen:\n%@", C9OutlineTree(root, 0));
            __weak UIView *weakRoot = root;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 3 * (int64_t)NSEC_PER_SEC), dispatch_get_main_queue(), ^{
                UIView *view = weakRoot;
                if (view.window) C9CallLog(@"three seconds later:\n%@", C9OutlineTree(view, 0));
            });
        }
    }
    // With the keypad open the system hides the six buttons through a container.
    UIControl *sample = buttons[@(C9CallRoleMute)] ?: buttons[@(C9CallRoleKeypad)] ?: buttons[@(C9CallRoleSpeaker)];
    BOOL gridVisible = sample && C9EffectivelyVisible(sample, root);
    static BOOL gridWasVisible = YES;
    if (gridVisible != gridWasVisible) C9CallLog(gridVisible ? @"buttons back on screen" : @"buttons hidden (keypad)");
    gridWasVisible = gridVisible;
    C9ApplyCallBackground(root, end);

    [UIView performWithoutAnimation:^{
        if (classicButtons) {
            for (NSNumber *role in buttons) {
                if (role.integerValue == C9CallRoleEnd) continue;
                UIControl *button = buttons[role];
                C9SaveButton(button, 0);
                C9ApplyClassicIcon(button, (C9CallRole)role.integerValue);
                // A thin, translucent ring picks up the color of the background like iOS 9.
                C9ApplyRingStyleWithLine(button, button.bounds.size.width, kCallRingLine, [UIColor colorWithWhite:1.0 alpha:0.55]);
                C9ClearButtonDisc(button);
                // The ring is drawn above the button's views so nothing covers
                // it; when the button is on it moves below them and fills white.
                if (!button.isSelected) C9BringRingToFront(button);
                else C9SendRingToBack(button);
                C9SetRingFilled(button, button.isSelected, NO);
                // Active buttons are white with a dark icon on iOS 9.
                UIColor *tint = button.isSelected ? [UIColor blackColor] : [UIColor whiteColor];
                if (![button.tintColor isEqual:tint]) button.tintColor = tint;
            }
        }

        if (classicLayout) {
            // iOS 9: 28 pt between the columns and 45 pt between the rows of
            // round buttons, with End alone below them.
            CGFloat diameter = sample ? sample.bounds.size.width : end.bounds.size.width;
            CGFloat column = MIN(diameter + 28.0, (width - diameter) / 2.0 - 8.0);
            CGFloat rowPitch = diameter + 45.0;
            CGFloat middle = height * 0.4525;

            // The six places. With two calls Merge and Swap take the places of
            // Add and FaceTime; an app's own button (WhatsApp...) that of Contacts.
            NSArray<NSArray<NSNumber *> *> *wanted = @[@[@(C9CallRoleMute)], @[@(C9CallRoleKeypad)], @[@(C9CallRoleSpeaker)],
                                                       @[@(C9CallRoleMerge), @(C9CallRoleAdd)], @[@(C9CallRoleSwap), @(C9CallRoleFaceTime)],
                                                       @[@(C9CallRoleContacts), @(C9CallRoleApp)]];
            NSMutableDictionary<NSNumber *, UIControl *> *left = [buttons mutableCopy];
            [left removeObjectForKey:@(C9CallRoleEnd)];
            UIControl *places[6] = {nil};
            for (NSUInteger i = 0; i < 6; i++) {
                for (NSNumber *role in wanted[i]) {
                    if (places[i] || !left[role]) continue;
                    places[i] = left[role];
                    [left removeObjectForKey:role];
                }
            }
            // Anything else goes to a place that is still free.
            for (NSNumber *role in [left.allKeys sortedArrayUsingSelector:@selector(compare:)]) {
                for (NSUInteger i = 0; i < 6; i++) {
                    if (places[i]) continue;
                    places[i] = left[role];
                    [left removeObjectForKey:role];
                    break;
                }
            }
            // No room: it stays where the system has it.
            for (NSNumber *role in left) C9UnmoveView(left[role], root, C9CaptionForButton(left[role]));

            UIButton *contacts = objc_getAssociatedObject(root, kContactsButtonKey);
            if (contactsButtonEnabled && !places[5] && sample) {
                contacts = C9ContactsButton(root, sample);
                if (contacts.superview != root) [root addSubview:contacts];
                contacts.center = CGPointMake(width / 2.0 + column, middle + rowPitch / 2.0 + (contacts.bounds.size.height - contacts.bounds.size.width) / 2.0);
                contacts.hidden = !gridVisible;
            } else {
                [contacts removeFromSuperview];
            }
            for (NSUInteger i = 0; i < 6; i++) {
                UIControl *button = places[i];
                if (!button) continue;
                CGFloat x = width / 2.0 + column * ((CGFloat)(i % 3) - 1.0);
                CGFloat y = middle + (i < 3 ? -0.5 : 0.5) * rowPitch;
                // Controls that include their caption are taller than the circle.
                y += (button.bounds.size.height - button.bounds.size.width) / 2.0;
                C9MoveCenter(button, CGPointMake(x, y), root, C9CaptionForButton(button));
            }
            if (gridVisible) {
                CGFloat endY = height * 0.78;
                endY += (end.bounds.size.height - end.bounds.size.width) / 2.0;
                C9MoveCenter(end, CGPointMake(width / 2.0, endY), root, C9CaptionForButton(end));
            } else {
                // The system has already made room for End under its keypad.
                C9UnmoveView(end, root, C9CaptionForButton(end));
            }
        }

        if (nameFirst) {
            NSMutableArray<UILabel *> *labels = [NSMutableArray array];
            C9CollectLabels(root, 0, height * 0.4, root, labels);
            UILabel *name = nil;
            for (UILabel *label in labels) if (!name || label.font.pointSize > name.font.pointSize) name = label;
            if (!name) return;
            UILabel *status = nil;
            C9SetLabelTransform(name, CGAffineTransformIdentity);
            CGRect nameFrame = [name.superview convertRect:name.frame toView:root];
            for (UILabel *label in labels) {
                if (label == name) continue;
                C9SetLabelTransform(label, CGAffineTransformIdentity);
                CGRect frame = [label.superview convertRect:label.frame toView:root];
                BOOL above = CGRectGetMaxY(frame) <= CGRectGetMinY(nameFrame) + 4.0 && CGRectGetMinY(nameFrame) - CGRectGetMaxY(frame) < 40.0;
                if (above && (!status || CGRectGetMaxY(frame) > CGRectGetMaxY([status.superview convertRect:status.frame toView:root]))) status = label;
            }
            if (![name.font.fontName.lowercaseString containsString:@"light"]) {
                if (!savedFonts) savedFonts = [NSMapTable weakToStrongObjectsMapTable];
                if (![savedFonts objectForKey:name]) [savedFonts setObject:name.font forKey:name];
                name.font = [UIFont systemFontOfSize:name.font.pointSize weight:UIFontWeightLight];
            }
            // iOS 9: both lines centered, the baseline of the status line 31 pt
            // below that of the name (26 pt on screens narrower than 414 pt).
            CGFloat top = root.safeAreaInsets.top + 18.0;
            C9SetLabelTransform(name, C9CenteredTransform(name, root, top));
            if (!status) return;
            CGFloat statusTop = top + C9BaselineInLabel(name) + (width >= 414.0 ? 31.0 : 26.0) - C9BaselineInLabel(status);
            C9SetLabelTransform(status, C9CenteredTransform(status, root, statusTop));
        }
    }];
}

#pragma mark - Layout dump

static NSString *const kCallDumpPath = @"/var/mobile/Documents/classic9-call-layout.txt";

static void C9DumpCallTree(UIView *view, NSInteger depth, NSMutableString *out) {
    if (!view || depth > 18) return;
    NSMutableString *line = [NSMutableString string];
    for (NSInteger i = 0; i < depth; i++) [line appendString:@"  "];
    CGRect f = view.frame;
    [line appendFormat:@"%@ (%.0f,%.0f,%.0f,%.0f)", NSStringFromClass([view class]), f.origin.x, f.origin.y, f.size.width, f.size.height];
    if (view.hidden) [line appendString:@" hidden"];
    if (view.alpha < 0.99) [line appendFormat:@" alpha=%.2f", view.alpha];
    if ([view isKindOfClass:[UILabel class]]) {
        UILabel *label = (UILabel *)view;
        [line appendFormat:@" text=\"%@\" font=%@/%.1f", label.text ?: @"", label.font.fontName, label.font.pointSize];
    } else if ([view isKindOfClass:[UIImageView class]]) {
        NSString *symbol = C9SymbolName(((UIImageView *)view).image);
        if (symbol) [line appendFormat:@" symbol=%@", symbol];
    }
    if ([view isKindOfClass:[UIControl class]]) [line appendFormat:@" control%@", [(UIControl *)view isSelected] ? @" selected" : @""];
    UIViewController *controller = C9OwningController(view);
    if (controller.view == view) [line appendFormat:@" <%@>", NSStringFromClass([controller class])];
    [out appendFormat:@"%@\n", line];
    for (UIView *subview in view.subviews) C9DumpCallTree(subview, depth + 1, out);
}

static void C9WriteCallDump(UIView *root) {
    NSMutableString *out = [NSMutableString string];
    [out appendFormat:@"classic9 call layout dump\niOS %@\n%@\n\n", UIDevice.currentDevice.systemVersion, [NSDate date]];
    C9DumpCallTree(root.window ?: root, 0, out);
    C9WriteCallFile(out, kCallDumpPath);
}

static void C9CallDumpArmed(CFNotificationCenterRef center, void *observer, CFStringRef name, const void *object, CFDictionaryRef userInfo) {
    dumpArmed = YES;
}

// Styling runs right after the layout pass, never inside it, and at most
// about ten times a second per screen. Changes made while styling can cause
// another layout pass; this keeps that from turning into a loop that freezes
// the call screen.
static NSHashTable<UIView *> *styledRoots;

// Puts everything back as the system had it.
static void C9RestoreAllCallScreens(void) {
    C9RestoreBackgrounds();
    for (UIView *root in styledRoots) {
        [objc_getAssociatedObject(root, kBackgroundKey) removeFromSuperview];
        objc_setAssociatedObject(root, kBackgroundKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [objc_getAssociatedObject(root, kContactsButtonKey) removeFromSuperview];
        objc_setAssociatedObject(root, kContactsButtonKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        for (UIView *view in C9MovedViews(root)) view.transform = CGAffineTransformIdentity;
        [C9MovedViews(root) removeAllObjects];
    }
    for (UIView *view in savedViews) {
        if (![view isKindOfClass:[UIControl class]]) continue;
        C9RemoveRing((UIControl *)view);
        [objc_getAssociatedObject(view, kIconOverlayKey) removeFromSuperview];
        objc_setAssociatedObject(view, kIconOverlayKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    C9RestoreSavedState();
}

static void C9StyleNow(UIView *root) {
    @try {
        C9StyleCallScreen(root);
    } @catch (NSException *exception) {
        C9CallLog(@"styling failed: %@", exception);
    }
}

static const void *kStylePendingKey = &kStylePendingKey;
static const void *kStyleTimeKey = &kStyleTimeKey;

static void C9ScheduleCallStyling(UIView *root) {
    if (!moduleOn) return;
    if ([objc_getAssociatedObject(root, kStylePendingKey) boolValue]) return;
    objc_setAssociatedObject(root, kStylePendingKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    double last = [objc_getAssociatedObject(root, kStyleTimeKey) doubleValue];
    double wait = MAX(0.0, 0.1 - (CFAbsoluteTimeGetCurrent() - last));
    __weak UIView *weakRoot = root;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(wait * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        UIView *view = weakRoot;
        if (!view) return;
        objc_setAssociatedObject(view, kStylePendingKey, @NO, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(view, kStyleTimeKey, @(CFAbsoluteTimeGetCurrent()), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        if (!moduleOn) return;
        if (!styledRoots) styledRoots = [NSHashTable weakObjectsHashTable];
        [styledRoots addObject:view];
        C9StyleNow(view);
    });
}

// Tapping Mute, Speaker or Keypad does not always lay out the whole screen, so
// every styled screen is looked at again: at once, and when animations are over.
static void C9RestyleSoon(void) {
    if (!moduleOn || !styledRoots.count) return;
    for (UIView *root in styledRoots.allObjects) if (root.window) C9ScheduleCallStyling(root);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        for (UIView *root in styledRoots.allObjects) if (root.window) C9ScheduleCallStyling(root);
    });
}

%group C9Call

%hook UIView
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    NSHashTable<UIView *> *moved = objc_getAssociatedObject(self, kMovedViewsKey);
    if (moved.count) {
        for (UIView *view in moved) {
            if (!C9AcceptsTouches(view, self)) continue;
            CGPoint local = [self convertPoint:point toView:view];
            if (![view pointInside:local withEvent:event]) continue;
            UIView *hit = [view hitTest:local withEvent:event];
            if (hit) return hit;
        }
    }
    return %orig;
}
%end

%hook UIControl
- (void)setSelected:(BOOL)selected {
    BOOL changed = self.isSelected != selected;
    %orig;
    if (changed && [savedViews objectForKey:self]) C9RestyleSoon();
}
%end

%hook UIApplication
- (void)sendEvent:(UIEvent *)event {
    %orig;
    if (event.type != UIEventTypeTouches) return;
    for (UITouch *touch in event.allTouches) {
        if (touch.phase != UITouchPhaseEnded) continue;
        C9RestyleSoon();
        break;
    }
}
%end

%hook UIViewController
- (void)viewDidLayoutSubviews {
    %orig;
    NSString *name = NSStringFromClass([self class]);
    if (!([name hasPrefix:@"PH"] || [name hasPrefix:@"ICS"])) return;
    UIView *root = self.view;
    // Only full-screen call views. The bottom part of the iOS 17 call screen
    // is a controller of its own; styling it as well moved the buttons twice,
    // so they jumped between two places, and put a dark band behind them.
    CGSize window = root.window.bounds.size;
    if (!root.window || root.bounds.size.width < window.width * 0.9 || root.bounds.size.height < window.height * 0.9) return;
    C9ScheduleCallStyling(root);
    if (dumpArmed) {
        dumpArmed = NO;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ C9WriteCallDump(root); });
    }
}
%end

%end

%ctor {
    if (C9IsSpringBoard()) {
        dispatch_async(dispatch_get_main_queue(), ^{ C9StoreIconImages(); });
        [[NSNotificationCenter defaultCenter] addObserverForName:C9SettingsDidChangeNotification object:nil queue:[NSOperationQueue mainQueue] usingBlock:^(NSNotification *note) {
            C9StoreIconImages();
        }];
        return;
    }
    if (!C9IsInCallService()) return;
    C9CallReadSettings();
    C9CallLog(@"--- InCallService started, classic9 call module on (background %ld, layout %d, rings %d, icons %d)",
              (long)backgroundMode, classicLayout, classicButtons, classicIcons);
    C9CallLog(@"icon images: %@", C9SettingData(kIconImagesKey) ? @"from the device" : @"none, drawn in code");
    %init(C9Call);
    [[NSNotificationCenter defaultCenter] addObserverForName:C9SettingsDidChangeNotification object:nil queue:[NSOperationQueue mainQueue] usingBlock:^(NSNotification *note) {
        NSString *before = C9CallSettingsSignature();
        C9CallReadSettings();
        // Changes take effect at once, also during a call. Restoring and styling
        // happen together, so the system layout is not seen in between.
        if (![before isEqualToString:C9CallSettingsSignature()]) C9RestoreAllCallScreens();
        if (!moduleOn) return;
        for (UIView *root in styledRoots.allObjects) if (root.window) C9StyleNow(root);
    }];
    CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(), NULL, C9CallDumpArmed,
                                    CFSTR(C9_NOTIFY_CALL_DUMP_ARM), NULL, CFNotificationSuspensionBehaviorDeliverImmediately);
}
