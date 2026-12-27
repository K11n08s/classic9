// Call module: iOS 9 style in-call screen.
//
// The call screen runs in InCallService. On iOS 17 the status line sits above
// the name and the six round buttons (End included) fill the bottom of the
// screen. iOS 9 shows:
//   - the name first, in a thin font, with the status line underneath
//   - thin white ring buttons in the middle of the screen:
//       Mute     Keypad    Speaker
//       Add      FaceTime  Contacts
//   - the red End button on its own at the bottom
// Buttons are recognized by their SF Symbol, so any language works.
// Everything is moved with transforms; the system layout is left alone.

#import "C9Core.h"
#import "C9RingButton.h"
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
};

static BOOL classicButtons;
static BOOL classicLayout;
static BOOL nameFirst;
static const CGFloat kCallRingLine = 1.2;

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
    if ([symbol containsString:@"mic"]) return C9CallRoleMute;
    if ([symbol containsString:@"circle.grid"] || [symbol containsString:@"keypad"] || [symbol containsString:@"number"]) return C9CallRoleKeypad;
    if ([symbol containsString:@"speaker"] || [symbol containsString:@"airplayaudio"] || [symbol containsString:@"airpods"] ||
        [symbol containsString:@"headphones"] || [symbol containsString:@"hifispeaker"]) return C9CallRoleSpeaker;
    if ([symbol containsString:@"video"]) return C9CallRoleFaceTime;
    if ([symbol containsString:@"person"] && [symbol containsString:@"plus"]) return C9CallRoleAdd;
    if ([symbol containsString:@"person"]) return C9CallRoleContacts;
    return C9CallRoleUnknown;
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
    caption.transform = CGAffineTransformIdentity;
    CGPoint resting = C9RestingCenter(view, root);
    // Translate in the superview's space; scale between spaces is 1 here.
    CGAffineTransform move = CGAffineTransformMakeTranslation(target.x - resting.x, target.y - resting.y);
    view.transform = move;
    caption.transform = move;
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

static UIView *C9BackdropHost(UIView *view, CGSize full, NSInteger depth, UIView *backdrop) {
    if (depth >= 4) return view;
    UIView *first = nil;
    for (UIView *subview in view.subviews) {
        if (subview == backdrop || subview.hidden) continue;
        first = subview;
        break;
    }
    if (!first || C9IsPlainBackground(first)) return view;
    BOOL fullScreen = first.bounds.size.width >= full.width * 0.95 && first.bounds.size.height >= full.height * 0.95;
    if (!fullScreen || !C9HoldsCallContent(first, 0)) return view;
    return C9BackdropHost(first, full, depth + 1, backdrop);
}

// iOS 9 drew the call over a dark blur of the wallpaper. The backdrop is put
// right under the lowest view that holds call content, so the iOS 17 gray
// gradient or poster below it is covered, while nothing of the system is hidden
// or changed. A picture chosen in Settings replaces the wallpaper.
static void C9ApplyCallBackground(UIView *root) {
    UIView *backdrop = objc_getAssociatedObject(root, kBackgroundKey);
    if (backgroundMode == 0) {
        [backdrop removeFromSuperview];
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
    // The gray gradient often sits a level or two down, inside full-screen
    // containers, not in the root itself. Go down while the first view is
    // such a container, so the backdrop ends up just above that gradient.
    UIView *host = C9BackdropHost(root, root.bounds.size, 0, backdrop);
    if (backdrop.superview && backdrop.superview != host) [backdrop removeFromSuperview];
    root = host;
    backdrop.frame = root.bounds;
    for (UIView *child in backdrop.subviews) child.frame = backdrop.bounds;

    // Only a leading run of plain background views (an image, a blur, a
    // gradient, a poster) with nothing inside may end up below the backdrop.
    // Anything else, even an empty container, stays above it.
    NSUInteger index = 0;
    for (UIView *subview in root.subviews) {
        if (subview == backdrop) continue;
        if (!C9IsPlainBackground(subview) || C9HoldsCallContent(subview, 0)) break;
        index++;
    }
    if (backdrop.superview != root) [root insertSubview:backdrop atIndex:index];
    else if ([root.subviews indexOfObject:backdrop] != index) {
        [backdrop removeFromSuperview];
        [root insertSubview:backdrop atIndex:index];
    }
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
    UIImageSymbolConfiguration *config = [UIImageSymbolConfiguration configurationWithPointSize:30 weight:UIImageSymbolWeightLight];
    UIImageView *icon = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"person.fill" withConfiguration:config]];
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

#pragma mark - Name and status

// Moves a label so its text starts at `left` and its top sits at `top`
// (root coordinates), whatever alignment the label itself uses.
static CGAffineTransform C9LeftAlignedTransform(UILabel *label, UIView *root, CGFloat left, CGFloat top) {
    CGRect frame = [label.superview convertRect:label.frame toView:root];
    CGFloat textWidth = MIN([label sizeThatFits:CGSizeMake(CGFLOAT_MAX, frame.size.height)].width, frame.size.width);
    CGFloat textLeft = frame.origin.x;
    NSTextAlignment alignment = label.textAlignment;
    if (alignment == NSTextAlignmentNatural) {
        alignment = label.effectiveUserInterfaceLayoutDirection == UIUserInterfaceLayoutDirectionRightToLeft ? NSTextAlignmentRight : NSTextAlignmentLeft;
    }
    if (alignment == NSTextAlignmentCenter) textLeft += (frame.size.width - textWidth) / 2.0;
    else if (alignment == NSTextAlignmentRight) textLeft += frame.size.width - textWidth;
    return CGAffineTransformMakeTranslation(left - textLeft, top - frame.origin.y);
}

#pragma mark - iOS 9 icons

static NSString *C9ClassicSymbol(C9CallRole role, NSString *current) {
    switch (role) {
        case C9CallRoleMute: return @"mic.slash";
        case C9CallRoleKeypad: return @"circle.grid.3x3.fill";
        // Keep AirPods and other audio routes; only the plain speaker changes.
        case C9CallRoleSpeaker: return [current containsString:@"speaker"] ? @"speaker.wave.3" : nil;
        case C9CallRoleAdd: return @"plus";
        case C9CallRoleFaceTime: return @"video.fill";
        case C9CallRoleContacts: return @"person.fill";
        default: return nil;
    }
}

static UIImageView *C9SymbolImageView(UIView *view, NSInteger depth) {
    if (!view || depth > 6) return nil;
    if ([view isKindOfClass:[UIImageView class]] && C9SymbolName(((UIImageView *)view).image)) return (UIImageView *)view;
    for (UIView *subview in view.subviews) {
        UIImageView *found = C9SymbolImageView(subview, depth + 1);
        if (found) return found;
    }
    return nil;
}

static const void *kIconSwapsKey = &kIconSwapsKey;

static void C9ApplyClassicIcon(UIControl *button, C9CallRole role) {
    UIImageView *imageView = C9SymbolImageView(button, 0);
    NSString *current = C9SymbolName(imageView.image);
    NSString *symbol = C9ClassicSymbol(role, current ?: @"");
    if (!imageView || !symbol || [current isEqualToString:symbol]) return;
    // If the system keeps putting its own icon back, stop after a few tries
    // instead of fighting it on every layout pass.
    NSInteger swaps = [objc_getAssociatedObject(imageView, kIconSwapsKey) integerValue];
    if (swaps >= 3) return;
    objc_setAssociatedObject(imageView, kIconSwapsKey, @(swaps + 1), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    UIImageSymbolConfiguration *config = [UIImageSymbolConfiguration configurationWithPointSize:30 weight:UIImageSymbolWeightLight];
    UIImage *image = [UIImage systemImageNamed:symbol withConfiguration:config];
    if (image) imageView.image = [image imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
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
static void C9ClearButtonDisc(UIControl *button) {
    UIImageView *glyph = C9SymbolImageView(button, 0);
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
            if (sibling == v || [sibling isKindOfClass:[UILabel class]]) continue;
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
    static NSUInteger styled = 0;
    if (styled++ < 5) {
        NSMutableArray *roles = [NSMutableArray array];
        for (NSNumber *role in buttons) [roles addObject:role];
        C9CallLog(@"styling %@ (%.0fx%.0f), buttons %@", NSStringFromClass([root class]), width, height, [roles componentsJoinedByString:@","]);
        if (styled == 1) C9CallLog(@"top of the call screen:\n%@", C9OutlineTree(root, 0));
    }
    C9ApplyCallBackground(root);

    [UIView performWithoutAnimation:^{
        if (classicButtons) {
            for (NSNumber *role in buttons) {
                if (role.integerValue == C9CallRoleEnd) continue;
                UIControl *button = buttons[role];
                if (classicIcons) C9ApplyClassicIcon(button, (C9CallRole)role.integerValue);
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
            // Positions measured from the iOS 9 call screen.
            CGFloat column = width * 0.275;
            CGFloat rowOne = height * 0.384;
            CGFloat rowTwo = height * 0.564;
            NSArray<NSNumber *> *grid = @[@(C9CallRoleMute), @(C9CallRoleKeypad), @(C9CallRoleSpeaker),
                                          @(C9CallRoleAdd), @(C9CallRoleFaceTime), @(C9CallRoleContacts)];
            UIControl *sample = buttons[@(C9CallRoleMute)] ?: buttons[@(C9CallRoleKeypad)] ?: buttons[@(C9CallRoleSpeaker)];
            UIButton *contacts = objc_getAssociatedObject(root, kContactsButtonKey);
            if (contactsButtonEnabled && !buttons[@(C9CallRoleContacts)] && sample) {
                contacts = C9ContactsButton(root, sample);
                if (contacts.superview != root) [root addSubview:contacts];
                CGFloat x = width / 2.0 + column;
                CGFloat y = rowTwo + (contacts.bounds.size.height - contacts.bounds.size.width) / 2.0;
                contacts.center = CGPointMake(x, y);
                contacts.hidden = !C9EffectivelyVisible(sample, root);
            } else {
                [contacts removeFromSuperview];
            }
            for (NSUInteger i = 0; i < grid.count; i++) {
                UIControl *button = buttons[grid[i]];
                if (!button) continue;
                CGFloat x = width / 2.0 + column * ((CGFloat)(i % 3) - 1.0);
                CGFloat y = i < 3 ? rowOne : rowTwo;
                // Controls that include their caption are taller than the circle.
                y += (button.bounds.size.height - button.bounds.size.width) / 2.0;
                C9MoveCenter(button, CGPointMake(x, y), root, C9CaptionForButton(button));
            }
            CGFloat endY = height * 0.817;
            endY += (end.bounds.size.height - end.bounds.size.width) / 2.0;
            C9MoveCenter(end, CGPointMake(width / 2.0, endY), root, C9CaptionForButton(end));
        }

        if (nameFirst) {
            NSMutableArray<UILabel *> *labels = [NSMutableArray array];
            C9CollectLabels(root, 0, height * 0.4, root, labels);
            UILabel *name = nil;
            for (UILabel *label in labels) if (!name || label.font.pointSize > name.font.pointSize) name = label;
            if (!name) return;
            UILabel *status = nil;
            name.transform = CGAffineTransformIdentity;
            CGRect nameFrame = [name.superview convertRect:name.frame toView:root];
            for (UILabel *label in labels) {
                if (label == name) continue;
                label.transform = CGAffineTransformIdentity;
                CGRect frame = [label.superview convertRect:label.frame toView:root];
                BOOL above = CGRectGetMaxY(frame) <= CGRectGetMinY(nameFrame) + 4.0 && CGRectGetMinY(nameFrame) - CGRectGetMaxY(frame) < 40.0;
                if (above && (!status || CGRectGetMaxY(frame) > CGRectGetMaxY([status.superview convertRect:status.frame toView:root]))) status = label;
            }
            if (![name.font.fontName.lowercaseString containsString:@"thin"]) {
                name.font = [UIFont systemFontOfSize:name.font.pointSize weight:UIFontWeightThin];
            }
            // iOS 9: name at the top left in a thin font, status line right under it.
            CGFloat left = 32.0;
            CGFloat top = root.safeAreaInsets.top + 18.0;
            name.transform = C9LeftAlignedTransform(name, root, left, top);
            if (!status) return;
            status.transform = CGAffineTransformIdentity;
            CGFloat statusTop = top + nameFrame.size.height - 2.0;
            status.transform = C9LeftAlignedTransform(status, root, left, statusTop);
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
static void C9RestoreCallScreen(UIView *root) {
    [objc_getAssociatedObject(root, kBackgroundKey) removeFromSuperview];
    objc_setAssociatedObject(root, kBackgroundKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [objc_getAssociatedObject(root, kContactsButtonKey) removeFromSuperview];
    for (UIView *view in C9MovedViews(root)) view.transform = CGAffineTransformIdentity;
    [C9MovedViews(root) removeAllObjects];
}

static void C9RestoreAllCallScreens(void) {
    for (UIView *root in styledRoots) C9RestoreCallScreen(root);
    [styledRoots removeAllObjects];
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
        @try {
            C9StyleCallScreen(view);
        } @catch (NSException *exception) {
            C9CallLog(@"styling failed: %@", exception);
        }
    });
}

%group C9Call

%hook UIView
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    NSHashTable<UIView *> *moved = objc_getAssociatedObject(self, kMovedViewsKey);
    if (moved.count) {
        for (UIView *view in moved) {
            if (view.hidden || view.alpha < 0.01 || !view.userInteractionEnabled || view.window != self.window) continue;
            CGPoint local = [self convertPoint:point toView:view];
            if (![view pointInside:local withEvent:event]) continue;
            UIView *hit = [view hitTest:local withEvent:event];
            if (hit) return hit;
        }
    }
    return %orig;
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
    if (!C9IsInCallService()) return;
    C9CallReadSettings();
    C9CallLog(@"--- InCallService started, classic9 call module on (background %ld, layout %d, rings %d, icons %d)",
              (long)backgroundMode, classicLayout, classicButtons, classicIcons);
    %init(C9Call);
    [[NSNotificationCenter defaultCenter] addObserverForName:C9SettingsDidChangeNotification object:nil queue:[NSOperationQueue mainQueue] usingBlock:^(NSNotification *note) {
        C9CallReadSettings();
        // Turning the module off takes effect at once, without a restart.
        if (!moduleOn) C9RestoreAllCallScreens();
        else for (UIView *root in styledRoots) C9RestoreCallScreen(root);
    }];
    CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(), NULL, C9CallDumpArmed,
                                    CFSTR(C9_NOTIFY_CALL_DUMP_ARM), NULL, CFNotificationSuspensionBehaviorDeliverImmediately);
}
