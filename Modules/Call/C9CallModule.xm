// Call module: iOS 9 style in-call screen.
//
// The call screen runs in InCallService. On iOS 17 the status line sits above
// the name and the six round buttons (End included) fill the bottom of the
// screen. iOS 9 shows:
//   - the name first, at the left in a light font, with the status line
//     underneath and the contact's photo in a circle at the right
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
#import "C9CallImages.h"
#import <Contacts/Contacts.h>
#import <objc/runtime.h>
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
static BOOL contactPhoto;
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
    contactPhoto = C9SettingBool(@"callContactPhoto", YES);
    moduleOn = C9TweakEnabled() && C9SettingBool(@"callEnabled", YES);
}

// Icon images found on the device, stored in the settings by SpringBoard.
static NSString *const kIconImagesKey = @"callIconImages";

// The settings that change how the screen looks. The wallpaper is not one of
// them: a new one only replaces the backdrop.
static NSString *C9CallSettingsSignature(void) {
    return [NSString stringWithFormat:@"%d%d%d%d%d%d%d%ld/%lu", moduleOn, classicButtons, classicLayout, nameFirst,
            contactsButtonEnabled, classicIcons, contactPhoto, (long)backgroundMode, (unsigned long)(C9SettingData(kIconImagesKey).hash + C9SettingData(kIconImagesKey).length)];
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
static void C9CollectCallButtons(UIView *view, NSInteger depth, NSMutableArray<UIControl *> *found) {
    if (!view || depth > 24) return;
    if ([view isKindOfClass:[UIControl class]] && !view.hidden && !objc_getAssociatedObject(view, &kOwnButtonKey)) {
        CGSize size = view.bounds.size;
        if (size.width >= 56.0 && size.width <= 120.0 && size.height >= size.width - 4.0 && size.height <= size.width * 1.8) {
            [found addObject:(UIControl *)view];
            return;
        }
    }
    for (UIView *subview in view.subviews) C9CollectCallButtons(subview, depth + 1, found);
}

static C9CallRole C9RoleOrApp(UIControl *button) {
    C9CallRole role = C9RoleForButton(button);
    if (role == C9CallRoleUnknown && !C9FirstSymbol(button, 0) && C9HasPicture(button, 0)) return C9CallRoleApp;
    return role;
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

// The first visible view whose class name contains `name`.
static UIView *C9FindVisible(UIView *view, NSString *name, NSInteger depth) {
    if (!view || depth > 16 || view.hidden || view.alpha < 0.05) return nil;
    if ([NSStringFromClass([view class]) containsString:name]) return view;
    for (UIView *subview in view.subviews) {
        UIView *found = C9FindVisible(subview, name, depth + 1);
        if (found) return found;
    }
    return nil;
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

// SpringBoard also leaves the wallpaper where the log is exchanged, for the
// case that this process cannot read the settings.
static NSString *const kWallpaperFile = @"classic9-call-wallpaper.jpg";

static NSData *C9CallPicture(void) {
    NSData *data = C9SettingData(@"callBackgroundImage") ?: C9SettingData(@"callWallpaperImage");
    if (data) return data;
    data = [NSData dataWithContentsOfFile:[NSTemporaryDirectory() stringByAppendingPathComponent:kWallpaperFile]];
    if (data) return data;
    for (NSString *name in @[@"call-background.jpg", @"call-background.jpeg", @"call-background.png", kWallpaperFile]) {
        data = [NSData dataWithContentsOfFile:[kCustomBackgroundFolder stringByAppendingPathComponent:name]];
        if (data) return data;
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

static void C9HideBackground(UIView *view) {
    view.hidden = YES;
    if (![hiddenBackgrounds containsObject:view]) C9CallLog(@"background: hid view %@", NSStringFromClass([view class]));
    [hiddenBackgrounds addObject:view];
}

// The gray gradient of iOS 17 sits inside a plain container next to the call.
// The container stays; what draws the background in it is hidden.
static void C9HideBackgroundsInside(UIView *view, CGSize full, NSInteger depth) {
    if (depth > 6) return;
    for (UIView *subview in view.subviews) {
        if (subview.hidden || !C9IsFullScreen(subview, full)) continue;
        NSString *name = NSStringFromClass([subview class]);
        if ([name containsString:@"Video"] || [name containsString:@"Preview"]) continue;
        if (C9IsPlainBackground(subview) || [subview.layer isKindOfClass:[CAGradientLayer class]]) C9HideBackground(subview);
        else C9HideBackgroundsInside(subview, full, depth + 1);
    }
}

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
            C9HideBackground(subview);
        } else {
            C9HideBackgroundsInside(subview, full, 0);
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
static void C9ApplyCallBackground(UIView *root, UIView *anchor) {
    UIView *backdrop = objc_getAssociatedObject(root, kBackgroundKey);
    if (backgroundMode == 0) {
        [backdrop removeFromSuperview];
        C9RestoreBackgrounds();
        return;
    }
    NSData *picture = backgroundMode == 1 ? C9CallPicture() : nil;
    NSInteger signature = backgroundMode * 1000003 + (NSInteger)picture.length;
    if (!backdrop || backdrop.tag != signature) {
        [backdrop removeFromSuperview];
        backdrop = [[UIView alloc] init];
        backdrop.tag = signature;
        backdrop.userInteractionEnabled = NO;
        if (backgroundMode == 2) backdrop.backgroundColor = [UIColor blackColor];
        else {
            UIImage *custom = picture ? [UIImage imageWithData:picture] : nil;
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
    for (UIView *v = anchor; v && v != root; v = v.superview) [callPath addObject:v];
    C9UncoverBackdrop(root, root.bounds.size, 0, backdrop);
}

#pragma mark - iOS 9 icons

// The iOS 9 originals are built in (C9CallImages.h). PNGs of your own in
// /var/mobile/Library/classic9/Call/, named mute, keypad, speaker, add,
// facetime, contacts, merge, swap and hold, replace them; only their
// transparency counts. SpringBoard reads those and puts them in the settings.
static void C9StoreIconImages(void) {
    NSMutableDictionary<NSString *, NSData *> *images = [NSMutableDictionary dictionary];
    for (NSString *name in @[@"mute", @"keypad", @"speaker", @"add", @"facetime", @"contacts", @"merge", @"swap", @"hold"]) {
        NSData *data = [NSData dataWithContentsOfFile:[NSString stringWithFormat:@"%@/Call/%@.png", kCustomBackgroundFolder, name]];
        if (data.length && data.length <= 256 * 1024 && [UIImage imageWithData:data]) images[name] = data;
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

// Runs in SpringBoard: a copy of the wallpaper for the call screen, see
// C9CallPicture.
static void C9ShareWallpaper(void) {
    NSData *data = C9SettingData(@"callWallpaperImage");
    static NSData *shared;
    if (!data || [data isEqualToData:shared]) return;
    shared = data;
    NSMutableArray<NSString *> *folders = [NSMutableArray arrayWithObjects:@"/var/mobile/tmp", kCustomBackgroundFolder, nil];
    Class proxyClass = NSClassFromString(@"LSApplicationProxy");
    SEL factory = NSSelectorFromString(@"applicationProxyForIdentifier:");
    id proxy = [proxyClass respondsToSelector:factory] ? ((id (*)(id, SEL, NSString *))objc_msgSend)(proxyClass, factory, @"com.apple.InCallService") : nil;
    NSURL *container = [proxy respondsToSelector:NSSelectorFromString(@"dataContainerURL")] ? [proxy valueForKey:@"dataContainerURL"] : nil;
    if (container.path) [folders addObject:[container.path stringByAppendingPathComponent:@"tmp"]];
    [[NSFileManager defaultManager] createDirectoryAtPath:kCustomBackgroundFolder withIntermediateDirectories:YES attributes:nil error:nil];
    for (NSString *folder in folders) [data writeToFile:[folder stringByAppendingPathComponent:kWallpaperFile] atomically:YES];
}

static UIImage *C9IconImage(NSString *name, CGFloat diameter) {
    NSData *stored = C9SettingData(kIconImagesKey);
    NSDictionary *images = stored ? [NSPropertyListSerialization propertyListWithData:stored options:0 format:NULL error:nil] : nil;
    NSData *data = [images isKindOfClass:[NSDictionary class]] ? images[name] : nil;
    UIImage *source = [data isKindOfClass:[NSData class]] ? [UIImage imageWithData:data] : nil;
    if (!source) source = [UIImage imageWithData:C9EmbeddedCallImage(name)];
    CGImageRef image = source.CGImage;
    if (!image) return C9CallIcon(name, diameter);
    // Whatever its resolution, it is shown as wide as on iOS 9.
    CGFloat scale = CGImageGetWidth(image) / (diameter * 38.0 / 75.0);
    return [[UIImage imageWithCGImage:image scale:scale orientation:UIImageOrientationUp] imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
}

#pragma mark - Buttons iOS 17 leaves out

static const void *kContactsButtonKey = &kContactsButtonKey;
static const void *kAddButtonKey = &kAddButtonKey;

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

// The caption of the system's own Add button, remembered from the last normal
// call, so the button is named the same in calls of other apps.
static NSString *const kAddTitleKey = @"classic9AddTitle";

static NSString *C9AddTitle(void) {
    NSString *title = [[NSUserDefaults standardUserDefaults] stringForKey:kAddTitleKey];
    if (title.length) return title;
    if ([[NSLocale preferredLanguages].firstObject hasPrefix:@"tr"]) return @"Ekle";
    title = [[NSBundle mainBundle] localizedStringForKey:@"ADD_CALL" value:@"" table:@"InCallService"];
    return title.length && ![title isEqualToString:@"ADD_CALL"] ? title : @"Add";
}

#define C9_NOTIFY_OPEN_PHONE "com.classic9/openPhone"

@interface C9CallButtonTarget : NSObject
@end

@implementation C9CallButtonTarget
- (void)openContacts {
    // SpringBoard opens the app; the call keeps running in the status bar.
    CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(), CFSTR(C9_NOTIFY_OPEN_CONTACTS), NULL, NULL, YES);
}
- (void)addCall:(UIView *)sender {
    // What the system's Add button does, where this version still has it.
    SEL request = NSSelectorFromString(@"audioCallControlsViewControllerRequestedAddCallPresentation:forView:");
    for (UIResponder *responder = sender; responder; responder = responder.nextResponder) {
        if (![responder respondsToSelector:request]) continue;
        C9CallLog(@"add: asked %@", NSStringFromClass([responder class]));
        ((void (*)(id, SEL, id, id))objc_msgSend)(responder, request, nil, sender);
        return;
    }
    // Otherwise the Phone app, to place the second call from.
    C9CallLog(@"add: opening the Phone app");
    CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(), CFSTR(C9_NOTIFY_OPEN_PHONE), NULL, NULL, YES);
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

// A ring button made by classic9: Contacts, which iOS 17 no longer has, and Add
// in calls of other apps, where iOS 17 leaves it out.
static UIButton *C9OwnButton(UIView *root, const void *key, NSString *iconName, NSString *title, SEL action, UIControl *sample) {
    UIButton *button = objc_getAssociatedObject(root, key);
    CGFloat diameter = sample.bounds.size.width;
    if (button) return button;

    UILabel *sampleCaption = C9CaptionInside(sample, 0) ?: C9CaptionForButton(sample);
    button = [UIButton buttonWithType:UIButtonTypeCustom];
    objc_setAssociatedObject(button, &kOwnButtonKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    button.frame = CGRectMake(0, 0, diameter, diameter + 30.0);
    UIImageView *icon = [[UIImageView alloc] initWithImage:C9IconImage(iconName, diameter)];
    icon.tintColor = [UIColor whiteColor];
    icon.center = CGPointMake(diameter / 2.0, diameter / 2.0);
    icon.userInteractionEnabled = NO;
    [button addSubview:icon];

    UILabel *caption = [[UILabel alloc] initWithFrame:CGRectMake(-20.0, diameter + 4.0, diameter + 40.0, 22.0)];
    caption.text = title;
    caption.font = sampleCaption.font ?: [UIFont systemFontOfSize:15];
    caption.textColor = [UIColor whiteColor];
    caption.textAlignment = NSTextAlignmentCenter;
    caption.userInteractionEnabled = NO;
    [button addSubview:caption];

    C9CallButtonTarget *target = [[C9CallButtonTarget alloc] init];
    objc_setAssociatedObject(button, &kOwnButtonKey, target, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [button addTarget:target action:action forControlEvents:UIControlEventTouchUpInside];
    C9ApplyRingStyleWithLine(button, diameter, kCallRingLine, [UIColor colorWithWhite:1.0 alpha:0.55]);
    C9AddTouchHighlight(button);
    objc_setAssociatedObject(root, key, button, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return button;
}

static void C9PlaceOwnButton(UIButton *button, UIView *root, CGPoint circleCenter) {
    if (button.superview != root) [root addSubview:button];
    button.center = CGPointMake(circleCenter.x, circleCenter.y + (button.bounds.size.height - button.bounds.size.width) / 2.0);
    button.hidden = NO;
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

// Moves a label, or a stack with a label in it, so that its text starts at
// `left` and stands on `baseline` (root coordinates), whatever alignment the
// label uses. Text wider than `room` is made smaller.
static CGAffineTransform C9TextTransform(UIView *view, UILabel *label, UIView *root, CGFloat left, CGFloat baseline, CGFloat room) {
    CGRect frame = [view.superview convertRect:view.frame toView:root];
    CGFloat textLeft = 0.0, textWidth = frame.size.width;
    CGFloat textBaseline = C9BaselineInLabel(label);
    if (view == label) {
        textWidth = MIN([label sizeThatFits:CGSizeMake(CGFLOAT_MAX, frame.size.height)].width, frame.size.width);
        NSTextAlignment alignment = label.textAlignment;
        if (alignment == NSTextAlignmentNatural) {
            alignment = label.effectiveUserInterfaceLayoutDirection == UIUserInterfaceLayoutDirectionRightToLeft ? NSTextAlignmentRight : NSTextAlignmentLeft;
        }
        if (alignment == NSTextAlignmentCenter) textLeft = (frame.size.width - textWidth) / 2.0;
        else if (alignment == NSTextAlignmentRight) textLeft = frame.size.width - textWidth;
    } else {
        textBaseline += [label.superview convertPoint:label.frame.origin toView:view].y;
    }
    CGFloat scale = textWidth > room && room > 0.0 ? MAX(0.5, room / textWidth) : 1.0;
    // The transform works around the center of the view.
    CGFloat x = left - (CGRectGetMidX(frame) + scale * (textLeft - frame.size.width / 2.0));
    CGFloat y = baseline - (CGRectGetMidY(frame) + scale * (textBaseline - frame.size.height / 2.0));
    return CGAffineTransformMake(scale, 0, 0, scale, x, y);
}

static void C9SetLabelWeight(UILabel *label, UIFontWeight weight, NSString *weightName) {
    if ([label.font.fontName.lowercaseString containsString:weightName]) return;
    if (!savedFonts) savedFonts = [NSMapTable weakToStrongObjectsMapTable];
    if (![savedFonts objectForKey:label]) [savedFonts setObject:label.font forKey:label];
    label.font = [UIFont systemFontOfSize:label.font.pointSize weight:weight];
}

static void C9CollectTextLabels(UIView *view, NSInteger depth, NSMutableArray<UILabel *> *labels) {
    if (!view || depth > 6 || view.hidden || view.alpha < 0.05) return;
    if ([view isKindOfClass:[UILabel class]] && [(UILabel *)view text].length && view.bounds.size.width > 1.0) [labels addObject:(UILabel *)view];
    for (UIView *subview in view.subviews) C9CollectTextLabels(subview, depth + 1, labels);
}

#pragma mark - Contact photo

static const void *kPhotoViewKey = &kPhotoViewKey;
static const CGFloat kPhotoSize = 64.0;

static void C9RestyleSoon(void);
static void C9ScheduleCallStyling(UIView *root);

// The photo of the contact the call is with, or nil. It is looked up once per
// contact in the background; the screen is styled again when it is there.
static UIImage *C9CallContactPhoto(void) {
    static NSString *currentKey;
    static UIImage *currentPhoto;
    Class centerClass = NSClassFromString(@"TUCallCenter");
    Class storeClass = NSClassFromString(@"CNContactStore");
    if (![centerClass respondsToSelector:@selector(sharedInstance)] || !storeClass) return nil;
    id center = [centerClass performSelector:@selector(sharedInstance)];
    SEL frontmost = NSSelectorFromString(@"frontmostCall");
    id call = [center respondsToSelector:frontmost] ? ((id (*)(id, SEL))objc_msgSend)(center, frontmost) : nil;
    // Right after a call has ended there is none; keep what is shown.
    if (!call) return currentPhoto;
    NSString *identifier = [call respondsToSelector:NSSelectorFromString(@"contactIdentifier")] ? [call valueForKey:@"contactIdentifier"] : nil;
    id handle = [call respondsToSelector:NSSelectorFromString(@"handle")] ? [call valueForKey:@"handle"] : nil;
    NSString *number = [handle respondsToSelector:NSSelectorFromString(@"value")] ? [handle valueForKey:@"value"] : nil;
    NSString *key = [NSString stringWithFormat:@"%@|%@", identifier ?: @"", number ?: @""];
    if ([key isEqualToString:currentKey]) return currentPhoto;
    currentKey = key;
    currentPhoto = nil;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        UIImage *photo = nil;
        BOOL found = NO;
        @try {
            CNContactStore *store = [[storeClass alloc] init];
            NSArray *keys = @[@"thumbnailImageData", @"imageData"];
            CNContact *contact = identifier.length ? [store unifiedContactWithIdentifier:identifier keysToFetch:(id)keys error:nil] : nil;
            Class numberClass = NSClassFromString(@"CNPhoneNumber");
            // Calls of other apps may come with a number only.
            if (!contact && number.length >= 7 && ![number containsString:@"@"]) {
                NSPredicate *predicate = [NSClassFromString(@"CNContact") predicateForContactsMatchingPhoneNumber:[numberClass phoneNumberWithStringValue:number]];
                contact = [store unifiedContactsMatchingPredicate:predicate keysToFetch:(id)keys error:nil].firstObject;
            }
            found = contact != nil;
            NSData *data = contact.thumbnailImageData ?: contact.imageData;
            photo = data ? [UIImage imageWithData:data] : nil;
        } @catch (NSException *exception) {
            C9CallFilesChanged();
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            if (![key isEqualToString:currentKey]) return;
            C9CallLog(@"photo: %@", photo ? @"found" : found ? @"the contact has none" : @"no contact found");
            currentPhoto = photo;
            if (photo) C9RestyleSoon();
        });
    });
    return nil;
}

// iOS 9: a circle at the right, 32 pt from the edge, 12 pt lower than the name.
// Returns where the text has to end.
static CGFloat C9PlacePhoto(UIView *root, UIImage *photo, CGFloat nameMiddle) {
    UIImageView *view = objc_getAssociatedObject(root, kPhotoViewKey);
    CGFloat width = root.bounds.size.width;
    if (!photo) {
        [view removeFromSuperview];
        return width - 32.0;
    }
    if (!view) {
        view = [[UIImageView alloc] initWithFrame:CGRectMake(0, 0, kPhotoSize, kPhotoSize)];
        view.contentMode = UIViewContentModeScaleAspectFill;
        view.clipsToBounds = YES;
        view.layer.cornerRadius = kPhotoSize / 2.0;
        view.userInteractionEnabled = NO;
        objc_setAssociatedObject(view, &kOwnButtonKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(root, kPhotoViewKey, view, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (view.image != photo) view.image = photo;
    CGFloat right = width - 32.0;
    CGFloat middle = nameMiddle + 12.0;
    // The small info button of iOS 17 sits in the same corner; leave it free.
    for (UIView *sibling in root.subviews) {
        if (![sibling isKindOfClass:[UIControl class]] || sibling.hidden || sibling.alpha < 0.05 || objc_getAssociatedObject(sibling, &kOwnButtonKey)) continue;
        CGRect frame = sibling.frame;
        if (frame.size.width < 56.0 && CGRectGetMinX(frame) > width * 0.75 && CGRectIntersectsRect(frame, CGRectMake(right - kPhotoSize, middle - kPhotoSize / 2.0, kPhotoSize, kPhotoSize))) right = CGRectGetMinX(frame) - 8.0;
    }
    view.center = CGPointMake(right - kPhotoSize / 2.0, middle);
    if (view.superview != root) [root addSubview:view];
    return right - kPhotoSize - 8.0;
}

// The name at the left, the status line under it and the photo at the right.
static void C9StyleNameAndPhoto(UIView *root) {
    UIView *photoView = objc_getAssociatedObject(root, kPhotoViewKey);
    // With two calls the system shows two lines of its own, which look like
    // iOS 9 already. Only the view for a single call is changed.
    UIView *single = C9FindVisible(root, @"SingleCallParticipantLabelView", 0);
    NSMutableArray<UILabel *> *labels = [NSMutableArray array];
    C9CollectTextLabels(single, 0, labels);
    UILabel *name = nil;
    for (UILabel *label in labels) {
        if ([label.superview isKindOfClass:[UIStackView class]]) continue;
        if (!name || label.font.pointSize > name.font.pointSize) name = label;
    }
    if (!name) {
        [photoView removeFromSuperview];
        return;
    }
    UILabel *status = nil;
    for (UILabel *label in labels) if (label != name && (!status || label.font.pointSize > status.font.pointSize)) status = label;
    CGFloat baseline = root.safeAreaInsets.top + 18.0 + name.font.ascender;
    CGFloat right = root.bounds.size.width - 32.0;
    if (nameFirst) {
        C9SetLabelWeight(name, UIFontWeightLight, @"light");
        baseline = root.safeAreaInsets.top + 18.0 + name.font.ascender;
    } else {
        CGRect frame = [name.superview convertRect:name.frame toView:root];
        baseline = CGRectGetMinY(frame) + C9BaselineInLabel(name);
    }
    CGFloat nameMiddle = baseline - name.font.ascender + name.font.lineHeight / 2.0;
    if (contactPhoto) right = C9PlacePhoto(root, C9CallContactPhoto(), nameMiddle);
    else [photoView removeFromSuperview];
    if (!nameFirst) return;

    CGFloat left = 32.0;
    C9SetLabelTransform(name, CGAffineTransformIdentity);
    C9SetLabelTransform(name, C9TextTransform(name, name, root, left, baseline, right - left));
    if (!status) return;
    C9SetLabelWeight(status, UIFontWeightRegular, @"regular");
    // The status line can have an app's icon in front of it, in the same stack.
    UIView *line = [status.superview isKindOfClass:[UIStackView class]] ? status.superview : status;
    C9SetLabelTransform(line, CGAffineTransformIdentity);
    CGFloat statusBaseline = baseline + (root.bounds.size.width >= 414.0 ? 31.0 : 26.0);
    C9SetLabelTransform(line, C9TextTransform(line, status, root, left, statusBaseline, right - left));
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
        view.alpha < 0.99 ? [NSString stringWithFormat:@" alpha=%.2f%@", view.alpha, view.backgroundColor ? @" bg" : @""] : view.backgroundColor ? @" bg" : @"",
        NSStringFromClass([view.layer class])];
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

// Set on a screen that has shown a running call. Only those are styled, and
// they stay so while iOS shows the keypad, a waiting call or "Call Failed".
static const void *kWasInCallKey = &kWasInCallKey;

static UIView *C9FullScreenAncestor(UIView *view, UIView *root) {
    CGSize full = root.bounds.size;
    for (UIView *v = view.superview; v && v != root; v = v.superview) if (C9IsFullScreen(v, full)) return v;
    return root;
}

static void C9StyleCallScreen(UIView *root) {
    if (!root.window) return;
    CGFloat width = root.bounds.size.width;
    CGFloat height = root.bounds.size.height;

    // The six buttons share a container with Mute, Keypad and Speaker. Other
    // round buttons (Decline, End & Accept, Call Back...) are not part of it.
    NSMutableArray<UIControl *> *candidates = [NSMutableArray array];
    C9CollectCallButtons(root, 0, candidates);
    UIControl *sample = nil;
    BOOL gridVisible = NO;
    NSMutableArray<UIControl *> *ends = [NSMutableArray array];
    for (UIControl *button in candidates) {
        C9CallRole role = C9RoleForButton(button);
        if (role == C9CallRoleEnd) [ends addObject:button];
        if (role != C9CallRoleMute && role != C9CallRoleKeypad && role != C9CallRoleSpeaker) continue;
        BOOL visible = C9EffectivelyVisible(button, root);
        if (!sample || (visible && !gridVisible)) sample = button;
        gridVisible = gridVisible || visible;
    }
    UIView *participants = C9FindVisible(root, @"CallParticipantsView", 0);
    UIView *anchor = sample ?: participants;
    if (!anchor) return;

    // The call screen lies inside other full-screen views with controllers of
    // their own. Only the innermost one is styled: doing it in several placed
    // Contacts more than once and left it behind when the call was over.
    UIView *inner = C9FullScreenAncestor(anchor, root);
    if (inner != root) {
        C9ScheduleCallStyling(inner);
        return;
    }
    if (gridVisible && ends.count) objc_setAssociatedObject(root, kWasInCallKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (![objc_getAssociatedObject(root, kWasInCallKey) boolValue]) return;

    NSMutableDictionary<NSNumber *, UIControl *> *buttons = [NSMutableDictionary dictionary];
    if (sample) {
        for (UIControl *button in candidates) {
            if (button.superview != sample.superview) continue;
            C9CallRole role = C9RoleOrApp(button);
            if (role == C9CallRoleUnknown || role == C9CallRoleEnd || buttons[@(role)]) continue;
            buttons[@(role)] = button;
        }
    }

    // One line in the log whenever the buttons on screen change, and the whole
    // screen the first time each of those is seen.
    static NSString *loggedState;
    static NSMutableSet<NSString *> *outlined;
    NSMutableArray *shown = [NSMutableArray array];
    for (UIControl *button in candidates) {
        if (!C9EffectivelyVisible(button, root)) continue;
        [shown addObject:[NSString stringWithFormat:@"%ld=%@", (long)C9RoleOrApp(button), C9FirstSymbol(button, 0) ?: @"-"]];
    }
    NSString *state = [NSString stringWithFormat:@"six buttons %@, on screen: %@", gridVisible ? @"visible" : @"hidden", [shown componentsJoinedByString:@", "]];
    if (![state isEqualToString:loggedState]) {
        loggedState = state;
        C9CallLog(@"%@ (%.0fx%.0f)", state, width, height);
        if (!outlined) outlined = [NSMutableSet set];
        if (outlined.count < 8 && ![outlined containsObject:state]) {
            [outlined addObject:state];
            __weak UIView *weakRoot = root;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)NSEC_PER_SEC), dispatch_get_main_queue(), ^{
                UIView *view = weakRoot;
                if (view.window) C9CallLog(@"screen for: %@\n%@", state, C9OutlineTree(view, 0));
            });
        }
    }

    C9ApplyCallBackground(root, sample ?: participants);

    [UIView performWithoutAnimation:^{
        if (classicButtons) {
            for (NSNumber *role in buttons) {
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
        UILabel *addCaption = C9CaptionInside(buttons[@(C9CallRoleAdd)], 0);
        if (addCaption.text.length && ![addCaption.text isEqualToString:[[NSUserDefaults standardUserDefaults] stringForKey:kAddTitleKey]]) {
            [[NSUserDefaults standardUserDefaults] setObject:addCaption.text forKey:kAddTitleKey];
        }

        UIButton *contacts = objc_getAssociatedObject(root, kContactsButtonKey);
        UIButton *add = objc_getAssociatedObject(root, kAddButtonKey);
        if (!gridVisible || !classicLayout) {
            // Keypad, waiting call or ended call: what was added goes away and
            // End is where the system wants it.
            contacts.hidden = YES;
            add.hidden = YES;
            for (UIControl *end in ends) C9UnmoveView(end, root, C9CaptionForButton(end));
        } else {
            // iOS 9: 28 pt between the columns and 45 pt between the rows of
            // round buttons, with End alone below them.
            CGFloat diameter = sample.bounds.size.width;
            CGFloat column = MIN(diameter + 28.0, (width - diameter) / 2.0 - 8.0);
            CGFloat rowPitch = diameter + 45.0;
            CGFloat middle = height * 0.4525;
            CGPoint centers[6];
            for (NSUInteger i = 0; i < 6; i++) {
                centers[i] = CGPointMake(width / 2.0 + column * ((CGFloat)(i % 3) - 1.0), middle + (i < 3 ? -0.5 : 0.5) * rowPitch);
            }

            // The six places. With two calls Merge and Swap take the places of
            // Add and FaceTime; an app's own button (WhatsApp...) that of Contacts.
            NSArray<NSArray<NSNumber *> *> *wanted = @[@[@(C9CallRoleMute)], @[@(C9CallRoleKeypad)], @[@(C9CallRoleSpeaker)],
                                                       @[@(C9CallRoleMerge), @(C9CallRoleAdd)], @[@(C9CallRoleSwap), @(C9CallRoleFaceTime)],
                                                       @[@(C9CallRoleContacts), @(C9CallRoleApp)]];
            NSMutableDictionary<NSNumber *, UIControl *> *left = [buttons mutableCopy];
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
            for (NSUInteger i = 0; i < 6; i++) {
                UIControl *button = places[i];
                if (!button) continue;
                // Controls that include their caption are taller than the circle.
                CGPoint center = CGPointMake(centers[i].x, centers[i].y + (button.bounds.size.height - button.bounds.size.width) / 2.0);
                C9MoveCenter(button, center, root, C9CaptionForButton(button));
            }

            if (contactsButtonEnabled && !places[5]) {
                contacts = C9OwnButton(root, kContactsButtonKey, @"contacts", C9ContactsTitle(), @selector(openContacts), sample);
                C9PlaceOwnButton(contacts, root, centers[5]);
            } else contacts.hidden = YES;
            // iOS 17 gives an app's own button the place of Add.
            if (buttons[@(C9CallRoleApp)] && !places[3]) {
                add = C9OwnButton(root, kAddButtonKey, @"add", C9AddTitle(), @selector(addCall:), sample);
                C9PlaceOwnButton(add, root, centers[3]);
            } else add.hidden = YES;

            // iOS 17 has two End buttons, one with the six and one in the bottom
            // bar, and fades between them. Both go to the same place.
            for (UIControl *end in ends) {
                CGPoint center = CGPointMake(width / 2.0, height * 0.78 + (end.bounds.size.height - end.bounds.size.width) / 2.0);
                C9MoveCenter(end, center, root, C9CaptionForButton(end));
            }
        }
        C9StyleNameAndPhoto(root);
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
        for (NSValue *key in @[[NSValue valueWithPointer:kContactsButtonKey], [NSValue valueWithPointer:kAddButtonKey], [NSValue valueWithPointer:kPhotoViewKey]]) {
            [objc_getAssociatedObject(root, key.pointerValue) removeFromSuperview];
            objc_setAssociatedObject(root, key.pointerValue, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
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
    if (!moduleOn || !root) return;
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

// Runs in SpringBoard.
static void C9OpenPhone(CFNotificationCenterRef center, void *observer, CFStringRef name, const void *object, CFDictionaryRef userInfo) {
    dispatch_async(dispatch_get_main_queue(), ^{
        SpringBoard *springBoard = (SpringBoard *)[UIApplication sharedApplication];
        if ([springBoard respondsToSelector:@selector(launchApplicationWithIdentifier:suspended:)]) {
            [springBoard launchApplicationWithIdentifier:@"com.apple.mobilephone" suspended:NO];
        }
    });
}

%ctor {
    if (C9IsSpringBoard()) {
        dispatch_async(dispatch_get_main_queue(), ^{
            C9StoreIconImages();
            C9ShareWallpaper();
        });
        CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(), NULL, C9OpenPhone, CFSTR(C9_NOTIFY_OPEN_PHONE), NULL,
                                        CFNotificationSuspensionBehaviorDeliverImmediately);
        [[NSNotificationCenter defaultCenter] addObserverForName:C9SettingsDidChangeNotification object:nil queue:[NSOperationQueue mainQueue] usingBlock:^(NSNotification *note) {
            C9StoreIconImages();
            C9ShareWallpaper();
        }];
        return;
    }
    if (!C9IsInCallService()) return;
    C9CallReadSettings();
    C9CallLog(@"--- InCallService started, classic9 call module on (background %ld, layout %d, rings %d, icons %d)",
              (long)backgroundMode, classicLayout, classicButtons, classicIcons);
    NSArray *keys = CFBridgingRelease(CFPreferencesCopyKeyList((__bridge CFStringRef)C9PrefsDomain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost));
    C9CallLog(@"settings read: %lu, wallpaper: %lu bytes (%@), own icons: %@", (unsigned long)keys.count, (unsigned long)C9CallPicture().length,
              C9SettingData(@"callWallpaperImage") ? @"settings" : @"file", C9SettingData(kIconImagesKey) ? @"yes" : @"no");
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
