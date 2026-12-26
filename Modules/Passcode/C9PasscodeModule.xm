// Passcode module: iOS 9 style passcode keypad.
// The filled circular keys of iOS 15-17 become thin white rings that fill
// while touched, and the digits use a thin font like iOS 9.

#import "C9Core.h"
#import "C9RingButton.h"

static BOOL thinDigits;

static void C9PasscodeReadSettings(void) {
    thinDigits = C9SettingBool(@"passcodeThinDigits", YES);
}

static void C9CollectKeys(UIView *view, NSInteger depth, NSMutableArray<UIControl *> *keys) {
    if (!view || depth > 8) return;
    if ([view isKindOfClass:[UIControl class]]) {
        CGSize size = view.bounds.size;
        BOOL keySized = size.width >= 60.0 && size.width <= 100.0 && fabs(size.width - size.height) < 8.0;
        if (keySized) {
            [keys addObject:(UIControl *)view];
            return;
        }
    }
    for (UIView *subview in view.subviews) C9CollectKeys(subview, depth + 1, keys);
}

static void C9ThinDigits(UIView *view, NSInteger depth) {
    if (depth > 4) return;
    for (UIView *subview in view.subviews) {
        if ([subview isKindOfClass:[UILabel class]]) {
            UILabel *label = (UILabel *)subview;
            NSString *text = label.text;
            BOOL isDigit = text.length == 1 && [[NSCharacterSet decimalDigitCharacterSet] characterIsMember:[text characterAtIndex:0]];
            if (isDigit && label.font.pointSize > 20.0 && ![label.font.fontName.lowercaseString containsString:@"thin"]) {
                label.font = [UIFont systemFontOfSize:label.font.pointSize weight:UIFontWeightThin];
            }
        }
        C9ThinDigits(subview, depth + 1);
    }
}

static void C9StylePasscodePad(UIView *pad) {
    NSMutableArray<UIControl *> *keys = [NSMutableArray array];
    C9CollectKeys(pad, 0, keys);
    for (UIControl *key in keys) {
        C9ApplyRingStyle(key, key.bounds.size.width);
        C9AddTouchHighlight(key);
        if (thinDigits) C9ThinDigits(key, 0);
    }
}

%group C9Passcode

%hook SBUIPasscodeLockNumberPad
- (void)layoutSubviews {
    %orig;
    C9StylePasscodePad(self);
}
%end

%end

%ctor {
    if (!C9IsSpringBoard() || !C9TweakEnabled() || !C9SettingBool(@"passcodeEnabled", YES)) return;
    C9PasscodeReadSettings();
    %init(C9Passcode);
    [[NSNotificationCenter defaultCenter] addObserverForName:C9SettingsDidChangeNotification object:nil queue:[NSOperationQueue mainQueue] usingBlock:^(NSNotification *note) {
        C9PasscodeReadSettings();
    }];
}
