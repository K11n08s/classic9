#import "C9ClassicIcons.h"

static UIImage *C9Render(CGSize size, void (^draw)(CGFloat w, CGFloat h)) {
    UIGraphicsImageRendererFormat *format = [UIGraphicsImageRendererFormat preferredFormat];
    format.opaque = NO;
    UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:size format:format];
    UIImage *image = [renderer imageWithActions:^(UIGraphicsImageRendererContext *context) {
        [[UIColor blackColor] setStroke];
        [[UIColor blackColor] setFill];
        draw(size.width, size.height);
    }];
    return [image imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
}

static UIBezierPath *C9Line(CGFloat width) {
    UIBezierPath *path = [UIBezierPath bezierPath];
    path.lineWidth = width;
    path.lineCapStyle = kCGLineCapRound;
    path.lineJoinStyle = kCGLineJoinRound;
    return path;
}

#pragma mark - Call buttons

// The outline of a speaker: a small box and a cone, in a box of w x h.
static void C9AddSpeakerOutline(UIBezierPath *path, CGFloat x, CGFloat y, CGFloat w, CGFloat h) {
    [path moveToPoint:CGPointMake(x, y + h * 0.33)];
    [path addLineToPoint:CGPointMake(x + w * 0.36, y + h * 0.33)];
    [path addLineToPoint:CGPointMake(x + w, y)];
    [path addLineToPoint:CGPointMake(x + w, y + h)];
    [path addLineToPoint:CGPointMake(x + w * 0.36, y + h * 0.67)];
    [path addLineToPoint:CGPointMake(x, y + h * 0.67)];
    [path closePath];
}

UIImage *C9CallIcon(NSString *name, CGFloat size) {
    CGFloat line = MAX(1.2, size / 24.0);
    return C9Render(CGSizeMake(size, size), ^(CGFloat w, CGFloat h) {
        if ([name isEqualToString:@"mute"]) {
            // A microphone with its stand, crossed out.
            UIBezierPath *mic = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(w * 0.38, h * 0.08, w * 0.24, h * 0.48) cornerRadius:w * 0.12];
            mic.lineWidth = line;
            [mic stroke];
            UIBezierPath *stand = C9Line(line);
            [stand addArcWithCenter:CGPointMake(w * 0.5, h * 0.42) radius:w * 0.22 startAngle:0 endAngle:M_PI clockwise:YES];
            [stand moveToPoint:CGPointMake(w * 0.5, h * 0.64)];
            [stand addLineToPoint:CGPointMake(w * 0.5, h * 0.84)];
            [stand moveToPoint:CGPointMake(w * 0.36, h * 0.84)];
            [stand addLineToPoint:CGPointMake(w * 0.64, h * 0.84)];
            [stand stroke];
            UIBezierPath *slash = C9Line(line);
            [slash moveToPoint:CGPointMake(w * 0.2, h * 0.1)];
            [slash addLineToPoint:CGPointMake(w * 0.8, h * 0.9)];
            [slash stroke];
        } else if ([name isEqualToString:@"keypad"]) {
            // Twelve dots, three by four.
            CGFloat r = w * 0.055, step = w * 0.22;
            for (NSInteger row = 0; row < 4; row++) {
                for (NSInteger col = 0; col < 3; col++) {
                    CGPoint c = CGPointMake(w * 0.5 + (col - 1) * step, h * 0.5 + (row - 1.5) * step);
                    [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(c.x - r, c.y - r, r * 2, r * 2)] fill];
                }
            }
        } else if ([name isEqualToString:@"speaker"]) {
            UIBezierPath *body = C9Line(line);
            C9AddSpeakerOutline(body, w * 0.1, h * 0.27, w * 0.36, h * 0.46);
            [body stroke];
            UIBezierPath *waves = C9Line(line);
            CGPoint c = CGPointMake(w * 0.46, h * 0.5);
            for (NSInteger i = 1; i <= 3; i++) {
                CGFloat r = w * (0.1 + 0.12 * i);
                CGFloat a = M_PI * (0.30 - 0.02 * i);
                [waves moveToPoint:CGPointMake(c.x + r * cos(-a), c.y + r * sin(-a))];
                [waves addArcWithCenter:c radius:r startAngle:-a endAngle:a clockwise:YES];
            }
            [waves stroke];
        } else if ([name isEqualToString:@"add"]) {
            UIBezierPath *plus = C9Line(line);
            [plus moveToPoint:CGPointMake(w * 0.5, h * 0.16)];
            [plus addLineToPoint:CGPointMake(w * 0.5, h * 0.84)];
            [plus moveToPoint:CGPointMake(w * 0.16, h * 0.5)];
            [plus addLineToPoint:CGPointMake(w * 0.84, h * 0.5)];
            [plus stroke];
        } else if ([name isEqualToString:@"facetime"]) {
            // A video camera: a rounded body and a lens on the right.
            UIBezierPath *body = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(w * 0.08, h * 0.3, w * 0.56, h * 0.4) cornerRadius:w * 0.06];
            body.lineWidth = line;
            [body stroke];
            UIBezierPath *lens = C9Line(line);
            [lens moveToPoint:CGPointMake(w * 0.64, h * 0.44)];
            [lens addLineToPoint:CGPointMake(w * 0.92, h * 0.3)];
            [lens addLineToPoint:CGPointMake(w * 0.92, h * 0.7)];
            [lens addLineToPoint:CGPointMake(w * 0.64, h * 0.56)];
            [lens stroke];
        } else if ([name isEqualToString:@"contacts"]) {
            // A head and shoulders.
            UIBezierPath *head = [UIBezierPath bezierPathWithOvalInRect:CGRectMake(w * 0.34, h * 0.1, w * 0.32, h * 0.32)];
            head.lineWidth = line;
            [head stroke];
            UIBezierPath *body = C9Line(line);
            [body moveToPoint:CGPointMake(w * 0.14, h * 0.9)];
            [body addCurveToPoint:CGPointMake(w * 0.86, h * 0.9) controlPoint1:CGPointMake(w * 0.14, h * 0.46) controlPoint2:CGPointMake(w * 0.86, h * 0.46)];
            [body closePath];
            [body stroke];
        }
    });
}

#pragma mark - Volume HUD

// Both icons are drawn over the whole HUD, with every number a fraction of its
// side, as measured from screenshots of the iOS 9 HUD.

// A filled speaker and three waves around one center.
UIImage *C9HUDSpeakerIcon(CGFloat side, NSInteger waves) {
    return C9Render(CGSizeMake(side, side), ^(CGFloat w, CGFloat h) {
        UIBezierPath *speaker = [UIBezierPath bezierPath];
        [speaker moveToPoint:CGPointMake(w * 0.2505, h * 0.461)];
        [speaker addLineToPoint:CGPointMake(w * 0.3385, h * 0.461)];
        [speaker addLineToPoint:CGPointMake(w * 0.443, h * 0.382)];
        [speaker addLineToPoint:CGPointMake(w * 0.443, h * 0.659)];
        [speaker addLineToPoint:CGPointMake(w * 0.3385, h * 0.580)];
        [speaker addLineToPoint:CGPointMake(w * 0.2505, h * 0.580)];
        [speaker closePath];
        [speaker fill];

        CGPoint c = CGPointMake(w * 0.407, h * 0.5205);
        const CGFloat radii[3] = {0.129, 0.219, 0.310};
        const CGFloat degrees[3] = {41.4, 38.6, 38.8};
        for (NSInteger i = 0; i < MIN(waves, 3); i++) {
            CGFloat a = degrees[i] * M_PI / 180.0;
            UIBezierPath *wave = C9Line(w * 0.0185);
            [wave addArcWithCenter:c radius:w * radii[i] startAngle:-a endAngle:a clockwise:YES];
            [wave stroke];
        }
    });
}

// An outlined bell with a small knob on top and a filled clapper below.
UIImage *C9HUDBellIcon(CGFloat side, BOOL silent) {
    return C9Render(CGSizeMake(side, side), ^(CGFloat w, CGFloat h) {
        CGPoint (^at)(CGFloat, CGFloat) = ^CGPoint(CGFloat x, CGFloat y) { return CGPointMake(w * x, h * y); };
        UIBezierPath *bell = C9Line(w * 0.0175);
        [bell moveToPoint:at(0.5, 0.313)];
        [bell addCurveToPoint:at(0.634, 0.445) controlPoint1:at(0.580, 0.313) controlPoint2:at(0.634, 0.372)];
        [bell addCurveToPoint:at(0.7115, 0.6885) controlPoint1:at(0.634, 0.560) controlPoint2:at(0.640, 0.622)];
        [bell addLineToPoint:at(0.2885, 0.6885)];
        [bell addCurveToPoint:at(0.366, 0.445) controlPoint1:at(0.360, 0.622) controlPoint2:at(0.366, 0.560)];
        [bell addCurveToPoint:at(0.5, 0.313) controlPoint1:at(0.366, 0.372) controlPoint2:at(0.420, 0.313)];
        [bell closePath];
        [bell stroke];

        UIBezierPath *knob = C9Line(w * 0.031);
        [knob moveToPoint:at(0.5, 0.295)];
        [knob addLineToPoint:at(0.5, 0.311)];
        [knob stroke];

        UIBezierPath *clapper = [UIBezierPath bezierPath];
        [clapper moveToPoint:at(0.4515, 0.711)];
        [clapper addCurveToPoint:at(0.5, 0.755) controlPoint1:at(0.4515, 0.740) controlPoint2:at(0.475, 0.755)];
        [clapper addCurveToPoint:at(0.5485, 0.711) controlPoint1:at(0.525, 0.755) controlPoint2:at(0.5485, 0.740)];
        [clapper closePath];
        [clapper fill];

        if (silent) {
            // Cut a gap around the slash, then draw it.
            for (NSInteger pass = 0; pass < 2; pass++) {
                UIBezierPath *slash = C9Line(w * (pass == 0 ? 0.052 : 0.0175));
                [slash moveToPoint:at(0.325, 0.300)];
                [slash addLineToPoint:at(0.655, 0.755)];
                [slash strokeWithBlendMode:pass == 0 ? kCGBlendModeClear : kCGBlendModeNormal alpha:1.0];
            }
        }
    });
}
