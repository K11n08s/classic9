// iOS 9 style icons drawn in code: thin line art for the call buttons and the
// filled speaker and bell of the volume HUD. All images are templates, so
// they take the tint color of the view that shows them.

#import <UIKit/UIKit.h>

// Call buttons: @"mute", @"keypad", @"speaker", @"add", @"facetime", @"contacts".
FOUNDATION_EXTERN UIImage *C9CallIcon(NSString *name, CGFloat size);

// Volume HUD. waves: 0 (muted) to 3.
FOUNDATION_EXTERN UIImage *C9HUDSpeakerIcon(CGSize size, NSInteger waves);
FOUNDATION_EXTERN UIImage *C9HUDBellIcon(CGSize size, BOOL silent);
