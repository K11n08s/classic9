// Lock sound module: plays a custom sound when the device is locked with the side button.
// The package ships no audio. Put any short .caf/.wav/.m4a file at
//   /var/mobile/Library/classic9/lock.caf
// (or lock.wav / lock.m4a). Without a file the stock sound plays.

#import "C9Core.h"
#import <AudioToolbox/AudioServices.h>

static NSString *const kSoundFolder = @"/var/mobile/Library/classic9";

static SystemSoundID customSound = 0;
static NSString *loadedPath;

static NSString *C9CustomSoundPath(void) {
    for (NSString *name in @[@"lock.caf", @"lock.wav", @"lock.m4a", @"lock.aiff"]) {
        NSString *path = [kSoundFolder stringByAppendingPathComponent:name];
        if ([[NSFileManager defaultManager] fileExistsAtPath:path]) return path;
    }
    return nil;
}

// Returns the sound to play, reloading it if the file changed. 0 means "use stock".
static SystemSoundID C9CustomSound(void) {
    NSString *path = C9CustomSoundPath();
    if (![path isEqualToString:loadedPath]) {
        if (customSound) AudioServicesDisposeSystemSoundID(customSound);
        customSound = 0;
        loadedPath = path;
        if (path) AudioServicesCreateSystemSoundID((__bridge CFURLRef)[NSURL fileURLWithPath:path], &customSound);
    }
    return customSound;
}

%group C9LockSound

%hook SBSleepWakeHardwareButtonInteraction
- (void)_playLockSound {
    SystemSoundID sound = C9SettingBool(@"lockSound", YES) ? C9CustomSound() : 0;
    if (!sound) {
        %orig;
        return;
    }
    // Skip when SpringBoard reports the device is already locked.
    NSUInteger lockState = 0;
    id aggregator = [%c(SBLockStateAggregator) respondsToSelector:@selector(sharedInstance)] ? [%c(SBLockStateAggregator) sharedInstance] : nil;
    if (C9UIntegerIvar(aggregator, "_lockState", &lockState) && lockState != 0) return;
    AudioServicesPlaySystemSound(sound);
}
%end

%end

%ctor {
    if (!C9IsSpringBoard() || !C9TweakEnabled() || !C9SettingBool(@"lockSound", YES)) return;
    [[NSFileManager defaultManager] createDirectoryAtPath:kSoundFolder withIntermediateDirectories:YES attributes:nil error:nil];
    %init(C9LockSound);
}
