#import "MenuBarBridge.h"
#import <dlfcn.h>

// Signaturen der privaten Klassen, nur für den Compiler.
// Ob es sie wirklich gibt, prüft -isAvailable zur Laufzeit.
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

- (BOOL)restrictToBundleIdentifiers:(NSArray<NSString *> *)bundleIdentifiers {
    if (!self.isAvailable) {
        return NO;
    }

    // Alle Systemsymbole (Uhr, WLAN, Akku ...) erlauben. 0...255 statt 0...63,
    // sonst verschwindet z. B. Bildschirmsynchronisierung.
    NSMutableArray<NSNumber *> *systemItems = [NSMutableArray arrayWithCapacity:256];
    for (NSInteger i = 0; i < 256; i++) {
        [systemItems addObject:@(i)];
    }

    @try {
        // Muss ein NSArray sein, ein NSSet wirft eine Exception.
        id configuration = [[_configurationClass alloc] initWithAllowedSystemItems:[systemItems copy]
                                                          allowedBundleIdentifiers:[bundleIdentifiers copy]];
        if (configuration == nil) {
            return NO;
        }

        [self releaseRestriction];

        id assertion = [[_assertionClass alloc] init];
        [assertion activateWithConfiguration:configuration completionHandler:^{}];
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
