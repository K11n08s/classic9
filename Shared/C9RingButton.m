#import "C9RingButton.h"
#import <objc/runtime.h>

static const void *kRingLayerKey = &kRingLayerKey;
static const void *kHighlightKey = &kHighlightKey;
static const CGFloat kRingWidth = 1.5;

static CAShapeLayer *C9RingLayer(UIControl *button) {
    CAShapeLayer *ring = objc_getAssociatedObject(button, kRingLayerKey);
    if (!ring) {
        ring = [CAShapeLayer layer];
        ring.lineWidth = kRingWidth;
        ring.strokeColor = [UIColor whiteColor].CGColor;
        ring.fillColor = [UIColor clearColor].CGColor;
        objc_setAssociatedObject(button, kRingLayerKey, ring, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    return ring;
}

// The filled circle is any plain view (not text or an icon) that is about as
// wide as the ring. It is usually a material or a colored view.
static void C9HideFill(UIView *view, CGFloat diameter, NSInteger depth) {
    if (depth > 4) return;
    for (UIView *subview in view.subviews) {
        if ([subview isKindOfClass:[UILabel class]] || [subview isKindOfClass:[UIImageView class]]) continue;
        CGSize size = subview.bounds.size;
        BOOL circleSized = fabs(size.width - diameter) < 6.0 && fabs(size.height - diameter) < 6.0;
        if (circleSized && subview.subviews.count <= 2) {
            BOOL hasContent = NO;
            for (UIView *child in subview.subviews) {
                if ([child isKindOfClass:[UILabel class]] || [child isKindOfClass:[UIImageView class]]) hasContent = YES;
            }
            if (!hasContent) {
                subview.alpha = 0.0;
                continue;
            }
        }
        if (circleSized) subview.backgroundColor = [UIColor clearColor];
        C9HideFill(subview, diameter, depth + 1);
    }
}

void C9ApplyRingStyle(UIControl *button, CGFloat diameter) {
    if (!button || diameter < 20.0) return;
    button.backgroundColor = [UIColor clearColor];
    C9HideFill(button, diameter, 0);

    CAShapeLayer *ring = C9RingLayer(button);
    CGFloat inset = kRingWidth / 2.0;
    CGRect circle = CGRectMake((button.bounds.size.width - diameter) / 2.0 + inset, inset, diameter - kRingWidth, diameter - kRingWidth);
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    ring.frame = button.bounds;
    ring.path = [UIBezierPath bezierPathWithOvalInRect:circle].CGPath;
    [CATransaction commit];
    if (ring.superlayer != button.layer) [button.layer insertSublayer:ring atIndex:0];
}

void C9SetRingFilled(UIControl *button, BOOL filled, BOOL animated) {
    CAShapeLayer *ring = objc_getAssociatedObject(button, kRingLayerKey);
    if (!ring) return;
    UIColor *fill = filled ? [UIColor colorWithWhite:1.0 alpha:0.9] : [UIColor clearColor];
    [CATransaction begin];
    [CATransaction setDisableActions:!animated];
    [CATransaction setAnimationDuration:animated ? 0.15 : 0.0];
    ring.fillColor = fill.CGColor;
    [CATransaction commit];
}

@interface C9RingHighlightTarget : NSObject
@end

@implementation C9RingHighlightTarget
- (void)down:(UIControl *)button { C9SetRingFilled(button, YES, NO); }
- (void)up:(UIControl *)button { C9SetRingFilled(button, NO, YES); }
@end

void C9AddTouchHighlight(UIControl *button) {
    if (objc_getAssociatedObject(button, kHighlightKey)) return;
    C9RingHighlightTarget *target = [[C9RingHighlightTarget alloc] init];
    objc_setAssociatedObject(button, kHighlightKey, target, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [button addTarget:target action:@selector(down:) forControlEvents:UIControlEventTouchDown | UIControlEventTouchDragEnter];
    [button addTarget:target action:@selector(up:) forControlEvents:UIControlEventTouchUpInside | UIControlEventTouchUpOutside |
                                                                   UIControlEventTouchCancel | UIControlEventTouchDragExit];
}

NSString *C9SymbolName(UIImage *image) {
    if (!image.isSymbolImage) return nil;
    // UIImage describes symbol images as "... symbol(system: speaker.wave.3.fill) ...".
    NSString *description = image.description;
    static NSRegularExpression *pattern;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        pattern = [NSRegularExpression regularExpressionWithPattern:@"(?:system|private|main): ?([A-Za-z0-9._]+)" options:0 error:nil];
    });
    NSTextCheckingResult *match = [pattern firstMatchInString:description options:0 range:NSMakeRange(0, description.length)];
    return match ? [description substringWithRange:[match rangeAtIndex:1]] : nil;
}
