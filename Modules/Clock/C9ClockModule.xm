// Clock module: the time on top with the date underneath, as on iOS 9.
// iOS 17 puts the date above the time. Both are views of their own
// (CSProminentSubtitleDateView and CSProminentTimeView) in one container.
// Every position the system asks for is replaced as it is set, and the layout
// is applied again after the clock lays itself out, so the order cannot be
// undone by a later layout pass.

#import "C9Core.h"

@interface CSProminentTimeView : UIView
@end
@interface CSProminentSubtitleDateView : UIView
@end
@interface CSProminentDisplayView : UIView
@end

static BOOL clockOn;
static CGFloat dateOffset;

static void C9ClockReadSettings(void) {
    clockOn = C9TweakEnabled() && C9SettingBool(@"clockEnabled", YES);
    dateOffset = C9SettingDouble(@"clockDateOffset", -6.0);
}

static UIView *C9Sibling(UIView *view, NSString *className) {
    Class cls = NSClassFromString(className);
    for (UIView *sibling in view.superview.subviews) if (cls && [sibling isKindOfClass:cls]) return sibling;
    return nil;
}

// The top of the time: where the date (the first line) started.
static CGFloat C9ClockTop(UIView *time) {
    UIView *date = C9Sibling(time, @"CSProminentSubtitleDateView");
    return date ? MIN(date.frame.origin.y, 0.0) : 0.0;
}

static CGRect C9TimeFrame(UIView *time, CGRect frame) {
    if (!clockOn || !time.superview) return frame;
    frame.origin.y = C9ClockTop(time);
    return frame;
}

static CGRect C9DateFrame(UIView *date, CGRect frame) {
    if (!clockOn || !date.superview) return frame;
    UIView *time = C9Sibling(date, @"CSProminentTimeView");
    if (!time) return frame;
    frame.origin.y = CGRectGetMaxY(time.frame) + dateOffset;
    return frame;
}

static CGPoint C9CenterFor(CGRect frame) {
    return CGPointMake(CGRectGetMidX(frame), CGRectGetMidY(frame));
}

static CGRect C9FrameForCenter(UIView *view, CGPoint center) {
    CGSize size = view.bounds.size;
    return CGRectMake(center.x - size.width / 2.0, center.y - size.height / 2.0, size.width, size.height);
}

static BOOL applying = NO;

static void C9ApplyClockLayout(UIView *display) {
    if (!clockOn || applying) return;
    applying = YES;
    NSMutableArray<UIView *> *queue = [NSMutableArray arrayWithObject:display];
    UIView *time = nil;
    for (NSUInteger visited = 0; queue.count && visited < 80 && !time; visited++) {
        UIView *view = queue.firstObject;
        [queue removeObjectAtIndex:0];
        if ([NSStringFromClass([view class]) isEqualToString:@"CSProminentTimeView"]) time = view;
        else [queue addObjectsFromArray:view.subviews];
    }
    if (time) {
        UIView *date = C9Sibling(time, @"CSProminentSubtitleDateView");
        // Plain setFrame: goes through the hooks below, which do the moving.
        time.frame = time.frame;
        date.frame = date.frame;
    }
    applying = NO;
}

%group C9Clock

%hook CSProminentTimeView
- (void)setFrame:(CGRect)frame {
    %orig(C9TimeFrame(self, frame));
}
- (void)setCenter:(CGPoint)center {
    %orig(C9CenterFor(C9TimeFrame(self, C9FrameForCenter(self, center))));
}
%end

%hook CSProminentSubtitleDateView
- (void)setFrame:(CGRect)frame {
    %orig(C9DateFrame(self, frame));
}
- (void)setCenter:(CGPoint)center {
    %orig(C9CenterFor(C9DateFrame(self, C9FrameForCenter(self, center))));
}
%end

%hook CSProminentDisplayView
- (void)layoutSubviews {
    %orig;
    C9ApplyClockLayout(self);
}
%end

%end

%ctor {
    if (!C9IsSpringBoard()) return;
    C9ClockReadSettings();
    %init(C9Clock);
    [[NSNotificationCenter defaultCenter] addObserverForName:C9SettingsDidChangeNotification object:nil queue:[NSOperationQueue mainQueue] usingBlock:^(NSNotification *note) {
        C9ClockReadSettings();
    }];
}
