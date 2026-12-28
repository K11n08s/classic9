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

// Measured from the iOS 9 HUD: a filled speaker and three thin waves around a
// common center, the outer one as tall as the icon.
UIImage *C9HUDSpeakerIcon(CGSize size, NSInteger waves) {
    return C9Render(size, ^(CGFloat w, CGFloat h) {
        UIBezierPath *speaker = [UIBezierPath bezierPath];
        [speaker moveToPoint:CGPointMake(0, h * 0.35)];
        [speaker addLineToPoint:CGPointMake(w * 0.14, h * 0.35)];
        [speaker addLineToPoint:CGPointMake(w * 0.40, h * 0.16)];
        [speaker addLineToPoint:CGPointMake(w * 0.40, h * 0.84)];
        [speaker addLineToPoint:CGPointMake(w * 0.14, h * 0.65)];
        [speaker addLineToPoint:CGPointMake(0, h * 0.65)];
        [speaker closePath];
        [speaker fill];

        CGPoint c = CGPointMake(w * 0.42, h * 0.5);
        CGFloat line = w * 0.035;
        CGFloat radii[3] = {w * 0.16, w * 0.33, w * 0.55};
        CGFloat halfHeights[3] = {h * 0.21, h * 0.36, h * 0.48};
        for (NSInteger i = 0; i < MIN(waves, 3); i++) {
            CGFloat r = radii[i];
            CGFloat a = asin(MIN(0.98, halfHeights[i] / r));
            UIBezierPath *wave = C9Line(line);
            [wave addArcWithCenter:c radius:r startAngle:-a endAngle:a clockwise:YES];
            [wave stroke];
        }
    });
}

UIImage *C9HUDBellIcon(CGSize size, BOOL silent) {
    return C9Render(size, ^(CGFloat w, CGFloat h) {
        CGFloat cx = w * 0.5;
        UIBezierPath *bell = [UIBezierPath bezierPath];
        [bell moveToPoint:CGPointMake(cx, h * 0.1)];
        [bell addCurveToPoint:CGPointMake(w * 0.76, h * 0.4) controlPoint1:CGPointMake(w * 0.66, h * 0.1) controlPoint2:CGPointMake(w * 0.76, h * 0.22)];
        [bell addLineToPoint:CGPointMake(w * 0.78, h * 0.62)];
        [bell addLineToPoint:CGPointMake(w * 0.9, h * 0.76)];
        [bell addLineToPoint:CGPointMake(w * 0.1, h * 0.76)];
        [bell addLineToPoint:CGPointMake(w * 0.22, h * 0.62)];
        [bell addLineToPoint:CGPointMake(w * 0.24, h * 0.4)];
        [bell addCurveToPoint:CGPointMake(cx, h * 0.1) controlPoint1:CGPointMake(w * 0.24, h * 0.22) controlPoint2:CGPointMake(w * 0.34, h * 0.1)];
        [bell closePath];
        [bell fill];
        [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(cx - w * 0.08, h * 0.78, w * 0.16, h * 0.12)] fill];
        if (silent) {
            // Cut a gap around the slash, then draw it.
            CGContextRef context = UIGraphicsGetCurrentContext();
            CGContextSetBlendMode(context, kCGBlendModeClear);
            UIBezierPath *gap = C9Line(w * 0.12);
            [gap moveToPoint:CGPointMake(w * 0.12, h * 0.06)];
            [gap addLineToPoint:CGPointMake(w * 0.88, h * 0.94)];
            [gap stroke];
            CGContextSetBlendMode(context, kCGBlendModeNormal);
            UIBezierPath *slash = C9Line(w * 0.05);
            [slash moveToPoint:CGPointMake(w * 0.12, h * 0.06)];
            [slash addLineToPoint:CGPointMake(w * 0.88, h * 0.94)];
            [slash stroke];
        }
    });
}
