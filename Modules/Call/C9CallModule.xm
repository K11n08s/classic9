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
static BOOL darkBackground;
static BOOL dumpArmed;

static void C9CallReadSettings(void) {
    classicButtons = C9SettingBool(@"callRingButtons", YES);
    classicLayout = C9SettingBool(@"callClassicLayout", YES);
    nameFirst = C9SettingBool(@"callNameFirst", YES);
    darkBackground = C9SettingBool(@"callDarkBackground", YES);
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

// Round call buttons: controls at least 56 pt wide whose circle is their width.
static void C9CollectCallButtons(UIView *view, NSInteger depth, NSMutableDictionary<NSNumber *, UIControl *> *buttons) {
    if (!view || depth > 16) return;
    if ([view isKindOfClass:[UIControl class]] && !view.hidden) {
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

static void C9MoveCenter(UIView *view, CGPoint target, UIView *root, UILabel *caption) {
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

static BOOL C9ContainsContent(UIView *view, NSInteger depth) {
    if (!view || depth > 8) return NO;
    if ([view isKindOfClass:[UILabel class]] || [view isKindOfClass:[UIControl class]]) return YES;
    for (UIView *subview in view.subviews) if (C9ContainsContent(subview, depth + 1)) return YES;
    return NO;
}

static UIImage *C9CustomCallBackground(void) {
    for (NSString *name in @[@"call-background.jpg", @"call-background.jpeg", @"call-background.png"]) {
        UIImage *image = [UIImage imageWithContentsOfFile:[kCustomBackgroundFolder stringByAppendingPathComponent:name]];
        if (image) return image;
    }
    return nil;
}

// iOS 9 drew the call over a dark, blurred backdrop. The iOS 17 gray gradient
// (or contact poster) is hidden and replaced with black, or with a blurred
// custom image when one is provided.
static void C9ApplyCallBackground(UIView *root) {
    UIView *backdrop = objc_getAssociatedObject(root, kBackgroundKey);
    if (!darkBackground) {
        [backdrop removeFromSuperview];
        return;
    }
    if (!backdrop) {
        backdrop = [[UIView alloc] init];
        backdrop.userInteractionEnabled = NO;
        backdrop.backgroundColor = [UIColor blackColor];
        UIImage *custom = C9CustomCallBackground();
        if (custom) {
            UIImageView *imageView = [[UIImageView alloc] initWithImage:custom];
            imageView.contentMode = UIViewContentModeScaleAspectFill;
            imageView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
            UIVisualEffectView *blur = [[UIVisualEffectView alloc] initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleDark]];
            blur.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
            [backdrop addSubview:imageView];
            [backdrop addSubview:blur];
        }
        objc_setAssociatedObject(root, kBackgroundKey, backdrop, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    CGSize full = root.bounds.size;
    for (UIView *subview in root.subviews) {
        if (subview == backdrop) continue;
        BOOL fullScreen = subview.bounds.size.width >= full.width * 0.95 && subview.bounds.size.height >= full.height * 0.95;
        if (fullScreen && !C9ContainsContent(subview, 0)) subview.alpha = 0.0;
    }
    backdrop.frame = root.bounds;
    for (UIView *child in backdrop.subviews) child.frame = backdrop.bounds;
    if (backdrop.superview != root) [root insertSubview:backdrop atIndex:0];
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
    C9ApplyCallBackground(root);

    [UIView performWithoutAnimation:^{
        CGFloat diameter = end.bounds.size.width;

        if (classicButtons) {
            for (NSNumber *role in buttons) {
                if (role.integerValue == C9CallRoleEnd) continue;
                UIControl *button = buttons[role];
                C9ApplyRingStyle(button, button.bounds.size.width);
                C9SetRingFilled(button, button.isSelected, NO);
                // Active buttons are white with a dark icon on iOS 9.
                UIColor *tint = button.isSelected ? [UIColor blackColor] : [UIColor whiteColor];
                if (![button.tintColor isEqual:tint]) button.tintColor = tint;
            }
        }

        if (classicLayout) {
            CGFloat column = width * 0.29;
            CGFloat rowOne = height * 0.48;
            CGFloat rowTwo = rowOne + diameter + 42.0;
            NSArray<NSNumber *> *grid = @[@(C9CallRoleMute), @(C9CallRoleKeypad), @(C9CallRoleSpeaker),
                                          @(C9CallRoleAdd), @(C9CallRoleFaceTime), @(C9CallRoleContacts)];
            for (NSUInteger i = 0; i < grid.count; i++) {
                UIControl *button = buttons[grid[i]];
                if (!button) continue;
                CGFloat x = width / 2.0 + column * ((CGFloat)(i % 3) - 1.0);
                CGFloat y = i < 3 ? rowOne : rowTwo;
                // Controls that include their caption are taller than the circle.
                y += (button.bounds.size.height - button.bounds.size.width) / 2.0;
                C9MoveCenter(button, CGPointMake(x, y), root, C9CaptionForButton(button));
            }
            CGFloat endY = height - root.safeAreaInsets.bottom - 50.0 - diameter / 2.0;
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
            if (!status) return;
            CGRect statusFrame = [status.superview convertRect:status.frame toView:root];
            CGFloat gap = MAX(2.0, CGRectGetMinY(nameFrame) - CGRectGetMaxY(statusFrame));
            name.transform = CGAffineTransformMakeTranslation(0, CGRectGetMinY(statusFrame) - CGRectGetMinY(nameFrame));
            status.transform = CGAffineTransformMakeTranslation(0, nameFrame.size.height + gap);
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
    [out writeToFile:kCallDumpPath atomically:YES encoding:NSUTF8StringEncoding error:nil];
}

static void C9CallDumpArmed(CFNotificationCenterRef center, void *observer, CFStringRef name, const void *object, CFDictionaryRef userInfo) {
    dumpArmed = YES;
}

%group C9Call

%hook UIViewController
- (void)viewDidLayoutSubviews {
    %orig;
    NSString *name = NSStringFromClass([self class]);
    if (!([name hasPrefix:@"PH"] || [name hasPrefix:@"ICS"])) return;
    UIView *root = self.view;
    if (root.bounds.size.width < root.window.bounds.size.width * 0.9) return;
    C9StyleCallScreen(root);
    if (dumpArmed) {
        dumpArmed = NO;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ C9WriteCallDump(root); });
    }
}
%end

%end

%ctor {
    if (!C9IsInCallService() || !C9TweakEnabled() || !C9SettingBool(@"callEnabled", YES)) return;
    C9CallReadSettings();
    %init(C9Call);
    [[NSNotificationCenter defaultCenter] addObserverForName:C9SettingsDidChangeNotification object:nil queue:[NSOperationQueue mainQueue] usingBlock:^(NSNotification *note) {
        C9CallReadSettings();
    }];
    CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(), NULL, C9CallDumpArmed,
                                    CFSTR(C9_NOTIFY_CALL_DUMP_ARM), NULL, CFNotificationSuspensionBehaviorDeliverImmediately);
}
