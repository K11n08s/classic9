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

// The icons are drawn on a canvas of 114 x 105 units, a third of a point each
// on an iOS 9 button of 75 pt.
static void C9Rect(CGFloat x, CGFloat y, CGFloat w, CGFloat h) {
    [[UIBezierPath bezierPathWithRect:CGRectMake(x, y, w, h)] fill];
}

static void C9Polygon(const CGPoint *points, NSInteger count) {
    UIBezierPath *path = [UIBezierPath bezierPath];
    [path moveToPoint:points[0]];
    for (NSInteger i = 1; i < count; i++) [path addLineToPoint:points[i]];
    [path closePath];
    [path fill];
}

UIImage *C9CallIcon(NSString *name, CGFloat diameter) {
    CGFloat unit = diameter / 75.0 / 3.0;
    return C9Render(CGSizeMake(114.0 * unit, 105.0 * unit), ^(CGFloat w, CGFloat h) {
        CGContextScaleCTM(UIGraphicsGetCurrentContext(), unit, unit);
        if ([name isEqualToString:@"mute"]) {
            // A filled microphone in its holder, crossed out with a gap on both sides.
            [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(40.5, 3, 33, 69) cornerRadius:16.5] fill];
            UIBezierPath *holder = C9Line(3.0);
            holder.lineCapStyle = kCGLineCapButt;
            [holder moveToPoint:CGPointMake(31.5, 37)];
            [holder addLineToPoint:CGPointMake(31.5, 55)];
            [holder addArcWithCenter:CGPointMake(57, 55) radius:25.5 startAngle:M_PI endAngle:0 clockwise:NO];
            [holder addLineToPoint:CGPointMake(82.5, 37)];
            [holder moveToPoint:CGPointMake(57, 80)];
            [holder addLineToPoint:CGPointMake(57, 100)];
            [holder stroke];
            C9Rect(40.5, 99, 33, 3);
            UIBezierPath *slash = C9Line(13.0);
            slash.lineCapStyle = kCGLineCapButt;
            [slash moveToPoint:CGPointMake(31.5, 2)];
            [slash addLineToPoint:CGPointMake(89.5, 101)];
            [slash strokeWithBlendMode:kCGBlendModeClear alpha:1.0];
            slash.lineWidth = 3.2;
            [slash stroke];
        } else if ([name isEqualToString:@"keypad"]) {
            // Nine dots, three by three.
            for (NSInteger i = 0; i < 9; i++) {
                CGPoint c = CGPointMake(57.0 + (i % 3 - 1) * 31.5, 52.5 + (i / 3 - 1) * 31.5);
                [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(c.x - 12.0, c.y - 12.0, 24.0, 24.0)] fill];
            }
        } else if ([name isEqualToString:@"speaker"]) {
            const CGPoint body[] = {{1, 37.5}, {25, 37.5}, {48, 20.5}, {48, 84}, {25, 67.5}, {1, 67.5}};
            C9Polygon(body, 6);
            // Three waves, each given by its ends and its widest point.
            const CGFloat waves[3][3] = {{60, 68, 21}, {77, 89, 33}, {94, 110, 46}};
            UIBezierPath *lines = C9Line(4.5);
            for (NSInteger i = 0; i < 3; i++) {
                CGFloat depth = waves[i][1] - waves[i][0], half = waves[i][2];
                CGFloat r = (half * half + depth * depth) / (2.0 * depth);
                CGFloat a = asin(half / r);
                CGPoint c = CGPointMake(waves[i][1] - r, 52.5);
                [lines moveToPoint:CGPointMake(c.x + r * cos(-a), c.y + r * sin(-a))];
                [lines addArcWithCenter:c radius:r startAngle:-a endAngle:a clockwise:YES];
            }
            [lines stroke];
        } else if ([name isEqualToString:@"add"]) {
            C9Rect(18, 48, 78, 9);
            C9Rect(52.5, 13.5, 9, 78);
        } else if ([name isEqualToString:@"facetime"]) {
            // A video camera: a filled body, the lens and its front edge.
            [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(12, 27, 59, 51) cornerRadius:7] fill];
            const CGPoint lens[] = {{75, 45.5}, {94.5, 33}, {94.5, 72}, {75, 59.5}};
            C9Polygon(lens, 4);
            C9Rect(97.5, 33, 4.5, 39);
        } else if ([name isEqualToString:@"contacts"]) {
            // A filled head, neck and shoulders.
            [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(37.5, 12, 39, 51)] fill];
            UIBezierPath *body = [UIBezierPath bezierPath];
            [body moveToPoint:CGPointMake(46.5, 54)];
            [body addLineToPoint:CGPointMake(67.5, 54)];
            [body addLineToPoint:CGPointMake(67.5, 73)];
            [body addCurveToPoint:CGPointMake(97, 93) controlPoint1:CGPointMake(68.5, 80) controlPoint2:CGPointMake(91, 78)];
            [body addLineToPoint:CGPointMake(17, 93)];
            [body addCurveToPoint:CGPointMake(46.5, 73) controlPoint1:CGPointMake(23, 78) controlPoint2:CGPointMake(45.5, 80)];
            [body closePath];
            [body fill];
        } else if ([name isEqualToString:@"merge"]) {
            // Two lines that join in an arrow.
            const CGPoint head[] = {{58.5, 12}, {76, 42}, {41, 42}};
            C9Polygon(head, 3);
            UIBezierPath *lines = C9Line(9.0);
            lines.lineCapStyle = kCGLineCapButt;
            [lines moveToPoint:CGPointMake(58.5, 41)];
            [lines addLineToPoint:CGPointMake(58.5, 50)];
            [lines addCurveToPoint:CGPointMake(28, 88) controlPoint1:CGPointMake(58.5, 66) controlPoint2:CGPointMake(46, 83)];
            [lines moveToPoint:CGPointMake(58.5, 50)];
            [lines addCurveToPoint:CGPointMake(89, 88) controlPoint1:CGPointMake(58.5, 66) controlPoint2:CGPointMake(71, 83)];
            [lines stroke];
        } else if ([name isEqualToString:@"swap"]) {
            // One line with two bends and an arrow at both ends.
            const CGPoint up[] = {{27, 10}, {41.5, 36}, {12.5, 36}};
            const CGPoint down[] = {{87, 92}, {101.5, 66}, {72.5, 66}};
            C9Polygon(up, 3);
            C9Polygon(down, 3);
            UIBezierPath *line = C9Line(9.0);
            line.lineCapStyle = kCGLineCapButt;
            [line moveToPoint:CGPointMake(27, 35)];
            [line addLineToPoint:CGPointMake(27, 66)];
            [line addArcWithCenter:CGPointMake(42, 66) radius:15 startAngle:M_PI endAngle:0 clockwise:NO];
            [line addLineToPoint:CGPointMake(57, 36)];
            [line addArcWithCenter:CGPointMake(72, 36) radius:15 startAngle:M_PI endAngle:0 clockwise:YES];
            [line addLineToPoint:CGPointMake(87, 67)];
            [line stroke];
        } else if ([name isEqualToString:@"hold"]) {
            C9Rect(30, 18, 18, 69);
            C9Rect(66, 18, 18, 69);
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
