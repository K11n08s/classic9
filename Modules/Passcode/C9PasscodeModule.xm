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
    // The key's own views cover anything drawn below them, so the ring goes on top.
    C9BringRingToFront(key);
}

// The keypad does not send the usual button events: it tracks touches itself
// and only marks the key as highlighted. The ring follows that state. The fill
// is translucent, as on iOS 9, so the white digit stays readable.
static void C9KeyHighlightChanged(UIControl *key, BOOL highlighted) {
    C9SetRingFilledAlpha(key, highlighted, 0.3, !highlighted);
}

%group C9Passcode

%hook SBPasscodeNumberPadButton
- (void)layoutSubviews {
    %orig;
    C9StyleKey((UIControl *)self);
}
- (void)setHighlighted:(BOOL)highlighted {
    %orig;
    C9KeyHighlightChanged((UIControl *)self, highlighted);
}
- (void)touchesBegan:(NSSet *)touches withEvent:(UIEvent *)event {
    %orig;
    C9KeyHighlightChanged((UIControl *)self, YES);
}
- (void)touchesEnded:(NSSet *)touches withEvent:(UIEvent *)event {
    %orig;
    C9KeyHighlightChanged((UIControl *)self, NO);
}
- (void)touchesCancelled:(NSSet *)touches withEvent:(UIEvent *)event {
    %orig;
    C9KeyHighlightChanged((UIControl *)self, NO);
}
%end

// The keypad itself handles the touches on iOS 17 and highlights the key under
// the finger; the key's own touch methods may never run.
%hook TPNumberPadButton
- (void)setHighlighted:(BOOL)highlighted {
    %orig;
    if ([NSStringFromClass([self class]) isEqualToString:@"SBPasscodeNumberPadButton"]) {
        C9KeyHighlightChanged((UIControl *)self, highlighted);
    }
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
    if (!C9IsSpringBoard() || !C9TweakEnabled() || !C9SettingBool(@"passcodeEnabled", YES)) return;
    %init(C9Passcode);
}
