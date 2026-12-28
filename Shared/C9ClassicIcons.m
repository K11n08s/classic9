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

// Fitted to the iOS 9 HUD glyphs. The numbers are in units of 1/3 pt, so the
// speaker takes 77 x 63 pt and the bell 69 x 80 pt.
static UIImage *C9HUDRender(CGFloat width, CGFloat height, void (^draw)(void)) {
    return C9Render(CGSizeMake(width, height), ^(CGFloat w, CGFloat h) {
        CGContextScaleCTM(UIGraphicsGetCurrentContext(), 1.0 / 3.0, 1.0 / 3.0);
        draw();
    });
}

// A line with square cut ends and a gap along both sides.
static void C9HUDSlash(CGPoint from, CGPoint to) {
    UIBezierPath *slash = [UIBezierPath bezierPath];
    [slash moveToPoint:from];
    [slash addLineToPoint:to];
    slash.lineCapStyle = kCGLineCapSquare;
    slash.lineWidth = 20.2;
    [slash strokeWithBlendMode:kCGBlendModeClear alpha:1.0];
    slash.lineCapStyle = kCGLineCapButt;
    slash.lineWidth = 9.0;
    [slash stroke];
}

// A filled speaker and three waves; crossed out when the volume is off.
UIImage *C9HUDSpeakerIcon(BOOL muted) {
    return C9HUDRender(77, 63, ^{
        const CGFloat cy = 94.5;
        UIBezierPath *speaker = C9Line(4.4);
        [speaker moveToPoint:CGPointMake(2.2, cy - 26.2)];
        [speaker addLineToPoint:CGPointMake(41.4, cy - 26.2)];
        [speaker addLineToPoint:CGPointMake(87.8, cy - 62.1)];
        [speaker addLineToPoint:CGPointMake(87.8, cy + 62.1)];
        [speaker addLineToPoint:CGPointMake(41.4, cy + 26.2)];
        [speaker addLineToPoint:CGPointMake(2.2, cy + 26.2)];
        [speaker closePath];
        [speaker fill];
        [speaker stroke];

        const CGFloat centers[3] = {75.1, 77.7, 74.65};
        const CGFloat radii[3] = {58.0, 97.1, 142.2};
        const CGFloat angles[3] = {0.71, 0.69, 0.68};
        for (NSInteger i = 0; i < 3; i++) {
            UIBezierPath *wave = C9Line(10.5);
            [wave addArcWithCenter:CGPointMake(centers[i], cy) radius:radii[i] startAngle:-angles[i] endAngle:angles[i] clockwise:YES];
            [wave stroke];
        }
        if (muted) C9HUDSlash(CGPointMake(4.4, 7.5), CGPointMake(227.2, 185.1));
    });
}

// An outlined bell with a knob on top and a filled clapper below; crossed out
// when silent.
UIImage *C9HUDBellIcon(BOOL silent) {
    return C9HUDRender(69, 80, ^{
        const CGFloat x = 103.5;
        UIBezierPath *bell = C9Line(9.0);
        [bell moveToPoint:CGPointMake(x, 22.4)];
        [bell addCurveToPoint:CGPointMake(x + 63.1, 86.1) controlPoint1:CGPointMake(x + 35.5, 22.4) controlPoint2:CGPointMake(x + 63.1, 50.2)];
        [bell addCurveToPoint:CGPointMake(x + 98.5, 196.5) controlPoint1:CGPointMake(x + 62.4, 150.2) controlPoint2:CGPointMake(x + 72.4, 170.4)];
        [bell addLineToPoint:CGPointMake(x - 98.5, 196.5)];
        [bell addCurveToPoint:CGPointMake(x - 63.1, 86.1) controlPoint1:CGPointMake(x - 72.4, 170.4) controlPoint2:CGPointMake(x - 62.4, 150.2)];
        [bell addCurveToPoint:CGPointMake(x, 22.4) controlPoint1:CGPointMake(x - 63.1, 50.2) controlPoint2:CGPointMake(x - 35.5, 22.4)];
        [bell closePath];
        [bell stroke];

        UIBezierPath *knob = C9Line(14.3);
        [knob moveToPoint:CGPointMake(x, 12.7)];
        [knob addLineToPoint:CGPointMake(x, 19.0)];
        [knob stroke];

        UIBezierPath *clapper = [UIBezierPath bezierPath];
        [clapper moveToPoint:CGPointMake(x - 22.5, 207)];
        [clapper addCurveToPoint:CGPointMake(x, 228) controlPoint1:CGPointMake(x - 22.5, 218.6) controlPoint2:CGPointMake(x - 12.4, 228)];
        [clapper addCurveToPoint:CGPointMake(x + 22.5, 207) controlPoint1:CGPointMake(x + 12.4, 228) controlPoint2:CGPointMake(x + 22.5, 218.6)];
        [clapper closePath];
        [clapper fill];
        if (silent) C9HUDSlash(CGPointMake(35.8, 2.45), CGPointMake(171.1, 236.9));
    });
}
