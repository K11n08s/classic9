// Slider module: iOS 9 "slide to unlock" on the lock screen.
//
// How unlocking works: the cover sheet is a horizontal pager whose left page
// is the widgets page. On iOS 17 that page has its own blurred background, and
// unlocking while it is showing leaves the blur over the home screen for over
// a second. So once the lock screen has been dragged far enough to the right,
// the drag is ended, the pager returns to the main page without animation and
// only then is the unlock requested (Face ID or the passcode).

#import "C9Core.h"
#import <objc/runtime.h>
#import "C9SlideView.h"
#import "C9SliderText.h"

@interface SBUIPasscodeLockViewFactory : NSObject
+ (UIView *)passcodeLockViewForUsersCurrentStyle;
@end
@interface SBUIPasscodeLockViewBase : UIView
- (void)setUsesBiometricPresentation:(BOOL)uses;
- (void)setBackgroundAlpha:(double)alpha;
- (void)setCustomBackgroundColor:(UIColor *)color;
- (void)setKeypadVisible:(BOOL)visible animated:(BOOL)animated;
@end
@interface CSPasscodeViewController : UIViewController
@end
@interface SBPasscodeEntryTransientOverlayViewController : UIViewController
@end

// Slider center measured from the bottom, as a fraction of the screen height.
static const CGFloat kSliderCenterFromBottom = 0.12;
static const CGFloat kSliderBandHeight = 120.0;
// How far (fraction of the screen width) the lock screen must be dragged to unlock.
static const CGFloat kUnlockDistance = 0.25;
// A flick unlocks from a shorter distance (points, points per second).
static const CGFloat kFlickDistance = 30.0;
static const CGFloat kFlickVelocity = 500.0;

static BOOL sliderEnabled;
static BOOL showChevron;
static BOOL smartHiding;
static CGFloat fontSize;
static NSString *sliderText;
static UIColor *sliderColor;

static BOOL onLockScreen = YES;
static BOOL unlockPending = NO;

static __weak CSMainPageView *mainPage;
static __weak CSScrollView *pager;
static __weak CSCoverSheetViewController *coverSheet;
static C9SlideView *slideView;

static void C9SliderReadSettings(void) {
    double size = C9SettingDouble(@"sliderFontSize", 25.0);
    sliderEnabled = C9TweakEnabled() && C9SettingBool(@"sliderEnabled", YES);
    showChevron = C9SettingBool(@"sliderShowChevron", YES);
    smartHiding = C9SettingBool(@"sliderAutoHide", YES);
    fontSize = (size >= 8.0 && size <= 80.0) ? size : 25.0;
    // Empty, or still the old English default: the device language.
    sliderText = C9SettingString(@"sliderText", @"");
    if (!sliderText.length || [sliderText isEqualToString:@"slide to unlock"]) sliderText = C9LocalizedSliderText();
    sliderColor = C9ColorFromHex(C9SettingString(@"sliderColor", @"#FFFFFF"), [UIColor whiteColor]);
}

#pragma mark - Slider placement

static void C9SlideContentTo(CGFloat x, NSTimeInterval duration);
static BOOL passcodeShowing = NO;
static void C9DropKeypad(BOOL fade);
static BOOL C9DeviceAuthenticated(void);

static void C9SliderRefresh(void) {
    CSMainPageView *page = mainPage;
    if (!page) return;

    if (!slideView) slideView = [[C9SlideView alloc] initWithText:sliderText fontSize:fontSize];

    if (!onLockScreen || !sliderEnabled) {
        [slideView hide];
        [slideView removeFromSuperview];
        return;
    }

    if (slideView.superview != page) [page addSubview:slideView];
    CGFloat height = page.bounds.size.height;
    CGFloat centerY = height * (1.0 - kSliderCenterFromBottom);
    slideView.bounds = CGRectMake(0, 0, page.bounds.size.width, kSliderBandHeight);
    slideView.center = CGPointMake(page.bounds.size.width / 2.0, round(centerY));
    [slideView applyText:sliderText fontSize:fontSize color:sliderColor showChevron:showChevron];
    [page bringSubviewToFront:slideView];

    BOOL stepAside = smartHiding && C9NotificationsAreVisible();
    if (stepAside) [slideView hide];
    else if (slideView.hidden) [slideView show];
}

static void C9SetOnLockScreen(BOOL locked) {
    if (onLockScreen == locked) return;
    onLockScreen = locked;
    C9SliderRefresh();
    // Everything goes back into place out of sight: on locking at once, after an
    // unlock when the lock screen has gone.
    if (locked) {
        C9SlideContentTo(0.0, 0.0);
    } else {
        passcodeShowing = NO;
        C9DropKeypad(YES);
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.8 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            C9SlideContentTo(0.0, 0.0);
        });
    }
}

static void C9RequestUnlock(void) {
    SBLockScreenManager *manager = [%c(SBLockScreenManager) sharedInstance];
    if ([manager respondsToSelector:@selector(lockScreenViewControllerRequestsUnlock)]) {
        [manager lockScreenViewControllerRequestsUnlock];
    }
}

// Offset at which the pager shows the main lock screen page. Page numbers are
// not used: on iOS 17 page 1 is the camera, not the main page.
static CGFloat C9MainPageOffsetX(UIScrollView *scrollView) {
    CSMainPageView *page = mainPage;
    if (!page.superview || !scrollView) return 0.0;
    return [page.superview convertPoint:page.frame.origin toView:scrollView].x;
}

static void C9ShowMainPage(BOOL animated) {
    CSScrollView *scrollView = pager;
    if (!scrollView) return;
    [scrollView setContentOffset:CGPointMake(C9MainPageOffsetX(scrollView), scrollView.contentOffset.y) animated:animated];
}

static void C9SlideUnlock(CSScrollView *scrollView) {
    if (unlockPending) return;
    unlockPending = YES;
    // Toggling the pan gesture ends the current drag; then snap back to the main page.
    scrollView.panGestureRecognizer.enabled = NO;
    scrollView.panGestureRecognizer.enabled = YES;
    [scrollView setContentOffset:CGPointMake(C9MainPageOffsetX(scrollView), scrollView.contentOffset.y) animated:NO];
    dispatch_async(dispatch_get_main_queue(), ^{
        C9RequestUnlock();
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            unlockPending = NO;
        });
    });
}

#pragma mark - Swipe

// The swipe is read by a gesture of its own on the main lock screen page, so it
// does not depend on how the system pager scrolls. As on iOS 9 the label, the
// clock, the date and the notifications follow the finger. Letting go past a
// quarter of the screen, or with a flick, carries them off the screen and
// unlocks; otherwise they spring back.

// Views whose contents are moved. The offset is set as their sublayerTransform:
// it is no part of any frame, so the system's (and the Clock module's) layout
// is not disturbed by it.
static NSHashTable<UIView *> *slidingViews;
static CGFloat slideOffset = 0.0;

static void C9FindSlidingViews(void) {
    slidingViews = [NSHashTable weakObjectsHashTable];
    UIView *page = mainPage;
    if (!page) return;
    [slidingViews addObject:page];
    if (!page.window) return;
    // The clock and the notifications, unless they are part of the page.
    NSArray<NSString *> *names = @[@"CSProminentDisplayView", @"SBFLockScreenDateView", @"NCNotificationListView"];
    NSMutableArray<UIView *> *queue = [NSMutableArray arrayWithObject:page.window];
    for (NSUInteger index = 0; index < queue.count && index < 2000; index++) {
        UIView *view = queue[index];
        if (view == page) continue;
        BOOL found = NO;
        for (NSString *name in names) {
            Class cls = NSClassFromString(name);
            if (cls && [view isKindOfClass:cls]) found = YES;
        }
        if (found) [slidingViews addObject:view];
        else [queue addObjectsFromArray:view.subviews];
    }
}

// Moves everything to `x` points right of its place.
static void C9SlideContentTo(CGFloat x, NSTimeInterval duration) {
    slideOffset = x;
    CATransform3D transform = CATransform3DMakeTranslation(x, 0.0, 0.0);
    for (UIView *view in slidingViews.allObjects) {
        CALayer *layer = view.layer;
        CALayer *shown = layer.presentationLayer ?: layer;
        CATransform3D from = shown.sublayerTransform;
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        [layer removeAnimationForKey:@"c9Slide"];
        layer.sublayerTransform = transform;
        if (duration > 0.0) {
            CABasicAnimation *animation = [CABasicAnimation animationWithKeyPath:@"sublayerTransform"];
            animation.fromValue = [NSValue valueWithCATransform3D:from];
            animation.toValue = [NSValue valueWithCATransform3D:transform];
            animation.duration = duration;
            animation.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut];
            [layer addAnimation:animation forKey:@"c9Slide"];
        }
        [CATransaction commit];
    }
}

#pragma mark - Passcode screen sliding in

// On iOS 9 the passcode screen was the page on the left and came in with the
// finger. iOS 17 only shows its passcode screen once an unlock is requested, and
// fades it in. So a second, inert keypad of the same kind lies one screen to the
// left and moves along with everything else. The real one appears in the same
// place, kept invisible by an empty mask (which does not block touches) until
// its keypad is ready; then the two change places. On Cancel it is the other way
// around.
static UIView *keypadStage;   // covers the window, passes touches through
static UIView *keypadCopy;
static __weak UIView *realPasscode;

static BOOL C9DeviceAuthenticated(void) {
    CSCoverSheetViewController *controller = coverSheet;
    return [controller respondsToSelector:@selector(isAuthenticated)] && controller.authenticated;
}

static UIView *C9FindSubview(UIView *root, NSString *className) {
    Class cls = NSClassFromString(className);
    if (!cls || !root) return nil;
    NSMutableArray<UIView *> *queue = [NSMutableArray arrayWithObject:root];
    for (NSUInteger index = 0; index < queue.count && index < 400; index++) {
        if ([queue[index] isKindOfClass:cls]) return queue[index];
        [queue addObjectsFromArray:queue[index].subviews];
    }
    return nil;
}

// A passcode view made by the factory has a black background of its own, which
// covered the wallpaper as it came in. Only the text and the keys may show:
// everything that spans the screen loses its color, and is hidden if there is
// nothing in it.
static void C9ClearBackground(UIView *view, CGSize screen) {
    if ([view isKindOfClass:[UIControl class]] || [view isKindOfClass:[UILabel class]]) return;
    CGSize size = view.bounds.size;
    if (size.width >= screen.width * 0.9 && size.height >= screen.height * 0.6) {
        view.opaque = NO;
        view.backgroundColor = [UIColor clearColor];
        view.layer.contents = nil;
        for (CALayer *layer in view.layer.sublayers) {
            // Plain layers only; the others belong to subviews.
            if (![layer.delegate isKindOfClass:[UIView class]] && layer.bounds.size.height >= screen.height * 0.6) layer.hidden = YES;
        }
        if (view != keypadCopy && view.subviews.count == 0) view.hidden = YES;
    }
    for (UIView *subview in view.subviews) C9ClearBackground(subview, screen);
}

static void C9MakeKeypad(void) {
    if (keypadCopy || !sliderEnabled) return;
    Class factory = NSClassFromString(@"SBUIPasscodeLockViewFactory");
    if (![factory respondsToSelector:@selector(passcodeLockViewForUsersCurrentStyle)]) return;
    UIView *view = nil;
    @try {
        view = [factory passcodeLockViewForUsersCurrentStyle];
        // Only numeric keypads: a keyboard cannot be shown ahead of time.
        Class keypadClass = NSClassFromString(@"SBUIPasscodeLockViewWithKeypad");
        if (!keypadClass || ![view isKindOfClass:keypadClass]) return;
        SBUIPasscodeLockViewBase *lockView = (SBUIPasscodeLockViewBase *)view;
        if ([lockView respondsToSelector:@selector(setUsesBiometricPresentation:)]) [lockView setUsesBiometricPresentation:NO];
        if ([lockView respondsToSelector:@selector(setCustomBackgroundColor:)]) [lockView setCustomBackgroundColor:[UIColor clearColor]];
        if ([lockView respondsToSelector:@selector(setBackgroundAlpha:)]) [lockView setBackgroundAlpha:0.0];
        if ([lockView respondsToSelector:@selector(setKeypadVisible:animated:)]) [lockView setKeypadVisible:YES animated:NO];
    } @catch (NSException *exception) {
        return;
    }
    view.userInteractionEnabled = NO;
    keypadCopy = view;
}

// Puts the copy one screen to the left. Not when Face ID already knows the
// user: then the home screen comes next, not the keypad.
static void C9PlaceKeypad(void) {
    UIWindow *window = mainPage.window;
    if (!window || C9DeviceAuthenticated()) {
        keypadStage.hidden = YES;
        return;
    }
    C9MakeKeypad();
    if (!keypadCopy) return;
    if (!keypadStage) {
        keypadStage = [[UIView alloc] init];
        keypadStage.userInteractionEnabled = NO;
        keypadStage.accessibilityElementsHidden = YES;
    }
    CGSize size = window.bounds.size;
    keypadStage.frame = window.bounds;
    keypadStage.alpha = 1.0;
    keypadStage.hidden = NO;
    if (keypadStage.superview != window) [window addSubview:keypadStage];
    [window bringSubviewToFront:keypadStage];
    if (keypadCopy.superview != keypadStage) [keypadStage addSubview:keypadCopy];
    keypadCopy.frame = CGRectMake(-size.width, 0.0, size.width, size.height);
    [keypadCopy layoutIfNeeded];
    C9ClearBackground(keypadCopy, size);
    [slidingViews addObject:keypadStage];
}

static void C9ShowRealPasscode(void) {
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    realPasscode.layer.mask = nil;
    keypadStage.hidden = YES;
    [CATransaction commit];
}

// Throws the copy away, so a changed passcode type or language is picked up.
static void C9DropKeypad(BOOL fade) {
    realPasscode.layer.mask = nil;
    UIView *stage = keypadStage;
    keypadStage = nil;
    keypadCopy = nil;
    if (!stage) return;
    if (!fade || stage.hidden) {
        [stage removeFromSuperview];
        return;
    }
    [UIView animateWithDuration:0.15 animations:^{ stage.alpha = 0.0; } completion:^(BOOL finished) {
        [stage removeFromSuperview];
    }];
}

static BOOL C9KeypadIsReady(UIView *passcode) {
    UIView *pad = C9FindSubview(passcode, @"SBUIPasscodeLockNumberPad");
    if (!pad.window) return NO;
    CGFloat alpha = 1.0;
    for (UIView *view = pad; view; view = view.superview) {
        if (view.hidden) return NO;
        alpha *= view.alpha;
    }
    return alpha > 0.95;
}

static void C9WaitForRealKeypad(NSInteger tries) {
    if (keypadStage.hidden || !keypadStage) return;
    if (tries <= 0 || C9KeypadIsReady(realPasscode)) {
        C9ShowRealPasscode();
        return;
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.05 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        C9WaitForRealKeypad(tries - 1);
    });
}

static void C9SlidePasscode(UIView *passcode, CGFloat from, CGFloat to, NSTimeInterval duration) {
    CABasicAnimation *animation = [CABasicAnimation animationWithKeyPath:@"sublayerTransform"];
    animation.fromValue = [NSValue valueWithCATransform3D:CATransform3DMakeTranslation(from, 0.0, 0.0)];
    animation.toValue = [NSValue valueWithCATransform3D:CATransform3DMakeTranslation(to, 0.0, 0.0)];
    animation.duration = duration;
    animation.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut];
    [passcode.layer addAnimation:animation forKey:@"c9Passcode"];
}

static void C9PasscodeWillAppear(UIView *passcode) {
    passcodeShowing = YES;
    if (!sliderEnabled || slideOffset <= 0.0 || !passcode) return; // not opened by a slide
    realPasscode = passcode;
    if (keypadStage && !keypadStage.hidden) {
        passcode.layer.mask = [CALayer layer];
        // In case the appearance never completes.
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            if (passcodeShowing) C9ShowRealPasscode();
        });
    } else {
        C9SlidePasscode(passcode, -mainPage.bounds.size.width, 0.0, 0.3);
    }
}

static void C9PasscodeDidAppear(void) {
    C9WaitForRealKeypad(24);
}

static void C9PasscodeWillDisappear(UIView *passcode) {
    passcodeShowing = NO;
    if (!sliderEnabled || slideOffset <= 0.0 || C9DeviceAuthenticated()) return;
    // Cancelled: the keypad leaves to the left and the lock screen comes back.
    if (keypadCopy && keypadStage && passcode) {
        passcode.layer.mask = [CALayer layer];
        C9ClearBackground(keypadCopy, keypadStage.bounds.size);
        keypadStage.hidden = NO;
    }
    C9SlideContentTo(0.0, 0.35);
}

static void C9PasscodeDidDisappear(UIView *passcode) {
    passcode.layer.mask = nil;
}

// The rest of the way off the screen, at the speed of the finger, then unlock.
static void C9SlideOutAndUnlock(CGFloat width, CGFloat velocity) {
    unlockPending = YES;
    if (C9DeviceAuthenticated()) C9DropKeypad(YES); // recognized during the swipe
    NSTimeInterval duration = (width - slideOffset) / MAX(velocity, 1200.0);
    C9SlideContentTo(width, MIN(MAX(duration, 0.1), 0.3));
    C9RequestUnlock();
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        unlockPending = NO;
    });
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        // Neither unlocked nor asked for the passcode: come back.
        if (onLockScreen && !passcodeShowing && slideOffset >= width) C9SlideContentTo(0.0, 0.3);
    });
}

@interface C9SlideGesture : NSObject <UIGestureRecognizerDelegate>
@end

static C9SlideGesture *slideGesture;

// Dragging the volume slider must not unlock as well.
static BOOL C9TouchBelongsToControl(UIView *view) {
    Class volumeView = NSClassFromString(@"MPVolumeView");
    for (UIView *current = view; current && current != mainPage; current = current.superview) {
        if ([current isKindOfClass:[UISlider class]]) return YES;
        if (volumeView && [current isKindOfClass:volumeView]) return YES;
    }
    return NO;
}

static BOOL C9SlideAllowed(void) {
    return onLockScreen && sliderEnabled && !unlockPending && C9IsUILocked();
}

@implementation C9SlideGesture
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gesture shouldReceiveTouch:(UITouch *)touch {
    return !C9TouchBelongsToControl(touch.view);
}
- (BOOL)gestureRecognizerShouldBegin:(UIPanGestureRecognizer *)pan {
    if (!C9SlideAllowed()) return NO;
    CGPoint velocity = [pan velocityInView:pan.view];
    return velocity.x > 0.0 && velocity.x > fabs(velocity.y) * 1.2;
}
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gesture shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)other {
    return YES;
}
- (void)panned:(UIPanGestureRecognizer *)pan {
    CGFloat width = pan.view.bounds.size.width;
    CGFloat travel = MAX(0.0, [pan translationInView:pan.view].x);
    CGFloat velocity = [pan velocityInView:pan.view].x;
    switch (pan.state) {
        case UIGestureRecognizerStateBegan:
            C9FindSlidingViews();
            C9PlaceKeypad();
            C9SlideContentTo(travel, 0.0);
            break;
        case UIGestureRecognizerStateChanged:
            C9SlideContentTo(travel, 0.0);
            break;
        case UIGestureRecognizerStateEnded: {
            BOOL far = width > 0.0 && travel > width * kUnlockDistance && velocity > -100.0; // not on the way back
            BOOL flick = travel > kFlickDistance && velocity > kFlickVelocity;
            if ((far || flick) && C9SlideAllowed()) C9SlideOutAndUnlock(width, velocity);
            else C9SlideContentTo(0.0, 0.25);
            break;
        }
        case UIGestureRecognizerStateCancelled:
        case UIGestureRecognizerStateFailed:
            C9SlideContentTo(0.0, 0.25);
            break;
        default:
            break;
    }
}
@end

static void C9AttachSlideGesture(UIView *page) {
    static const void *kAttachedKey = &kAttachedKey;
    if (objc_getAssociatedObject(page, kAttachedKey)) return;
    if (!slideGesture) slideGesture = [[C9SlideGesture alloc] init];
    UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:slideGesture action:@selector(panned:)];
    pan.delegate = slideGesture;
    pan.cancelsTouchesInView = NO;
    pan.delaysTouchesBegan = NO;
    [page addGestureRecognizer:pan];
    objc_setAssociatedObject(page, kAttachedKey, pan, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

// Stock views hidden in favor of the slider, so they can come back when the
// module is turned off.
static NSHashTable<UIView *> *hiddenViews;

static void C9HideView(UIView *view) {
    if (!sliderEnabled || !view) return;
    if (!hiddenViews) hiddenViews = [NSHashTable weakObjectsHashTable];
    [hiddenViews addObject:view];
    view.alpha = 0.0;
    view.hidden = YES;
}

static void C9RestoreHiddenViews(void) {
    for (UIView *view in hiddenViews) {
        view.alpha = 1.0;
        view.hidden = NO;
        [view.superview setNeedsLayout];
    }
    [hiddenViews removeAllObjects];
}

// Applies the on/off switch to everything that is already on screen.
static void C9SliderSettingsChanged(void) {
    C9SliderReadSettings();
    if (!sliderEnabled) {
        C9RestoreHiddenViews();
        C9SlideContentTo(0.0, 0.0);
        C9DropKeypad(NO);
    }
    C9SliderRefresh();
    [mainPage.window setNeedsLayout];
    if (coverSheet.isViewLoaded) [coverSheet.view setNeedsLayout];
}

%group C9Slider

%hook CSMainPageView
- (void)layoutSubviews {
    %orig;
    mainPage = self;
    C9AttachSlideGesture(self);
    C9SliderRefresh();
}
%end

// The stock "Swipe up to open" hint is replaced by the slider.
%hook SBUICallToActionLabel
- (void)setText:(id)text forLanguage:(id)language animated:(BOOL)animated {
    %orig(sliderEnabled ? @"" : text, language, animated);
}
%end

// Unlock once the lock screen has been pulled to the right of the main page
// by part of the screen width. The camera page lies to the right of the main
// page, so pulling left never unlocks.
static void C9CheckSlide(CSScrollView *scrollView, BOOL requireDrag) {
    if (!sliderEnabled || !onLockScreen || unlockPending || !mainPage) return;
    if (requireDrag && !scrollView.isDragging) return;
    CGFloat width = scrollView.bounds.size.width;
    if (width <= 0.0) return;
    CGFloat pulled = C9MainPageOffsetX(scrollView) - scrollView.contentOffset.x;
    CGFloat needed = width * (requireDrag ? kUnlockDistance : 0.5);
    if (pulled > needed && C9IsUILocked()) C9SlideUnlock(scrollView);
}

%hook CSScrollView
- (void)layoutSubviews {
    %orig;
    pager = self;
    // Scroll views lay out on every frame of a drag.
    C9CheckSlide(self, YES);
}
- (void)setContentOffset:(CGPoint)offset {
    %orig;
    C9CheckSlide(self, YES);
}
- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)gesture {
    if (gesture == self.panGestureRecognizer && C9SlideAllowed() && mainPage) {
        CGPoint velocity = [self.panGestureRecognizer velocityInView:self];
        BOOL onMainPage = fabs(self.contentOffset.x - C9MainPageOffsetX(self)) < 2.0;
        if (onMainPage && velocity.x > 0.0 && velocity.x > fabs(velocity.y)) return NO;
    }
    return %orig;
}
- (void)_bs_didEndScrolling {
    %orig;
    // A fast flick can end left of the main page before a drag check runs.
    C9CheckSlide(self, NO);
}
%end

// Keep the widgets page empty while locked; it is only the unlock target.
%hook CSTodayContentView
- (void)layoutSubviews {
    %orig;
    BOOL empty = onLockScreen && sliderEnabled;
    self.hidden = empty;
    self.alpha = empty ? 0.0 : 1.0;
}
%end

%hook CSTodayPageViewController
- (void)aggregateAppearance:(CSAppearance *)appearance {
    %orig;
    if (!sliderEnabled || !onLockScreen || ![%c(CSComponent) respondsToSelector:@selector(dateView)]) return;
    CSComponent *date = [%c(CSComponent) dateView];
    if ([date respondsToSelector:@selector(hidden:)]) date = [date hidden:YES];
    if ([appearance respondsToSelector:@selector(addComponent:)]) [appearance addComponent:date];
}
%end

// Hide the home bar hint and the page dots.
%hook CSTeachableMomentsContainerViewController
- (void)viewDidLayoutSubviews {
    %orig;
    C9HideView(self.view);
}
%end

%hook CSFixedFooterViewController
- (void)viewDidLayoutSubviews {
    %orig;
    C9HideView(self.view);
}
%end

// Hide the flashlight and camera buttons.
%hook CSCoverSheetView
- (void)layoutSubviews {
    %orig;
    UIView *quickActions = C9ObjectIvar(self, "_quickActionsView");
    if ([quickActions isKindOfClass:[UIView class]]) C9HideView(quickActions);
}
%end

// Only report the passcode UI as visible while really locked. Reporting it after
// an unlock kept the cover sheet blur over the home screen for over a second.
%hook CSViewController
- (BOOL)isPasscodeLockVisible {
    return (sliderEnabled && onLockScreen && C9IsUILocked()) ? YES : %orig;
}
%end

// "Cancel" on the passcode keypad returns to the main lock screen page.
%hook SBUIPasscodeLockNumberPad
- (void)_cancelButtonHit {
    %orig;
    if (sliderEnabled) C9ShowMainPage(YES);
}
%end

// The passcode screen of the lock screen.
%hook CSPasscodeViewController
- (void)viewWillAppear:(BOOL)animated {
    %orig;
    C9PasscodeWillAppear(C9ObjectIvar(self, "_passcodeLockView"));
}
- (void)viewDidAppear:(BOOL)animated {
    %orig;
    C9PasscodeDidAppear();
}
- (void)viewWillDisappear:(BOOL)animated {
    %orig;
    C9PasscodeWillDisappear(C9ObjectIvar(self, "_passcodeLockView"));
}
- (void)viewDidDisappear:(BOOL)animated {
    %orig;
    C9PasscodeDidDisappear(C9ObjectIvar(self, "_passcodeLockView"));
}
%end

// The passcode screen shown as an overlay.
%hook SBPasscodeEntryTransientOverlayViewController
- (void)viewWillAppear:(BOOL)animated {
    %orig;
    C9PasscodeWillAppear(C9ObjectIvar(self, "_passcodeView"));
}
- (void)viewDidAppear:(BOOL)animated {
    %orig;
    C9PasscodeDidAppear();
}
- (void)viewWillDisappear:(BOOL)animated {
    %orig;
    C9PasscodeWillDisappear(C9ObjectIvar(self, "_passcodeView"));
}
- (void)viewDidDisappear:(BOOL)animated {
    %orig;
    C9PasscodeDidDisappear(C9ObjectIvar(self, "_passcodeView"));
    if (!sliderEnabled) return;
    CSCoverSheetViewController *controller = coverSheet;
    BOOL authenticated = [controller respondsToSelector:@selector(isAuthenticated)] && controller.authenticated;
    if (authenticated && C9IsUILocked()) C9RequestUnlock();
    // Reset to the main page after the unlock transition, without animation.
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.6 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        C9ShowMainPage(NO);
    });
}
%end

%hook CSCoverSheetViewController
- (void)viewWillAppear:(BOOL)animated {
    %orig;
    coverSheet = self;
    C9SetOnLockScreen(!self.authenticated);
}
%end

%hook SBLockScreenManager
- (BOOL)_finishUIUnlockFromSource:(int)source withOptions:(id)options {
    BOOL result = %orig;
    C9SetOnLockScreen(NO);
    return result;
}
%end

// The widgets page must stay reachable while locked, since it is the unlock target.
%hook SBMainDisplayPolicyAggregator
- (BOOL)_allowsCapabilityLockScreenTodayViewWithExplanation:(id *)explanation {
    return sliderEnabled ? YES : %orig;
}
- (BOOL)_allowsCapabilityTodayViewWithExplanation:(id *)explanation {
    return sliderEnabled ? YES : %orig;
}
%end

%end

static void C9SliderDisplayChanged(CFNotificationCenterRef center, void *observer, CFStringRef name, const void *object, CFDictionaryRef userInfo) {
    dispatch_async(dispatch_get_main_queue(), ^{
        C9SetOnLockScreen(YES);
        if (!unlockPending && !passcodeShowing) C9SlideContentTo(0.0, 0.0);
        // Ready before the first swipe, so the swipe does not have to wait for it.
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.3 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            if (onLockScreen && !C9DeviceAuthenticated()) C9MakeKeypad();
        });
    });
}

%ctor {
    // Always hooked: every hook checks the switch, so it works without a respring.
    if (!C9IsSpringBoard()) return;
    C9SliderReadSettings();
    C9StartNotificationTracker();
    %init(C9Slider);

    NSNotificationCenter *center = [NSNotificationCenter defaultCenter];
    [center addObserverForName:C9SettingsDidChangeNotification object:nil queue:[NSOperationQueue mainQueue] usingBlock:^(NSNotification *note) {
        C9SliderSettingsChanged();
    }];
    [center addObserverForName:C9NotificationVisibilityDidChangeNotification object:nil queue:[NSOperationQueue mainQueue] usingBlock:^(NSNotification *note) {
        C9SliderRefresh();
    }];
    CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(), NULL, C9SliderDisplayChanged,
                                    CFSTR("com.apple.iokit.hid.displayStatus"), NULL, CFNotificationSuspensionBehaviorDeliverImmediately);
}
