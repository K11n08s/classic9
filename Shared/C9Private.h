// Private iOS declarations used by classic9.
// Only members that are actually used are declared. Anything that may be
// missing on a given iOS version is called through respondsToSelector:.

#import <UIKit/UIKit.h>

@interface UIView (C9Private)
- (UIViewController *)_viewControllerForAncestor;
@end

@interface SpringBoard : UIApplication
- (void)_relaunchSpringBoardNow;
- (BOOL)launchApplicationWithIdentifier:(NSString *)identifier suspended:(BOOL)suspended;
@end

@interface SBLockScreenManager : NSObject
+ (instancetype)sharedInstance;
- (BOOL)isUILocked;
- (void)lockScreenViewControllerRequestsUnlock;
- (void)lockUIFromSource:(int)source withOptions:(id)options;
@end

@interface SBLockStateAggregator : NSObject
+ (instancetype)sharedInstance;
@end

#pragma mark - Cover sheet

@interface CSComponent : NSObject
+ (instancetype)dateView;
- (instancetype)hidden:(BOOL)hidden;
@end

@interface CSAppearance : NSObject
- (void)addComponent:(CSComponent *)component;
@end

@interface CSScrollView : UIScrollView
@property (assign, nonatomic) NSUInteger currentPageIndex;
- (BOOL)scrollToPageAtIndex:(unsigned long long)index animated:(BOOL)animated;
- (double)pageRelativeScrollOffset;
@end

@interface CSCoverSheetViewController : UIViewController
@property (assign, getter=isAuthenticated, nonatomic) BOOL authenticated;
@end

@interface CSMainPageView : UIView
@end

@interface CSTodayContentView : UIView
@end

@interface CSTodayPageViewController : UIViewController
@end

@interface CSTeachableMomentsContainerViewController : UIViewController
@end

@interface CSFixedFooterViewController : UIViewController
@end

@interface CSCoverSheetView : UIView
@end

@interface CSViewController : UIViewController
@end

@interface CSAdjunctItemView : UIView
@end

@interface SBUIPasscodeLockNumberPad : UIView
@end

@interface SBElasticVolumeViewController : UIViewController
@end

@interface SBElasticHUDViewController : UIViewController
@end

@interface SBVolumeHUDViewController : UIViewController
@end

@interface SBPasscodeNumberPadButton : UIControl
@end

@interface TPNumberPadButton : UIControl
@end

#pragma mark - Notifications

@interface NCNotificationShortLookView : UIView
@property (nonatomic, readonly) UIView *backgroundView;
@end

@interface NCNotificationListCountIndicatorView : UIView
@end

@interface NCNotificationListView : UIScrollView
@end

@interface NCNotificationListCellActionButton : UIControl
@property (nonatomic, strong) UIView *backgroundView;
@end

@interface NCToggleControlPair : UIView
@end

@interface NCToggleControl : UIView
@end

@interface NCNotificationListCoalescingHeaderCell : UIView
@end

@interface NCNotificationListCoalescingControlsCell : UIView
@end

@interface BBAction : NSObject
+ (instancetype)actionWithLaunchBundleID:(NSString *)bundleID callblock:(id)block;
@end

@interface BBBulletin : NSObject
@property (nonatomic, copy) NSString *sectionID;
@property (nonatomic, copy) NSString *recordID;
@property (nonatomic, copy) NSString *publisherBulletinID;
@property (nonatomic, copy) NSString *bulletinID;
@property (nonatomic, copy) NSString *title;
@property (nonatomic, copy) NSString *message;
@property (nonatomic, strong) NSDate *date;
@property (nonatomic, strong) NSDate *publicationDate;
@property (nonatomic, strong) NSDate *lastInterruptDate;
@property (nonatomic, copy) BBAction *defaultAction;
@property (assign, nonatomic) BOOL clearable;
@property (assign, nonatomic) BOOL showsMessagePreview;
@end

@interface BBServer : NSObject
- (void)publishBulletin:(BBBulletin *)bulletin destinations:(unsigned long long)destinations;
- (void)publishBulletin:(BBBulletin *)bulletin destinations:(unsigned long long)destinations alwaysToLockScreen:(BOOL)alwaysToLockScreen;
@end
