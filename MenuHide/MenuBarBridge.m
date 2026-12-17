#import "MenuBarBridge.h"
#import <dlfcn.h>

// Signatures of the private classes, for the compiler only.
// -isAvailable checks at runtime whether they actually exist.
@interface NSObject (MenuHidePrivateAPI)
- (instancetype)initWithAllowedSystemItems:(NSArray *)systemItems
                  allowedBundleIdentifiers:(NSArray *)bundleIdentifiers;
- (void)activateWithConfiguration:(id)configuration completionHandler:(id)handler;
- (void)invalidate;
@end

@implementation MenuBarBridge {
    Class _configurationClass;
    Class _assertionClass;
    id _assertion;
}

- (instancetype)init {
    if ((self = [super init])) {
        dlopen("/System/Library/PrivateFrameworks/MenuBarClientCore.framework/MenuBarClientCore", RTLD_NOW);
        _configurationClass = NSClassFromString(@"MBAssessmentModeConfiguration");
        _assertionClass = NSClassFromString(@"MBAssessmentModeAssertion");
    }
    return self;
}

- (BOOL)isAvailable {
    return _configurationClass != Nil
        && _assertionClass != Nil
        && [_configurationClass instancesRespondToSelector:@selector(initWithAllowedSystemItems:allowedBundleIdentifiers:)]
        && [_assertionClass instancesRespondToSelector:@selector(activateWithConfiguration:completionHandler:)]
        && [_assertionClass instancesRespondToSelector:@selector(invalidate)];
}

- (BOOL)restrictToBundleIdentifiers:(NSArray<NSString *> *)bundleIdentifiers
                         completion:(void (^)(BOOL accepted))completion {
    if (!self.isAvailable) {
        return NO;
    }

    // Allow all system items (clock, Wi-Fi, battery ...). Use 0...255, not 0...63,
    // otherwise e.g. Screen Mirroring disappears.
    NSMutableArray<NSNumber *> *systemItems = [NSMutableArray arrayWithCapacity:256];
    for (NSInteger i = 0; i < 256; i++) {
        [systemItems addObject:@(i)];
    }

    @try {
        // Must be an NSArray; an NSSet throws an exception.
        id configuration = [[_configurationClass alloc] initWithAllowedSystemItems:[systemItems copy]
                                                          allowedBundleIdentifiers:[bundleIdentifiers copy]];
        if (configuration == nil) {
            return NO;
        }

        [self releaseRestriction];

        id assertion = [[_assertionClass alloc] init];
        [assertion activateWithConfiguration:configuration completionHandler:^(id result) {
            // The handler gets an NSError when macOS refuses the restriction
            BOOL accepted = ![result isKindOfClass:[NSError class]];
            if (!accepted) { NSLog(@"MenuHide: restriction refused: %@", result); }
            if (completion) { dispatch_async(dispatch_get_main_queue(), ^{ completion(accepted); }); }
        }];
        _assertion = assertion;
        return YES;
    } @catch (NSException *exception) {
        NSLog(@"MenuHide: private API failed: %@", exception);
        [self releaseRestriction];
        return NO;
    }
}

- (void)releaseRestriction {
    [_assertion invalidate];
    _assertion = nil;
}

- (void)dealloc {
    [self releaseRestriction];
}

@end
