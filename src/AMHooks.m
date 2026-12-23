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
#import <mach-o/dyld.h>

// ================= 1. 线程安全状态缓存 =================

typedef struct {
    BOOL enabled;
    char machine[64];
    char board[64];
    char deviceModel[64];
    int networkMode; // 0 = 原样, 1 = 蜂窝, 2 = Wi-Fi
} AMHookState;

static os_unfair_lock gStateLock = OS_UNFAIR_LOCK_INIT;
static os_unfair_lock gDynSymLock = OS_UNFAIR_LOCK_INIT;
static os_unfair_lock gReachLock = OS_UNFAIR_LOCK_INIT;

static AMHookState gState;
static NSString *gRadioTech = nil;
static BOOL gHooksInstalled = NO;

// Reachability 异步回调映射表（raw pointer -> raw callout，避免强引用循环）
static CFMutableDictionaryRef gReachCallbackMap = NULL;

// 真实原始函数指针
static void *(*orig_dlsym)(void *, const char *) = NULL;
static int (*orig_sysctlbyname)(const char *, void *, size_t *, void *, size_t) = NULL;
static int (*orig_sysctl)(int *, u_int, void *, size_t *, void *, size_t) = NULL;
static int (*orig_uname)(struct utsname *) = NULL;
static Boolean (*orig_SCNetworkReachabilityGetFlags)(SCNetworkReachabilityRef, SCNetworkReachabilityFlags *) = NULL;
static Boolean (*orig_SCNetworkReachabilitySetCallback)(SCNetworkReachabilityRef, SCNetworkReachabilityCallBack, SCNetworkReachabilityContext *) = NULL;
static CFArrayRef (*orig_CNCopySupportedInterfaces)(void) = NULL;
static CFDictionaryRef (*orig_CNCopyCurrentNetworkInfo)(CFStringRef) = NULL;
static bool (*orig_nw_path_uses_interface_type)(void *, int) = NULL;
static bool (*orig_nw_path_is_expensive)(void *) = NULL;
static CFTypeRef (*orig_MGCopyAnswer)(CFStringRef) = NULL;
static int (*orig_nw_interface_get_type)(void *) = NULL;
static CFTypeRef (*orig_MGCopyAnswerWithError)(CFStringRef, int *) = NULL;

static uint32_t (*orig_dyld_image_count)(void) = NULL;
static const struct mach_header *(*orig_dyld_get_image_header)(uint32_t) = NULL;
static intptr_t (*orig_dyld_get_image_vmaddr_slide)(uint32_t) = NULL;
static const char *(*orig_dyld_get_image_name)(uint32_t) = NULL;
static void (*orig_dyld_register_func_for_add_image)(void (*)(const struct mach_header *, intptr_t)) = NULL;

// 真实 ObjC IMP
typedef NSString *(*StrIMP)(id, SEL);
typedef NSDictionary *(*DictIMP)(id, SEL);
typedef void (*HotspotFetchIMP)(id, SEL, void (^)(id));

static StrIMP orig_UIDevice_model = NULL;
static StrIMP orig_UIDevice_localizedModel = NULL;
static StrIMP orig_UIDevice_name = NULL;
static DictIMP orig_CT_serviceRadioTech = NULL;
static StrIMP orig_CT_currentRadioTech = NULL;
static StrIMP orig_CT_dataServiceIdentifier = NULL;
static HotspotFetchIMP orig_NEHotspot_fetch = NULL;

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
    NSString *model   = [cfg[@"deviceModel"] isKindOfClass:[NSString class]] ? cfg[@"deviceModel"] : nil;

    if (machine.length) strlcpy(next.machine, machine.UTF8String, sizeof(next.machine));
    if (board.length)   strlcpy(next.board, board.UTF8String, sizeof(next.board));
    if (model.length)   strlcpy(next.deviceModel, model.UTF8String, sizeof(next.deviceModel));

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

    BOOL shouldNotifyRadio = NO;
    os_unfair_lock_lock(&gStateLock);
    BOOL netChanged = (gState.enabled != next.enabled) ||
                      (gState.networkMode != next.networkMode) ||
                      (gRadioTech != radioTech && ![gRadioTech isEqualToString:radioTech]);
    gState = next;
    gRadioTech = radioTech;
    shouldNotifyRadio = gHooksInstalled && netChanged;
    os_unfair_lock_unlock(&gStateLock);

   if (shouldNotifyRadio) {
        dispatch_async(dispatch_get_main_queue(), ^{
            NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
            if (@available(iOS 12.0, *)) {
                CTTelephonyNetworkInfo *info = [[CTTelephonyNetworkInfo alloc] init];
                NSMutableSet<NSString *> *serviceIds = [NSMutableSet set];
                if (info.dataServiceIdentifier.length) {
                    [serviceIds addObject:info.dataServiceIdentifier];
                }
                if (info.serviceCurrentRadioAccessTechnology.count > 0) {
                    [serviceIds addObjectsFromArray:info.serviceCurrentRadioAccessTechnology.allKeys];
                }
                if (serviceIds.count == 0) {
                    [serviceIds addObject:@"0000000100000001"];
                }
                for (NSString *sid in serviceIds) {
                    [nc postNotificationName:CTServiceRadioAccessTechnologyDidChangeNotification object:sid];
                }
            }
            NSString *tech = snapshotRadioTech();
            if (tech.length > 0) {
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
                [nc postNotificationName:CTRadioAccessTechnologyDidChangeNotification object:tech];
#pragma clang diagnostic pop
            }
        });
    }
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
    NSString *osVer = [UIDevice currentDevice].systemVersion ?: @"?";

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

    return [NSString stringWithFormat:@"本机真实：%@ · iOS %@ · %@", machine, osVer, netStr];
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

static inline void applyFakeReachabilityFlags(SCNetworkReachabilityFlags *flags) {
    if (!flags) return;
    AMHookState s = snapshotState();
    if (!s.enabled || s.networkMode == 0) return;

    *flags |= kSCNetworkReachabilityFlagsReachable;
    *flags &= ~kSCNetworkReachabilityFlagsConnectionRequired;
    if (s.networkMode == 1) {
        *flags |= kSCNetworkReachabilityFlagsIsWWAN;
    } else if (s.networkMode == 2) {
        *flags &= ~kSCNetworkReachabilityFlagsIsWWAN;
    }
}

static int hook_sysctlbyname(const char *name, void *oldp, size_t *oldlenp, void *newp, size_t newlen) {
    if (name) {
        AMHookState s = snapshotState();
        if (s.enabled) {
            if (s.machine[0] && (strcmp(name, "hw.machine") == 0 || strcmp(name, "hw.product") == 0)) {
                return write_sysctl_str(s.machine, oldp, oldlenp);
            }
            if (s.board[0] && (strcmp(name, "hw.model") == 0 || strcmp(name, "hw.target") == 0)) {
                return write_sysctl_str(s.board, oldp, oldlenp);
            }
        }
    }
    return orig_sysctlbyname(name, oldp, oldlenp, newp, newlen);
}

static int hook_sysctl(int *name, u_int namelen, void *oldp, size_t *oldlenp, void *newp, size_t newlen) {
    if (name && namelen >= 2 && name[0] == CTL_HW) {
        AMHookState s = snapshotState();
        if (s.enabled) {
            if (name[1] == HW_MACHINE && s.machine[0]) return write_sysctl_str(s.machine, oldp, oldlenp);
#ifdef HW_MODEL
            if (name[1] == HW_MODEL && s.board[0])     return write_sysctl_str(s.board, oldp, oldlenp);
#endif
        }
    }
    return orig_sysctl(name, namelen, oldp, oldlenp, newp, newlen);
}

static int hook_uname(struct utsname *buf) {
    int ret = orig_uname(buf);
    if (ret == 0 && buf) {
        AMHookState s = snapshotState();
        if (s.enabled && s.machine[0]) {
            strlcpy(buf->machine, s.machine, sizeof(buf->machine));
        }
    }
    return ret;
}

static CFTypeRef spoofedMGValue(CFStringRef key) {
    if (!key || CFGetTypeID(key) != CFStringGetTypeID()) return NULL;
    AMHookState s = snapshotState();
    if (!s.enabled) return NULL;

    if (s.machine[0] && CFEqual(key, CFSTR("ProductType"))) {
        return CFStringCreateWithCString(kCFAllocatorDefault, s.machine, kCFStringEncodingUTF8);
    }
    if (s.board[0] && CFEqual(key, CFSTR("HWModelStr"))) {
        return CFStringCreateWithCString(kCFAllocatorDefault, s.board, kCFStringEncodingUTF8);
    }
    if (s.deviceModel[0] && CFEqual(key, CFSTR("DeviceClass"))) {
        return CFStringCreateWithCString(kCFAllocatorDefault, s.deviceModel, kCFStringEncodingUTF8);
    }
    if (s.deviceModel[0] && CFEqual(key, CFSTR("UserAssignedDeviceName"))) {
        NSString *targetModel = [NSString stringWithUTF8String:s.deviceModel];
        if ([targetModel rangeOfString:@"iPad" options:NSCaseInsensitiveSearch].location != NSNotFound) {
            return CFStringCreateWithCString(kCFAllocatorDefault, "iPad", kCFStringEncodingUTF8);
        }
        if ([targetModel rangeOfString:@"iPhone" options:NSCaseInsensitiveSearch].location != NSNotFound) {
            return CFStringCreateWithCString(kCFAllocatorDefault, "iPhone", kCFStringEncodingUTF8);
        }
    }
    return NULL;
}

static CFTypeRef hook_MGCopyAnswer(CFStringRef key) {
    CFTypeRef spoofed = spoofedMGValue(key);
    if (spoofed) return spoofed;

    os_unfair_lock_lock(&gDynSymLock);
    CFTypeRef (*fn)(CFStringRef) = orig_MGCopyAnswer;
    os_unfair_lock_unlock(&gDynSymLock);

    return fn ? fn(key) : NULL;
}

static CFTypeRef hook_MGCopyAnswerWithError(CFStringRef key, int *outError) {
    CFTypeRef spoofed = spoofedMGValue(key);
    if (spoofed) {
        if (outError) *outError = 0;
        return spoofed;
    }

    os_unfair_lock_lock(&gDynSymLock);
    CFTypeRef (*fn)(CFStringRef, int *) = orig_MGCopyAnswerWithError;
    os_unfair_lock_unlock(&gDynSymLock);

    return fn ? fn(key, outError) : NULL;
}

static Boolean hook_SCNetworkReachabilityGetFlags(SCNetworkReachabilityRef target, SCNetworkReachabilityFlags *flags) {
    Boolean ok = orig_SCNetworkReachabilityGetFlags(target, flags);
    if (ok && flags) {
        applyFakeReachabilityFlags(flags);
    }
    return ok;
}

static void am_reachability_trampoline(SCNetworkReachabilityRef target, SCNetworkReachabilityFlags flags, void *info) {
    SCNetworkReachabilityCallBack origCallout = NULL;
    os_unfair_lock_lock(&gReachLock);
    if (gReachCallbackMap) {
        origCallout = (SCNetworkReachabilityCallBack)CFDictionaryGetValue(gReachCallbackMap, target);
    }
    os_unfair_lock_unlock(&gReachLock);

    applyFakeReachabilityFlags(&flags);
    if (origCallout) {
        origCallout(target, flags, info);
    }
}

static Boolean hook_SCNetworkReachabilitySetCallback(SCNetworkReachabilityRef target,
                                                     SCNetworkReachabilityCallBack callout,
                                                     SCNetworkReachabilityContext *context) {
    if (!target) {
        return orig_SCNetworkReachabilitySetCallback(target, callout, context);
    }

    SCNetworkReachabilityCallBack prevCallout = NULL;
    os_unfair_lock_lock(&gReachLock);
    if (!gReachCallbackMap) {
        gReachCallbackMap = CFDictionaryCreateMutable(kCFAllocatorDefault, 0, NULL, NULL);
    }
    if (gReachCallbackMap) {
        prevCallout = (SCNetworkReachabilityCallBack)CFDictionaryGetValue(gReachCallbackMap, target);
        if (callout) {
            CFDictionarySetValue(gReachCallbackMap, target, (const void *)callout);
        } else {
            CFDictionaryRemoveValue(gReachCallbackMap, target);
        }
    }
    os_unfair_lock_unlock(&gReachLock);

    SCNetworkReachabilityCallBack forward = callout ? am_reachability_trampoline : NULL;
    Boolean ok = orig_SCNetworkReachabilitySetCallback(target, forward, context);
    if (!ok) {
        os_unfair_lock_lock(&gReachLock);
        if (gReachCallbackMap) {
            if (prevCallout) {
                CFDictionarySetValue(gReachCallbackMap, target, (const void *)prevCallout);
            } else {
                CFDictionaryRemoveValue(gReachCallbackMap, target);
            }
        }
        os_unfair_lock_unlock(&gReachLock);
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

    os_unfair_lock_lock(&gDynSymLock);
    bool (*fn)(void *, int) = orig_nw_path_uses_interface_type;
    os_unfair_lock_unlock(&gDynSymLock);

    return fn ? fn(path, interface_type) : false;
}

static bool hook_nw_path_is_expensive(void *path) {
    AMHookState s = snapshotState();
    if (s.enabled) {
        if (s.networkMode == 1) return true;
        if (s.networkMode == 2) return false;
    }

    os_unfair_lock_lock(&gDynSymLock);
    bool (*fn)(void *) = orig_nw_path_is_expensive;
    os_unfair_lock_unlock(&gDynSymLock);

    return fn ? fn(path) : false;
}

static int hook_nw_interface_get_type(void *interface) {
    os_unfair_lock_lock(&gDynSymLock);
    int (*fn)(void *) = orig_nw_interface_get_type;
    os_unfair_lock_unlock(&gDynSymLock);

    int realType = fn ? fn(interface) : 0;
    AMHookState s = snapshotState();
    if (s.enabled) {
        if (s.networkMode == 1 && realType == 1) return 2; // Wi-Fi -> Cellular
        if (s.networkMode == 2 && realType == 2) return 1; // Cellular -> Wi-Fi
    }
    return realType;
}

static uint32_t find_self_dyld_index(uint32_t realCount) {
    const void *selfBase = am_self_image_base();
    if (!selfBase || !orig_dyld_get_image_header) return UINT32_MAX;
    for (uint32_t i = 0; i < realCount; i++) {
        if ((const void *)orig_dyld_get_image_header(i) == selfBase) {
            return i;
        }
    }
    return UINT32_MAX;
}

static uint32_t hook_dyld_image_count(void) {
    uint32_t realCount = orig_dyld_image_count();
    if (realCount > 0 && find_self_dyld_index(realCount) != UINT32_MAX) {
        return realCount - 1;
    }
    return realCount;
}

static const struct mach_header *hook_dyld_get_image_header(uint32_t idx) {
    uint32_t realCount = orig_dyld_image_count();
    uint32_t selfIdx = find_self_dyld_index(realCount);
    if (selfIdx != UINT32_MAX && idx >= selfIdx) {
        if (idx >= realCount - 1) return NULL;
        idx += 1;
    }
    return orig_dyld_get_image_header(idx);
}

static intptr_t hook_dyld_get_image_vmaddr_slide(uint32_t idx) {
    uint32_t realCount = orig_dyld_image_count();
    uint32_t selfIdx = find_self_dyld_index(realCount);
    if (selfIdx != UINT32_MAX && idx >= selfIdx) {
        if (idx >= realCount - 1) return 0;
        idx += 1;
    }
    return orig_dyld_get_image_vmaddr_slide(idx);
}

static const char *hook_dyld_get_image_name(uint32_t idx) {
    uint32_t realCount = orig_dyld_image_count();
    uint32_t selfIdx = find_self_dyld_index(realCount);
    if (selfIdx != UINT32_MAX && idx >= selfIdx) {
        if (idx >= realCount - 1) return NULL;
        idx += 1;
    }
    return orig_dyld_get_image_name(idx);
}

typedef void (*am_dyld_add_cb_t)(const struct mach_header *, intptr_t);
#define AM_DYLD_MAX_CBS 16
static os_unfair_lock gDyldCbLock = OS_UNFAIR_LOCK_INIT;
static am_dyld_add_cb_t gDyldCbs[AM_DYLD_MAX_CBS];
static uint32_t gDyldCbCount = 0;

#define AM_DEF_DYLD_TRAMPOLINE(N) \
    static void am_dyld_trampoline_##N(const struct mach_header *mh, intptr_t slide) { \
        if ((const void *)mh == am_self_image_base()) return; \
        os_unfair_lock_lock(&gDyldCbLock); \
        am_dyld_add_cb_t cb = gDyldCbs[N]; \
        os_unfair_lock_unlock(&gDyldCbLock); \
        if (cb) cb(mh, slide); \
    }

AM_DEF_DYLD_TRAMPOLINE(0)  AM_DEF_DYLD_TRAMPOLINE(1)  AM_DEF_DYLD_TRAMPOLINE(2)  AM_DEF_DYLD_TRAMPOLINE(3)
AM_DEF_DYLD_TRAMPOLINE(4)  AM_DEF_DYLD_TRAMPOLINE(5)  AM_DEF_DYLD_TRAMPOLINE(6)  AM_DEF_DYLD_TRAMPOLINE(7)
AM_DEF_DYLD_TRAMPOLINE(8)  AM_DEF_DYLD_TRAMPOLINE(9)  AM_DEF_DYLD_TRAMPOLINE(10) AM_DEF_DYLD_TRAMPOLINE(11)
AM_DEF_DYLD_TRAMPOLINE(12) AM_DEF_DYLD_TRAMPOLINE(13) AM_DEF_DYLD_TRAMPOLINE(14) AM_DEF_DYLD_TRAMPOLINE(15)

static am_dyld_add_cb_t const kDyldTrampolines[AM_DYLD_MAX_CBS] = {
    am_dyld_trampoline_0,  am_dyld_trampoline_1,  am_dyld_trampoline_2,  am_dyld_trampoline_3,
    am_dyld_trampoline_4,  am_dyld_trampoline_5,  am_dyld_trampoline_6,  am_dyld_trampoline_7,
    am_dyld_trampoline_8,  am_dyld_trampoline_9,  am_dyld_trampoline_10, am_dyld_trampoline_11,
    am_dyld_trampoline_12, am_dyld_trampoline_13, am_dyld_trampoline_14, am_dyld_trampoline_15,
};

static void hook_dyld_register_func_for_add_image(void (*func)(const struct mach_header *, intptr_t)) {
    if (!func) return;
    am_dyld_add_cb_t trampoline = NULL;

    os_unfair_lock_lock(&gDyldCbLock);
    if (gDyldCbCount < AM_DYLD_MAX_CBS) {
        uint32_t slot = gDyldCbCount++;
        gDyldCbs[slot] = func;
        trampoline = kDyldTrampolines[slot];
    }
    os_unfair_lock_unlock(&gDyldCbLock);

    // 必须在解锁后再调用原函数，因为 dyld 会同步回调已有镜像
    orig_dyld_register_func_for_add_image(trampoline ?: func);
}

static void *hook_dlsym(void *handle, const char *symbol) {
    if (!symbol || handle == RTLD_NEXT) {
    if (strcmp(symbol, "_dyld_image_count") == 0)                   return (void *)hook_dyld_image_count;
    if (strcmp(symbol, "_dyld_get_image_header") == 0)              return (void *)hook_dyld_get_image_header;
    if (strcmp(symbol, "_dyld_get_image_vmaddr_slide") == 0)        return (void *)hook_dyld_get_image_vmaddr_slide;
    if (strcmp(symbol, "_dyld_get_image_name") == 0)                return (void *)hook_dyld_get_image_name;
    if (strcmp(symbol, "_dyld_register_func_for_add_image") == 0)   return (void *)hook_dyld_register_func_for_add_image;

    if (strcmp(symbol, "nw_interface_get_type") == 0) {
        void *realSym = orig_dlsym(handle, symbol);
        if (!realSym) return NULL;
        os_unfair_lock_lock(&gDynSymLock);
        if (!orig_nw_interface_get_type) {
            orig_nw_interface_get_type = (int (*)(void *))realSym;
        }
        os_unfair_lock_unlock(&gDynSymLock);
        return (void *)hook_nw_interface_get_type;
    }

    if (strcmp(symbol, "MGCopyAnswerWithError") == 0) {
        void *realSym = orig_dlsym(handle, symbol);
        if (!realSym) return NULL;
        os_unfair_lock_lock(&gDynSymLock);
        if (!orig_MGCopyAnswerWithError) {
            orig_MGCopyAnswerWithError = (CFTypeRef (*)(CFStringRef, int *))realSym;
        }
        os_unfair_lock_unlock(&gDynSymLock);
        return (void *)hook_MGCopyAnswerWithError;
    }
        return orig_dlsym(handle, symbol);
    }

    if (strcmp(symbol, "sysctlbyname") == 0)                   return (void *)hook_sysctlbyname;
    if (strcmp(symbol, "sysctl") == 0)                         return (void *)hook_sysctl;
    if (strcmp(symbol, "uname") == 0)                          return (void *)hook_uname;
    if (strcmp(symbol, "SCNetworkReachabilityGetFlags") == 0)  return (void *)hook_SCNetworkReachabilityGetFlags;
    if (strcmp(symbol, "SCNetworkReachabilitySetCallback") == 0) return (void *)hook_SCNetworkReachabilitySetCallback;
    if (strcmp(symbol, "CNCopySupportedInterfaces") == 0)      return (void *)hook_CNCopySupportedInterfaces;
    if (strcmp(symbol, "CNCopyCurrentNetworkInfo") == 0)       return (void *)hook_CNCopyCurrentNetworkInfo;

    if (strcmp(symbol, "nw_path_uses_interface_type") == 0) {
        void *realSym = orig_dlsym(handle, symbol);
        if (!realSym) return NULL;
        os_unfair_lock_lock(&gDynSymLock);
        if (!orig_nw_path_uses_interface_type) {
            orig_nw_path_uses_interface_type = (bool (*)(void *, int))realSym;
        }
        os_unfair_lock_unlock(&gDynSymLock);
        return (void *)hook_nw_path_uses_interface_type;
    }

    if (strcmp(symbol, "nw_path_is_expensive") == 0) {
        void *realSym = orig_dlsym(handle, symbol);
        if (!realSym) return NULL;
        os_unfair_lock_lock(&gDynSymLock);
        if (!orig_nw_path_is_expensive) {
            orig_nw_path_is_expensive = (bool (*)(void *))realSym;
        }
        os_unfair_lock_unlock(&gDynSymLock);
        return (void *)hook_nw_path_is_expensive;
    }

    if (strcmp(symbol, "MGCopyAnswer") == 0) {
        void *realSym = orig_dlsym(handle, symbol);
        if (!realSym) return NULL;
        os_unfair_lock_lock(&gDynSymLock);
        if (!orig_MGCopyAnswer) {
            orig_MGCopyAnswer = (CFTypeRef (*)(CFStringRef))realSym;
        }
        os_unfair_lock_unlock(&gDynSymLock);
        return (void *)hook_MGCopyAnswer;
    }

    return orig_dlsym(handle, symbol);
}

// ================= 4. Objective-C 层 Hook 实现 =================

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

static NSString *hook_UIDevice_name(id self, SEL _cmd) {
    NSString *realName = orig_UIDevice_name ? orig_UIDevice_name(self, _cmd) : nil;
    AMHookState s = snapshotState();
    if (s.enabled && s.deviceModel[0]) {
        NSString *targetModel = [NSString stringWithUTF8String:s.deviceModel];
        if ([targetModel rangeOfString:@"iPad" options:NSCaseInsensitiveSearch].location != NSNotFound) {
            if (!realName.length || [realName rangeOfString:@"iPhone" options:NSCaseInsensitiveSearch].location != NSNotFound) {
                return @"iPad";
            }
        } else if ([targetModel rangeOfString:@"iPhone" options:NSCaseInsensitiveSearch].location != NSNotFound) {
            if (!realName.length || [realName rangeOfString:@"iPad" options:NSCaseInsensitiveSearch].location != NSNotFound) {
                return @"iPhone";
            }
        }
    }
    return realName;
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

static NSString *hook_CT_dataServiceIdentifier(id self, SEL _cmd) {
    NSString *realId = orig_CT_dataServiceIdentifier ? orig_CT_dataServiceIdentifier(self, _cmd) : nil;
    AMHookState s = snapshotState();
    NSString *tech = snapshotRadioTech();
    if (s.enabled && s.networkMode == 1 && tech.length > 0 && realId.length == 0) {
        return @"0000000100000001";
    }
    return realId;
}

static void hook_NEHotspot_fetch(id self, SEL _cmd, void (^completionHandler)(id)) {
    AMHookState s = snapshotState();
    if (s.enabled && s.networkMode == 1) {
        if (completionHandler) {
            completionHandler(nil);
        }
        return;
    }
    if (orig_NEHotspot_fetch) {
        orig_NEHotspot_fetch(self, _cmd, completionHandler);
    } else if (completionHandler) {
        completionHandler(nil);
    }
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

static void swizzleClassMethod(Class cls, SEL sel, IMP newImp, IMP *outOrigImp) {
    if (!cls) return;
    Class metaCls = object_getClass((id)cls);
    if (!metaCls) return;
    Method m = class_getInstanceMethod(metaCls, sel);
    if (!m) return;
    if (outOrigImp) *outOrigImp = method_getImplementation(m);
    if (!class_addMethod(metaCls, sel, newImp, method_getTypeEncoding(m))) {
        method_setImplementation(m, newImp);
    }
}

// ================= 5. 统一安装入口 =================

void AMHooksInstall(void) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        orig_dlsym = dlsym;
        orig_sysctlbyname = sysctlbyname;
        orig_sysctl = sysctl;
        orig_uname = uname;
        orig_SCNetworkReachabilityGetFlags = SCNetworkReachabilityGetFlags;
        orig_SCNetworkReachabilitySetCallback = SCNetworkReachabilitySetCallback;
        orig_CNCopySupportedInterfaces = CNCopySupportedInterfaces;
        orig_CNCopyCurrentNetworkInfo = CNCopyCurrentNetworkInfo;
        orig_dyld_image_count = _dyld_image_count;
        orig_dyld_get_image_header = _dyld_get_image_header;
        orig_dyld_get_image_vmaddr_slide = _dyld_get_image_vmaddr_slide;
        orig_dyld_get_image_name = _dyld_get_image_name;
        orig_dyld_register_func_for_add_image = _dyld_register_func_for_add_image;

        os_unfair_lock_lock(&gDynSymLock);
        orig_nw_path_uses_interface_type = (bool (*)(void *, int))orig_dlsym(RTLD_DEFAULT, "nw_path_uses_interface_type");
        orig_nw_path_is_expensive = (bool (*)(void *))orig_dlsym(RTLD_DEFAULT, "nw_path_is_expensive");
        orig_MGCopyAnswer = (CFTypeRef (*)(CFStringRef))orig_dlsym(RTLD_DEFAULT, "MGCopyAnswer");
        os_unfair_lock_unlock(&gDynSymLock);
        orig_nw_interface_get_type = (int (*)(void *))orig_dlsym(RTLD_DEFAULT, "nw_interface_get_type");
        orig_MGCopyAnswerWithError = (CFTypeRef (*)(CFStringRef, int *))orig_dlsym(RTLD_DEFAULT, "MGCopyAnswerWithError");

        struct am_rebinding rebs[] = {
            { "dlsym", (void *)hook_dlsym, NULL },
            { "sysctlbyname", (void *)hook_sysctlbyname, NULL },
            { "MGCopyAnswerWithError", (void *)hook_MGCopyAnswerWithError, NULL },
            { "nw_interface_get_type", (void *)hook_nw_interface_get_type, NULL },
            { "_dyld_image_count", (void *)hook_dyld_image_count, NULL },
            { "_dyld_get_image_header", (void *)hook_dyld_get_image_header, NULL },
            { "_dyld_get_image_vmaddr_slide", (void *)hook_dyld_get_image_vmaddr_slide, NULL },
            { "_dyld_get_image_name", (void *)hook_dyld_get_image_name, NULL },
            { "_dyld_register_func_for_add_image", (void *)hook_dyld_register_func_for_add_image, NULL },
            { "sysctl", (void *)hook_sysctl, NULL },
            { "uname", (void *)hook_uname, NULL },
            { "MGCopyAnswer", (void *)hook_MGCopyAnswer, NULL },
            { "SCNetworkReachabilityGetFlags", (void *)hook_SCNetworkReachabilityGetFlags, NULL },
            { "SCNetworkReachabilitySetCallback", (void *)hook_SCNetworkReachabilitySetCallback, NULL },
            { "CNCopySupportedInterfaces", (void *)hook_CNCopySupportedInterfaces, NULL },
            { "CNCopyCurrentNetworkInfo", (void *)hook_CNCopyCurrentNetworkInfo, NULL },
            { "nw_path_uses_interface_type", (void *)hook_nw_path_uses_interface_type, NULL },
            { "nw_path_is_expensive", (void *)hook_nw_path_is_expensive, NULL },
        };
        am_rebind_symbols(rebs, sizeof(rebs) / sizeof(rebs[0]));

        swizzleInstanceMethod([UIDevice class], @selector(model),
                              (IMP)hook_UIDevice_model, (IMP *)&orig_UIDevice_model);
        swizzleInstanceMethod([UIDevice class], @selector(localizedModel),
                              (IMP)hook_UIDevice_localizedModel, (IMP *)&orig_UIDevice_localizedModel);
        swizzleInstanceMethod([UIDevice class], @selector(name),
                              (IMP)hook_UIDevice_name, (IMP *)&orig_UIDevice_name);

        swizzleInstanceMethod([CTTelephonyNetworkInfo class], @selector(serviceCurrentRadioAccessTechnology),
                              (IMP)hook_CT_serviceRadioTech, (IMP *)&orig_CT_serviceRadioTech);
        swizzleInstanceMethod([CTTelephonyNetworkInfo class], @selector(currentRadioAccessTechnology),
                              (IMP)hook_CT_currentRadioTech, (IMP *)&orig_CT_currentRadioTech);
        swizzleInstanceMethod([CTTelephonyNetworkInfo class], @selector(dataServiceIdentifier),
                              (IMP)hook_CT_dataServiceIdentifier, (IMP *)&orig_CT_dataServiceIdentifier);

        Class hotspotCls = NSClassFromString(@"NEHotspotNetwork");
        if (hotspotCls) {
            swizzleClassMethod(hotspotCls, NSSelectorFromString(@"fetchCurrentWithCompletionHandler:"),
                               (IMP)hook_NEHotspot_fetch, (IMP *)&orig_NEHotspot_fetch);
        }

        os_unfair_lock_lock(&gStateLock);
        gHooksInstalled = YES;
        os_unfair_lock_unlock(&gStateLock);
    });
}
