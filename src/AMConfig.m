#import "AMConfig.h"

@implementation AMConfig

+ (instancetype)shared {
    static AMConfig *inst = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        inst = [[AMConfig alloc] init];
    });
    return inst;
}

- (NSString *)configFilePath {
    NSString *appSupport = NSSearchPathForDirectoriesInDomains(NSApplicationSupportDirectory, NSUserDomainMask, YES).firstObject;
    if (!appSupport.length) {
        appSupport = [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Application Support"];
    }
    return [[appSupport stringByAppendingPathComponent:AM_STORAGE_DIR_NAME]
            stringByAppendingPathComponent:AM_STORAGE_FILE_NAME];
}

- (NSDictionary<NSString *, id> *)loadConfig {
    NSString *path = [self configFilePath];
    NSDictionary *dict = [NSDictionary dictionaryWithContentsOfFile:path];
    if ([dict isKindOfClass:[NSDictionary class]]) {
        return dict;
    }
    return @{
        @"enabled": @NO,
        @"networkMode": @"default",
        @"radioTech": @"5G",
    };
}

- (BOOL)saveConfig:(NSDictionary<NSString *, id> *)config error:(NSError **)error {
    NSString *path = [self configFilePath];
    NSString *dir = [path stringByDeletingLastPathComponent];
    NSFileManager *fm = [NSFileManager defaultManager];

    if (![fm fileExistsAtPath:dir]) {
        if (![fm createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:error]) {
            return NO;
        }
    }

    NSData *xmlData = [NSPropertyListSerialization dataWithPropertyList:config
                                                                 format:NSPropertyListXMLFormat_v1_0
                                                                options:0
                                                                  error:error];
    if (!xmlData) return NO;
    return [xmlData writeToFile:path options:NSDataWritingAtomic error:error];
}

- (BOOL)resetConfig:(NSError **)error {
    NSString *path = [self configFilePath];
    NSFileManager *fm = [NSFileManager defaultManager];
    if ([fm fileExistsAtPath:path]) {
        return [fm removeItemAtPath:path error:error];
    }
    return YES;
}

- (NSArray<NSDictionary<NSString *, NSString *> *> *)devicePresets {
    return @[
        @{
            @"title": @"iPhone 18 Pro Max (全球/国行)",
            @"deviceModel": @"iPhone",
            @"machine": @"iPhone19,7",
            @"board": @"V64sAP",
        },
        @{
            @"title": @"iPhone 18 Pro Max (美版)",
            @"deviceModel": @"iPhone",
            @"machine": @"iPhone19,3",
            @"board": @"V64AP",
        },
        @{
            @"title": @"iPhone Duo (折叠屏旗舰)",
            @"deviceModel": @"iPhone",
            @"machine": @"iPhone19,4",
            @"board": @"V68AP",
        },
        @{
            @"title": @"iPad Pro 13 英寸 (M5 蜂窝版)",
            @"deviceModel": @"iPad",
            @"machine": @"iPad17,4",
            @"board": @"J821AP",
        },
        @{
            @"title": @"iPad Pro 13 英寸 (M5 Wi-Fi 版)",
            @"deviceModel": @"iPad",
            @"machine": @"iPad17,3",
            @"board": @"J820AP",
        },
    ];
}

@end
