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
        BOOL keySized = size.width >= 50.0 && size.width <= 120.0 && fabs(size.width - size.height) < 12.0;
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

static void C9StyleKey(UIControl *key);

static void C9StylePasscodePad(UIView *pad) {
    NSMutableArray<UIControl *> *keys = [NSMutableArray array];
    C9CollectKeys(pad, 0, keys);
    for (UIControl *key in keys) C9StyleKey(key);
}

static void C9StyleKey(UIControl *key) {
    CGSize size = key.bounds.size;
    if (size.width < 50.0 || size.width > 120.0) return; // not laid out yet
    C9ApplyRingStyle(key, MIN(size.width, size.height));
    C9AddTouchHighlight(key);
    if (thinDigits) C9ThinDigits(key, 0);
}

%group C9Passcode

// Keys are sized after the keypad lays out, so style them in their own layout
// pass, and once more on the next run loop for the keypad as a whole.
%hook SBUIPasscodeLockNumberPad
- (void)layoutSubviews {
    %orig;
    __weak UIView *weakPad = self;
    dispatch_async(dispatch_get_main_queue(), ^{ C9StylePasscodePad(weakPad); });
}
%end

%hook SBPasscodeNumberPadButton
- (void)layoutSubviews {
    %orig;
    C9StyleKey((UIControl *)self);
}
%end

%hook TPNumberPadButton
- (void)layoutSubviews {
    %orig;
    C9StyleKey((UIControl *)self);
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
