// iOS 9 style icons drawn in code: the call buttons and the
// speaker and bell of the volume HUD. All images are templates, so
// they take the tint color of the view that shows them.

#import <UIKit/UIKit.h>

// Call buttons: @"mute", @"keypad", @"speaker", @"add", @"facetime", @"contacts",
// @"merge", @"swap", @"hold". Sized for a round button `diameter` points wide;
// on iOS 9 that was 75 pt with a 38 x 35 pt icon.
FOUNDATION_EXTERN UIImage *C9CallIcon(NSString *name, CGFloat diameter);

// Volume HUD: a 77 x 63 pt speaker and a 69 x 80 pt bell.
FOUNDATION_EXTERN UIImage *C9HUDSpeakerIcon(BOOL muted);
FOUNDATION_EXTERN UIImage *C9HUDBellIcon(BOOL silent);
