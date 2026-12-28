#import "C9RingButton.h"
#import <objc/runtime.h>

static const void *kRingLayerKey = &kRingLayerKey;
static const void *kHighlightKey = &kHighlightKey;
static const CGFloat kRingWidth = 1.5;
static const void *kFillColorKey = &kFillColorKey;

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

static BOOL C9HasText(UIView *view, NSInteger depth) {
    if (!view || depth > 5) return NO;
    if ([view isKindOfClass:[UILabel class]] || [view isKindOfClass:[UIImageView class]]) return YES;
    for (UIView *subview in view.subviews) if (C9HasText(subview, depth + 1)) return YES;
    return NO;
}

// Clears round, layer-drawn fills (not backing a view) inside `layer`.
static void C9ClearLayerFills(CALayer *layer, CGFloat minSide, CAShapeLayer *keep) {
    for (CALayer *sublayer in layer.sublayers) {
        if (sublayer == keep || [sublayer.delegate isKindOfClass:[UIView class]]) continue;
        CGSize size = sublayer.bounds.size;
        if (size.width >= minSide && fabs(size.width - size.height) < 6.0) {
            sublayer.backgroundColor = [UIColor clearColor].CGColor;
            if ([sublayer isKindOfClass:[CAShapeLayer class]]) ((CAShapeLayer *)sublayer).fillColor = [UIColor clearColor].CGColor;
        }
    }
}

// The filled circle is any round plain view or layer that is at least half
// as wide as the ring. Views that hold the digit or icon are kept, with their
// own background cleared.
static void C9HideFill(UIView *view, CGFloat diameter, NSInteger depth, CAShapeLayer *keep) {
    if (depth > 5) return;
    C9ClearLayerFills(view.layer, diameter * 0.5, keep);
    for (UIView *subview in view.subviews) {
        if ([subview isKindOfClass:[UILabel class]] || [subview isKindOfClass:[UIImageView class]]) continue;
        CGSize size = subview.bounds.size;
        BOOL round = size.width >= diameter * 0.5 && fabs(size.width - size.height) < 6.0;
        if (round && !C9HasText(subview, 0)) {
            subview.alpha = 0.0;
            continue;
        }
        if (round) {
            subview.backgroundColor = [UIColor clearColor];
            subview.layer.backgroundColor = [UIColor clearColor].CGColor;
        }
        C9HideFill(subview, diameter, depth + 1, keep);
    }
}

void C9ApplyRingStyle(UIControl *button, CGFloat diameter) {
    C9ApplyRingStyleWithLine(button, diameter, kRingWidth, [UIColor whiteColor]);
}

void C9ApplyRingStyleWithLine(UIControl *button, CGFloat diameter, CGFloat lineWidth, UIColor *color) {
    if (!button || diameter < 20.0) return;
    CAShapeLayer *ring = C9RingLayer(button);
    button.backgroundColor = [UIColor clearColor];
    C9HideFill(button, diameter, 0, ring);

    ring.lineWidth = lineWidth;
    ring.strokeColor = color.CGColor;
    objc_setAssociatedObject(button, kFillColorKey, color, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    CGFloat inset = lineWidth / 2.0;
    CGSize size = button.bounds.size;
    BOOL square = size.height < size.width * 1.2;
    CGFloat top = square ? (size.height - diameter) / 2.0 : 0.0;
    CGRect circle = CGRectMake((size.width - diameter) / 2.0 + inset, top + inset, diameter - lineWidth, diameter - lineWidth);
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    ring.frame = button.bounds;
    ring.path = [UIBezierPath bezierPathWithOvalInRect:circle].CGPath;
    [CATransaction commit];
    if (ring.superlayer != button.layer) [button.layer insertSublayer:ring atIndex:0];
}

void C9BringRingToFront(UIControl *button) {
    CAShapeLayer *ring = objc_getAssociatedObject(button, kRingLayerKey);
    if (!ring || !ring.superlayer) return;
    ring.zPosition = 50.0;
    if (ring.superlayer.sublayers.lastObject != ring) {
        [ring removeFromSuperlayer];
        [button.layer addSublayer:ring];
    }
}

void C9SendRingToBack(UIControl *button) {
    CAShapeLayer *ring = objc_getAssociatedObject(button, kRingLayerKey);
    if (!ring || !ring.superlayer) return;
    ring.zPosition = 0.0;
    if (ring.superlayer.sublayers.firstObject != ring) {
        [ring removeFromSuperlayer];
        [button.layer insertSublayer:ring atIndex:0];
    }
}

void C9RemoveRing(UIControl *button) {
    CAShapeLayer *ring = objc_getAssociatedObject(button, kRingLayerKey);
    [ring removeFromSuperlayer];
    objc_setAssociatedObject(button, kRingLayerKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

void C9SetRingFilled(UIControl *button, BOOL filled, BOOL animated) {
    C9SetRingFilledAlpha(button, filled, 0.9, animated);
}

void C9SetRingFilledAlpha(UIControl *button, BOOL filled, CGFloat alpha, BOOL animated) {
    CAShapeLayer *ring = objc_getAssociatedObject(button, kRingLayerKey);
    if (!ring) return;
    UIColor *base = objc_getAssociatedObject(button, kFillColorKey) ?: [UIColor whiteColor];
    UIColor *fill = filled ? [base colorWithAlphaComponent:alpha] : [UIColor clearColor];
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
