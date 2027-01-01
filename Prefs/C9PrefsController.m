#import "C9PrefsController.h"
#import <rootless.h>
#import <spawn.h>
#import <PhotosUI/PhotosUI.h>

static NSString *const kDomain = @"com.classic9.prefs";

static void C9Post(const char *name) {
    CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
                                         (__bridge CFStringRef)[NSString stringWithUTF8String:name], NULL, NULL, YES);
}

static void C9Save(NSString *key, id value) {
    CFPreferencesSetAppValue((__bridge CFStringRef)key, (__bridge CFPropertyListRef)value, (__bridge CFStringRef)kDomain);
    CFPreferencesAppSynchronize((__bridge CFStringRef)kDomain);
    C9Post("com.classic9/prefsChanged");
}

static NSString *C9Hex(UIColor *color) {
    CGFloat r = 1, g = 1, b = 1, a = 1;
    [color getRed:&r green:&g blue:&b alpha:&a];
    return [NSString stringWithFormat:@"#%02X%02X%02X",
            (int)lround(fmin(fmax(r, 0), 1) * 255), (int)lround(fmin(fmax(g, 0), 1) * 255), (int)lround(fmin(fmax(b, 0), 1) * 255)];
}

static UIColor *C9Color(NSString *hex) {
    NSString *digits = [hex stringByReplacingOccurrencesOfString:@"#" withString:@""];
    unsigned int rgb = 0;
    if (digits.length != 6 || ![[NSScanner scannerWithString:digits] scanHexInt:&rgb]) return [UIColor whiteColor];
    return [UIColor colorWithRed:((rgb >> 16) & 0xFF) / 255.0 green:((rgb >> 8) & 0xFF) / 255.0 blue:(rgb & 0xFF) / 255.0 alpha:1];
}

@implementation C9ListController

- (NSString *)c9_plistName {
    NSString *page = [self.specifier propertyForKey:@"c9Plist"];
    return page.length ? page : @"Root";
}

- (NSArray *)specifiers {
    if (!_specifiers) _specifiers = [self loadSpecifiersFromPlistName:[self c9_plistName] target:self];
    return _specifiers;
}

#pragma mark Slider

- (void)pickSliderColor:(PSSpecifier *)specifier {
    NSString *current = CFBridgingRelease(CFPreferencesCopyAppValue(CFSTR("sliderColor"), (__bridge CFStringRef)kDomain));
    UIColorPickerViewController *picker = [[UIColorPickerViewController alloc] init];
    picker.delegate = self;
    picker.supportsAlpha = NO;
    picker.selectedColor = C9Color(current ?: @"#FFFFFF");
    [self presentViewController:picker animated:YES completion:nil];
}

- (void)colorPickerViewControllerDidSelectColor:(UIColorPickerViewController *)picker {
    C9Save(@"sliderColor", C9Hex(picker.selectedColor));
}

- (void)colorPickerViewControllerDidFinish:(UIColorPickerViewController *)picker {
    C9Save(@"sliderColor", C9Hex(picker.selectedColor));
}

- (void)resetSliderColor:(PSSpecifier *)specifier {
    C9Save(@"sliderColor", @"#FFFFFF");
}

#pragma mark Notifications

- (void)testNotifications:(PSSpecifier *)specifier {
    C9Post("com.classic9/testNotifications");
}

- (void)testBanner:(PSSpecifier *)specifier {
    C9Post("com.classic9/testBanner");
}

- (void)armLayoutDump:(PSSpecifier *)specifier {
    C9Post("com.classic9/debugArm");
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Layout Dump Ready"
        message:@"1. Make sure some notifications (including a stack) are on the lock screen.\n2. Lock the phone, wake it and stay on the lock screen.\n3. Wait for a short vibration.\n\nSaved to /var/mobile/Documents/classic9-layout.txt"
        preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

#pragma mark Call

// The call screen cannot read the wallpaper, so a picture is chosen here, shrunk
// and stored in the preferences, which the call screen can read.
- (void)chooseCallBackground:(PSSpecifier *)specifier {
    PHPickerConfiguration *configuration = [[PHPickerConfiguration alloc] init];
    configuration.filter = [PHPickerFilter imagesFilter];
    configuration.selectionLimit = 1;
    PHPickerViewController *picker = [[PHPickerViewController alloc] initWithConfiguration:configuration];
    picker.delegate = (id<PHPickerViewControllerDelegate>)self;
    [self presentViewController:picker animated:YES completion:nil];
}

- (void)picker:(PHPickerViewController *)picker didFinishPicking:(NSArray<PHPickerResult *> *)results {
    [picker dismissViewControllerAnimated:YES completion:nil];
    NSItemProvider *provider = results.firstObject.itemProvider;
    if (![provider canLoadObjectOfClass:[UIImage class]]) return;
    [provider loadObjectOfClass:[UIImage class] completionHandler:^(id<NSItemProviderReading> object, NSError *error) {
        UIImage *image = [(NSObject *)object isKindOfClass:[UIImage class]] ? (UIImage *)object : nil;
        if (!image || image.size.width <= 0) return;
        // A small picture is plenty: it is shown heavily blurred.
        CGFloat width = 240.0;
        CGSize size = CGSizeMake(width, round(image.size.height * width / image.size.width));
        UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:size];
        UIImage *small = [renderer imageWithActions:^(UIGraphicsImageRendererContext *context) {
            [image drawInRect:CGRectMake(0, 0, size.width, size.height)];
        }];
        NSData *data = UIImageJPEGRepresentation(small, 0.75);
        dispatch_async(dispatch_get_main_queue(), ^{
            if (data) C9Save(@"callBackgroundImage", data);
        });
    }];
}

- (void)removeCallBackground:(PSSpecifier *)specifier {
    CFPreferencesSetAppValue(CFSTR("callBackgroundImage"), NULL, (__bridge CFStringRef)kDomain);
    CFPreferencesAppSynchronize((__bridge CFStringRef)kDomain);
    C9Post("com.classic9/prefsChanged");
}

- (void)armCallDump:(PSSpecifier *)specifier {
    C9Post("com.classic9/callDumpArm");
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Call Layout Dump Ready"
        message:@"Start a call (voicemail works) and keep the call screen open for a few seconds.\n\nSaved to /var/mobile/Documents/classic9-call-layout.txt"
        preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

#pragma mark Troubleshooting

- (void)exportScreenLayout:(PSSpecifier *)specifier {
    C9Post("com.classic9/screenDump");
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Screen Layout in 10 Seconds"
        message:@"Within 10 seconds, open the screen that needs fixing (lock screen, passcode, music player, Spotlight or a call) and leave it open. A short vibration means it is saved.\n\nFiles: /var/mobile/Documents/classic9-screen-*.txt"
        preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

#pragma mark Common

- (void)respring:(PSSpecifier *)specifier {
    // The tweak restarts SpringBoard; killing it directly covers the case where the tweak is off.
    C9Post("com.classic9/respring");
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        pid_t pid;
        // The call screen and Siri run in their own processes, which a respring does not restart.
        const char *calls[] = {"killall", "-9", "InCallService", NULL};
        posix_spawn(&pid, ROOT_PATH("/usr/bin/killall"), NULL, NULL, (char *const *)calls, NULL);
        const char *siri[] = {"killall", "-9", "Siri", "SiriViewService", NULL};
        posix_spawn(&pid, ROOT_PATH("/usr/bin/killall"), NULL, NULL, (char *const *)siri, NULL);
        const char *args[] = {"killall", "-9", "SpringBoard", NULL};
        posix_spawn(&pid, ROOT_PATH("/usr/bin/killall"), NULL, NULL, (char *const *)args, NULL);
    });
}

- (void)resetSettings:(PSSpecifier *)specifier {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Reset Settings"
                                                                   message:@"All classic9 settings return to their defaults."
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:@"Reset" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action) {
        CFStringRef domain = (__bridge CFStringRef)kDomain;
        NSArray *keys = CFBridgingRelease(CFPreferencesCopyKeyList(domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost));
        for (NSString *key in keys) CFPreferencesSetAppValue((__bridge CFStringRef)key, NULL, domain);
        CFPreferencesAppSynchronize(domain);
        C9Post("com.classic9/prefsChanged");
        [self reloadSpecifiers];
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}

@end

@implementation C9RootListController

// A single-module package opens straight into its module page.
- (NSString *)c9_plistName {
    NSString *module = [self.specifier propertyForKey:@"c9Module"];
    return module.length ? module : @"Root";
}

- (NSArray *)specifiers {
    if (!_specifiers) {
        NSMutableArray *items = [[self loadSpecifiersFromPlistName:[self c9_plistName] target:self] mutableCopy];
        if ([[self.specifier propertyForKey:@"c9Module"] length]) {
            [items addObjectsFromArray:[self loadSpecifiersFromPlistName:@"Common" target:self]];
        }
        _specifiers = items;
    }
    return _specifiers;
}

- (void)viewDidLoad {
    [super viewDidLoad];

    UIView *header = [[UIView alloc] initWithFrame:CGRectMake(0, 0, self.view.bounds.size.width, 116)];
    header.autoresizingMask = UIViewAutoresizingFlexibleWidth;

    UILabel *title = [[UILabel alloc] init];
    title.text = [self.specifier propertyForKey:@"label"] ?: @"classic9";
    title.font = [UIFont systemFontOfSize:30 weight:UIFontWeightLight];
    title.textAlignment = NSTextAlignmentCenter;
    title.textColor = [UIColor labelColor];
    title.adjustsFontSizeToFitWidth = YES;

    UILabel *subtitle = [[UILabel alloc] init];
    subtitle.text = @"The iOS 9 experience for iOS 15 – 17";
    subtitle.font = [UIFont systemFontOfSize:15];
    subtitle.textAlignment = NSTextAlignmentCenter;
    subtitle.textColor = [UIColor secondaryLabelColor];

    for (UILabel *label in @[title, subtitle]) {
        label.translatesAutoresizingMaskIntoConstraints = NO;
        [header addSubview:label];
        [label.leadingAnchor constraintEqualToAnchor:header.leadingAnchor constant:16].active = YES;
        [label.trailingAnchor constraintEqualToAnchor:header.trailingAnchor constant:-16].active = YES;
    }
    [title.topAnchor constraintEqualToAnchor:header.topAnchor constant:26].active = YES;
    [subtitle.topAnchor constraintEqualToAnchor:title.bottomAnchor constant:4].active = YES;
    self.table.tableHeaderView = header;
}

@end
