#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface AMConfig : NSObject

+ (instancetype)shared;

- (NSString *)configFilePath;
- (NSDictionary<NSString *, id> *)loadConfig;
- (BOOL)saveConfig:(NSDictionary<NSString *, id> *)config error:(NSError **)error;
- (BOOL)resetConfig:(NSError **)error;
- (NSArray<NSDictionary<NSString *, NSString *> *> *)devicePresets;

@end

NS_ASSUME_NONNULL_END
