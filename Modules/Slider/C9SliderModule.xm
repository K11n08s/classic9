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

// Slider center measured from the bottom, as a fraction of the screen height.
static const CGFloat kSliderCenterFromBottom = 0.12;
static const CGFloat kSliderBandHeight = 120.0;
// How far (fraction of the screen width) the lock screen must be dragged to unlock.
static const CGFloat kUnlockDistance = 0.25;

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
    sliderText = C9SettingString(@"sliderText", @"slide to unlock");
    sliderColor = C9ColorFromHex(C9SettingString(@"sliderColor", @"#FFFFFF"), [UIColor whiteColor]);
}

#pragma mark - Slider placement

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
    // bounds and center, not frame: the label may be moved by a swipe right now.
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
// does not depend on how the system pager scrolls. A swipe to the right moves
// the label along with the finger and unlocks past a quarter of the screen.
@interface C9SlideGesture : NSObject <UIGestureRecognizerDelegate>
@end

static C9SlideGesture *slideGesture;

// Dragging the volume slider, or swiping a notification to open it, must not
// unlock as well.
static BOOL C9TouchBelongsToControl(UIView *view) {
    Class volumeView = NSClassFromString(@"MPVolumeView");
    Class notificationCell = NSClassFromString(@"NCNotificationListCell");
    for (UIView *current = view; current && current != mainPage; current = current.superview) {
        if ([current isKindOfClass:[UISlider class]]) return YES;
        if (volumeView && [current isKindOfClass:volumeView]) return YES;
        if (notificationCell && [current isKindOfClass:notificationCell]) return YES;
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
    switch (pan.state) {
        case UIGestureRecognizerStateBegan:
        case UIGestureRecognizerStateChanged:
            slideView.transform = CGAffineTransformMakeTranslation(travel, 0.0);
            slideView.alpha = MAX(0.0, 1.0 - travel / (width * 0.5));
            if (width > 0.0 && travel > width * kUnlockDistance && C9SlideAllowed()) {
                unlockPending = YES;
                pan.enabled = NO; // ends this swipe
                pan.enabled = YES;
                C9RequestUnlock();
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                    unlockPending = NO;
                    slideView.transform = CGAffineTransformIdentity;
                    slideView.alpha = 1.0;
                });
            }
            break;
        default:
            if (!unlockPending) {
                [UIView animateWithDuration:0.25 animations:^{
                    slideView.transform = CGAffineTransformIdentity;
                    slideView.alpha = 1.0;
                }];
            }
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
    if (!sliderEnabled) C9RestoreHiddenViews();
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

%hook SBPasscodeEntryTransientOverlayViewController
- (void)viewDidDisappear:(BOOL)animated {
    %orig;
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
    dispatch_async(dispatch_get_main_queue(), ^{ C9SetOnLockScreen(YES); });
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
