#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Python inside the app (python.org's iOS build). Safe from any thread; Python runs one call at a time.
@interface PythonRuntime : NSObject

/// Starts Python on the first call; later calls give the same result.
+ (BOOL)startWithError:(NSError **)error;

/// Calls `module.function(argument)` and returns its result. Both are strings (AnyDrop passes JSON).
+ (nullable NSString *)callModule:(NSString *)module
                         function:(NSString *)function
                         argument:(NSString *)argument
                            error:(NSError **)error;

@end

NS_ASSUME_NONNULL_END
