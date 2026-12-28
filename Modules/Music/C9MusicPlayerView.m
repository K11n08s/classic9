#import "C9MusicPlayerView.h"
#import <MediaPlayer/MediaPlayer.h>
#import <rootless.h>

static const CGFloat kSideMargin = 24.0;
static const CGFloat kTopOffset = 16.0;
static const CGFloat kSliderReserve = 150.0; // space kept free for "slide to unlock"

// Glyph sizes measured on the iOS 9.3.5 lock screen player.
static const CGSize kPlaySize = {27.0, 33.0};
static const CGSize kPauseSize = {21.0, 26.0};
static const CGSize kSkipSize = {28.0, 18.0};
static const CGFloat kThumbSize = 15.0;
static const CGFloat kVolumeIconGap = 10.0;

static void C9FillTriangle(CGFloat left, CGFloat right, CGFloat height) {
    UIBezierPath *path = [UIBezierPath bezierPath];
    [path moveToPoint:CGPointMake(left, 0.0)];
    [path addLineToPoint:CGPointMake(right, height / 2.0)];
    [path addLineToPoint:CGPointMake(left, height)];
    [path closePath];
    [path fill];
}

// Images are 3x PNGs named play, pause, forward, rewind, volume-min, volume-max
// and volume-thumb. They are taken from
//   /var/mobile/Library/classic9/Music/                              (your own)
//   /var/jb/Library/Application Support/classic9/iOS9/Music/  (the iOS 9 originals)
// in that order. Without an image, nil is returned and the glyph is drawn in code.
static UIImage *C9ImageFile(NSString *name) {
    NSArray<NSString *> *folders = @[@"/var/mobile/Library/classic9/Music",
                                     ROOT_PATH_NS(@"/Library/Application Support/classic9/iOS9/Music")];
    for (NSString *folder in folders) {
        NSData *data = [NSData dataWithContentsOfFile:[NSString stringWithFormat:@"%@/%@.png", folder, name]];
        UIImage *image = data ? [UIImage imageWithData:data scale:3.0] : nil;
        if (image) return image;
    }
    return nil;
}

static UIImage *C9TransportGlyph(NSString *name, CGSize size, void (^draw)(void)) {
    UIImage *custom = C9ImageFile(name);
    UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:size];
    UIImage *image = custom ?: [renderer imageWithActions:^(UIGraphicsImageRendererContext *context) {
        [[UIColor whiteColor] setFill];
        draw();
    }];
    return [image imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
}

static UIImage *C9PlayGlyph(void) {
    return C9TransportGlyph(@"play", kPlaySize, ^{ C9FillTriangle(0.0, kPlaySize.width, kPlaySize.height); });
}

static UIImage *C9PauseGlyph(void) {
    return C9TransportGlyph(@"pause", kPauseSize, ^{
        CGFloat bar = kPauseSize.width / 3.0;
        UIRectFill(CGRectMake(0.0, 0.0, bar, kPauseSize.height));
        UIRectFill(CGRectMake(bar * 2.0, 0.0, bar, kPauseSize.height));
    });
}

static UIImage *C9ForwardGlyph(void) {
    return C9TransportGlyph(@"forward", kSkipSize, ^{
        CGFloat half = kSkipSize.width / 2.0;
        C9FillTriangle(0.0, half, kSkipSize.height);
        C9FillTriangle(half, kSkipSize.width, kSkipSize.height);
    });
}

static UIImage *C9RewindGlyph(void) {
    return C9TransportGlyph(@"rewind", kSkipSize, ^{
        CGFloat half = kSkipSize.width / 2.0;
        C9FillTriangle(half, 0.0, kSkipSize.height);
        C9FillTriangle(kSkipSize.width, half, kSkipSize.height);
    });
}

static UIImage *C9VolumeIcon(NSString *name, NSString *symbol) {
    UIImage *image = C9ImageFile(name);
    if (!image) {
        UIImageSymbolConfiguration *config = [UIImageSymbolConfiguration configurationWithPointSize:11.0 weight:UIImageSymbolWeightRegular];
        image = [UIImage systemImageNamed:symbol withConfiguration:config];
    }
    return [image imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
}

static UIImage *C9VolumeThumb(void) {
    UIImage *custom = C9ImageFile(@"volume-thumb");
    if (custom) return custom;
    CGSize size = CGSizeMake(kThumbSize, kThumbSize);
    UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:size];
    return [renderer imageWithActions:^(UIGraphicsImageRendererContext *context) {
        [[UIColor whiteColor] setFill];
        [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(0, 0, size.width, size.height)] fill];
    }];
}

@interface C9MusicPlayerView ()
@property (nonatomic, strong) UIImage *playImage;
@property (nonatomic, strong) UIImage *pauseImage;
@property (nonatomic, strong) UIView *trackBar;
@property (nonatomic, strong) UIView *trackFill;
@property (nonatomic, strong) UILabel *elapsedLabel;
@property (nonatomic, strong) UILabel *remainingLabel;
@property (nonatomic, strong) UILabel *titleLabel;
@property (nonatomic, strong) UILabel *detailLabel;
@property (nonatomic, strong) UIButton *previousButton;
@property (nonatomic, strong) UIButton *playButton;
@property (nonatomic, strong) UIButton *nextButton;
@property (nonatomic, strong) MPVolumeView *volumeView;
@property (nonatomic, strong) UIImageView *quietIcon;
@property (nonatomic, strong) UIImageView *loudIcon;
@property (nonatomic, strong) UIImageView *artworkView;
@property (nonatomic, assign) CGFloat progress;
@end

@implementation C9MusicPlayerView

- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.backgroundColor = [UIColor clearColor];
        _showsArtwork = YES;
        _showsVolume = YES;

        _trackBar = [[UIView alloc] init];
        _trackBar.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.3];
        _trackFill = [[UIView alloc] init];
        _trackFill.backgroundColor = [UIColor whiteColor];
        [_trackBar addSubview:_trackFill];
        [self addSubview:_trackBar];

        _elapsedLabel = [self labelWithSize:12 weight:UIFontWeightRegular alpha:0.7];
        _remainingLabel = [self labelWithSize:12 weight:UIFontWeightRegular alpha:0.7];
        _remainingLabel.textAlignment = NSTextAlignmentRight;
        _titleLabel = [self labelWithSize:17 weight:UIFontWeightSemibold alpha:1.0];
        _titleLabel.textAlignment = NSTextAlignmentCenter;
        _detailLabel = [self labelWithSize:15 weight:UIFontWeightRegular alpha:0.75];
        _detailLabel.textAlignment = NSTextAlignmentCenter;

        _previousButton = [self buttonWithImage:C9RewindGlyph() action:@selector(previousTapped)];
        _playImage = C9PlayGlyph();
        _pauseImage = C9PauseGlyph();
        _playButton = [self buttonWithImage:_playImage action:@selector(playTapped)];
        _nextButton = [self buttonWithImage:C9ForwardGlyph() action:@selector(nextTapped)];

        _volumeView = [[MPVolumeView alloc] init];
        _volumeView.tintColor = [UIColor whiteColor];
        [_volumeView setVolumeThumbImage:C9VolumeThumb() forState:UIControlStateNormal];
        [self addSubview:_volumeView];
        _quietIcon = [[UIImageView alloc] initWithImage:C9VolumeIcon(@"volume-min", @"speaker.fill")];
        _loudIcon = [[UIImageView alloc] initWithImage:C9VolumeIcon(@"volume-max", @"speaker.wave.3.fill")];
        for (UIImageView *icon in @[_quietIcon, _loudIcon]) {
            icon.tintColor = [UIColor whiteColor];
            [self addSubview:icon];
        }

        _artworkView = [[UIImageView alloc] init];
        _artworkView.contentMode = UIViewContentModeScaleAspectFill;
        _artworkView.clipsToBounds = YES;
        _artworkView.layer.cornerRadius = 4.0;
        _artworkView.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.08];
        [self addSubview:_artworkView];
    }
    return self;
}

- (UILabel *)labelWithSize:(CGFloat)size weight:(UIFontWeight)weight alpha:(CGFloat)alpha {
    UILabel *label = [[UILabel alloc] init];
    label.font = [UIFont systemFontOfSize:size weight:weight];
    label.textColor = [UIColor colorWithWhite:1.0 alpha:alpha];
    label.lineBreakMode = NSLineBreakByTruncatingTail;
    [self addSubview:label];
    return label;
}

- (UIButton *)buttonWithImage:(UIImage *)image action:(SEL)action {
    UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
    [button setImage:image forState:UIControlStateNormal];
    button.tintColor = [UIColor whiteColor];
    [button addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    [self addSubview:button];
    return button;
}

#pragma mark - Content

- (void)setTitle:(NSString *)title artist:(NSString *)artist album:(NSString *)album {
    self.titleLabel.text = title ?: @"";
    NSMutableArray *parts = [NSMutableArray array];
    if (artist.length) [parts addObject:artist];
    if (album.length) [parts addObject:album];
    self.detailLabel.text = [parts componentsJoinedByString:@" — "];
}

- (void)setArtwork:(UIImage *)artwork {
    if (self.artworkView.image == artwork) return;
    [UIView transitionWithView:self.artworkView duration:0.25 options:UIViewAnimationOptionTransitionCrossDissolve animations:^{
        self.artworkView.image = artwork;
    } completion:nil];
}

- (void)setPlaying:(BOOL)playing {
    [self.playButton setImage:playing ? self.pauseImage : self.playImage forState:UIControlStateNormal];
}

static NSString *C9FormatTime(NSTimeInterval seconds) {
    NSInteger total = (NSInteger)MAX(0.0, round(seconds));
    if (total >= 3600) return [NSString stringWithFormat:@"%ld:%02ld:%02ld", (long)(total / 3600), (long)(total / 60 % 60), (long)(total % 60)];
    return [NSString stringWithFormat:@"%ld:%02ld", (long)(total / 60), (long)(total % 60)];
}

- (void)setElapsed:(NSTimeInterval)elapsed duration:(NSTimeInterval)duration {
    BOOL known = duration > 0.0;
    self.trackBar.hidden = !known;
    self.elapsedLabel.hidden = !known;
    self.remainingLabel.hidden = !known;
    if (!known) return;
    elapsed = MIN(MAX(elapsed, 0.0), duration);
    self.progress = elapsed / duration;
    self.elapsedLabel.text = C9FormatTime(elapsed);
    self.remainingLabel.text = [@"-" stringByAppendingString:C9FormatTime(duration - elapsed)];
    [self setNeedsLayout];
}

- (void)setShowsArtwork:(BOOL)shows {
    if (_showsArtwork == shows) return;
    _showsArtwork = shows;
    [self setNeedsLayout];
}

- (void)setShowsVolume:(BOOL)shows {
    if (_showsVolume == shows) return;
    _showsVolume = shows;
    [self setNeedsLayout];
}

#pragma mark - Layout

// Same steps as layoutSubviews, without the artwork.
- (CGFloat)controlsBottom {
    CGFloat bottom = self.safeAreaInsets.top + kTopOffset + 7.0 + 21.0 + 23.0 + 30.0 + 56.0 + 8.0;
    return self.showsVolume ? bottom + 34.0 : bottom;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat width = self.bounds.size.width;
    CGFloat inner = width - kSideMargin * 2.0;
    CGFloat y = self.safeAreaInsets.top + kTopOffset;

    self.trackBar.frame = CGRectMake(kSideMargin, y, inner, 3.0);
    self.trackFill.frame = CGRectMake(0, 0, inner * self.progress, 3.0);
    y += 7.0;
    self.elapsedLabel.frame = CGRectMake(kSideMargin, y, inner / 2.0, 15.0);
    self.remainingLabel.frame = CGRectMake(kSideMargin + inner / 2.0, y, inner / 2.0, 15.0);
    y += 21.0;

    self.titleLabel.frame = CGRectMake(kSideMargin, y, inner, 22.0);
    y += 23.0;
    self.detailLabel.frame = CGRectMake(kSideMargin, y, inner, 20.0);
    y += 30.0;

    CGFloat buttonSize = 56.0;
    CGFloat spacing = inner / 3.0;
    self.previousButton.frame = CGRectMake(kSideMargin + spacing * 0.5 - buttonSize / 2.0, y, buttonSize, buttonSize);
    self.playButton.frame = CGRectMake(width / 2.0 - buttonSize / 2.0, y, buttonSize, buttonSize);
    self.nextButton.frame = CGRectMake(kSideMargin + spacing * 2.5 - buttonSize / 2.0, y, buttonSize, buttonSize);
    y += buttonSize + 8.0;

    self.volumeView.hidden = !self.showsVolume;
    self.quietIcon.hidden = !self.showsVolume;
    self.loudIcon.hidden = !self.showsVolume;
    if (self.showsVolume) {
        // The slider runs between the two speaker icons.
        CGSize quiet = self.quietIcon.image.size, loud = self.loudIcon.image.size;
        CGFloat left = kSideMargin + quiet.width + kVolumeIconGap;
        CGFloat right = width - kSideMargin - loud.width - kVolumeIconGap;
        self.volumeView.frame = CGRectMake(left, y, right - left, 34.0);
        // MPVolumeView places its slider itself, so follow the real one.
        CGFloat middle = y + 17.0;
        for (UIView *subview in self.volumeView.subviews) {
            if ([subview isKindOfClass:[UISlider class]] && subview.bounds.size.height > 0.0) middle = y + CGRectGetMidY(subview.frame);
        }
        self.quietIcon.frame = CGRectMake(kSideMargin, middle - quiet.height / 2.0, quiet.width, quiet.height);
        self.loudIcon.frame = CGRectMake(width - kSideMargin - loud.width, middle - loud.height / 2.0, loud.width, loud.height);
        y += 46.0;
    }

    self.artworkView.hidden = !self.showsArtwork;
    if (self.showsArtwork) {
        CGFloat available = self.bounds.size.height - kSliderReserve - y;
        CGFloat side = MIN(width - 60.0, available);
        if (side < 80.0) {
            self.artworkView.hidden = YES;
        } else {
            self.artworkView.frame = CGRectMake(round((width - side) / 2.0), y, side, side);
        }
    }
}

// Let touches outside the controls fall through to the lock screen.
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    UIView *hit = [super hitTest:point withEvent:event];
    return hit == self || hit == self.artworkView ? nil : hit;
}

#pragma mark - Actions

- (void)previousTapped {
    if (self.commandHandler) self.commandHandler(C9MusicCommandPreviousTrack);
}

- (void)playTapped {
    if (self.commandHandler) self.commandHandler(C9MusicCommandTogglePlayPause);
}

- (void)nextTapped {
    if (self.commandHandler) self.commandHandler(C9MusicCommandNextTrack);
}

@end
