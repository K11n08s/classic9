// iOS 9 style round buttons: a thin white ring instead of a filled circle,
// filling with white while touched (passcode keypad) or while active (call
// buttons such as Mute and Speaker). Used by the Passcode and Call modules.

#import <UIKit/UIKit.h>

#ifdef __cplusplus
extern "C" {
#endif

// Hides the system's filled circle behind `button` and draws a ring of
// `diameter` points centered horizontally at the top of the button.
// Call it from layout code; repeated calls only update the existing ring.
void C9ApplyRingStyle(UIControl *button, CGFloat diameter);

// Same, with a custom line width and ring color. Square buttons get the ring
// centered; taller buttons (circle with a caption under it) get it at the top.
void C9ApplyRingStyleWithLine(UIControl *button, CGFloat diameter, CGFloat lineWidth, UIColor *color);

// Fills the ring (YES) or leaves only the outline (NO).
// Draws the ring above the button's own subviews instead of below them.
void C9BringRingToFront(UIControl *button);
// Back below the button's own subviews.
void C9SendRingToBack(UIControl *button);

// Takes the ring off again. Fills hidden for it are not put back.
void C9RemoveRing(UIControl *button);

// Same, with the fill opacity of your choice.
void C9SetRingFilledAlpha(UIControl *button, BOOL filled, CGFloat alpha, BOOL animated);
void C9SetRingFilled(UIControl *button, BOOL filled, BOOL animated);

// Fills the ring while the finger is down, like the iOS 9 keypad.
void C9AddTouchHighlight(UIControl *button);

// The SF Symbol name of an image, or nil for a non-symbol image.
NSString *C9SymbolName(UIImage *image);

#ifdef __cplusplus
}
#endif
