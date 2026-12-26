#import <Preferences/PSListController.h>
#import <Preferences/PSSpecifier.h>

// Generic settings page. Which specifier plist it shows comes from the opening
// specifier: "c9Plist" for sub pages, "c9Module" for the root page of a
// single-module package. Without either it shows the all-in-one root page.
@interface C9ListController : PSListController <UIColorPickerViewControllerDelegate>
@end

@interface C9RootListController : C9ListController
@end
