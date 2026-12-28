// Notifications module: notifications listed from the top, right under the
// clock, as on iOS 9.
// iOS 17 fills the lock screen list from the bottom and groups notifications
// into a stack or a count. Here the list is filled from the top, starts just
// below the date, and is always shown as a plain list.

#import "C9Core.h"

@interface CSCombinedListViewController : UIViewController
@end
@interface NCNotificationMasterList : NSObject
@end

static BOOL notificationsOn;
static BOOL alwaysList;
static CGFloat gapUnderClock;

static void C9NotificationsReadSettings(void) {
    notificationsOn = C9TweakEnabled() && C9SettingBool(@"notificationsEnabled", YES);
    alwaysList = notificationsOn && C9SettingBool(@"notificationsAlwaysList", YES);
    gapUnderClock = C9SettingDouble(@"notificationsGap", 29.0);
}

// The lowest point of the clock and date, in the coordinates of `view`.
static __weak UIView *clockDate;
static __weak UIView *clockTime;

static CGFloat C9ClockBottom(UIView *view) {
    CGFloat bottom = 0.0;
    for (UIView *part in @[clockDate ?: [NSNull null], clockTime ?: [NSNull null]]) {
        if (![part isKindOfClass:[UIView class]] || !part.window || part.window != view.window) continue;
        bottom = MAX(bottom, CGRectGetMaxY([part convertRect:part.bounds toView:view]));
    }
    return bottom;
}

%group C9Notifications

%hook CSProminentSubtitleDateView
- (void)didMoveToWindow {
    %orig;
    clockDate = (UIView *)self;
}
%end

%hook CSProminentTimeView
- (void)didMoveToWindow {
    %orig;
    clockTime = (UIView *)self;
}
%end

%hook CSCombinedListViewController
- (UIEdgeInsets)_listViewDefaultContentInsets {
    UIEdgeInsets insets = %orig;
    if (!notificationsOn) return insets;
    CGFloat bottom = C9ClockBottom(self.view);
    if (bottom > 0.0) insets.top = MAX(insets.top, round(bottom + gapUnderClock));
    return insets;
}
%end

%hook NCNotificationListView
- (BOOL)layoutFromBottom {
    return notificationsOn ? NO : %orig;
}
- (void)setLayoutFromBottom:(BOOL)fromBottom {
    %orig(notificationsOn ? NO : fromBottom);
}
%end

// 0 is the List style of Settings > Notifications > Display As.
%hook NCNotificationMasterList
- (NSInteger)currentListDisplayStyleSetting {
    return alwaysList ? 0 : %orig;
}
- (void)setCurrentListDisplayStyleSetting:(NSInteger)style {
    %orig(alwaysList ? 0 : style);
}
%end

%end

%ctor {
    if (!C9IsSpringBoard()) return;
    C9NotificationsReadSettings();
    %init(C9Notifications);
    [[NSNotificationCenter defaultCenter] addObserverForName:C9SettingsDidChangeNotification object:nil queue:[NSOperationQueue mainQueue] usingBlock:^(NSNotification *note) {
        C9NotificationsReadSettings();
    }];
}
