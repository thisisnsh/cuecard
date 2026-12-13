#import "ExceptionCatcher.h"

@implementation ExceptionCatcher

+ (BOOL)perform:(void (NS_NOESCAPE ^)(void))work error:(NSError **)error {
    @try {
        work();
        return YES;
    } @catch (NSException *exception) {
        NSLog(@"Caught %@: %@", exception.name, exception.reason);
        if (error) {
            *error = [NSError errorWithDomain:exception.name code:0 userInfo:nil];
        }
        return NO;
    }
}

@end
