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

// The iOS 9 Siri waveform: overlapping pink, cyan and blue waves that blend
// into white where they meet, over a thin white line.
@interface C9SiriWaveView : UIView
@end

@implementation C9SiriWaveView {
    CADisplayLink *_link;
    NSArray<CAShapeLayer *> *_waves;
    CAShapeLayer *_line;
    CGFloat _phase;
}

- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.userInteractionEnabled = NO;
        NSArray<UIColor *> *colors = @[[UIColor colorWithRed:1.00 green:0.18 blue:0.47 alpha:0.75],
                                       [UIColor colorWithRed:0.20 green:0.85 blue:0.95 alpha:0.75],
                                       [UIColor colorWithRed:0.25 green:0.45 blue:1.00 alpha:0.75]];
        NSMutableArray *waves = [NSMutableArray array];
        for (UIColor *color in colors) {
            CAShapeLayer *wave = [CAShapeLayer layer];
            wave.fillColor = color.CGColor;
            wave.strokeColor = [UIColor clearColor].CGColor;
            wave.compositingFilter = @"screenBlendMode";
            wave.shadowColor = color.CGColor;
            wave.shadowOpacity = 0.9;
            wave.shadowRadius = 6.0;
            wave.shadowOffset = CGSizeZero;
            [self.layer addSublayer:wave];
            [waves addObject:wave];
        }
        _waves = waves;
        _line = [CAShapeLayer layer];
        _line.strokeColor = [UIColor colorWithWhite:1.0 alpha:0.85].CGColor;
        _line.fillColor = [UIColor clearColor].CGColor;
        _line.lineWidth = 1.0;
        [self.layer addSublayer:_line];
    }
    return self;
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

// A lens shaped blob centered at `center` (0..1) that bulges above and below the line.
static UIBezierPath *C9WaveBlob(CGFloat width, CGFloat mid, CGFloat center, CGFloat spread, CGFloat height, CGFloat phase) {
    UIBezierPath *path = [UIBezierPath bezierPath];
    NSInteger steps = 60;
    CGFloat start = MAX(0.0, center - spread), finish = MIN(1.0, center + spread);
    for (NSInteger pass = 0; pass < 2; pass++) {
        CGFloat sign = pass == 0 ? -1.0 : 1.0;
        for (NSInteger i = 0; i <= steps; i++) {
            CGFloat t = pass == 0 ? (CGFloat)i / steps : 1.0 - (CGFloat)i / steps;
            CGFloat x = start + (finish - start) * t;
            CGFloat local = (x - center) / spread;
            CGFloat envelope = pow(cos(local * M_PI_2), 2.0);
            CGFloat ripple = 0.75 + 0.25 * sin(local * 6.0 + phase);
            CGPoint point = CGPointMake(x * width, mid + sign * height * envelope * ripple);
            if (pass == 0 && i == 0) [path moveToPoint:point];
            else [path addLineToPoint:point];
        }
    }
    [path closePath];
    return path;
}

- (void)step {
    if (self.hidden || self.window.hidden) return;
    _phase += 0.08;
    CGFloat width = self.bounds.size.width, mid = self.bounds.size.height / 2.0;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    [_waves enumerateObjectsUsingBlock:^(CAShapeLayer *wave, NSUInteger index, BOOL *stop) {
        CGFloat p = self->_phase * (0.6 + 0.25 * index) + index * 2.1;
        CGFloat center = 0.5 + 0.22 * sin(p * 0.45);
        CGFloat spread = 0.16 + 0.05 * sin(p * 0.8);
        CGFloat height = mid * (0.55 + 0.35 * fabs(sin(p)));
        wave.frame = self.bounds;
        wave.path = C9WaveBlob(width, mid, center, spread, height, p).CGPath;
    }];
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
    if (!C9IsSpringBoard() || !C9TweakEnabled() || !C9SettingBool(@"siriEnabled", YES)) return;
    C9SiriReadSettings();
    %init(C9Siri);
    [[NSNotificationCenter defaultCenter] addObserverForName:C9SettingsDidChangeNotification object:nil queue:[NSOperationQueue mainQueue] usingBlock:^(NSNotification *note) {
        C9SiriReadSettings();
    }];
}
