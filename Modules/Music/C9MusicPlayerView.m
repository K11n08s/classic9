#import "C9MusicPlayerView.h"
#import <MediaPlayer/MediaPlayer.h>

static const CGFloat kSideMargin = 24.0;
static const CGFloat kTopOffset = 16.0;
static const CGFloat kSliderReserve = 150.0; // space kept free for "slide to unlock"

@interface C9MusicPlayerView ()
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

        _previousButton = [self buttonWithSymbol:@"backward.fill" size:26 action:@selector(previousTapped)];
        _playButton = [self buttonWithSymbol:@"play.fill" size:34 action:@selector(playTapped)];
        _nextButton = [self buttonWithSymbol:@"forward.fill" size:26 action:@selector(nextTapped)];

        _volumeView = [[MPVolumeView alloc] init];
        _volumeView.tintColor = [UIColor whiteColor];
        [self addSubview:_volumeView];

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

- (UIButton *)buttonWithSymbol:(NSString *)symbol size:(CGFloat)size action:(SEL)action {
    UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
    UIImageSymbolConfiguration *config = [UIImageSymbolConfiguration configurationWithPointSize:size weight:UIImageSymbolWeightRegular];
    [button setImage:[UIImage systemImageNamed:symbol withConfiguration:config] forState:UIControlStateNormal];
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
    UIImageSymbolConfiguration *config = [UIImageSymbolConfiguration configurationWithPointSize:34 weight:UIImageSymbolWeightRegular];
    [self.playButton setImage:[UIImage systemImageNamed:playing ? @"pause.fill" : @"play.fill" withConfiguration:config] forState:UIControlStateNormal];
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

#pragma mark - Layout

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
    if (self.showsVolume) {
        self.volumeView.frame = CGRectMake(kSideMargin, y, inner, 34.0);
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
