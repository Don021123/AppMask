#import "AMHooks.h"
#import "fishhook_safe.h"

#import <UIKit/UIKit.h>
#import <CoreTelephony/CTTelephonyNetworkInfo.h>
#import <SystemConfiguration/SystemConfiguration.h>
#import <SystemConfiguration/CaptiveNetwork.h>
#import <objc/runtime.h>
#import <os/lock.h>
#import <sys/sysctl.h>
#import <sys/utsname.h>
#import <netinet/in.h>
#import <dlfcn.h>
#import <errno.h>
#import <string.h>

// ================= 1. 线程安全状态缓存 =================

typedef struct {
    BOOL enabled;
    char machine[64];
    char board[64];
    char osVersion[32];
    char osBuild[32];
    char darwinRel[32];
    char kernelVer[256];
    char deviceModel[64];
    int networkMode; // 0 = 原样, 1 = 蜂窝, 2 = Wi-Fi
    NSOperatingSystemVersion parsedOSVer;
} AMHookState;

static os_unfair_lock gStateLock = OS_UNFAIR_LOCK_INIT;
static AMHookState gState;
static NSString *gRadioTech = nil;

// 真实原始函数指针（在 fishhook 之前直接绑定，杜绝递归）
static int (*orig_sysctlbyname)(const char *, void *, size_t *, void *, size_t) = NULL;
static int (*orig_sysctl)(int *, u_int, void *, size_t *, void *, size_t) = NULL;
static int (*orig_uname)(struct utsname *) = NULL;
static Boolean (*orig_SCNetworkReachabilityGetFlags)(SCNetworkReachabilityRef, SCNetworkReachabilityFlags *) = NULL;
static CFArrayRef (*orig_CNCopySupportedInterfaces)(void) = NULL;
static CFDictionaryRef (*orig_CNCopyCurrentNetworkInfo)(CFStringRef) = NULL;
static bool (*orig_nw_path_uses_interface_type)(void *, int) = NULL;

// 真实 ObjC IMP
typedef NSString *(*StrIMP)(id, SEL);
typedef NSDictionary *(*DictIMP)(id, SEL);
typedef NSOperatingSystemVersion (*OSVerIMP)(id, SEL);

static StrIMP orig_UIDevice_systemVersion = NULL;
static StrIMP orig_UIDevice_model = NULL;
static StrIMP orig_UIDevice_localizedModel = NULL;
static OSVerIMP orig_NSProcessInfo_osVersion = NULL;
static StrIMP orig_NSProcessInfo_osVersionString = NULL;
static DictIMP orig_CT_serviceRadioTech = NULL;
static StrIMP orig_CT_currentRadioTech = NULL;

static inline AMHookState snapshotState(void) {
    AMHookState copy;
    os_unfair_lock_lock(&gStateLock);
    copy = gState;
    os_unfair_lock_unlock(&gStateLock);
    return copy;
}

static inline NSString *snapshotRadioTech(void) {
    os_unfair_lock_lock(&gStateLock);
    NSString *tech = gRadioTech;
    os_unfair_lock_unlock(&gStateLock);
    return tech;
}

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

void AMHooksApplyConfig(NSDictionary<NSString *, id> *cfg) {
    AMHookState next;
    memset(&next, 0, sizeof(next));

    next.enabled = [cfg[@"enabled"] boolValue];

    NSString *machine = [cfg[@"machine"] isKindOfClass:[NSString class]] ? cfg[@"machine"] : nil;
    NSString *board   = [cfg[@"board"] isKindOfClass:[NSString class]] ? cfg[@"board"] : nil;
    NSString *osVer   = [cfg[@"osVersion"] isKindOfClass:[NSString class]] ? cfg[@"osVersion"] : nil;
    NSString *osBuild = [cfg[@"osBuild"] isKindOfClass:[NSString class]] ? cfg[@"osBuild"] : nil;
    NSString *darwin  = [cfg[@"darwinRelease"] isKindOfClass:[NSString class]] ? cfg[@"darwinRelease"] : nil;
    NSString *kVer    = [cfg[@"kernelVersion"] isKindOfClass:[NSString class]] ? cfg[@"kernelVersion"] : nil;
    NSString *model   = [cfg[@"deviceModel"] isKindOfClass:[NSString class]] ? cfg[@"deviceModel"] : nil;

    if (machine.length) strlcpy(next.machine, machine.UTF8String, sizeof(next.machine));
    if (board.length)   strlcpy(next.board, board.UTF8String, sizeof(next.board));
    if (osVer.length)   strlcpy(next.osVersion, osVer.UTF8String, sizeof(next.osVersion));
    if (osBuild.length) strlcpy(next.osBuild, osBuild.UTF8String, sizeof(next.osBuild));
    if (darwin.length)  strlcpy(next.darwinRel, darwin.UTF8String, sizeof(next.darwinRel));
    if (kVer.length)    strlcpy(next.kernelVer, kVer.UTF8String, sizeof(next.kernelVer));
    if (model.length)   strlcpy(next.deviceModel, model.UTF8String, sizeof(next.deviceModel));

    if (osVer.length) {
        NSArray<NSString *> *parts = [osVer componentsSeparatedByString:@"."];
        next.parsedOSVer.majorVersion = parts.count > 0 ? parts[0].integerValue : 0;
        next.parsedOSVer.minorVersion = parts.count > 1 ? parts[1].integerValue : 0;
        next.parsedOSVer.patchVersion = parts.count > 2 ? parts[2].integerValue : 0;
    }

    NSString *netMode = [cfg[@"networkMode"] isKindOfClass:[NSString class]] ? cfg[@"networkMode"] : @"default";
    NSString *radioTech = nil;
    if ([netMode isEqualToString:@"cellular"]) {
        next.networkMode = 1;
        NSString *code = [cfg[@"radioTech"] isKindOfClass:[NSString class]] ? cfg[@"radioTech"] : @"5G";
        radioTech = resolveRadioTech(code);
    } else if ([netMode isEqualToString:@"wifi"]) {
        next.networkMode = 2;
    } else {
        next.networkMode = 0;
    }

    os_unfair_lock_lock(&gStateLock);
    gState = next;
    gRadioTech = radioTech;
    os_unfair_lock_unlock(&gStateLock);
}

// ================= 2. 真实设备信息读取（绕过伪装） =================

static NSString *readRealSysctl(const char *name) {
    int (*fn)(const char *, void *, size_t *, void *, size_t) = orig_sysctlbyname ?: sysctlbyname;
    size_t size = 0;
    if (fn(name, NULL, &size, NULL, 0) != 0 || size == 0) return @"未知";
    char *buf = (char *)malloc(size);
    if (!buf) return @"未知";
    NSString *res = @"未知";
    if (fn(name, buf, &size, NULL, 0) == 0) {
        res = [NSString stringWithUTF8String:buf] ?: @"未知";
    }
    free(buf);
    return res;
}

NSString *AMHooksRealDeviceSummary(void) {
    NSString *machine = readRealSysctl("hw.machine");
    NSString *build = readRealSysctl("kern.osversion");
    NSString *osVer = orig_UIDevice_systemVersion
        ? orig_UIDevice_systemVersion([UIDevice currentDevice], @selector(systemVersion))
        : [UIDevice currentDevice].systemVersion;

    NSString *netStr = @"未知";
    struct sockaddr_in zeroAddr;
    memset(&zeroAddr, 0, sizeof(zeroAddr));
    zeroAddr.sin_len = sizeof(zeroAddr);
    zeroAddr.sin_family = AF_INET;
    SCNetworkReachabilityRef reach = SCNetworkReachabilityCreateWithAddress(kCFAllocatorDefault, (const struct sockaddr *)&zeroAddr);
    if (reach) {
        SCNetworkReachabilityFlags flags = 0;
        Boolean (*reachFn)(SCNetworkReachabilityRef, SCNetworkReachabilityFlags *) =
            orig_SCNetworkReachabilityGetFlags ?: SCNetworkReachabilityGetFlags;
        if (reachFn(reach, &flags) && (flags & kSCNetworkReachabilityFlagsReachable)) {
            netStr = (flags & kSCNetworkReachabilityFlagsIsWWAN) ? @"蜂窝网络" : @"Wi-Fi";
        } else {
            netStr = @"无网络";
        }
        CFRelease(reach);
    }

    return [NSString stringWithFormat:@"本机真实：%@ · iOS %@ (%@) · %@", machine, osVer ?: @"?", build, netStr];
}

// ================= 3. C 层 Hook 实现 =================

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

static int hook_sysctlbyname(const char *name, void *oldp, size_t *oldlenp, void *newp, size_t newlen) {
    if (name) {
        AMHookState s = snapshotState();
        if (s.enabled) {
            if (s.machine[0] && strcmp(name, "hw.machine") == 0)       return write_sysctl_str(s.machine, oldp, oldlenp);
            if (s.board[0] && strcmp(name, "hw.model") == 0)           return write_sysctl_str(s.board, oldp, oldlenp);
            if (s.osBuild[0] && strcmp(name, "kern.osversion") == 0)   return write_sysctl_str(s.osBuild, oldp, oldlenp);
            if (s.darwinRel[0] && strcmp(name, "kern.osrelease") == 0) return write_sysctl_str(s.darwinRel, oldp, oldlenp);
            if (s.kernelVer[0] && strcmp(name, "kern.version") == 0)   return write_sysctl_str(s.kernelVer, oldp, oldlenp);
        }
    }
    return orig_sysctlbyname(name, oldp, oldlenp, newp, newlen);
}

static int hook_sysctl(int *name, u_int namelen, void *oldp, size_t *oldlenp, void *newp, size_t newlen) {
    if (name && namelen >= 2) {
        AMHookState s = snapshotState();
        if (s.enabled) {
            if (name[0] == CTL_HW) {
                if (name[1] == HW_MACHINE && s.machine[0]) return write_sysctl_str(s.machine, oldp, oldlenp);
#ifdef HW_MODEL
                if (name[1] == HW_MODEL && s.board[0])     return write_sysctl_str(s.board, oldp, oldlenp);
#endif
            } else if (name[0] == CTL_KERN) {
                if (name[1] == KERN_OSRELEASE && s.darwinRel[0]) return write_sysctl_str(s.darwinRel, oldp, oldlenp);
                if (name[1] == KERN_VERSION && s.kernelVer[0])   return write_sysctl_str(s.kernelVer, oldp, oldlenp);
#ifdef KERN_OSVERSION
                if (name[1] == KERN_OSVERSION && s.osBuild[0])   return write_sysctl_str(s.osBuild, oldp, oldlenp);
#endif
            }
        }
    }
    return orig_sysctl(name, namelen, oldp, oldlenp, newp, newlen);
}

static int hook_uname(struct utsname *buf) {
    int ret = orig_uname(buf);
    if (ret == 0 && buf) {
        AMHookState s = snapshotState();
        if (s.enabled) {
            if (s.machine[0])   strlcpy(buf->machine, s.machine, sizeof(buf->machine));
            if (s.darwinRel[0]) strlcpy(buf->release, s.darwinRel, sizeof(buf->release));
            if (s.kernelVer[0]) strlcpy(buf->version, s.kernelVer, sizeof(buf->version));
        }
    }
    return ret;
}

static Boolean hook_SCNetworkReachabilityGetFlags(SCNetworkReachabilityRef target, SCNetworkReachabilityFlags *flags) {
    Boolean ok = orig_SCNetworkReachabilityGetFlags(target, flags);
    if (ok && flags) {
        AMHookState s = snapshotState();
        if (s.enabled && s.networkMode != 0) {
            *flags |= kSCNetworkReachabilityFlagsReachable;
            *flags &= ~kSCNetworkReachabilityFlagsConnectionRequired;
            if (s.networkMode == 1) {
                *flags |= kSCNetworkReachabilityFlagsIsWWAN;
            } else if (s.networkMode == 2) {
                *flags &= ~kSCNetworkReachabilityFlagsIsWWAN;
            }
        }
    }
    return ok;
}

static CFArrayRef hook_CNCopySupportedInterfaces(void) {
    AMHookState s = snapshotState();
    if (s.enabled && s.networkMode == 1) return NULL;
    return orig_CNCopySupportedInterfaces();
}

static CFDictionaryRef hook_CNCopyCurrentNetworkInfo(CFStringRef interfaceName) {
    AMHookState s = snapshotState();
    if (s.enabled && s.networkMode == 1) return NULL;
    return orig_CNCopyCurrentNetworkInfo(interfaceName);
}

static bool hook_nw_path_uses_interface_type(void *path, int interface_type) {
    AMHookState s = snapshotState();
    if (s.enabled) {
        if (s.networkMode == 1) {
            if (interface_type == 2) return true;
            if (interface_type == 1) return false;
        } else if (s.networkMode == 2) {
            if (interface_type == 1) return true;
            if (interface_type == 2) return false;
        }
    }
    return orig_nw_path_uses_interface_type ? orig_nw_path_uses_interface_type(path, interface_type) : false;
}

// ================= 4. Objective-C 层 Hook 实现 =================

static NSString *hook_UIDevice_systemVersion(id self, SEL _cmd) {
    AMHookState s = snapshotState();
    if (s.enabled && s.osVersion[0]) {
        return [NSString stringWithUTF8String:s.osVersion];
    }
    return orig_UIDevice_systemVersion(self, _cmd);
}

static NSString *hook_UIDevice_model(id self, SEL _cmd) {
    AMHookState s = snapshotState();
    if (s.enabled && s.deviceModel[0]) {
        return [NSString stringWithUTF8String:s.deviceModel];
    }
    return orig_UIDevice_model(self, _cmd);
}

static NSString *hook_UIDevice_localizedModel(id self, SEL _cmd) {
    AMHookState s = snapshotState();
    if (s.enabled && s.deviceModel[0]) {
        return [NSString stringWithUTF8String:s.deviceModel];
    }
    return orig_UIDevice_localizedModel(self, _cmd);
}

static NSOperatingSystemVersion hook_NSProcessInfo_osVersion(id self, SEL _cmd) {
    AMHookState s = snapshotState();
    if (s.enabled && s.parsedOSVer.majorVersion > 0) {
        return s.parsedOSVer;
    }
    return orig_NSProcessInfo_osVersion(self, _cmd);
}

static NSString *hook_NSProcessInfo_osVersionString(id self, SEL _cmd) {
    AMHookState s = snapshotState();
    if (s.enabled && s.osVersion[0] && s.osBuild[0]) {
        return [NSString stringWithFormat:@"Version %s (Build %s)", s.osVersion, s.osBuild];
    }
    return orig_NSProcessInfo_osVersionString(self, _cmd);
}

static NSDictionary *hook_CT_serviceRadioTech(id self, SEL _cmd) {
    AMHookState s = snapshotState();
    NSString *tech = snapshotRadioTech();
    if (s.enabled && s.networkMode == 1 && tech.length > 0) {
        NSDictionary *origDict = orig_CT_serviceRadioTech ? orig_CT_serviceRadioTech(self, _cmd) : nil;
        if (origDict.count > 0) {
            NSMutableDictionary *mut = [NSMutableDictionary dictionaryWithCapacity:origDict.count];
            for (id key in origDict) {
                mut[key] = tech;
            }
            return mut;
        }
        return @{ @"0000000100000001": tech };
    }
    return orig_CT_serviceRadioTech ? orig_CT_serviceRadioTech(self, _cmd) : nil;
}

static NSString *hook_CT_currentRadioTech(id self, SEL _cmd) {
    AMHookState s = snapshotState();
    NSString *tech = snapshotRadioTech();
    if (s.enabled && s.networkMode == 1 && tech.length > 0) {
        return tech;
    }
    return orig_CT_currentRadioTech ? orig_CT_currentRadioTech(self, _cmd) : nil;
}

static void swizzleInstanceMethod(Class cls, SEL sel, IMP newImp, IMP *outOrigImp) {
    if (!cls) return;
    Method m = class_getInstanceMethod(cls, sel);
    if (!m) return;
    if (outOrigImp) *outOrigImp = method_getImplementation(m);
    if (!class_addMethod(cls, sel, newImp, method_getTypeEncoding(m))) {
        method_setImplementation(m, newImp);
    }
}

// ================= 5. 统一安装入口 =================

void AMHooksInstall(void) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        // 1. 绑定真实原始 C 函数
        orig_sysctlbyname = sysctlbyname;
        orig_sysctl = sysctl;
        orig_uname = uname;
        orig_SCNetworkReachabilityGetFlags = SCNetworkReachabilityGetFlags;
        orig_CNCopySupportedInterfaces = CNCopySupportedInterfaces;
        orig_CNCopyCurrentNetworkInfo = CNCopyCurrentNetworkInfo;
        orig_nw_path_uses_interface_type = (bool (*)(void *, int))dlsym(RTLD_DEFAULT, "nw_path_uses_interface_type");

        // 2. 通过加固版 fishhook 替换宿主 App 及其内嵌框架的符号表
        struct am_rebinding rebs[] = {
            { "sysctlbyname", (void *)hook_sysctlbyname, NULL },
            { "sysctl", (void *)hook_sysctl, NULL },
            { "uname", (void *)hook_uname, NULL },
            { "SCNetworkReachabilityGetFlags", (void *)hook_SCNetworkReachabilityGetFlags, NULL },
            { "CNCopySupportedInterfaces", (void *)hook_CNCopySupportedInterfaces, NULL },
            { "CNCopyCurrentNetworkInfo", (void *)hook_CNCopyCurrentNetworkInfo, NULL },
            { "nw_path_uses_interface_type", (void *)hook_nw_path_uses_interface_type, NULL },
        };
        am_rebind_symbols(rebs, sizeof(rebs) / sizeof(rebs[0]));

        // 3. 原生 Runtime Swizzling 接管 Objective-C 层
        swizzleInstanceMethod([UIDevice class], @selector(systemVersion),
                              (IMP)hook_UIDevice_systemVersion, (IMP *)&orig_UIDevice_systemVersion);
        swizzleInstanceMethod([UIDevice class], @selector(model),
                              (IMP)hook_UIDevice_model, (IMP *)&orig_UIDevice_model);
        swizzleInstanceMethod([UIDevice class], @selector(localizedModel),
                              (IMP)hook_UIDevice_localizedModel, (IMP *)&orig_UIDevice_localizedModel);

        swizzleInstanceMethod([NSProcessInfo class], @selector(operatingSystemVersion),
                              (IMP)hook_NSProcessInfo_osVersion, (IMP *)&orig_NSProcessInfo_osVersion);
        swizzleInstanceMethod([NSProcessInfo class], @selector(operatingSystemVersionString),
                              (IMP)hook_NSProcessInfo_osVersionString, (IMP *)&orig_NSProcessInfo_osVersionString);

        swizzleInstanceMethod([CTTelephonyNetworkInfo class], @selector(serviceCurrentRadioAccessTechnology),
                              (IMP)hook_CT_serviceRadioTech, (IMP *)&orig_CT_serviceRadioTech);
        swizzleInstanceMethod([CTTelephonyNetworkInfo class], @selector(currentRadioAccessTechnology),
                              (IMP)hook_CT_currentRadioTech, (IMP *)&orig_CT_currentRadioTech);
    });
}
