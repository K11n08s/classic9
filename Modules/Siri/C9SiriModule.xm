// Siri module: full-screen iOS 9 style Siri.
// iOS 17 shows Siri as a small glowing orb over whatever is on screen. iOS 9
// covered the whole screen with a dark blur, greeted you with centered thin
// text and drew a colorful wave at the bottom. The window and the orb live in
// SpringBoard, where this module adds the backdrop; the texts and cards are
// drawn by SiriViewService, where the module restyles them.

#import "C9Core.h"
#import <objc/runtime.h>
#import <QuartzCore/QuartzCore.h>
#import <dlfcn.h>
#import <notify.h>
#import <objc/message.h>
#import <signal.h>
#import <sys/sysctl.h>
#import <substrate.h>

static NSString *promptText;
static BOOL showPrompt;
static BOOL showWave;
static BOOL systemWave;
static BOOL logEnabled;

static void C9SiriLog(NSString *format, ...) NS_FORMAT_FUNCTION(1, 2);

// iOS 9 greeted you in its own language and broke the line itself. A text
// typed in the settings is used as it is.
static NSString *C9Greeting(void) {
    NSString *custom = C9SettingString(@"siriPrompt", nil);
    NSString *english = @"What can I help you with?";
    if (custom.length && ![custom isEqualToString:english]) return custom;
    if ([[NSLocale preferredLanguages].firstObject hasPrefix:@"tr"]) return @"Nasıl yardımcı\nolabilirim?";
    return @"What can I help\nyou with?";
}

static void C9SiriReadSettings(void) {
    promptText = C9Greeting();
    showPrompt = C9SettingBool(@"siriShowPrompt", YES);
    showWave = C9SettingBool(@"siriShowWave", YES);
    systemWave = C9SettingBool(@"siriSystemWave", NO);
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

// Apple's wave smooths the level it is given with one of these methods too.
// Its own smoother must not be measured again.
static __unsafe_unretained id waveSmoother;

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
            if (me != waveSmoother) C9PublishLevel(result >= 0.0f && result <= 1.0f ? result : power);
            return result;
        };
    } else if (ret[0] == 'd' && argDouble) {
        block = ^double(id me, double power) {
            double result = ((double (*)(id, SEL, double))original)(me, selector, power);
            if (me != waveSmoother) C9PublishLevel(result >= 0.0 && result <= 1.0 ? result : power);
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

#pragma mark - Apple's wave

// iOS 17 still contains the view that drew the Siri wave (SUICFlamesView in
// SiriUICore). It asks its delegate for the microphone power.
@interface SUICFlamesView : UIView
- (instancetype)initWithFrame:(CGRect)frame screen:(UIScreen *)screen fidelity:(long long)fidelity;
- (void)setFlamesDelegate:(id)delegate;
- (void)setMode:(long long)mode;
- (void)setState:(long long)state;
- (void)setShowAura:(BOOL)showAura;
- (BOOL)inDictationMode;
@end
@interface SUICAudioLevelSmoother : NSObject
- (float)minimumPower;
- (float)maximumPower;
@end

@interface C9SystemWaveView : UIView
@end

@implementation C9SystemWaveView {
    SUICFlamesView *_flames;
    float _lowest, _highest;
}

// nil when this iOS version has no such view.
+ (instancetype)waveWithFrame:(CGRect)frame {
    dlopen("/System/Library/PrivateFrameworks/SiriUICore.framework/SiriUICore", RTLD_LAZY);
    Class cls = NSClassFromString(@"SUICFlamesView");
    for (NSString *name in @[@"initWithFrame:screen:fidelity:", @"setFlamesDelegate:", @"setMode:", @"setState:"]) {
        if (![cls instancesRespondToSelector:NSSelectorFromString(name)]) {
            C9SiriLog(@"Apple's wave: %@ is missing", cls ? name : @"SUICFlamesView");
            return nil;
        }
    }
    C9SystemWaveView *view = [[self alloc] initWithFrame:frame];
    return [view addFlames:cls] ? view : nil;
}

- (BOOL)addFlames:(Class)cls {
    self.userInteractionEnabled = NO;
    _flames = [[cls alloc] initWithFrame:self.bounds screen:[UIScreen mainScreen] fidelity:0];
    if (!_flames) return NO;
    _flames.backgroundColor = [UIColor clearColor];
    [_flames setFlamesDelegate:self];
    id drawing = C9ObjectIvar(_flames, "_flamesView") ?: _flames;
    // The same view also draws the one-color dictation wave.
    long long mode = 0;
    [_flames setMode:mode];
    if ([drawing respondsToSelector:@selector(inDictationMode)] && [drawing inDictationMode]) [_flames setMode:++mode];
    if ([_flames respondsToSelector:@selector(setShowAura:)]) [_flames setShowAura:NO];
    [_flames setState:1]; // listening: the height follows the level
    // Answer in the range the view expects.
    _lowest = -60.0f;
    _highest = 0.0f;
    SUICAudioLevelSmoother *smoother = C9ObjectIvar(drawing, "_levelSmoother");
    waveSmoother = smoother;
    if ([smoother respondsToSelector:@selector(minimumPower)] && smoother.maximumPower > smoother.minimumPower) {
        _lowest = smoother.minimumPower;
        _highest = smoother.maximumPower;
    }
    [self addSubview:_flames];
    C9SiriLog(@"Apple's wave: %@, mode %lld, power %.0f to %.0f", NSStringFromClass([drawing class]), mode, _lowest, _highest);
    return YES;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    if (!CGRectEqualToRect(_flames.frame, self.bounds)) _flames.frame = self.bounds;
}

- (float)audioLevelForFlamesView:(id)view {
    double level = MAX(0.0, C9ReadLevel());
    return _lowest + (_highest - _lowest) * (float)level;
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
    prompt.numberOfLines = 0;
    prompt.textColor = [UIColor whiteColor];
    prompt.font = [UIFont systemFontOfSize:30 weight:UIFontWeightLight];
    prompt.textAlignment = NSTextAlignmentCenter;
    [backdrop addSubview:prompt];

    UIView *wave = nil;
    if (systemWave && showWave) wave = [C9SystemWaveView waveWithFrame:CGRectMake(0, 0, window.bounds.size.width, 70.0)];
    if (!wave) wave = [[C9SiriWaveView alloc] init];
    wave.tag = 2;
    [backdrop addSubview:wave];

    objc_setAssociatedObject(window, kBackdropKey, backdrop, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return backdrop;
}

static __weak UILabel *currentPrompt;

// Siri's text takes the place of the greeting as soon as there is some.
static void C9HidePrompt(void) {
    UILabel *prompt = currentPrompt;
    if (!prompt) return;
    // The fade that is already waiting has set alpha to 0; start from what is seen.
    CGFloat seen = prompt.layer.presentationLayer ? prompt.layer.presentationLayer.opacity : prompt.alpha;
    if (seen < 0.01) return;
    [prompt.layer removeAllAnimations];
    prompt.alpha = seen;
    [UIView animateWithDuration:0.2 animations:^{ prompt.alpha = 0.0; }];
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
        currentPrompt = prompt;
        prompt.alpha = 1.0;
        [UIView animateWithDuration:0.4 delay:3.0 options:0 animations:^{ prompt.alpha = 0.0; } completion:nil];
        backdrop.alpha = 0.0;
        [UIView animateWithDuration:0.25 animations:^{ backdrop.alpha = 1.0; }];
    }
}

// The iOS 17 Siri orb: any view whose class name mentions an orb is hidden.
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

#pragma mark - Log

// What the module found and did, for problems that only show on a device:
// /var/mobile/Documents/classic9-siri-log.txt
// Siri's interface runs in SiriViewService, which may not write to Documents,
// so it leaves its part in its temporary folder and SpringBoard collects it.
// Only the length of texts is logged, never what was said.
static NSString *const kSiriPartName = @"classic9-siri-part.txt";
#define C9_NOTIFY_SIRI_FILES "com.classic9/siriFiles"
#define C9_NOTIFY_SIRI_TEXT  "com.classic9/siriText"

static NSMutableArray<NSString *> *logLines;

static void C9SiriLog(NSString *format, ...) {
    if (!logEnabled) return;
    va_list args;
    va_start(args, format);
    NSString *message = [[NSString alloc] initWithFormat:format arguments:args];
    va_end(args);
    static NSDateFormatter *formatter;
    if (!formatter) {
        formatter = [[NSDateFormatter alloc] init];
        formatter.dateFormat = @"HH:mm:ss.SSS";
    }
    if (!logLines) logLines = [NSMutableArray array];
    [logLines addObject:[NSString stringWithFormat:@"%@ %@", [formatter stringFromDate:[NSDate date]], message]];
    if (logLines.count > 200) [logLines removeObjectsInRange:NSMakeRange(0, logLines.count - 200)];
}

static void C9DescribeSiriView(UIView *view, NSInteger depth, NSMutableString *out) {
    if (!view || depth > 40) return;
    CGRect f = view.frame;
    [out appendFormat:@"%@%@ (%.0f,%.0f,%.0f,%.0f)", [@"" stringByPaddingToLength:depth withString:@" " startingAtIndex:0],
        NSStringFromClass([view class]), f.origin.x, f.origin.y, f.size.width, f.size.height];
    if (view.hidden) [out appendString:@" hidden"];
    if (view.alpha < 0.99) [out appendFormat:@" alpha=%.2f", view.alpha];
    if (view.clipsToBounds) [out appendString:@" clips"];
    if (!CGAffineTransformIsIdentity(view.transform)) [out appendFormat:@" moved=%.0f,%.0f", view.transform.tx, view.transform.ty];
    if ([view isKindOfClass:[UILabel class]]) {
        UILabel *label = (UILabel *)view;
        [out appendFormat:@" length=%lu font=%@/%.1f", (unsigned long)label.text.length, label.font.fontName, label.font.pointSize];
    }
    [out appendString:@"\n"];
    if (view.hidden) return;
    for (UIView *subview in view.subviews) C9DescribeSiriView(subview, depth + 1, out);
}

// Siri process: writes its part and tells SpringBoard.
static void C9WriteSiriPart(NSString *layout) {
    if (!logEnabled) return;
    NSMutableString *out = [NSMutableString stringWithFormat:@"written %@\n%@", [NSDate date], [logLines componentsJoinedByString:@"\n"] ?: @""];
    if (layout) [out appendFormat:@"\n\n%@", layout];
    [out writeToFile:[NSTemporaryDirectory() stringByAppendingPathComponent:kSiriPartName] atomically:YES encoding:NSUTF8StringEncoding error:nil];
    notify_post(C9_NOTIFY_SIRI_FILES);
}

// SpringBoard: joins its own lines and the part of the Siri process.
static void C9WriteSiriLog(void) {
    if (!logEnabled) return;
    NSMutableArray<NSString *> *folders = [NSMutableArray array];
    Class proxyClass = NSClassFromString(@"LSApplicationProxy");
    SEL factory = NSSelectorFromString(@"applicationProxyForIdentifier:");
    if ([proxyClass respondsToSelector:factory]) {
        id proxy = ((id (*)(id, SEL, NSString *))objc_msgSend)(proxyClass, factory, @"com.apple.SiriViewService");
        SEL container = NSSelectorFromString(@"dataContainerURL");
        NSURL *url = [proxy respondsToSelector:container] ? ((id (*)(id, SEL))objc_msgSend)(proxy, container) : nil;
        if (url.path) [folders addObject:[url.path stringByAppendingPathComponent:@"tmp"]];
    }
    [folders addObjectsFromArray:@[@"/var/mobile/tmp", @"/tmp", NSTemporaryDirectory()]];
    NSString *part = nil;
    for (NSString *folder in folders) {
        part = [NSString stringWithContentsOfFile:[folder stringByAppendingPathComponent:kSiriPartName] encoding:NSUTF8StringEncoding error:nil];
        if (part) break;
    }
    NSString *text = [NSString stringWithFormat:@"classic9 Siri log\niOS %@\n%@\n\n=== SpringBoard ===\n%@\n\n=== Siri process ===\n%@\n",
        UIDevice.currentDevice.systemVersion, [NSDate date], [logLines componentsJoinedByString:@"\n"] ?: @"",
        part ?: [NSString stringWithFormat:@"nothing found in:\n%@", [folders componentsJoinedByString:@"\n"]]];
    [text writeToFile:@"/var/mobile/Documents/classic9-siri-log.txt" atomically:YES encoding:NSUTF8StringEncoding error:nil];
}

#pragma mark - iOS 9 text

// iOS 17 shows what you said and Siri's answer in a gray platter above the
// orb. iOS 9 wrote them straight onto the dark background in large thin white
// text at the top. Both live in SiriViewService:
//   SiriSharedUICompactView
//     SiriSharedUICompactResultView          cards, such as the weather
//     SiriSharedUICompactConversationView
//       PLPlatterView                        the gray background
//         ...UserUtteranceView               what you said: SUICStreamingTextView
//         ...ServerUtteranceView             the answer: one label per sentence
// Siri measures both texts with the fonts asked for below, so changing the
// font there also gives them the right size. Snippets keep the platter, and
// StandBy ("ambient") is left alone.
@interface SiriSharedUICompactConversationView : UIView
- (NSArray *)conversationSnippetViews;
- (NSArray *)serverUtterances;
- (BOOL)isInAmbient;
@end
@interface SiriSharedUICompactServerUtteranceView : UIView
- (BOOL)isInAmbient;
@end
@interface SiriSharedUICompactUserUtteranceView : UIView
- (BOOL)isInAmbient;
@end
@interface SiriSharedUICompactView : UIView
- (UIView *)snippetView;
- (UIView *)conversationView;
@end
@interface SUICStreamingTextView : UIView
- (NSString *)text;
- (void)setFont:(UIFont *)font;
- (void)setTextColor:(UIColor *)color;
- (void)setStartTextColor:(UIColor *)color;
- (void)setEndTextColor:(UIColor *)color;
@end
@interface PLPlatterView : UIView
- (UIView *)backgroundView;
- (void)setHasShadow:(BOOL)hasShadow;
@end

static BOOL textAtTop;
static const void *kPlatterClearedKey = &kPlatterClearedKey;
static const CGFloat kSiriTextSize = 28.0;

static UIFont *C9SiriTextFont(void) {
    return [UIFont systemFontOfSize:kSiriTextSize weight:UIFontWeightLight];
}

static BOOL C9InAmbient(id view) {
    return [view respondsToSelector:@selector(isInAmbient)] && [view isInAmbient];
}

// Read from the iOS 9.3.5 Siri interface: what you said stands on the right in
// quote marks that hang outside the text, the answer on the left. The quote
// marks are added as labels, so the recognized text itself never changes.
static const void *kQuotesKey = &kQuotesKey;

static UILabel *C9QuoteLabel(NSString *text) {
    UILabel *label = [[UILabel alloc] init];
    label.text = text;
    label.font = C9SiriTextFont();
    label.textColor = [UIColor whiteColor];
    label.isAccessibilityElement = NO;
    [label sizeToFit];
    return label;
}

static void C9LayoutUserText(UIView *utterance) {
    UIView *stream = C9ObjectIvar(utterance, "_streamingTextView");
    UIView *emojis = C9ObjectIvar(utterance, "_emojiMaskStreamingTextView");
    NSLayoutManager *manager = C9ObjectIvar(stream, "_layoutManager");
    NSTextContainer *container = C9ObjectIvar(stream, "_textContainer");
    NSArray<UILabel *> *quotes = objc_getAssociatedObject(utterance, kQuotesKey);
    NSUInteger glyphs = 0;
    if ([manager isKindOfClass:[NSLayoutManager class]] && [container isKindOfClass:[NSTextContainer class]] &&
        [manager.textContainers containsObject:container]) glyphs = manager.numberOfGlyphs;
    BOOL usable = glyphs > 0 && !C9InAmbient(utterance) && [stream isDescendantOfView:utterance];
    CGRect used = usable ? [manager usedRectForTextContainer:container] : CGRectZero;
    if (used.size.width < 1.0 || stream.bounds.size.width < 1.0) usable = NO;

    BOOL rightToLeft = utterance.effectiveUserInterfaceLayoutDirection == UIUserInterfaceLayoutDirectionRightToLeft;
    CGFloat shift = usable && !rightToLeft ? MAX(0.0, floor(stream.bounds.size.width - CGRectGetMaxX(used))) : 0.0;
    CGAffineTransform transform = CGAffineTransformMakeTranslation(shift, 0.0);
    [UIView performWithoutAnimation:^{
        if (!CGAffineTransformEqualToTransform(stream.transform, transform)) stream.transform = transform;
        if (emojis && !CGAffineTransformEqualToTransform(emojis.transform, transform)) emojis.transform = transform;
    }];

    if (!usable || rightToLeft || stream.hidden) {
        for (UILabel *quote in quotes) quote.hidden = YES;
        return;
    }
    if (!quotes) {
        quotes = @[C9QuoteLabel(@"\u201C"), C9QuoteLabel(@"\u201D")];
        for (UILabel *quote in quotes) [utterance addSubview:quote];
        objc_setAssociatedObject(utterance, kQuotesKey, quotes, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    CGRect first = [manager lineFragmentUsedRectForGlyphAtIndex:0 effectiveRange:NULL];
    CGRect last = [manager lineFragmentUsedRectForGlyphAtIndex:glyphs - 1 effectiveRange:NULL];
    CGPoint open = [stream convertPoint:first.origin toView:utterance];
    CGPoint close = [stream convertPoint:CGPointMake(CGRectGetMaxX(last), last.origin.y) toView:utterance];
    CGSize size = quotes[0].bounds.size;
    [UIView performWithoutAnimation:^{
        quotes[0].hidden = quotes[1].hidden = NO;
        quotes[0].frame = CGRectMake(open.x - size.width, open.y, size.width, size.height);
        quotes[1].frame = CGRectMake(close.x, close.y, quotes[1].bounds.size.width, size.height);
    }];
}

static BOOL C9HasSiriText(SiriSharedUICompactConversationView *view) {
    if ([view respondsToSelector:@selector(serverUtterances)] && view.serverUtterances.count) return YES;
    id stream = C9ObjectIvar(C9ObjectIvar(view, "_userUtteranceView"), "_streamingTextView");
    NSString *text = [stream respondsToSelector:@selector(text)] ? [stream text] : nil;
    return [text isKindOfClass:[NSString class]] && text.length;
}

// Plain text only: no snippets inside the platter and not in StandBy.
static BOOL C9IsPlainConversation(SiriSharedUICompactConversationView *view) {
    if (C9InAmbient(view)) return NO;
    return ![view respondsToSelector:@selector(conversationSnippetViews)] || view.conversationSnippetViews.count == 0;
}

static BOOL C9ShowsResultCard(UIView *view) {
    for (UIView *parent = view.superview; parent; parent = parent.superview) {
        if (![parent respondsToSelector:@selector(snippetView)] || ![parent respondsToSelector:@selector(conversationView)]) continue;
        UIView *card = [(SiriSharedUICompactView *)parent snippetView];
        return card && !card.hidden && card.window && card.bounds.size.height > 1.0;
    }
    return NO;
}

// Hides the gray platter behind plain text and brings it back for snippets.
static void C9UpdatePlatter(SiriSharedUICompactConversationView *view) {
    PLPlatterView *platter = C9ObjectIvar(view, "_platterView");
    if (![platter respondsToSelector:@selector(backgroundView)]) return;
    UIView *background = platter.backgroundView;
    if (!background) return;
    BOOL plain = C9IsPlainConversation(view);
    BOOL cleared = [objc_getAssociatedObject(background, kPlatterClearedKey) boolValue];
    if (plain) {
        if (!background.hidden) {
            background.hidden = YES;
            objc_setAssociatedObject(background, kPlatterClearedKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
    } else if (cleared) {
        background.hidden = NO;
        objc_setAssociatedObject(background, kPlatterClearedKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
}

// Moves plain text from above the orb to the top of the screen. While a card
// is shown (iOS puts those at the top) the text stays where iOS has it.
static void C9PlaceConversation(UIView *conversation) {
    if (![conversation isKindOfClass:[UIView class]] || !conversation.superview) return;
    SiriSharedUICompactConversationView *view = (SiriSharedUICompactConversationView *)conversation;
    UIWindow *window = view.window;
    CGFloat height = view.bounds.size.height;
    if (!window || height < 1.0) return;
    CGFloat shift = 0.0;
    if (textAtTop && C9IsPlainConversation(view) && !C9ShowsResultCard(view)) {
        // The position without our own transform.
        CGPoint origin = CGPointMake(0.0, view.center.y - height * view.layer.anchorPoint.y);
        CGFloat top = [view.superview convertPoint:origin toView:nil].y;
        shift = MIN(0.0, MAX(window.safeAreaInsets.top, 20.0) + 24.0 - top);
    }
    CGAffineTransform transform = CGAffineTransformMakeTranslation(0.0, round(shift));
    if (CGAffineTransformEqualToTransform(view.transform, transform)) return;
    [UIView performWithoutAnimation:^{ view.transform = transform; }];
}

static void C9ConversationLaidOut(SiriSharedUICompactConversationView *view) {
    C9UpdatePlatter(view);
    C9PlaceConversation(view);
    if (!view.window || !C9HasSiriText(view)) return;

    static CFAbsoluteTime lastPost;
    CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
    if (view.transform.ty < 0.0 && now - lastPost > 0.3) {
        lastPost = now;
        notify_post(C9_NOTIFY_SIRI_TEXT); // the greeting makes room
    }

    static BOOL snapshotPending;
    if (!logEnabled || snapshotPending) return;
    snapshotPending = YES;
    __weak UIView *weakView = view;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        snapshotPending = NO;
        UIWindow *window = weakView.window;
        if (!window) return;
        NSMutableString *layout = [NSMutableString stringWithFormat:@"layout, safe top %.0f:\n", window.safeAreaInsets.top];
        C9DescribeSiriView(window, 0, layout);
        C9WriteSiriPart(layout);
    });
}

%group C9SiriText

%hook SiriSharedUICompactServerUtteranceView
- (id)_fontForUtteranceLabel {
    return C9InAmbient(self) ? %orig : C9SiriTextFont();
}
- (void)layoutSubviews {
    %orig;
    if (C9InAmbient(self)) return;
    NSArray *labels = C9ObjectIvar(self, "_serverLabels");
    if (![labels isKindOfClass:[NSArray class]]) return;
    UIColor *white = [UIColor whiteColor];
    for (UILabel *label in labels) {
        if (![label isKindOfClass:[UILabel class]]) continue;
        if (![label.textColor isEqual:white]) label.textColor = white;
        if (label.textAlignment == NSTextAlignmentCenter) label.textAlignment = NSTextAlignmentNatural;
    }
}
%end

%hook SiriSharedUICompactUserUtteranceView
- (id)_fontForStreamingTextView {
    return C9InAmbient(self) ? %orig : C9SiriTextFont();
}
- (id)_createStreamingTextViewForEmojisOnly:(BOOL)emojisOnly {
    SUICStreamingTextView *view = %orig;
    if (C9InAmbient(self)) return view;
    if ([view respondsToSelector:@selector(setFont:)]) [view setFont:C9SiriTextFont()];
    // The emoji copy lies over the text and must keep its own colors.
    if (emojisOnly) return view;
    UIColor *white = [UIColor whiteColor];
    if ([view respondsToSelector:@selector(setTextColor:)]) [view setTextColor:white];
    if ([view respondsToSelector:@selector(setEndTextColor:)]) [view setEndTextColor:white];
    // Words fade in from a dimmer white while you speak.
    if ([view respondsToSelector:@selector(setStartTextColor:)]) [view setStartTextColor:[UIColor colorWithWhite:1.0 alpha:0.6]];
    return view;
}
- (void)layoutSubviews {
    %orig;
    if (C9InAmbient(self)) return;
    // Removes the blur but keeps the view, which may hold the text.
    UIVisualEffectView *background = C9ObjectIvar(self, "_backgroundView");
    if ([background isKindOfClass:[UIVisualEffectView class]] && background.effect) background.effect = nil;
    C9LayoutUserText(self);
}
%end

%hook SUICStreamingTextView
- (void)setWords:(id)words {
    %orig;
    // Words arrive while you speak, often without a new layout of the parent.
    static Class utteranceClass;
    if (!utteranceClass) utteranceClass = NSClassFromString(@"SiriSharedUICompactUserUtteranceView");
    UIView *parent = self.superview;
    while (parent && ![parent isKindOfClass:utteranceClass]) parent = parent.superview;
    if (parent && C9ObjectIvar(parent, "_streamingTextView") == self) C9LayoutUserText(parent);
}
%end

%hook SiriSharedUICompactConversationView
- (BOOL)_useShadowForPlatter {
    return C9IsPlainConversation(self) ? NO : %orig;
}
- (void)layoutSubviews {
    %orig;
    C9ConversationLaidOut(self);
}
- (void)setCenter:(CGPoint)center {
    %orig;
    C9PlaceConversation(self);
}
%end

%hook SiriSharedUICompactView
- (void)didMoveToWindow {
    %orig;
    // iOS 9 Siri was always dark, and white text needs dark cards.
    if (self.window && self.overrideUserInterfaceStyle != UIUserInterfaceStyleDark) self.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
}
- (void)layoutSubviews {
    %orig;
    if ([self respondsToSelector:@selector(conversationView)]) C9PlaceConversation([self conversationView]);
}
// iOS 9 always wrote down what you said.
- (BOOL)alwaysShowRecognizedSpeech {
    return YES;
}
- (BOOL)conversationViewShouldAlwaysShowSpeechFeedback:(id)view {
    return YES;
}
%end

%end

static void C9StartSiriText(void) {
    // Usually linked by SiriViewService already.
    dlopen("/System/Library/PrivateFrameworks/SiriSharedUI.framework/SiriSharedUI", RTLD_LAZY);
    NSDictionary<NSString *, NSArray<NSString *> *> *expected = @{
        @"SiriSharedUICompactView": @[@"conversationView", @"snippetView", @"alwaysShowRecognizedSpeech", @"conversationViewShouldAlwaysShowSpeechFeedback:"],
        @"SiriSharedUICompactConversationView": @[@"layoutSubviews", @"_useShadowForPlatter", @"conversationSnippetViews", @"serverUtterances"],
        @"SiriSharedUICompactServerUtteranceView": @[@"_fontForUtteranceLabel"],
        @"SiriSharedUICompactUserUtteranceView": @[@"_fontForStreamingTextView", @"_createStreamingTextViewForEmojisOnly:"],
    };
    BOOL complete = YES;
    for (NSString *name in expected) {
        Class cls = NSClassFromString(name);
        if (!cls) complete = NO;
        NSMutableArray *missing = [NSMutableArray array];
        for (NSString *selector in expected[name]) {
            if (!class_getInstanceMethod(cls, NSSelectorFromString(selector))) [missing addObject:selector];
        }
        C9SiriLog(@"%@: %@", name, !cls ? @"class not found" : (missing.count ? [@"missing " stringByAppendingString:[missing componentsJoinedByString:@", "]] : @"ok"));
    }
    // Apple's own sizes, to compare with ours.
    for (NSString *name in @[@"siriui_userUtteranceFont", @"siriui_serverUtteranceFont"]) {
        SEL selector = NSSelectorFromString(name);
        UIFont *font = [UIFont respondsToSelector:selector] ? ((id (*)(id, SEL))objc_msgSend)([UIFont class], selector) : nil;
        C9SiriLog(@"%@: %@ %.1f", name, font.fontName ?: @"none", font.pointSize);
    }
    if (complete) %init(C9SiriText);
    C9SiriLog(@"iOS 9 text %@", complete ? @"on" : @"off");
}

#pragma mark - Hooks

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
        C9SiriLog(@"Siri opened in %@", NSStringFromClass([self class]));
        C9WriteSiriLog();
    }
}
- (void)layoutSubviews {
    %orig;
    if (!self.hidden && C9IsSiriWindow(self)) C9LayoutSiriBackdrop(self, NO);
}
%end

%end

#pragma mark - Start

// A respring leaves SiriViewService running with the old tweak and the old
// settings. It is ended once when SpringBoard starts; iOS starts it again.
static void C9EndSiriProcess(void) {
    int query[4] = {CTL_KERN, KERN_PROC, KERN_PROC_ALL, 0};
    size_t size = 0;
    if (sysctl(query, 4, NULL, &size, NULL, 0) != 0 || size == 0) {
        C9SiriLog(@"process list not readable");
        return;
    }
    size += 16 * sizeof(struct kinfo_proc); // room for processes started meanwhile
    struct kinfo_proc *list = (struct kinfo_proc *)malloc(size);
    if (!list) return;
    if (sysctl(query, 4, list, &size, NULL, 0) == 0) {
        for (size_t i = 0; i < size / sizeof(struct kinfo_proc); i++) {
            if (strcmp(list[i].kp_proc.p_comm, "SiriViewService") != 0) continue;
            int result = kill(list[i].kp_proc.p_pid, SIGKILL);
            C9SiriLog(@"old Siri process %@", result == 0 ? @"ended" : @"could not be ended");
        }
    }
    free(list);
}

%ctor {
    logEnabled = C9SettingBool(@"siriLog", YES);
    if (C9IsSpringBoard()) C9EndSiriProcess();
    else if (C9IsInCallService()) return; // the all-in-one package loads there too
    if (!C9TweakEnabled() || !C9SettingBool(@"siriEnabled", YES)) return;

    if (C9SettingBool(@"siriHideOrb", YES)) %init(C9SiriOrb);
    textAtTop = C9SettingBool(@"siriTextAtTop", YES);
    if (!C9IsSpringBoard()) {
        C9SiriLog(@"loaded in %@", [NSBundle mainBundle].bundleIdentifier);
        if (C9SettingBool(@"siriClassicText", YES)) C9StartSiriText();
        else C9SiriLog(@"iOS 9 text is turned off in the settings");
    }
    // Siri frameworks may load late, so look again after a while.
    C9FindLevelMethods();
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ C9FindLevelMethods(); });
    if (!C9IsSpringBoard()) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ C9WriteSiriPart(nil); });
        return;
    }

    C9SiriReadSettings();
    %init(C9Siri);
    int token = 0;
    notify_register_dispatch(C9_NOTIFY_SIRI_TEXT, &token, dispatch_get_main_queue(), ^(int t) { C9HidePrompt(); });
    notify_register_dispatch(C9_NOTIFY_SIRI_FILES, &token, dispatch_get_main_queue(), ^(int t) { C9WriteSiriLog(); });
    [[NSNotificationCenter defaultCenter] addObserverForName:C9SettingsDidChangeNotification object:nil queue:[NSOperationQueue mainQueue] usingBlock:^(NSNotification *note) {
        C9SiriReadSettings();
    }];
}
