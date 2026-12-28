// Clock module: the time on top with the date underneath, as on iOS 9.
// iOS 17 puts the date above the time. Both are views of their own
// (CSProminentSubtitleDateView and CSProminentTimeView) in one container.
// Every position the system asks for is replaced as it is set, and the layout
// is applied again after the clock lays itself out, so the order cannot be
// undone by a later layout pass. The position the system asked for is
// remembered, so settings apply at once and turning the module off restores it.

#import "C9Core.h"
#import <objc/runtime.h>

@interface CSProminentTimeView : UIView
@end
@interface CSProminentSubtitleDateView : UIView
@end
@interface CSProminentDisplayView : UIView
@end

static BOOL clockOn;
static CGFloat dateOffset;
static BOOL applying = NO; // our own moves pass through the hooks untouched
static NSHashTable<UIView *> *displays;

static void C9ClockReadSettings(void) {
    clockOn = C9TweakEnabled() && C9SettingBool(@"clockEnabled", YES);
    dateOffset = C9SettingDouble(@"clockDateOffset", -6.0);
}

#pragma mark - System positions

static const void *kSystemYKey = &kSystemYKey;

static void C9RememberSystemY(UIView *view, CGFloat y) {
    objc_setAssociatedObject(view, kSystemYKey, @(y), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

static CGFloat C9SystemY(UIView *view) {
    NSNumber *y = objc_getAssociatedObject(view, kSystemYKey);
    return y ? y.doubleValue : view.frame.origin.y;
}

#pragma mark - Layout

static UIView *C9Sibling(UIView *view, NSString *className) {
    Class cls = NSClassFromString(className);
    for (UIView *sibling in view.superview.subviews) if (cls && [sibling isKindOfClass:cls]) return sibling;
    return nil;
}

// The time starts where the system put the first of the two lines.
static CGFloat C9TimeY(UIView *time, UIView *date) {
    return MIN(C9SystemY(time), C9SystemY(date));
}

// The y position a view should have, given the one the system asked for.
static CGFloat C9WantedY(UIView *view, CGFloat systemY) {
    if (applying) return systemY;
    C9RememberSystemY(view, systemY);
    if (!clockOn) return systemY;
    BOOL isTime = [view isKindOfClass:NSClassFromString(@"CSProminentTimeView")];
    UIView *other = C9Sibling(view, isTime ? @"CSProminentSubtitleDateView" : @"CSProminentTimeView");
    if (!other) return systemY;
    if (isTime) return C9TimeY(view, other);
    return C9TimeY(other, view) + other.frame.size.height + dateOffset;
}

static void C9MoveToY(UIView *view, CGFloat y) {
    if (!view || fabs(view.frame.origin.y - y) < 0.01) return;
    CGPoint center = view.center;
    center.y += y - view.frame.origin.y;
    view.center = center;
}

static UIView *C9FindTime(UIView *display) {
    NSMutableArray<UIView *> *queue = [NSMutableArray arrayWithObject:display];
    Class timeClass = NSClassFromString(@"CSProminentTimeView");
    for (NSUInteger visited = 0; queue.count && visited < 80; visited++) {
        UIView *view = queue.firstObject;
        [queue removeObjectAtIndex:0];
        if (timeClass && [view isKindOfClass:timeClass]) return view;
        [queue addObjectsFromArray:view.subviews];
    }
    return nil;
}

static void C9ApplyClockLayout(UIView *display) {
    if (applying) return;
    UIView *time = C9FindTime(display);
    UIView *date = time ? C9Sibling(time, @"CSProminentSubtitleDateView") : nil;
    if (!date) return;
    applying = YES;
    if (clockOn) {
        CGFloat top = C9TimeY(time, date);
        C9MoveToY(time, top);
        C9MoveToY(date, top + time.frame.size.height + dateOffset);
    } else {
        C9MoveToY(time, C9SystemY(time));
        C9MoveToY(date, C9SystemY(date));
    }
    applying = NO;
}

%group C9Clock

%hook CSProminentTimeView
- (void)setFrame:(CGRect)frame {
    frame.origin.y = C9WantedY(self, frame.origin.y);
    %orig(frame);
}
- (void)setCenter:(CGPoint)center {
    CGFloat half = self.bounds.size.height / 2.0;
    center.y = C9WantedY(self, center.y - half) + half;
    %orig(center);
}
%end

%hook CSProminentSubtitleDateView
- (void)setFrame:(CGRect)frame {
    frame.origin.y = C9WantedY(self, frame.origin.y);
    %orig(frame);
}
- (void)setCenter:(CGPoint)center {
    CGFloat half = self.bounds.size.height / 2.0;
    center.y = C9WantedY(self, center.y - half) + half;
    %orig(center);
}
%end

%hook CSProminentDisplayView
- (void)layoutSubviews {
    %orig;
    [displays addObject:self];
    if (clockOn) C9ApplyClockLayout(self);
}
%end

%end

%ctor {
    if (!C9IsSpringBoard()) return;
    displays = [NSHashTable weakObjectsHashTable];
    C9ClockReadSettings();
    %init(C9Clock);
    [[NSNotificationCenter defaultCenter] addObserverForName:C9SettingsDidChangeNotification object:nil queue:[NSOperationQueue mainQueue] usingBlock:^(NSNotification *note) {
        C9ClockReadSettings();
        for (UIView *display in displays.allObjects) C9ApplyClockLayout(display);
    }];
}
