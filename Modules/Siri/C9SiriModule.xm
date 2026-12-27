// Siri module: full-screen iOS 9 style Siri.
// iOS 17 shows Siri as a small glowing orb over whatever is on screen. iOS 9
// covered the whole screen with a dark blur, greeted you with centered thin
// text and drew a colorful wave at the bottom. Siri's own window lives in
// SpringBoard; this module puts that backdrop underneath its content.

#import "C9Core.h"
#import <objc/runtime.h>
#import <QuartzCore/QuartzCore.h>
#import <notify.h>
#import <substrate.h>

static NSString *promptText;
static BOOL showPrompt;
static BOOL showWave;

static void C9SiriReadSettings(void) {
    promptText = C9SettingString(@"siriPrompt", @"What can I help you with?");
    showPrompt = C9SettingBool(@"siriShowPrompt", YES);
    showWave = C9SettingBool(@"siriShowWave", YES);
}

#pragma mark - Speech level

// Siri measures the microphone to animate its orb. Those calls are picked up
// in whichever process makes them and shared as a Darwin notification state
// (level 0...1000), so the wave in SpringBoard can follow your voice.
static const char *kSiriLevelName = "com.classic9/siriLevel";
static int levelToken = -1;
static CFAbsoluteTime lastLevelTime;

static void C9PublishLevel(double value) {
    double level = value < 0.0 ? (value + 60.0) / 60.0 : value; // dB or 0...1
    if (level > 1.0 && level <= 100.0 && value > 1.0) level = value / 100.0;
    level = MAX(0.0, MIN(1.0, level));
    if (levelToken < 0 && notify_register_check(kSiriLevelName, &levelToken) != NOTIFY_STATUS_OK) return;
    // Write at most 30 times a second.
    CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
    if (now - lastLevelTime < 0.033) return;
    lastLevelTime = now;
    notify_set_state(levelToken, ((uint64_t)(level * 1000.0)) | ((uint64_t)(now * 10.0) << 16));
}

// Level 0...1, or -1 when nothing was measured in the last half second.
static double C9ReadLevel(void) {
    static int token = -1;
    if (token < 0 && notify_register_check(kSiriLevelName, &token) != NOTIFY_STATUS_OK) return -1.0;
    uint64_t state = 0;
    notify_get_state(token, &state);
    double stamp = (double)(state >> 16) / 10.0;
    if (state == 0 || CFAbsoluteTimeGetCurrent() - stamp > 0.5) return -1.0;
    return (double)(state & 0xFFFF) / 1000.0;
}

// Methods that take the microphone power, such as
// -[SUICAudioLevelSmoother smoothedLevelForMicPower:], are found by name and
// hooked only when their types are a single float or double.
static NSMutableSet<NSString *> *hookedLevelMethods;

static void C9HookLevelMethod(Class cls, Method method) {
    SEL selector = method_getName(method);
    NSString *key = [NSString stringWithFormat:@"%s %s", class_getName(cls), sel_getName(selector)];
    if ([hookedLevelMethods containsObject:key]) return;
    if (method_getNumberOfArguments(method) != 3) return;
    char ret[16] = {0}, arg[16] = {0};
    method_getReturnType(method, ret, sizeof(ret));
    method_getArgumentType(method, 2, arg, sizeof(arg));
    BOOL argFloat = arg[0] == 'f', argDouble = arg[0] == 'd';
    if (!argFloat && !argDouble) return;
    if (ret[0] != 'f' && ret[0] != 'd' && ret[0] != 'v') return;
    [hookedLevelMethods addObject:key];

    __block IMP original = NULL;
    id block = nil;
    if (ret[0] == 'f' && argFloat) {
        block = ^float(id me, float power) {
            float result = ((float (*)(id, SEL, float))original)(me, selector, power);
            C9PublishLevel(result >= 0.0f && result <= 1.0f ? result : power);
            return result;
        };
    } else if (ret[0] == 'd' && argDouble) {
        block = ^double(id me, double power) {
            double result = ((double (*)(id, SEL, double))original)(me, selector, power);
            C9PublishLevel(result >= 0.0 && result <= 1.0 ? result : power);
            return result;
        };
    } else if (ret[0] == 'v' && argFloat) {
        block = ^(id me, float power) {
            ((void (*)(id, SEL, float))original)(me, selector, power);
            C9PublishLevel(power);
        };
    } else if (ret[0] == 'v' && argDouble) {
        block = ^(id me, double power) {
            ((void (*)(id, SEL, double))original)(me, selector, power);
            C9PublishLevel(power);
        };
    } else {
        return;
    }
    MSHookMessageEx(cls, selector, imp_implementationWithBlock(block), &original);
}

static void C9FindLevelMethods(void) {
    if (!hookedLevelMethods) hookedLevelMethods = [NSMutableSet set];
    unsigned int count = 0;
    Class *classes = objc_copyClassList(&count);
    for (unsigned int i = 0; i < count; i++) {
        const char *name = class_getName(classes[i]);
        if (!strstr(name, "Siri") && !strstr(name, "SUIC") && !strstr(name, "AudioLevel") && !strstr(name, "Orb")) continue;
        unsigned int methodCount = 0;
        Method *methods = class_copyMethodList(classes[i], &methodCount);
        for (unsigned int m = 0; m < methodCount; m++) {
            const char *selector = sel_getName(method_getName(methods[m]));
            if (strcasestr(selector, "micpower") || strcasestr(selector, "audiopower") || strcasestr(selector, "powerlevel") ||
                strcasestr(selector, "audiolevel") || strcasestr(selector, "inputlevel")) {
                C9HookLevelMethod(classes[i], methods[m]);
            }
        }
        free(methods);
    }
    free(classes);
}

#pragma mark - Wave

// The iOS 9 Siri waveform: blue, red and green ribbons made of several thin
// sine waves each. They are brightest in the middle, fade out towards the
// edges and add up to white where they cross, over a thin white line.
@interface C9SiriWaveView : UIView
@end

typedef struct {
    CGFloat offset;     // center of the wave along x, in -1...1
    CGFloat width;      // horizontal spread
    CGFloat amplitude;  // 0...1
    CGFloat speed;
    CGFloat frequency;
} C9WaveCurve;

static const NSInteger kCurvesPerColor = 3;

@implementation C9SiriWaveView {
    CADisplayLink *_link;
    NSArray<CAShapeLayer *> *_shapes;
    CAShapeLayer *_line;
    C9WaveCurve _curves[3][kCurvesPerColor];
    CGFloat _phase;
    CGFloat _amplitude;
}

static CGFloat C9Random(CGFloat low, CGFloat high) {
    return low + (high - low) * ((CGFloat)arc4random_uniform(10000) / 10000.0);
}

- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.userInteractionEnabled = NO;
        NSArray<UIColor *> *colors = @[[UIColor colorWithRed:15 / 255.0 green:82 / 255.0 blue:169 / 255.0 alpha:1.0],
                                       [UIColor colorWithRed:173 / 255.0 green:57 / 255.0 blue:76 / 255.0 alpha:1.0],
                                       [UIColor colorWithRed:48 / 255.0 green:220 / 255.0 blue:155 / 255.0 alpha:1.0]];
        NSMutableArray *shapes = [NSMutableArray array];
        for (UIColor *color in colors) {
            CAShapeLayer *shape = [CAShapeLayer layer];
            shape.fillColor = color.CGColor;
            shape.strokeColor = [UIColor clearColor].CGColor;
            shape.compositingFilter = @"plusL"; // additive: overlaps turn white
            [self.layer addSublayer:shape];
            [shapes addObject:shape];
        }
        _shapes = shapes;
        _line = [CAShapeLayer layer];
        _line.strokeColor = [UIColor colorWithWhite:1.0 alpha:0.7].CGColor;
        _line.lineWidth = 1.0;
        _line.fillColor = [UIColor clearColor].CGColor;
        [self.layer addSublayer:_line];
        for (NSInteger color = 0; color < 3; color++) {
            for (NSInteger i = 0; i < kCurvesPerColor; i++) [self randomizeCurve:&_curves[color][i]];
        }
    }
    return self;
}

- (void)randomizeCurve:(C9WaveCurve *)curve {
    curve->offset = C9Random(-0.45, 0.45);
    curve->width = C9Random(0.18, 0.38);
    curve->amplitude = C9Random(0.35, 1.0);
    curve->speed = C9Random(0.6, 1.4);
    curve->frequency = C9Random(10.0, 18.0);
}

- (void)didMoveToWindow {
    [super didMoveToWindow];
    [_link invalidate];
    _link = nil;
    if (self.window) {
        _link = [CADisplayLink displayLinkWithTarget:self selector:@selector(step)];
        _link.preferredFrameRateRange = CAFrameRateRangeMake(30, 60, 60);
        [_link addToRunLoop:[NSRunLoop mainRunLoop] forMode:NSRunLoopCommonModes];
    }
}

- (void)step {
    if (self.hidden || self.window.hidden) return;
    _phase += 0.06;
    // Follow the voice: tall while speaking, a calm line while quiet.
    double level = C9ReadLevel();
    CGFloat target = level < 0.0 ? 0.04 : (CGFloat)MAX(0.04, MIN(1.0, level * 1.6));
    _amplitude += (target - _amplitude) * (target > _amplitude ? 0.35 : 0.12);
    CGFloat width = self.bounds.size.width, mid = self.bounds.size.height / 2.0;
    NSInteger samples = 120;

    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    for (NSInteger color = 0; color < 3; color++) {
        UIBezierPath *path = [UIBezierPath bezierPath];
        for (NSInteger i = 0; i < kCurvesPerColor; i++) {
            C9WaveCurve *curve = &_curves[color][i];
            // Each wave breathes; when it fades out it comes back somewhere else.
            CGFloat breath = sin(_phase * curve->speed + color * 1.7 + i * 2.3);
            if (breath < -0.98) [self randomizeCurve:curve];
            CGFloat height = mid * 0.95 * curve->amplitude * fabs(breath) * _amplitude;

            NSMutableArray<NSValue *> *top = [NSMutableArray arrayWithCapacity:samples + 1];
            for (NSInteger s = 0; s <= samples; s++) {
                CGFloat x = -1.0 + 2.0 * s / samples;
                CGFloat u = (x - curve->offset) / curve->width;
                CGFloat envelope = exp(-u * u * 2.5);
                CGFloat y = height * envelope * fabs(sin(curve->frequency * u * 0.25 - _phase * 3.0 * curve->speed));
                [top addObject:[NSValue valueWithCGPoint:CGPointMake((x + 1.0) / 2.0 * width, mid - y)]];
            }
            // Upper edge left to right, mirrored lower edge right to left.
            [path moveToPoint:top.firstObject.CGPointValue];
            for (NSValue *value in top) [path addLineToPoint:value.CGPointValue];
            for (NSValue *value in top.reverseObjectEnumerator) {
                CGPoint p = value.CGPointValue;
                [path addLineToPoint:CGPointMake(p.x, mid + (mid - p.y))];
            }
            [path closePath];
        }
        _shapes[color].frame = self.bounds;
        _shapes[color].path = path.CGPath;
        _shapes[color].opacity = 0.85;
    }
    UIBezierPath *line = [UIBezierPath bezierPath];
    [line moveToPoint:CGPointMake(0, mid)];
    [line addLineToPoint:CGPointMake(width, mid)];
    _line.frame = self.bounds;
    _line.path = line.CGPath;
    [CATransaction commit];
}

@end

#pragma mark - Backdrop

static const void *kBackdropKey = &kBackdropKey;

static BOOL C9IsSiriWindow(UIWindow *window) {
    NSString *name = NSStringFromClass([window class]);
    return [name containsString:@"Assistant"] || [name containsString:@"Siri"];
}

static UIView *C9SiriBackdrop(UIWindow *window) {
    UIView *backdrop = objc_getAssociatedObject(window, kBackdropKey);
    if (backdrop) return backdrop;

    backdrop = [[UIView alloc] initWithFrame:window.bounds];
    backdrop.userInteractionEnabled = NO;
    backdrop.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;

    UIVisualEffectView *blur = [[UIVisualEffectView alloc] initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleDark]];
    blur.frame = backdrop.bounds;
    blur.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [backdrop addSubview:blur];

    UIView *tint = [[UIView alloc] initWithFrame:backdrop.bounds];
    tint.backgroundColor = [UIColor colorWithWhite:0.0 alpha:0.35];
    tint.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [backdrop addSubview:tint];

    UILabel *prompt = [[UILabel alloc] init];
    prompt.tag = 1;
    objc_setAssociatedObject(prompt, &kBackdropKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    prompt.numberOfLines = 0;
    prompt.textColor = [UIColor whiteColor];
    prompt.font = [UIFont systemFontOfSize:30 weight:UIFontWeightLight];
    prompt.textAlignment = NSTextAlignmentCenter;
    [backdrop addSubview:prompt];

    C9SiriWaveView *wave = [[C9SiriWaveView alloc] init];
    wave.tag = 2;
    [backdrop addSubview:wave];

    objc_setAssociatedObject(window, kBackdropKey, backdrop, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return backdrop;
}

static void C9LayoutSiriBackdrop(UIWindow *window, BOOL justShown) {
    UIView *backdrop = C9SiriBackdrop(window);
    CGRect bounds = window.bounds;
    UIEdgeInsets safe = window.safeAreaInsets;
    backdrop.frame = bounds;

    UILabel *prompt = [backdrop viewWithTag:1];
    prompt.hidden = !showPrompt;
    prompt.text = promptText;
    // Centered near the top and wrapped onto two lines, as on iOS 9.
    CGFloat side = 64.0;
    CGSize size = [prompt sizeThatFits:CGSizeMake(bounds.size.width - side * 2.0, CGFLOAT_MAX)];
    prompt.frame = CGRectMake(side, safe.top + 30.0, bounds.size.width - side * 2.0, size.height);

    UIView *wave = [backdrop viewWithTag:2];
    wave.hidden = !showWave;
    wave.frame = CGRectMake(0, bounds.size.height - safe.bottom - 130.0, bounds.size.width, 70.0);

    if (backdrop.superview != window) [window insertSubview:backdrop atIndex:0];
    else if (window.subviews.firstObject != backdrop) [window sendSubviewToBack:backdrop];

    if (justShown) {
        // The greeting gives way after a moment, as Siri starts listening.
        prompt.alpha = 1.0;
        [UIView animateWithDuration:0.4 delay:3.0 options:0 animations:^{ prompt.alpha = 0.0; } completion:nil];
        backdrop.alpha = 0.0;
        [UIView animateWithDuration:0.25 animations:^{ backdrop.alpha = 1.0; }];
    }
}

// The iOS 17 Siri orb. Siri's interface is drawn in its own process, so the
// module also loads there; any view whose class name mentions an orb is hidden.
static BOOL C9IsOrbView(UIView *view) {
    static NSMutableDictionary<NSString *, NSNumber *> *cache;
    if (!cache) cache = [NSMutableDictionary dictionary];
    NSString *name = NSStringFromClass([view class]);
    NSNumber *known = cache[name];
    if (!known) {
        known = @([name rangeOfString:@"Orb" options:0].location != NSNotFound && ![name containsString:@"Orbit"]);
        cache[name] = known;
    }
    return known.boolValue;
}

#pragma mark - iOS 9 text

// iOS 17 shows what you said, and Siri's spoken answer, in small gray bubbles
// at the bottom. iOS 9 wrote them straight onto the dark background in large
// thin white text at the top of the screen. A bubble is a rounded view (or a
// platter) holding exactly one label; snippets with several labels, such as
// weather cards, are left alone.
static BOOL textAtTop;
static const void *kBubbleKey = &kBubbleKey;
static const CGFloat kSiriTextSize = 28.0;

static BOOL C9InSiriUI(UIView *view) {
    UIWindow *window = view.window;
    if (!window) return NO;
    return !C9IsSpringBoard() || C9IsSiriWindow(window);
}

static NSInteger C9CountLabels(UIView *view, NSInteger depth, NSInteger limit) {
    if (!view || depth > 7) return 0;
    NSInteger count = ([view isKindOfClass:[UILabel class]] && [(UILabel *)view text].length) ? 1 : 0;
    for (UIView *subview in view.subviews) {
        if (count >= limit) break;
        count += C9CountLabels(subview, depth + 1, limit - count);
    }
    return count;
}

static BOOL C9LooksLikeBubble(UIView *view) {
    if (view.layer.cornerRadius >= 12.0) return YES;
    NSString *name = NSStringFromClass([view class]);
    return [name containsString:@"Platter"] || [name containsString:@"Bubble"] || [name containsString:@"Pill"] ||
           [name containsString:@"Material"] || [view isKindOfClass:[UIVisualEffectView class]];
}

static UIView *C9BubbleForLabel(UILabel *label) {
    UIView *view = label.superview;
    for (NSInteger level = 0; view && level < 5; level++, view = view.superview) {
        if ([view isKindOfClass:[UIWindow class]]) return nil;
        if (C9LooksLikeBubble(view)) {
            // Take the outermost rounded view that still holds only this label.
            UIView *outer = view;
            while (outer.superview && ![outer.superview isKindOfClass:[UIWindow class]] &&
                   C9LooksLikeBubble(outer.superview) && C9CountLabels(outer.superview, 0, 2) == 1) {
                outer = outer.superview;
            }
            return C9CountLabels(outer, 0, 2) == 1 ? outer : nil;
        }
    }
    return nil;
}

static void C9ClearBubble(UIView *view, NSInteger depth) {
    if (!view || depth > 6) return;
    view.backgroundColor = [UIColor clearColor];
    view.layer.backgroundColor = [UIColor clearColor].CGColor;
    view.layer.shadowOpacity = 0.0;
    view.layer.borderWidth = 0.0;
    for (UIView *subview in view.subviews) {
        if ([subview isKindOfClass:[UILabel class]]) continue;
        NSString *name = NSStringFromClass([subview class]);
        BOOL material = [subview isKindOfClass:[UIVisualEffectView class]] || [name containsString:@"Material"] ||
                        [name containsString:@"Backdrop"] || [name containsString:@"Background"];
        // Only plain fills are hidden, never anything that holds the text.
        if (material && C9CountLabels(subview, 0, 1) == 0) {
            subview.alpha = 0.0;
            continue;
        }
        C9ClearBubble(subview, depth + 1);
    }
}

static void C9StyleSiriLabel(UILabel *label) {
    UIFont *font = [UIFont systemFontOfSize:kSiriTextSize weight:UIFontWeightLight];
    NSAttributedString *current = label.attributedText;
    if (current.length) {
        NSDictionary *attributes = [current attributesAtIndex:0 effectiveRange:NULL];
        UIFont *now = attributes[NSFontAttributeName];
        UIColor *color = attributes[NSForegroundColorAttributeName];
        BOOL done = [now.fontName isEqualToString:font.fontName] && fabs(now.pointSize - kSiriTextSize) < 0.5 &&
                    (!color || [color isEqual:[UIColor whiteColor]]);
        if (!done) {
            NSMutableAttributedString *text = [current mutableCopy];
            NSRange all = NSMakeRange(0, text.length);
            [text removeAttribute:NSForegroundColorAttributeName range:all];
            [text addAttribute:NSFontAttributeName value:font range:all];
            [text addAttribute:NSForegroundColorAttributeName value:[UIColor whiteColor] range:all];
            label.attributedText = text;
        }
    }
    if (label.numberOfLines != 0) label.numberOfLines = 0;
    if (label.textAlignment != NSTextAlignmentLeft) label.textAlignment = NSTextAlignmentLeft;
    if (label.lineBreakMode != NSLineBreakByWordWrapping) label.lineBreakMode = NSLineBreakByWordWrapping;
}

// Stacks the bubbles of a window at the top, in the order they appear.
static void C9StackSiriText(UIWindow *window) {
    if (!textAtTop || !window) return;
    CGFloat screenHeight = UIScreen.mainScreen.bounds.size.height;
    if (window.bounds.size.height < screenHeight * 0.9) return;
    NSHashTable<UIView *> *bubbles = objc_getAssociatedObject(window, kBubbleKey);
    NSMutableArray<UIView *> *live = [NSMutableArray array];
    for (UIView *bubble in bubbles) {
        if (bubble.window != window || bubble.hidden) continue;
        bubble.transform = CGAffineTransformIdentity;
        [live addObject:bubble];
    }
    [live sortUsingComparator:^NSComparisonResult(UIView *a, UIView *b) {
        CGFloat ya = [a.superview convertRect:a.frame toView:nil].origin.y;
        CGFloat yb = [b.superview convertRect:b.frame toView:nil].origin.y;
        return ya < yb ? NSOrderedAscending : (ya > yb ? NSOrderedDescending : NSOrderedSame);
    }];
    CGFloat top = window.safeAreaInsets.top + 60.0;
    for (UIView *bubble in live) {
        CGRect frame = [bubble.superview convertRect:bubble.frame toView:nil];
        bubble.transform = CGAffineTransformMakeTranslation(0.0, top - frame.origin.y);
        top += frame.size.height + 14.0;
    }
}

static void C9SiriLabelLaidOut(UILabel *label) {
    if (!label.text.length || !C9InSiriUI(label)) return;
    if (objc_getAssociatedObject(label, &kBackdropKey)) return; // our own greeting
    UIView *bubble = C9BubbleForLabel(label);
    if (!bubble) return;
    C9StyleSiriLabel(label);
    C9ClearBubble(bubble, 0);
    UIWindow *window = label.window;
    NSHashTable *bubbles = objc_getAssociatedObject(window, kBubbleKey);
    if (!bubbles) {
        bubbles = [NSHashTable weakObjectsHashTable];
        objc_setAssociatedObject(window, kBubbleKey, bubbles, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    [bubbles addObject:bubble];
    // After the layout pass, so the bubble has its final size.
    dispatch_async(dispatch_get_main_queue(), ^{ C9StackSiriText(window); });
}

%group C9SiriText
%hook UILabel
- (void)layoutSubviews {
    %orig;
    C9SiriLabelLaidOut(self);
}
%end
%end

%group C9SiriOrb
%hook UIView
- (void)didMoveToWindow {
    %orig;
    if (C9IsOrbView(self)) self.hidden = YES;
}
- (void)layoutSubviews {
    %orig;
    if (C9IsOrbView(self) && !self.hidden) self.hidden = YES;
}
%end
%end

%group C9Siri

%hook UIWindow
- (void)setHidden:(BOOL)hidden {
    BOOL wasHidden = self.hidden;
    %orig;
    if (!hidden && wasHidden && C9IsSiriWindow(self)) {
        C9FindLevelMethods();
        C9LayoutSiriBackdrop(self, YES);
    }
}
- (void)layoutSubviews {
    %orig;
    if (!self.hidden && C9IsSiriWindow(self)) C9LayoutSiriBackdrop(self, NO);
}
%end

%end

%ctor {
    if (!C9TweakEnabled() || !C9SettingBool(@"siriEnabled", YES)) return;
    if (C9SettingBool(@"siriHideOrb", YES)) %init(C9SiriOrb);
    textAtTop = C9SettingBool(@"siriTextAtTop", YES);
    if (C9SettingBool(@"siriClassicText", YES)) %init(C9SiriText);
    // Siri frameworks may load late, so look again after a while.
    C9FindLevelMethods();
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ C9FindLevelMethods(); });
    if (!C9IsSpringBoard()) return;
    C9SiriReadSettings();
    %init(C9Siri);
    [[NSNotificationCenter defaultCenter] addObserverForName:C9SettingsDidChangeNotification object:nil queue:[NSOperationQueue mainQueue] usingBlock:^(NSNotification *note) {
        C9SiriReadSettings();
    }];
}
