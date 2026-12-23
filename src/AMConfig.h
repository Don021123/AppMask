#import <Foundation/Foundation.h>
#import "AMStealth.h"

NS_ASSUME_NONNULL_BEGIN

AM_HIDDEN
@interface AMConfig : NSObject

+ (instancetype)shared;

- (NSString *)configFilePath;
- (NSDictionary<NSString *, id> *)loadConfig;
- (BOOL)saveConfig:(NSDictionary<NSString *, id> *)config error:(NSError **)error;
- (BOOL)resetConfig:(NSError **)error;
- (NSArray<NSDictionary<NSString *, NSString *> *> *)devicePresets;

@end

NS_ASSUME_NONNULL_END
