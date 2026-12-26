// Keeps track of which notification views are alive and whether any of them
// is actually visible, so modules can react (hide the slider, show a blur).

#import "C9Core.h"

static NSHashTable<UIView *> *trackedViews;
static __weak UIView *countIndicator;
static BOOL notificationsVisible = NO;
static BOOL updateScheduled = NO;

BOOL C9NotificationViewIsBanner(UIView *view) {
    UIViewController *controller = C9OwningController(view);
    id delegate = [controller respondsToSelector:@selector(delegate)] ? [(id)controller delegate] : nil;
    Class bannerClass = NSClassFromString(@"SBNotificationBannerDestination");
    return bannerClass && [delegate isKindOfClass:bannerClass];
}

static void C9UpdateVisibilityNow(void) {
    updateScheduled = NO;
    BOOL visible = NO;
    UIView *indicator = countIndicator;
    // In the "Count" display style only "N Notifications" is shown.
    if (!(indicator && C9ViewIsOnScreen(indicator))) {
        for (UIView *view in trackedViews) {
            if (!C9NotificationViewIsBanner(view) && C9ViewIsOnScreen(view)) {
                visible = YES;
                break;
            }
        }
    }
    if (visible == notificationsVisible) return;
    notificationsVisible = visible;
    [[NSNotificationCenter defaultCenter] postNotificationName:C9NotificationVisibilityDidChangeNotification object:nil];
}

void C9SetNeedsNotificationVisibilityUpdate(void) {
    if (updateScheduled) return;
    updateScheduled = YES;
    dispatch_async(dispatch_get_main_queue(), ^{ C9UpdateVisibilityNow(); });
}

BOOL C9NotificationsAreVisible(void) {
    return notificationsVisible;
}

NSArray<UIView *> *C9TrackedNotificationViews(void) {
    return trackedViews.allObjects ?: @[];
}

%group C9Tracker

%hook NCNotificationShortLookView
- (void)didMoveToWindow {
    %orig;
    if (self.window) [trackedViews addObject:self];
    C9SetNeedsNotificationVisibilityUpdate();
}
- (void)layoutSubviews {
    %orig;
    [trackedViews addObject:self];
    C9SetNeedsNotificationVisibilityUpdate();
}
- (void)setAlpha:(CGFloat)alpha {
    %orig;
    C9SetNeedsNotificationVisibilityUpdate();
}
- (void)setHidden:(BOOL)hidden {
    %orig;
    C9SetNeedsNotificationVisibilityUpdate();
}
%end

%hook NCNotificationListCountIndicatorView
- (void)didMoveToWindow {
    %orig;
    countIndicator = self;
    C9SetNeedsNotificationVisibilityUpdate();
}
- (void)setAlpha:(CGFloat)alpha {
    %orig;
    C9SetNeedsNotificationVisibilityUpdate();
}
%end

%end

void C9StartNotificationTracker(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        trackedViews = [NSHashTable weakObjectsHashTable];
        %init(C9Tracker);
    });
}
