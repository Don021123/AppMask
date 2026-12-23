#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

@interface AMAppInfo : NSObject
@property (nonatomic, copy) NSString *bundleID;
@property (nonatomic, copy) NSString *displayName;
@property (nonatomic, strong, nullable) UIImage *icon;
@property (nonatomic, assign) BOOL isManual;
@end

@interface ConfigManager : NSObject

+ (instancetype)shared;

- (NSString *)prefsFilePath;
- (NSString *)currentRealSummary;
- (NSMutableDictionary<NSString *, NSDictionary *> *)loadAllConfigs;
- (nullable NSDictionary *)configForBundleID:(NSString *)bundleID;
- (BOOL)saveConfig:(NSDictionary *)config forBundleID:(NSString *)bundleID error:(NSError **)error;
- (BOOL)removeConfigForBundleID:(NSString *)bundleID error:(NSError **)error;

- (NSArray<NSDictionary<NSString *, NSString *> *> *)devicePresets;
- (NSArray<AMAppInfo *> *)installedUserAppsIncludingConfigured;
- (BOOL)terminateAppWithBundleID:(NSString *)bundleID;

@end

NS_ASSUME_NONNULL_END
