#import "ConfigManager.h"
#import <objc/message.h>
#import <dlfcn.h>
#import <sys/stat.h>
#import <sys/sysctl.h>
#import <CoreTelephony/CTTelephonyNetworkInfo.h>
#import <SystemConfiguration/SystemConfiguration.h>
#import <netinet/in.h>
#import <roothide.h>

@implementation AMAppInfo
@end

static NSString *const kPrefsVirtualPath = @"/var/mobile/Library/Preferences/com.custom.appmask.plist";

static NSString *readSysctlString(const char *name) {
    size_t size = 0;
    if (sysctlbyname(name, NULL, &size, NULL, 0) != 0 || size == 0) return @"未知";
    char *buf = (char *)malloc(size);
    if (!buf) return @"未知";
    NSString *result = @"未知";
    if (sysctlbyname(name, buf, &size, NULL, 0) == 0) {
        result = [NSString stringWithUTF8String:buf] ?: @"未知";
    }
    free(buf);
    return result;
}

static NSString *readCurrentNetworkSummary(void) {
    struct sockaddr_in zeroAddr;
    memset(&zeroAddr, 0, sizeof(zeroAddr));
    zeroAddr.sin_len = sizeof(zeroAddr);
    zeroAddr.sin_family = AF_INET;

    SCNetworkReachabilityRef reach = SCNetworkReachabilityCreateWithAddress(kCFAllocatorDefault, (const struct sockaddr *)&zeroAddr);
    if (!reach) return @"未知";
    SCNetworkReachabilityFlags flags = 0;
    Boolean ok = SCNetworkReachabilityGetFlags(reach, &flags);
    CFRelease(reach);
    if (!ok || !(flags & kSCNetworkReachabilityFlagsReachable)) return @"无网络";
    if (flags & kSCNetworkReachabilityFlagsIsWWAN) {
        CTTelephonyNetworkInfo *info = [[CTTelephonyNetworkInfo alloc] init];
        NSDictionary<NSString *, NSString *> *techs = info.serviceCurrentRadioAccessTechnology;
        NSString *tech = techs.allValues.firstObject;
        if (tech.length) {
            NSString *shortName = [tech stringByReplacingOccurrencesOfString:@"CTRadioAccessTechnology" withString:@""];
            return [NSString stringWithFormat:@"蜂窝 (%@)", shortName];
        }
        return @"蜂窝";
    }
    return @"Wi-Fi";
}

@implementation ConfigManager

+ (instancetype)shared {
    static ConfigManager *inst = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        inst = [[ConfigManager alloc] init];
    });
    return inst;
}

- (NSString *)prefsFilePath {
    return jbroot(kPrefsVirtualPath);
}

- (NSString *)currentRealSummary {
    NSString *machine = readSysctlString("hw.machine");
    NSString *osVer = [UIDevice currentDevice].systemVersion ?: @"未知";
    NSString *build = readSysctlString("kern.osversion");
    NSString *net = readCurrentNetworkSummary();
    return [NSString stringWithFormat:@"本机真实：%@ · iOS %@ (%@) · %@", machine, osVer, build, net];
}

- (NSMutableDictionary<NSString *, NSDictionary *> *)loadAllConfigs {
    NSString *path = [self prefsFilePath];
    NSDictionary *dict = [NSDictionary dictionaryWithContentsOfFile:path];
    if ([dict isKindOfClass:[NSDictionary class]]) {
        return [dict mutableCopy];
    }
    return [NSMutableDictionary dictionary];
}

- (BOOL)writeRootDict:(NSDictionary *)rootDict error:(NSError **)error {
    NSString *path = [self prefsFilePath];
    NSString *dir = [path stringByDeletingLastPathComponent];
    NSFileManager *fm = [NSFileManager defaultManager];

    if (![fm fileExistsAtPath:dir]) {
        if (![fm createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:error]) {
            return NO;
        }
    }

    NSData *xmlData = [NSPropertyListSerialization dataWithPropertyList:rootDict
                                                                 format:NSPropertyListXMLFormat_v1_0
                                                                options:0
                                                                  error:error];
    if (!xmlData) return NO;

    if (![xmlData writeToFile:path options:NSDataWritingAtomic error:error]) {
        return NO;
    }

    chmod(path.fileSystemRepresentation, 0644);
    [fm setAttributes:@{ NSFilePosixPermissions: @(0644) } ofItemAtPath:path error:nil];
    return YES;
}

- (nullable NSDictionary *)configForBundleID:(NSString *)bundleID {
    if (!bundleID.length) return nil;
    NSDictionary *all = [self loadAllConfigs];
    NSDictionary *cfg = all[bundleID];
    return [cfg isKindOfClass:[NSDictionary class]] ? cfg : nil;
}

- (BOOL)saveConfig:(NSDictionary *)config forBundleID:(NSString *)bundleID error:(NSError **)error {
    if (!bundleID.length || !config) return NO;
    NSMutableDictionary *all = [self loadAllConfigs];
    all[bundleID] = config;
    return [self writeRootDict:all error:error];
}

- (BOOL)removeConfigForBundleID:(NSString *)bundleID error:(NSError **)error {
    if (!bundleID.length) return NO;
    NSMutableDictionary *all = [self loadAllConfigs];
    [all removeObjectForKey:bundleID];
    return [self writeRootDict:all error:error];
}

- (NSArray<NSDictionary<NSString *, NSString *> *> *)devicePresets {
    return @[
        // 仅改机型（保留本机真实 iOS 版本，降低闪退风险）
        @{
            @"title": @"仅改机型：iPhone 16 Pro Max（不改系统防闪退）",
            @"deviceModel": @"iPhone",
            @"machine": @"iPhone17,2",
            @"board": @"D94AP",
            @"osVersion": @"",
            @"osBuild": @"",
            @"darwinRelease": @"",
            @"kernelVersion": @"",
        },
        @{
            @"title": @"仅改机型：iPhone 16 Pro（不改系统防闪退）",
            @"deviceModel": @"iPhone",
            @"machine": @"iPhone17,1",
            @"board": @"D93AP",
            @"osVersion": @"",
            @"osBuild": @"",
            @"darwinRelease": @"",
            @"kernelVersion": @"",
        },
        @{
            @"title": @"仅改机型：iPhone 17 Pro Max（不改系统防闪退）",
            @"deviceModel": @"iPhone",
            @"machine": @"iPhone18,2",
            @"board": @"D94AP",
            @"osVersion": @"",
            @"osBuild": @"",
            @"darwinRelease": @"",
            @"kernelVersion": @"",
        },
        // 完整机型 + 一致内核/系统版本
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
        @{
            @"title": @"全套伪装：iPhone 15 Pro · iOS 17.0",
            @"deviceModel": @"iPhone",
            @"machine": @"iPhone16,1",
            @"board": @"D83AP",
            @"osVersion": @"17.0",
            @"osBuild": @"21A329",
            @"darwinRelease": @"23.0.0",
            @"kernelVersion": @"Darwin Kernel Version 23.0.0: Thu Aug 24 20:19:26 PDT 2023; root:xnu-10002.2.11~1/RELEASE_ARM64_T8130",
        },
    ];
}

static UIImage *loadIconForBundleID(NSString *bundleID) {
    SEL iconSel = NSSelectorFromString(@"_applicationIconImageForBundleIdentifier:format:scale:");
    if ([UIImage respondsToSelector:iconSel]) {
        typedef UIImage *(*AppIconFn)(id, SEL, NSString *, NSInteger, CGFloat);
        IMP imp = [UIImage methodForSelector:iconSel];
        if (imp) {
            AppIconFn fn = (AppIconFn)imp;
            @try {
                return fn([UIImage class], iconSel, bundleID, 2, [UIScreen mainScreen].scale);
            } @catch (NSException *exception) {
                return nil;
            }
        }
    }
    return nil;
}

- (NSArray<AMAppInfo *> *)installedUserAppsIncludingConfigured {
    NSMutableDictionary<NSString *, AMAppInfo *> *map = [NSMutableDictionary dictionary];

    Class wsClass = NSClassFromString(@"LSApplicationWorkspace");
    if (wsClass) {
        SEL defaultSel = NSSelectorFromString(@"defaultWorkspace");
        SEL allAppsSel = NSSelectorFromString(@"allInstalledApplications");
        if ([wsClass respondsToSelector:defaultSel]) {
            id ws = ((id (*)(id, SEL))objc_msgSend)(wsClass, defaultSel);
            if (ws && [ws respondsToSelector:allAppsSel]) {
                NSArray *apps = nil;
                @try {
                    apps = ((id (*)(id, SEL))objc_msgSend)(ws, allAppsSel);
                } @catch (NSException *e) {
                    apps = nil;
                }

                for (id proxy in apps) {
                    @try {
                        NSString *bundleID = [proxy valueForKey:@"applicationIdentifier"];
                        if (![bundleID isKindOfClass:[NSString class]] || !bundleID.length) continue;
                        if ([bundleID hasPrefix:@"com.apple."] || [bundleID isEqualToString:@"com.custom.appmask.app"]) continue;

                        NSString *appType = [proxy valueForKey:@"applicationType"];
                        if ([appType isKindOfClass:[NSString class]] && [appType isEqualToString:@"System"]) {
                            continue;
                        }

                        NSString *name = [proxy valueForKey:@"localizedName"];
                        if (![name isKindOfClass:[NSString class]] || !name.length) {
                            name = [proxy valueForKey:@"itemName"];
                        }
                        if (![name isKindOfClass:[NSString class]] || !name.length) {
                            name = bundleID;
                        }

                        AMAppInfo *info = [[AMAppInfo alloc] init];
                        info.bundleID = bundleID;
                        info.displayName = name;
                        info.icon = loadIconForBundleID(bundleID);
                        info.isManual = NO;
                        map[bundleID] = info;
                    } @catch (NSException *e) {
                        continue;
                    }
                }
            }
        }
    }

    NSDictionary *configs = [self loadAllConfigs];
    for (NSString *bundleID in configs) {
        if (!map[bundleID] && ![bundleID hasPrefix:@"com.apple."]) {
            AMAppInfo *info = [[AMAppInfo alloc] init];
            info.bundleID = bundleID;
            info.displayName = bundleID;
            info.icon = loadIconForBundleID(bundleID);
            info.isManual = YES;
            map[bundleID] = info;
        }
    }

    NSArray<AMAppInfo *> *sorted = [[map allValues] sortedArrayUsingComparator:^NSComparisonResult(AMAppInfo *a, AMAppInfo *b) {
        BOOL aEnabled = [configs[a.bundleID][@"enabled"] boolValue];
        BOOL bEnabled = [configs[b.bundleID][@"enabled"] boolValue];
        if (aEnabled != bEnabled) {
            return aEnabled ? NSOrderedAscending : NSOrderedDescending;
        }
        return [a.displayName localizedCaseInsensitiveCompare:b.displayName];
    }];

    return sorted;
}

- (BOOL)terminateAppWithBundleID:(NSString *)bundleID {
    if (!bundleID.length) return NO;
    void *handle = dlopen("/System/Library/PrivateFrameworks/BackBoardServices.framework/BackBoardServices", RTLD_LAZY);
    if (!handle) return NO;
    typedef void (*BKSTermFn)(NSString *, int, BOOL, NSString *);
    BKSTermFn fn = (BKSTermFn)dlsym(handle, "BKSTerminateApplicationForReasonAndReportWithDescription");
    if (!fn) return NO;
    fn(bundleID, 1, NO, @"AppMask settings applied");
    return YES;
}

@end
