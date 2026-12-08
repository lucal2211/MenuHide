#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Kapselt die private macOS-27-API aus MenuBarClientCore.framework
/// (die Funktion hinter dem "Assessment Mode"/Prüfungsmodus).
/// Solange eine Einschränkung aktiv ist, zeigt macOS nur Menüleisten-Symbole
/// von Apps, deren Bundle-ID in der Liste steht.
@interface MenuBarBridge : NSObject

/// YES, wenn die private API auf diesem System gefunden wurde.
@property (nonatomic, readonly) BOOL isAvailable;

/// Nur diese Apps bleiben sichtbar. NO, wenn die API fehlt oder einen Fehler wirft.
- (BOOL)restrictToBundleIdentifiers:(NSArray<NSString *> *)bundleIdentifiers
    NS_SWIFT_NAME(restrict(allowing:));

/// Hebt die Einschränkung auf, alle Symbole werden wieder gezeigt.
- (void)releaseRestriction;

@end

NS_ASSUME_NONNULL_END
