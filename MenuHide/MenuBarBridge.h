#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Wraps the private macOS 27 API from MenuBarClientCore.framework
/// (the feature behind "Assessment Mode").
/// While a restriction is active, macOS only shows menu bar icons
/// of apps whose bundle ID is on the list.
@interface MenuBarBridge : NSObject

/// YES if the private API was found on this system.
@property (nonatomic, readonly) BOOL isAvailable;

/// Only these apps stay visible. NO if the API is missing or throws.
/// The completion runs on the main queue and tells whether macOS accepted the restriction
/// (macOS 27.4 refuses it for apps without Apple's entitlement).
- (BOOL)restrictToBundleIdentifiers:(NSArray<NSString *> *)bundleIdentifiers
                         completion:(nullable void (^)(BOOL accepted))completion
    NS_SWIFT_NAME(restrict(allowing:completion:));

/// Lifts the restriction so all icons are shown again.
- (void)releaseRestriction;

@end

NS_ASSUME_NONNULL_END
