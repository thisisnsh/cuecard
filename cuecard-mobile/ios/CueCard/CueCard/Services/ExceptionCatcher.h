#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// AVFoundation raises an exception, not an error, when the camera or the
/// microphone changes between checking it and using it. Swift can't catch
/// one, so the app would close. This turns it into an error.
///
/// Also the app's bridging header.
@interface ExceptionCatcher : NSObject

/// Keep `work` to the calls that can raise: an exception skips the rest of it.
+ (BOOL)perform:(void (NS_NOESCAPE ^)(void))work error:(NSError **)error;

@end

NS_ASSUME_NONNULL_END
