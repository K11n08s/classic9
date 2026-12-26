// Search module: iOS 9 style Spotlight with the search field at the top.
//
// Since iOS 16 the Spotlight search field sits at the bottom of the screen,
// above the keyboard. This module finds the full-width bar that holds the
// search field, moves it to the top with a transform and pushes the results
// down by the same height. Spotlight runs in its own process on iOS 16 and
// later, so the module loads there as well as in SpringBoard.

#import "C9Core.h"
#import <objc/runtime.h>

static const void *kAppliedInsetKey = &kAppliedInsetKey;
static const CGFloat kTopMargin = 6.0;

static UITextField *C9FindSearchField(UIView *view, NSInteger depth) {
    if (!view || depth > 14) return nil;
    if ([view isKindOfClass:[UITextField class]] && !view.hidden) return (UITextField *)view;
    for (UIView *subview in view.subviews) {
        UITextField *field = C9FindSearchField(subview, depth + 1);
        if (field) return field;
    }
    return nil;
}

// The first ancestor of the field that spans the whole width is the search bar.
static UIView *C9SearchBarForField(UITextField *field, UIView *root) {
    CGFloat fullWidth = root.bounds.size.width * 0.97;
    for (UIView *view = field; view && view != root; view = view.superview) {
        if (view.bounds.size.width >= fullWidth) return view;
    }
    return nil;
}

static void C9SetResultsInset(UIView *view, UIView *bar, CGFloat inset, NSInteger depth) {
    if (!view || view == bar || depth > 10) return;
    if ([view isKindOfClass:[UIScrollView class]]) {
        UIScrollView *scrollView = (UIScrollView *)view;
        CGFloat previous = [objc_getAssociatedObject(scrollView, kAppliedInsetKey) doubleValue];
        if (fabs(previous - inset) > 0.5) {
            UIEdgeInsets insets = scrollView.contentInset;
            insets.top += inset - previous;
            scrollView.contentInset = insets;
            objc_setAssociatedObject(scrollView, kAppliedInsetKey, @(inset), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        return; // nested scroll views follow their parent
    }
    for (UIView *subview in view.subviews) C9SetResultsInset(subview, bar, inset, depth + 1);
}

static void C9MoveSearchBarToTop(UIViewController *controller) {
    UIView *root = controller.view;
    if (!root.window || root.bounds.size.width < root.window.bounds.size.width * 0.9) return;

    UITextField *field = C9FindSearchField(root, 0);
    UIView *bar = field ? C9SearchBarForField(field, root) : nil;
    if (!bar) return;

    [UIView performWithoutAnimation:^{
        bar.transform = CGAffineTransformIdentity;
        CGRect frame = [bar.superview convertRect:bar.frame toView:root];
        // Only move a bar that iOS placed in the lower half.
        if (CGRectGetMidY(frame) < root.bounds.size.height * 0.5) {
            C9SetResultsInset(root, bar, 0.0, 0);
            return;
        }
        CGFloat targetTop = root.safeAreaInsets.top + kTopMargin;
        bar.transform = CGAffineTransformMakeTranslation(0, targetTop - frame.origin.y);
        C9SetResultsInset(root, bar, frame.size.height + kTopMargin, 0);
    }];
}

%group C9Search

%hook UIViewController
- (void)viewDidLayoutSubviews {
    %orig;
    if ([NSStringFromClass([self class]) hasPrefix:@"SPUI"]) C9MoveSearchBarToTop(self);
}
%end

%end

%ctor {
    if (!(C9IsSpotlight() || C9IsSpringBoard())) return;
    if (!C9TweakEnabled() || !C9SettingBool(@"searchEnabled", YES)) return;
    %init(C9Search);
}
