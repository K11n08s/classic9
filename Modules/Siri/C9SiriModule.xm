// Siri module: full-screen iOS 9 style Siri.
// iOS 17 shows Siri as a small glowing orb over whatever is on screen. iOS 9
// covered the whole screen with a dark blur, greeted you with centered thin
// text and drew a colorful wave at the bottom. Siri's own window lives in
// SpringBoard; this module puts that backdrop underneath its content.

#import "C9Core.h"
#import <objc/runtime.h>
#import <QuartzCore/QuartzCore.h>

static NSString *promptText;
static BOOL showPrompt;
static BOOL showWave;

static void C9SiriReadSettings(void) {
    promptText = C9SettingString(@"siriPrompt", @"What can I help you with?");
    showPrompt = C9SettingBool(@"siriShowPrompt", YES);
    showWave = C9SettingBool(@"siriShowWave", YES);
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
            CGFloat height = mid * 0.95 * curve->amplitude * fabs(breath);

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
    if (!hidden && wasHidden && C9IsSiriWindow(self)) C9LayoutSiriBackdrop(self, YES);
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
    if (!C9IsSpringBoard()) return;
    C9SiriReadSettings();
    %init(C9Siri);
    [[NSNotificationCenter defaultCenter] addObserverForName:C9SettingsDidChangeNotification object:nil queue:[NSOperationQueue mainQueue] usingBlock:^(NSNotification *note) {
        C9SiriReadSettings();
    }];
}
