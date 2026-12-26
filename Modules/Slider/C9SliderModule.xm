// Slider module: iOS 9 "slide to unlock" on the lock screen.
//
// How unlocking works: the cover sheet is a horizontal pager whose left page
// is the widgets page. On iOS 17 that page has its own blurred background, and
// unlocking while it is showing leaves the blur over the home screen for over
// a second. So once the lock screen has been dragged far enough to the right,
// the drag is ended, the pager returns to the main page without animation and
// only then is the unlock requested (Face ID or the passcode).

#import "C9Core.h"
#import "C9SlideView.h"

// Slider center measured from the bottom, as a fraction of the screen height.
static const CGFloat kSliderCenterFromBottom = 0.12;
static const CGFloat kSliderBandHeight = 120.0;
// How far (fraction of the screen width) the lock screen must be dragged to unlock.
static const CGFloat kUnlockDistance = 0.3;

static BOOL sliderEnabled;
static BOOL showChevron;
static BOOL smartHiding;
static CGFloat fontSize;
static NSString *sliderText;
static UIColor *sliderColor;

static BOOL onLockScreen = YES;
static BOOL unlockPending = NO;
// Where the pager rests on the main page. On iOS 17 that is x = 0, with the
// widgets page at negative offsets; it is recorded whenever no drag is active.
static CGFloat restingOffsetX = 0.0;

static __weak CSMainPageView *mainPage;
static __weak CSScrollView *pager;
static __weak CSCoverSheetViewController *coverSheet;
static C9SlideView *slideView;

static void C9SliderReadSettings(void) {
    double size = C9SettingDouble(@"sliderFontSize", 25.0);
    sliderEnabled = C9SettingBool(@"sliderEnabled", YES);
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
    slideView.frame = CGRectMake(0, round(centerY - kSliderBandHeight / 2.0), page.bounds.size.width, kSliderBandHeight);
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

static void C9ShowMainPage(BOOL animated) {
    CSScrollView *scrollView = pager;
    if ([scrollView respondsToSelector:@selector(scrollToPageAtIndex:animated:)]) {
        [scrollView scrollToPageAtIndex:1 animated:animated];
    }
}

static void C9SlideUnlock(CSScrollView *scrollView) {
    if (unlockPending) return;
    unlockPending = YES;
    // Toggling the pan gesture ends the current drag; then snap back to the main page.
    scrollView.panGestureRecognizer.enabled = NO;
    scrollView.panGestureRecognizer.enabled = YES;
    [scrollView setContentOffset:CGPointMake(restingOffsetX, scrollView.contentOffset.y) animated:NO];
    dispatch_async(dispatch_get_main_queue(), ^{
        C9RequestUnlock();
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            unlockPending = NO;
        });
    });
}

static void C9HideView(UIView *view) {
    view.alpha = 0.0;
    view.hidden = YES;
}

%group C9Slider

%hook CSMainPageView
- (void)layoutSubviews {
    %orig;
    mainPage = self;
    C9SliderRefresh();
}
%end

// The stock "Swipe up to open" hint is replaced by the slider.
%hook SBUICallToActionLabel
- (void)setText:(id)text forLanguage:(id)language animated:(BOOL)animated {
    %orig(@"", language, animated);
}
%end

%hook CSScrollView
- (void)layoutSubviews {
    %orig;
    pager = self;
}
- (void)setContentOffset:(CGPoint)offset {
    %orig;
    CGFloat width = self.bounds.size.width;
    if (!self.isDragging && !self.isDecelerating && !unlockPending) {
        // Only remember positions that sit exactly on a page.
        if (width > 0.0 && fabs(fmod(offset.x, width)) < 1.0) restingOffsetX = offset.x;
        return;
    }
    if (!onLockScreen || unlockPending || !self.isDragging || width <= 0.0) return;
    // Unlock once the lock screen has been pulled right by a third of the screen.
    // The camera page sits to the right of the main page; dragging back from it is not an unlock.
    if (restingOffsetX > width * 0.5) return;
    if (offset.x < restingOffsetX - width * kUnlockDistance && C9IsUILocked()) C9SlideUnlock(self);
}
- (void)_bs_didEndScrolling {
    %orig;
    // A fast flick can reach the widgets page before the drag check runs.
    CGFloat width = self.bounds.size.width;
    BOOL leftOfMain = width > 0.0 && self.contentOffset.x < restingOffsetX - width * 0.5;
    if (onLockScreen && C9IsUILocked() && leftOfMain) C9SlideUnlock(self);
}
%end

// Keep the widgets page empty while locked; it is only the unlock target.
%hook CSTodayContentView
- (void)layoutSubviews {
    %orig;
    self.hidden = onLockScreen;
    self.alpha = onLockScreen ? 0.0 : 1.0;
}
%end

%hook CSTodayPageViewController
- (void)aggregateAppearance:(CSAppearance *)appearance {
    %orig;
    if (!onLockScreen || ![%c(CSComponent) respondsToSelector:@selector(dateView)]) return;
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
    return (onLockScreen && C9IsUILocked()) ? YES : %orig;
}
%end

// "Cancel" on the passcode keypad returns to the main lock screen page.
%hook SBUIPasscodeLockNumberPad
- (void)_cancelButtonHit {
    %orig;
    C9ShowMainPage(YES);
}
%end

%hook SBPasscodeEntryTransientOverlayViewController
- (void)viewDidDisappear:(BOOL)animated {
    %orig;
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
    return YES;
}
- (BOOL)_allowsCapabilityTodayViewWithExplanation:(id *)explanation {
    return YES;
}
%end

%end

static void C9SliderDisplayChanged(CFNotificationCenterRef center, void *observer, CFStringRef name, const void *object, CFDictionaryRef userInfo) {
    dispatch_async(dispatch_get_main_queue(), ^{ C9SetOnLockScreen(YES); });
}

%ctor {
    if (!C9IsSpringBoard() || !C9TweakEnabled() || !C9SettingBool(@"sliderEnabled", YES)) return;
    C9SliderReadSettings();
    C9StartNotificationTracker();
    %init(C9Slider);

    NSNotificationCenter *center = [NSNotificationCenter defaultCenter];
    [center addObserverForName:C9SettingsDidChangeNotification object:nil queue:[NSOperationQueue mainQueue] usingBlock:^(NSNotification *note) {
        C9SliderReadSettings();
        C9SliderRefresh();
    }];
    [center addObserverForName:C9NotificationVisibilityDidChangeNotification object:nil queue:[NSOperationQueue mainQueue] usingBlock:^(NSNotification *note) {
        C9SliderRefresh();
    }];
    CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(), NULL, C9SliderDisplayChanged,
                                    CFSTR("com.apple.iokit.hid.displayStatus"), NULL, CFNotificationSuspensionBehaviorDeliverImmediately);
}
