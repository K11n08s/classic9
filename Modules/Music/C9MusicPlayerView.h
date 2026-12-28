#import <UIKit/UIKit.h>

typedef NS_ENUM(NSInteger, C9MusicCommand) {
    C9MusicCommandTogglePlayPause,
    C9MusicCommandNextTrack,
    C9MusicCommandPreviousTrack,
};

// iOS 9 style lock screen player: progress bar with times, title, artist,
// transport buttons, a volume slider and large artwork underneath.
@interface C9MusicPlayerView : UIView

@property (nonatomic, copy) void (^commandHandler)(C9MusicCommand command);
@property (nonatomic, assign) BOOL showsArtwork;
@property (nonatomic, assign) BOOL showsVolume;
// Bottom edge of the controls (above the artwork) in the view's own coordinates.
@property (nonatomic, readonly) CGFloat controlsBottom;

- (void)setTitle:(NSString *)title artist:(NSString *)artist album:(NSString *)album;
- (void)setArtwork:(UIImage *)artwork;
- (void)setPlaying:(BOOL)playing;
// elapsed and duration in seconds; duration <= 0 hides the progress bar.
- (void)setElapsed:(NSTimeInterval)elapsed duration:(NSTimeInterval)duration;

@end
