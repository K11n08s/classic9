// Notifications module: notifications listed from the top, right under the
// clock, as on iOS 9.
// iOS 17 fills the lock screen list from the bottom and groups notifications
// into a stack or a count. Here the list is filled from the top, starts just
// below the date (or below the iOS 9 music player while it is showing), and is
// always shown as a plain list.

#import "C9Core.h"
#import <objc/runtime.h>

@interface CSCombinedListViewController : UIViewController
@property (nonatomic, readonly) UIScrollView *notificationListScrollView;
- (void)_updateListViewContentInset;
- (void)layoutListView;
@end
@interface NCNotificationListView (C9Layout)
@property (nonatomic) BOOL layoutFromBottom;
@end
@interface NCNotificationMasterList : NSObject
@property (nonatomic) NSUInteger currentListDisplayStyleSetting;
@end

static BOOL notificationsOn;
static BOOL alwaysList;
static CGFloat gapUnderClock;

static void C9NotificationsReadSettings(void) {
    notificationsOn = C9TweakEnabled() && C9SettingBool(@"notificationsEnabled", YES);
    alwaysList = notificationsOn && C9SettingBool(@"notificationsAlwaysList", YES);
    gapUnderClock = C9SettingDouble(@"notificationsGap", 29.0);
}

static __weak UIView *clockDate;
static __weak UIView *clockTime;
static __weak UIView *musicPlayer;
static CGFloat musicPlayerBottom;
static __weak CSCombinedListViewController *listController;
static __weak NCNotificationMasterList *masterList;
static NSHashTable<NCNotificationListView *> *listViews;

// What the system asked for, so turning the module off can restore it.
static const void *kSystemFromBottomKey = &kSystemFromBottomKey;
static NSNumber *systemStyle;

#pragma mark - Where the list starts

static UIScrollView *C9ListScrollView(CSCombinedListViewController *controller) {
    if (![controller respondsToSelector:@selector(notificationListScrollView)]) return nil;
    UIScrollView *scrollView = controller.notificationListScrollView;
    return [scrollView isKindOfClass:[UIScrollView class]] ? scrollView : nil;
}

// The lowest point of the clock, date and music player, in the coordinates of
// `view`. A clock hidden by the music player does not count.
static CGFloat C9HeaderBottom(UIView *view) {
    CGFloat bottom = 0.0;
    UIView *date = clockDate, *time = clockTime, *music = musicPlayer;
    if (date.window && date.window == view.window && date.alpha > 0.05) bottom = CGRectGetMaxY([date convertRect:date.bounds toView:view]);
    if (time.window && time.window == view.window && time.alpha > 0.05) bottom = MAX(bottom, CGRectGetMaxY([time convertRect:time.bounds toView:view]));
    if (music.window && music.window == view.window) bottom = MAX(bottom, [music convertPoint:CGPointMake(0.0, musicPlayerBottom) toView:view].y);
    return bottom;
}

static CGFloat restingBottom = 0.0;

// The clock moves along when the list is scrolled, so its position only counts
// while the list is at rest. In between, the last resting position is used.
static CGFloat C9ListTop(CSCombinedListViewController *controller) {
    UIScrollView *list = C9ListScrollView(controller);
    UIView *space = list.superview ?: controller.view;
    BOOL atRest = !list || (!list.isDragging && !list.isDecelerating &&
                            list.contentOffset.y <= -list.contentInset.top + 1.0);
    if (atRest || restingBottom <= 0.0) {
        CGFloat bottom = C9HeaderBottom(space);
        if (bottom > 0.0 && list.superview) bottom -= list.frame.origin.y;
        if (bottom > 0.0) restingBottom = bottom;
    }
    return restingBottom;
}

static void C9UpdateList(void) {
    restingBottom = 0.0;
    CSCombinedListViewController *controller = listController;
    if ([controller respondsToSelector:@selector(_updateListViewContentInset)]) [controller _updateListViewContentInset];
    if ([controller respondsToSelector:@selector(layoutListView)]) [controller layoutListView];
}

// Once per run loop, after the clock and the player have moved.
static void C9SetNeedsListUpdate(void) {
    static BOOL scheduled = NO;
    if (scheduled) return;
    scheduled = YES;
    dispatch_async(dispatch_get_main_queue(), ^{
        scheduled = NO;
        C9UpdateList();
    });
}

static void C9NotificationsSettingsChanged(void) {
    C9NotificationsReadSettings();
    for (NCNotificationListView *view in listViews.allObjects) {
        NSNumber *fromBottom = objc_getAssociatedObject(view, kSystemFromBottomKey);
        if (fromBottom) view.layoutFromBottom = fromBottom.boolValue; // through the hook below
        [view setNeedsLayout];
    }
    NCNotificationMasterList *list = masterList;
    if (list && systemStyle) list.currentListDisplayStyleSetting = systemStyle.unsignedIntegerValue;
    C9SetNeedsListUpdate();
}

%group C9Notifications

%hook CSProminentSubtitleDateView
- (void)didMoveToWindow {
    %orig;
    // A clock that leaves its window must not replace the one on screen.
    if (((UIView *)self).window) clockDate = (UIView *)self;
}
%end

%hook CSProminentTimeView
- (void)didMoveToWindow {
    %orig;
    if (((UIView *)self).window) clockTime = (UIView *)self;
}
%end

%hook CSCombinedListViewController
- (UIEdgeInsets)_listViewDefaultContentInsets {
    UIEdgeInsets insets = %orig;
    listController = self;
    if (!notificationsOn) return insets;
    CGFloat bottom = C9ListTop(self);
    if (bottom > 0.0) insets.top = MAX(insets.top, round(bottom + gapUnderClock));
    return insets;
}
%end

%hook NCNotificationListView
- (BOOL)layoutFromBottom {
    return notificationsOn ? NO : %orig;
}
- (void)setLayoutFromBottom:(BOOL)fromBottom {
    objc_setAssociatedObject(self, kSystemFromBottomKey, @(fromBottom), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [listViews addObject:self];
    %orig(notificationsOn ? NO : fromBottom);
}
// What the list's own layout asks.
- (BOOL)_isLayoutFromBottomUp {
    return notificationsOn ? NO : %orig;
}
%end

// 0 is the List style of Settings > Notifications > Display As.
%hook NCNotificationMasterList
- (NSUInteger)currentListDisplayStyleSetting {
    return alwaysList ? 0 : %orig;
}
- (void)setCurrentListDisplayStyleSetting:(NSUInteger)style {
    masterList = self;
    systemStyle = @(style);
    %orig(alwaysList ? 0 : style);
}
%end

%end

%ctor {
    if (!C9IsSpringBoard()) return;
    listViews = [NSHashTable weakObjectsHashTable];
    C9NotificationsReadSettings();
    %init(C9Notifications);
    NSNotificationCenter *center = [NSNotificationCenter defaultCenter];
    [center addObserverForName:C9SettingsDidChangeNotification object:nil queue:[NSOperationQueue mainQueue] usingBlock:^(NSNotification *note) {
        C9NotificationsSettingsChanged();
    }];
    // Posted by the Music module when its player appears, changes size or goes away.
    [center addObserverForName:@"C9MusicPlayerDidChangeNotification" object:nil queue:[NSOperationQueue mainQueue] usingBlock:^(NSNotification *note) {
        musicPlayer = note.object;
        musicPlayerBottom = [note.userInfo[@"bottom"] doubleValue];
        C9SetNeedsListUpdate();
    }];
}
