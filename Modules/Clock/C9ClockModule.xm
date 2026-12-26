// Clock module: iOS 9 clock layout on the lock screen.
// iOS 16 and later show the date above the time; iOS 9 showed the time first
// with the date underneath. The two views are swapped with transforms, so the
// system layout itself is left alone.

#import "C9Core.h"

static BOOL swapEnabled;
static __weak UIView *timeView;
static __weak UIView *dateView;

static void C9ClockReadSettings(void) {
    swapEnabled = C9SettingBool(@"clockDateBelow", YES);
}

// Top edge of a view without its transform, in window coordinates.
static CGFloat C9UntransformedTop(UIView *view) {
    CGPoint center = [view.superview convertPoint:view.center toView:nil];
    return center.y - view.bounds.size.height / 2.0;
}

static void C9ClockApply(UIView *root) {
    UIView *time = timeView, *date = dateView;
    if (!time.window || !date.window) {
        C9FindLockScreenClock(root, &time, &date);
        timeView = time;
        dateView = date;
    }
    if (!time || !date) return;

    [UIView performWithoutAnimation:^{
        time.transform = CGAffineTransformIdentity;
        date.transform = CGAffineTransformIdentity;
        if (!swapEnabled) return;

        CGFloat timeTop = C9UntransformedTop(time);
        CGFloat dateTop = C9UntransformedTop(date);
        CGFloat timeHeight = time.bounds.size.height;
        CGFloat dateHeight = date.bounds.size.height;
        if (dateTop >= timeTop) return; // already in iOS 9 order

        CGFloat gap = MAX(0.0, timeTop - (dateTop + dateHeight));
        time.transform = CGAffineTransformMakeTranslation(0, dateTop - timeTop);
        date.transform = CGAffineTransformMakeTranslation(0, timeHeight + gap);
    }];
}

%group C9Clock

%hook CSCoverSheetViewController
- (void)viewDidLayoutSubviews {
    %orig;
    C9ClockApply(self.view);
}
%end

%end

%ctor {
    if (!C9IsSpringBoard() || !C9TweakEnabled() || !C9SettingBool(@"clockEnabled", YES)) return;
    C9ClockReadSettings();
    %init(C9Clock);
    [[NSNotificationCenter defaultCenter] addObserverForName:C9SettingsDidChangeNotification object:nil queue:[NSOperationQueue mainQueue] usingBlock:^(NSNotification *note) {
        C9ClockReadSettings();
        UIView *time = timeView;
        if (time.window) C9ClockApply(time.window);
    }];
}
