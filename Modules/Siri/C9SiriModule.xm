// Siri module: full-screen iOS 9 style Siri.
// iOS 17 shows Siri as a small glowing orb over whatever is on screen. iOS 9
// covered the whole screen with a dark blur, greeted you with a line of thin
// text and drew a white wave at the bottom. Siri's own window lives in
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

// Three soft sine waves that drift, like the iOS 9 Siri waveform at rest.
@interface C9SiriWaveView : UIView
@end

@implementation C9SiriWaveView {
    CADisplayLink *_link;
    NSArray<CAShapeLayer *> *_lines;
    CGFloat _phase;
}

- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.userInteractionEnabled = NO;
        NSMutableArray *lines = [NSMutableArray array];
        NSArray *alphas = @[@0.9, @0.45, @0.25];
        for (NSNumber *alpha in alphas) {
            CAShapeLayer *line = [CAShapeLayer layer];
            line.strokeColor = [UIColor colorWithWhite:1.0 alpha:alpha.doubleValue].CGColor;
            line.fillColor = [UIColor clearColor].CGColor;
            line.lineWidth = lines.count == 0 ? 2.0 : 1.0;
            [self.layer addSublayer:line];
            [lines addObject:line];
        }
        _lines = lines;
    }
    return self;
}

- (void)didMoveToWindow {
    [super didMoveToWindow];
    [_link invalidate];
    _link = nil;
    if (self.window) {
        _link = [CADisplayLink displayLinkWithTarget:self selector:@selector(step)];
        _link.preferredFrameRateRange = CAFrameRateRangeMake(30, 30, 30);
        [_link addToRunLoop:[NSRunLoop mainRunLoop] forMode:NSRunLoopCommonModes];
    }
}

- (void)step {
    if (self.hidden || self.window.hidden) return;
    _phase += 0.12;
    CGFloat width = self.bounds.size.width, mid = self.bounds.size.height / 2.0;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    [_lines enumerateObjectsUsingBlock:^(CAShapeLayer *line, NSUInteger index, BOOL *stop) {
        CGFloat amplitude = mid * (0.55 - 0.15 * index) * (0.75 + 0.25 * sin(self->_phase * 0.7 + index));
        UIBezierPath *path = [UIBezierPath bezierPath];
        for (CGFloat x = 0; x <= width; x += 3.0) {
            CGFloat progress = x / width;
            // Fade the wave out towards both edges.
            CGFloat envelope = sin(progress * M_PI);
            CGFloat y = mid + amplitude * envelope * sin(progress * 2.0 * M_PI * 1.5 + self->_phase + index * 0.9);
            if (x == 0) [path moveToPoint:CGPointMake(x, y)];
            else [path addLineToPoint:CGPointMake(x, y)];
        }
        line.frame = self.bounds;
        line.path = path.CGPath;
    }];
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
    CGFloat side = 28.0;
    CGSize size = [prompt sizeThatFits:CGSizeMake(bounds.size.width - side * 2.0, CGFLOAT_MAX)];
    prompt.frame = CGRectMake(side, safe.top + 56.0, bounds.size.width - side * 2.0, size.height);

    UIView *wave = [backdrop viewWithTag:2];
    wave.hidden = !showWave;
    wave.frame = CGRectMake(0, bounds.size.height - safe.bottom - 150.0, bounds.size.width, 90.0);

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
