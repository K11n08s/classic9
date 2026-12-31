// Passcode module: iOS 9 style passcode keypad.
// On iOS 17 each key (SBPasscodeNumberPadButton, 112 x 108) holds a round
// 88 pt view at 15% white that paints the gray fill. iOS 9 keys were a thin
// white ring that filled while touched. The fill view is hidden and a ring of
// the same size is drawn in its place. Emergency and Cancel are plain text
// buttons on iOS 9 and are left alone.

#import "C9Core.h"
#import "C9RingButton.h"
#import <objc/runtime.h>

@interface C9PasscodeKey : UIControl // what is used of SBPasscodeNumberPadButton
- (NSString *)stringCharacter;
- (CALayer *)glyphLayer;
- (CALayer *)highlightedGlyphLayer;
@end

static const CGFloat kRingLine = 1.2;

// The round fill view inside a key, or nil.
static UIView *C9KeyCircle(UIControl *key) {
    for (UIView *subview in key.subviews) {
        CGSize size = subview.bounds.size;
        if (size.width >= 50.0 && fabs(size.width - size.height) < 4.0) return subview;
    }
    return nil;
}

#pragma mark - Digits

// Measured on the iOS 9.3.5 keypad images, for a 75 pt ring: digits in San
// Francisco Thin 36 pt, letters 9.3 pt spaced 2 pt apart. Positions are from the
// middle of the ring. The system font of iOS 17 has the same Thin weight.
static const CGFloat kReferenceRing = 75.0;

static NSString *C9KeyLetters(NSString *digit) {
    NSArray<NSString *> *letters = @[@"", @"", @"ABC", @"DEF", @"GHI", @"JKL", @"MNO", @"PQRS", @"TUV", @"WXYZ"];
    return letters[digit.integerValue];
}

static void C9DrawCentered(NSString *text, UIFont *font, CGFloat spacing, CGFloat middle, CGFloat capTop) {
    NSDictionary *attributes = @{NSFontAttributeName: font, NSForegroundColorAttributeName: [UIColor whiteColor], NSKernAttributeName: @(spacing)};
    CGFloat width = [text sizeWithAttributes:attributes].width - spacing;
    [text drawAtPoint:CGPointMake(middle - width / 2.0, capTop - (font.ascender - font.capHeight)) withAttributes:attributes];
}

static UIImage *C9KeyImage(NSString *digit, CGFloat diameter) {
    static NSCache<NSString *, UIImage *> *cache;
    if (!cache) cache = [[NSCache alloc] init];
    BOOL bold = UIAccessibilityIsBoldTextEnabled();
    NSString *name = [NSString stringWithFormat:@"%@-%.1f-%d", digit, diameter, bold];
    UIImage *image = [cache objectForKey:name];
    if (image) return image;
    CGFloat scale = diameter / kReferenceRing, middle = diameter / 2.0;
    UIFont *digitFont = [UIFont systemFontOfSize:36.0 * scale weight:bold ? UIFontWeightRegular : UIFontWeightThin];
    UIFont *letterFont = [UIFont systemFontOfSize:9.3 * scale weight:bold ? UIFontWeightSemibold : UIFontWeightRegular];
    UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(diameter, diameter)];
    image = [renderer imageWithActions:^(UIGraphicsImageRendererContext *context) {
        BOOL zero = [digit isEqualToString:@"0"]; // stands in the middle
        CGFloat capTop = zero ? middle - digitFont.capHeight / 2.0 : middle - 18.5 * scale;
        C9DrawCentered(digit, digitFont, 0.0, middle, capTop);
        NSString *letters = C9KeyLetters(digit);
        if (letters.length) C9DrawCentered(letters, letterFont, 2.0 * scale, middle, middle + 13.2 * scale);
    }];
    [cache setObject:image forKey:name];
    return image;
}

// Lays our digit over the key. The system's own digit is masked, because its
// opacity changes with every touch.
static void C9StyleDigit(UIControl *control, CGFloat diameter) {
    static const void *kDigitKey = &kDigitKey;
    C9PasscodeKey *key = (C9PasscodeKey *)control;
    if (![key respondsToSelector:@selector(stringCharacter)] || ![key respondsToSelector:@selector(glyphLayer)]) return;
    NSString *digit = [key stringCharacter];
    CALayer *systemDigit = [key glyphLayer];
    if (!systemDigit || digit.length != 1 || ![@"0123456789" containsString:digit]) return;
    CALayer *layer = objc_getAssociatedObject(key, kDigitKey);
    if (!layer) {
        layer = [CALayer layer];
        layer.zPosition = 51.0; // above the ring
        objc_setAssociatedObject(key, kDigitKey, layer, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    CALayer *pressedDigit = [key respondsToSelector:@selector(highlightedGlyphLayer)] ? [key highlightedGlyphLayer] : nil;
    UIImage *image = C9KeyImage(digit, diameter);
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    if (!systemDigit.mask) systemDigit.mask = [CALayer layer];
    if (pressedDigit && !pressedDigit.mask) pressedDigit.mask = [CALayer layer];
    layer.contentsScale = image.scale;
    layer.contents = (__bridge id)image.CGImage;
    CGSize size = key.bounds.size;
    layer.bounds = CGRectMake(0.0, 0.0, diameter, diameter);
    // The same place as the ring in C9RingButton.
    layer.position = CGPointMake(size.width / 2.0, size.height < size.width * 1.2 ? size.height / 2.0 : diameter / 2.0);
    if (layer.superlayer != key.layer) [key.layer addSublayer:layer];
    [CATransaction commit];
}

static void C9StyleKey(UIControl *key) {
    UIView *circle = C9KeyCircle(key);
    CGFloat diameter = circle ? circle.bounds.size.width : MIN(key.bounds.size.width, key.bounds.size.height) * 0.81;
    if (diameter < 40.0) return; // not laid out yet
    circle.hidden = YES;
    C9ApplyRingStyleWithLine(key, diameter, kRingLine, [UIColor colorWithWhite:1.0 alpha:0.9]);
    // The key's own views cover anything drawn below them, so the ring goes on top.
    C9BringRingToFront(key);
    C9StyleDigit(key, diameter);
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
