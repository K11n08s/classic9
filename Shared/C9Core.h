// Shared core of classic9: settings, notifications between processes,
// small UIKit helpers and the notification visibility tracker.
// Every module links against this code, whether it ships alone or in the
// all-in-one package.

#import <UIKit/UIKit.h>
#import "C9Private.h"

#ifdef __cplusplus
extern "C" {
#endif

#pragma mark - Identifiers

extern NSString *const C9PrefsDomain;

#define C9_NOTIFY_PREFS_CHANGED   "com.classic9/prefsChanged"
#define C9_NOTIFY_RESPRING        "com.classic9/respring"
#define C9_NOTIFY_TEST_LIST       "com.classic9/testNotifications"
#define C9_NOTIFY_TEST_BANNER     "com.classic9/testBanner"
#define C9_NOTIFY_DEBUG_ARM       "com.classic9/debugArm"
#define C9_NOTIFY_CALL_DUMP_ARM   "com.classic9/callDumpArm"
#define C9_NOTIFY_SCREEN_DUMP     "com.classic9/screenDump"
#define C9_NOTIFY_OPEN_CONTACTS   "com.classic9/openContacts"

// Posted in-process (NSNotificationCenter) when settings were reloaded.
extern NSString *const C9SettingsDidChangeNotification;
// Posted in-process when notifications appear on or disappear from the screen.
extern NSString *const C9NotificationVisibilityDidChangeNotification;

#pragma mark - Settings

BOOL C9SettingBool(NSString *key, BOOL fallback);
double C9SettingDouble(NSString *key, double fallback);
NSString *C9SettingString(NSString *key, NSString *fallback);
NSData *C9SettingData(NSString *key);
// Re-reads settings from disk and posts C9SettingsDidChangeNotification.
void C9ReloadSettings(void);
// Where the settings were read from, for the call log.
NSString *C9SettingsSource(void);
// The master switch on the root settings page.
BOOL C9TweakEnabled(void);

#pragma mark - Process

// The tweak image loads into SpringBoard, InCallService (Call module) and the
// Siri processes (Siri module).
BOOL C9IsSpringBoard(void);
BOOL C9IsSpotlight(void);
BOOL C9IsInCallService(void);

#pragma mark - Helpers

UIColor *C9ColorFromHex(NSString *hex, UIColor *fallback);
id C9ObjectIvar(id object, const char *name);
BOOL C9UIntegerIvar(id object, const char *name, NSUInteger *outValue);
UIViewController *C9OwningController(UIView *view);
// YES when the view is visible to the user: in a window, not hidden or
// transparent up the hierarchy, and not clipped away by a container.
BOOL C9ViewIsOnScreen(UIView *view);
// YES while the device sits on the lock screen (not unlocked).
BOOL C9IsUILocked(void);

#pragma mark - Lock screen clock

// Finds the big lock screen time and the date line under `root`. Works by class
// name so it survives small differences between iOS versions. Either result may
// be nil when it is not found.
void C9FindLockScreenClock(UIView *root, UIView **timeView, UIView **dateView);

#pragma mark - Notification tracker

// Starts watching notification views. Safe to call more than once.
void C9StartNotificationTracker(void);
// YES while at least one notification is listed on screen (banners excluded).
BOOL C9NotificationsAreVisible(void);
// Every notification view the tracker has seen and that is still alive.
NSArray<UIView *> *C9TrackedNotificationViews(void);
// YES when the notification view is a banner (drop-down alert), not a list item.
BOOL C9NotificationViewIsBanner(UIView *view);
// Asks the tracker to re-evaluate visibility soon.
void C9SetNeedsNotificationVisibilityUpdate(void);

#ifdef __cplusplus
}
#endif
