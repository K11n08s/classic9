// Passcode module: iOS 9 style passcode keypad.
// On iOS 17 each key (SBPasscodeNumberPadButton, 112 x 108) holds a round
// 88 pt view at 15% white that paints the gray fill. iOS 9 keys were a thin
// white ring that filled while touched. The fill view is hidden and a ring of
// the same size is drawn in its place. Emergency and Cancel are plain text
// buttons on iOS 9 and are left alone.

#import "C9Core.h"
#import "C9RingButton.h"

static const CGFloat kRingLine = 1.2;

// The round fill view inside a key, or nil.
static UIView *C9KeyCircle(UIControl *key) {
    for (UIView *subview in key.subviews) {
        CGSize size = subview.bounds.size;
        if (size.width >= 50.0 && fabs(size.width - size.height) < 4.0) return subview;
    }
    return nil;
}

static void C9StyleKey(UIControl *key) {
    UIView *circle = C9KeyCircle(key);
    CGFloat diameter = circle ? circle.bounds.size.width : MIN(key.bounds.size.width, key.bounds.size.height) * 0.81;
    if (diameter < 40.0) return; // not laid out yet
    circle.hidden = YES;
    C9ApplyRingStyleWithLine(key, diameter, kRingLine, [UIColor colorWithWhite:1.0 alpha:0.9]);
    C9AddTouchHighlight(key);
}

%group C9Passcode

%hook SBPasscodeNumberPadButton
- (void)layoutSubviews {
    %orig;
    C9StyleKey((UIControl *)self);
}
%end

// Style every key whenever the keypad lays out, so no key is missed.
%hook SBUIPasscodeLockNumberPad
- (void)layoutSubviews {
    %orig;
    NSMutableArray<UIView *> *queue = [NSMutableArray arrayWithObject:self];
    for (NSUInteger visited = 0; queue.count && visited < 200; visited++) {
        UIView *view = queue.firstObject;
        [queue removeObjectAtIndex:0];
        if ([NSStringFromClass([view class]) isEqualToString:@"SBPasscodeNumberPadButton"]) {
            C9StyleKey((UIControl *)view);
            continue;
        }
        [queue addObjectsFromArray:view.subviews];
    }
}
%end

%end

%ctor {
    if (!C9IsSpringBoard() || !C9TweakEnabled() || !C9SettingBool(@"passcodeEnabled", NO)) return;
    %init(C9Passcode);
}
