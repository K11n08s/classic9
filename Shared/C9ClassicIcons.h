// iOS 9 style icons drawn in code: thin line art for the call buttons and the
// speaker and bell of the volume HUD. All images are templates, so
// they take the tint color of the view that shows them.

#import <UIKit/UIKit.h>

// Call buttons: @"mute", @"keypad", @"speaker", @"add", @"facetime", @"contacts".
FOUNDATION_EXTERN UIImage *C9CallIcon(NSString *name, CGFloat size);

// Volume HUD: a 77 x 63 pt speaker and a 69 x 80 pt bell.
FOUNDATION_EXTERN UIImage *C9HUDSpeakerIcon(BOOL muted);
FOUNDATION_EXTERN UIImage *C9HUDBellIcon(BOOL silent);
