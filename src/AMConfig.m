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
    return [[appSupport stringByAppendingPathComponent:@"AppMask"] stringByAppendingPathComponent:@"config.plist"];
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
        // 仅改机型（保留本机真实 iOS 版本，QQ 推荐首选，防闪退）
        @{
            @"title": @"仅改机型：iPhone 17 Pro Max（推荐·防闪退）",
            @"deviceModel": @"iPhone",
            @"machine": @"iPhone18,2",
            @"board": @"D94AP",
            @"osVersion": @"",
            @"osBuild": @"",
            @"darwinRelease": @"",
            @"kernelVersion": @"",
        },
        @{
            @"title": @"仅改机型：iPhone 16 Pro Max（推荐·防闪退）",
            @"deviceModel": @"iPhone",
            @"machine": @"iPhone17,2",
            @"board": @"D94AP",
            @"osVersion": @"",
            @"osBuild": @"",
            @"darwinRelease": @"",
            @"kernelVersion": @"",
        },
        @{
            @"title": @"仅改机型：iPhone 16 Pro（推荐·防闪退）",
            @"deviceModel": @"iPhone",
            @"machine": @"iPhone17,1",
            @"board": @"D93AP",
            @"osVersion": @"",
            @"osBuild": @"",
            @"darwinRelease": @"",
            @"kernelVersion": @"",
        },
        @{
            @"title": @"仅改机型：iPhone 15 Pro Max（防闪退）",
            @"deviceModel": @"iPhone",
            @"machine": @"iPhone16,2",
            @"board": @"D84AP",
            @"osVersion": @"",
            @"osBuild": @"",
            @"darwinRelease": @"",
            @"kernelVersion": @"",
        },
        @{
            @"title": @"仅改机型：iPad Pro（M4 13英寸·防闪退）",
            @"deviceModel": @"iPad",
            @"machine": @"iPad16,6",
            @"board": @"J721AP",
            @"osVersion": @"",
            @"osBuild": @"",
            @"darwinRelease": @"",
            @"kernelVersion": @"",
        },
        // 全套伪装（机型 + 一致系统/Build/Darwin/XNU 内核）
        @{
            @"title": @"全套伪装：iPhone 16 Pro Max · iOS 18.2",
            @"deviceModel": @"iPhone",
            @"machine": @"iPhone17,2",
            @"board": @"D94AP",
            @"osVersion": @"18.2",
            @"osBuild": @"22C152",
            @"darwinRelease": @"24.2.0",
            @"kernelVersion": @"Darwin Kernel Version 24.2.0: Thu Nov 14 22:54:45 PST 2024; root:xnu-11215.62.3~1/RELEASE_ARM64_T8140",
        },
        @{
            @"title": @"全套伪装：iPhone 16 Pro · iOS 18.2",
            @"deviceModel": @"iPhone",
            @"machine": @"iPhone17,1",
            @"board": @"D93AP",
            @"osVersion": @"18.2",
            @"osBuild": @"22C152",
            @"darwinRelease": @"24.2.0",
            @"kernelVersion": @"Darwin Kernel Version 24.2.0: Thu Nov 14 22:54:45 PST 2024; root:xnu-11215.62.3~1/RELEASE_ARM64_T8140",
        },
        @{
            @"title": @"全套伪装：iPhone 16 Pro Max · iOS 18.5",
            @"deviceModel": @"iPhone",
            @"machine": @"iPhone17,2",
            @"board": @"D94AP",
            @"osVersion": @"18.5",
            @"osBuild": @"22F76",
            @"darwinRelease": @"24.5.0",
            @"kernelVersion": @"Darwin Kernel Version 24.5.0: Tue Apr 22 20:37:55 PDT 2025; root:xnu-11417.122.4~1/RELEASE_ARM64_T8140",
        },
        @{
            @"title": @"全套伪装：iPhone 15 Pro Max · iOS 17.0",
            @"deviceModel": @"iPhone",
            @"machine": @"iPhone16,2",
            @"board": @"D84AP",
            @"osVersion": @"17.0",
            @"osBuild": @"21A329",
            @"darwinRelease": @"23.0.0",
            @"kernelVersion": @"Darwin Kernel Version 23.0.0: Thu Aug 24 20:19:26 PDT 2023; root:xnu-10002.2.11~1/RELEASE_ARM64_T8130",
        },
    ];
}

@end
