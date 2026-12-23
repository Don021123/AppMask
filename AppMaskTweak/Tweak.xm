#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <CoreTelephony/CTTelephonyNetworkInfo.h>
#import <SystemConfiguration/SystemConfiguration.h>
#import <SystemConfiguration/CaptiveNetwork.h>
#import <sys/sysctl.h>
#import <sys/utsname.h>
#import <dlfcn.h>
#import <errno.h>
#import <string.h>
#import <substrate.h>
#import <roothide.h>

// ================= 1. 静态缓存配置（仅供底层 C Hook 安全读取） =================

static char gMachine[64]     = {0};
static char gBoard[64]       = {0};
static char gOSVersion[32]   = {0};
static char gOSBuild[32]     = {0};
static char gDarwinRel[32]   = {0};
static char gKernelVer[256]  = {0};
static char gDeviceModel[64] = {0};

// 0 = 保持原样, 1 = 伪装蜂窝移动网络, 2 = 伪装 Wi-Fi
static int gNetworkMode = 0;
static NSString *gRadioTech = nil;
static NSOperatingSystemVersion gParsedOSVer = {0, 0, 0};

static int write_sysctl_str(const char *val, void *oldp, size_t *oldlenp) {
    size_t len = strlen(val) + 1;
    if (!oldp) {
        if (oldlenp) *oldlenp = len;
        return 0;
    }
    if (!oldlenp) return -1;
    if (*oldlenp < len) {
        if (*oldlenp > 0) {
            memcpy(oldp, val, *oldlenp - 1);
            ((char *)oldp)[*oldlenp - 1] = '\0';
        }
        *oldlenp = len;
        errno = ENOMEM;
        return -1;
    }
    memcpy(oldp, val, len);
    *oldlenp = len;
    return 0;
}

// ================= 2. C 层系统信息 Hook（机型 / 内核 / 版本） =================

static int (*orig_sysctlbyname)(const char *, void *, size_t *, void *, size_t);
static int hook_sysctlbyname(const char *name, void *oldp, size_t *oldlenp, void *newp, size_t newlen) {
    if (name) {
        if (gMachine[0] && strcmp(name, "hw.machine") == 0)       return write_sysctl_str(gMachine, oldp, oldlenp);
        if (gBoard[0] && strcmp(name, "hw.model") == 0)           return write_sysctl_str(gBoard, oldp, oldlenp);
        if (gOSBuild[0] && strcmp(name, "kern.osversion") == 0)   return write_sysctl_str(gOSBuild, oldp, oldlenp);
        if (gDarwinRel[0] && strcmp(name, "kern.osrelease") == 0) return write_sysctl_str(gDarwinRel, oldp, oldlenp);
        if (gKernelVer[0] && strcmp(name, "kern.version") == 0)   return write_sysctl_str(gKernelVer, oldp, oldlenp);
    }
    return orig_sysctlbyname(name, oldp, oldlenp, newp, newlen);
}

static int (*orig_sysctl)(int *, u_int, void *, size_t *, void *, size_t);
static int hook_sysctl(int *name, u_int namelen, void *oldp, size_t *oldlenp, void *newp, size_t newlen) {
    if (name && namelen >= 2) {
        if (name[0] == CTL_HW) {
            if (name[1] == HW_MACHINE && gMachine[0]) return write_sysctl_str(gMachine, oldp, oldlenp);
#ifdef HW_MODEL
            if (name[1] == HW_MODEL && gBoard[0])     return write_sysctl_str(gBoard, oldp, oldlenp);
#endif
        } else if (name[0] == CTL_KERN) {
            if (name[1] == KERN_OSRELEASE && gDarwinRel[0]) return write_sysctl_str(gDarwinRel, oldp, oldlenp);
            if (name[1] == KERN_VERSION && gKernelVer[0])   return write_sysctl_str(gKernelVer, oldp, oldlenp);
#ifdef KERN_OSVERSION
            if (name[1] == KERN_OSVERSION && gOSBuild[0])   return write_sysctl_str(gOSBuild, oldp, oldlenp);
#endif
        }
    }
    return orig_sysctl(name, namelen, oldp, oldlenp, newp, newlen);
}

static int (*orig_uname)(struct utsname *);
static int hook_uname(struct utsname *buf) {
    int ret = orig_uname(buf);
    if (ret == 0 && buf) {
        if (gMachine[0])   strlcpy(buf->machine, gMachine, sizeof(buf->machine));
        if (gDarwinRel[0]) strlcpy(buf->release, gDarwinRel, sizeof(buf->release));
        if (gKernelVer[0]) strlcpy(buf->version, gKernelVer, sizeof(buf->version));
    }
    return ret;
}

// ================= 3. C 层网络与信号状态 Hook =================

static Boolean (*orig_SCNetworkReachabilityGetFlags)(SCNetworkReachabilityRef, SCNetworkReachabilityFlags *);
static Boolean hook_SCNetworkReachabilityGetFlags(SCNetworkReachabilityRef target, SCNetworkReachabilityFlags *flags) {
    Boolean ok = orig_SCNetworkReachabilityGetFlags(target, flags);
    if (ok && flags && gNetworkMode != 0) {
        *flags |= kSCNetworkReachabilityFlagsReachable;
        *flags &= ~kSCNetworkReachabilityFlagsConnectionRequired;
        if (gNetworkMode == 1) {
            *flags |= kSCNetworkReachabilityFlagsIsWWAN;
        } else if (gNetworkMode == 2) {
            *flags &= ~kSCNetworkReachabilityFlagsIsWWAN;
        }
    }
    return ok;
}

static CFArrayRef (*orig_CNCopySupportedInterfaces)(void);
static CFArrayRef hook_CNCopySupportedInterfaces(void) {
    if (gNetworkMode == 1) return NULL;
    return orig_CNCopySupportedInterfaces();
}

static CFDictionaryRef (*orig_CNCopyCurrentNetworkInfo)(CFStringRef);
static CFDictionaryRef hook_CNCopyCurrentNetworkInfo(CFStringRef interfaceName) {
    if (gNetworkMode == 1) return NULL;
    return orig_CNCopyCurrentNetworkInfo(interfaceName);
}

// Network.framework (NWPathMonitor): interface_type 1 = wifi, 2 = cellular
static bool (*orig_nw_path_uses_interface_type)(void *, int);
static bool hook_nw_path_uses_interface_type(void *path, int interface_type) {
    if (gNetworkMode == 1) {
        if (interface_type == 2) return true;
        if (interface_type == 1) return false;
    } else if (gNetworkMode == 2) {
        if (interface_type == 1) return true;
        if (interface_type == 2) return false;
    }
    return orig_nw_path_uses_interface_type ? orig_nw_path_uses_interface_type(path, interface_type) : false;
}

// ================= 4. Objective-C 层 Hook =================

%group SpoofHooks

%hook UIDevice

- (NSString *)systemVersion {
    return gOSVersion[0] ? [NSString stringWithUTF8String:gOSVersion] : %orig;
}

- (NSString *)model {
    return gDeviceModel[0] ? [NSString stringWithUTF8String:gDeviceModel] : %orig;
}

- (NSString *)localizedModel {
    return gDeviceModel[0] ? [NSString stringWithUTF8String:gDeviceModel] : %orig;
}

%end

%hook NSProcessInfo

- (NSOperatingSystemVersion)operatingSystemVersion {
    if (gParsedOSVer.majorVersion > 0) return gParsedOSVer;
    return %orig;
}

- (NSString *)operatingSystemVersionString {
    if (gOSVersion[0] && gOSBuild[0]) {
        return [NSString stringWithFormat:@"Version %s (Build %s)", gOSVersion, gOSBuild];
    }
    return %orig;
}

%end

%hook CTTelephonyNetworkInfo

- (NSDictionary<NSString *, NSString *> *)serviceCurrentRadioAccessTechnology {
    if (gNetworkMode == 1 && gRadioTech.length > 0) {
        NSDictionary *origDict = %orig;
        if (origDict.count > 0) {
            NSMutableDictionary *mut = [NSMutableDictionary dictionaryWithCapacity:origDict.count];
            for (NSString *key in origDict) {
                mut[key] = gRadioTech;
            }
            return mut;
        }
        return @{ @"0000000100000001": gRadioTech };
    }
    return %orig;
}

- (NSString *)currentRadioAccessTechnology {
    if (gNetworkMode == 1 && gRadioTech.length > 0) {
        return gRadioTech;
    }
    return %orig;
}

%end

%end

// ================= 5. 入口与白名单匹配 =================

static NSString *resolveRadioTech(NSString *code) {
    if ([code isEqualToString:@"5G"] || [code isEqualToString:@"NR"]) {
        if (@available(iOS 14.1, *)) return CTRadioAccessTechnologyNR;
    }
    if ([code isEqualToString:@"5GNSA"] || [code isEqualToString:@"NRNSA"]) {
        if (@available(iOS 14.1, *)) return CTRadioAccessTechnologyNRNSA;
    }
    if ([code isEqualToString:@"4G"] || [code isEqualToString:@"LTE"]) {
        return CTRadioAccessTechnologyLTE;
    }
    if ([code isEqualToString:@"3G"]) {
        return CTRadioAccessTechnologyWCDMA;
    }
    return nil;
}

%ctor {
    @autoreleasepool {
        NSString *bundleID = NSBundle.mainBundle.bundleIdentifier;
        if (!bundleID || [bundleID hasPrefix:@"com.apple."] || [bundleID isEqualToString:@"com.custom.appmask.app"]) {
            return;
        }

        NSString *cfgPath = jbroot(@"/var/mobile/Library/Preferences/com.custom.appmask.plist");
        NSDictionary *rootCfg = [NSDictionary dictionaryWithContentsOfFile:cfgPath];
        if (![rootCfg isKindOfClass:[NSDictionary class]]) return;

        NSDictionary *appCfg = rootCfg[bundleID];
        if (![appCfg isKindOfClass:[NSDictionary class]]) return;
        if (![appCfg[@"enabled"] boolValue]) return;

        NSString *machine = [appCfg[@"machine"] isKindOfClass:[NSString class]] ? appCfg[@"machine"] : nil;
        NSString *board   = [appCfg[@"board"] isKindOfClass:[NSString class]] ? appCfg[@"board"] : nil;
        NSString *osVer   = [appCfg[@"osVersion"] isKindOfClass:[NSString class]] ? appCfg[@"osVersion"] : nil;
        NSString *osBuild = [appCfg[@"osBuild"] isKindOfClass:[NSString class]] ? appCfg[@"osBuild"] : nil;
        NSString *darwin  = [appCfg[@"darwinRelease"] isKindOfClass:[NSString class]] ? appCfg[@"darwinRelease"] : nil;
        NSString *kVer    = [appCfg[@"kernelVersion"] isKindOfClass:[NSString class]] ? appCfg[@"kernelVersion"] : nil;
        NSString *model   = [appCfg[@"deviceModel"] isKindOfClass:[NSString class]] ? appCfg[@"deviceModel"] : nil;

        if (machine.length) strlcpy(gMachine, machine.UTF8String, sizeof(gMachine));
        if (board.length)   strlcpy(gBoard, board.UTF8String, sizeof(gBoard));
        if (osVer.length)   strlcpy(gOSVersion, osVer.UTF8String, sizeof(gOSVersion));
        if (osBuild.length) strlcpy(gOSBuild, osBuild.UTF8String, sizeof(gOSBuild));
        if (darwin.length)  strlcpy(gDarwinRel, darwin.UTF8String, sizeof(gDarwinRel));
        if (kVer.length)    strlcpy(gKernelVer, kVer.UTF8String, sizeof(gKernelVer));
        if (model.length)   strlcpy(gDeviceModel, model.UTF8String, sizeof(gDeviceModel));

        if (osVer.length) {
            NSArray<NSString *> *parts = [osVer componentsSeparatedByString:@"."];
            gParsedOSVer.majorVersion = parts.count > 0 ? parts[0].integerValue : 0;
            gParsedOSVer.minorVersion = parts.count > 1 ? parts[1].integerValue : 0;
            gParsedOSVer.patchVersion = parts.count > 2 ? parts[2].integerValue : 0;
        }

        NSString *netMode = [appCfg[@"networkMode"] isKindOfClass:[NSString class]] ? appCfg[@"networkMode"] : @"default";
        if ([netMode isEqualToString:@"cellular"]) {
            gNetworkMode = 1;
            NSString *radio = [appCfg[@"radioTech"] isKindOfClass:[NSString class]] ? appCfg[@"radioTech"] : @"5G";
            gRadioTech = resolveRadioTech(radio);
        } else if ([netMode isEqualToString:@"wifi"]) {
            gNetworkMode = 2;
        }

        MSHookFunction((void *)sysctlbyname, (void *)hook_sysctlbyname, (void **)&orig_sysctlbyname);
        MSHookFunction((void *)sysctl, (void *)hook_sysctl, (void **)&orig_sysctl);
        MSHookFunction((void *)uname, (void *)hook_uname, (void **)&orig_uname);

        if (gNetworkMode != 0) {
            MSHookFunction((void *)SCNetworkReachabilityGetFlags, (void *)hook_SCNetworkReachabilityGetFlags, (void **)&orig_SCNetworkReachabilityGetFlags);
            MSHookFunction((void *)CNCopySupportedInterfaces, (void *)hook_CNCopySupportedInterfaces, (void **)&orig_CNCopySupportedInterfaces);
            MSHookFunction((void *)CNCopyCurrentNetworkInfo, (void *)hook_CNCopyCurrentNetworkInfo, (void **)&orig_CNCopyCurrentNetworkInfo);

            void *nwSym = dlsym(RTLD_DEFAULT, "nw_path_uses_interface_type");
            if (nwSym) {
                MSHookFunction(nwSym, (void *)hook_nw_path_uses_interface_type, (void **)&orig_nw_path_uses_interface_type);
            }
        }

        %init(SpoofHooks);
    }
}
