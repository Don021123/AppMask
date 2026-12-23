#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import "AMConfig.h"
#import "AMHooks.h"
#import "AMSettingsViewController.h"

static const void *kAMGestureAttachedKey = &kAMGestureAttachedKey;

@interface AMGestureManager : NSObject <UIGestureRecognizerDelegate>
+ (instancetype)shared;
- (void)attachGestureToWindow:(UIWindow *)window;
- (void)attachGestureToAllWindows;
- (void)presentSettingsIfNeeded;
@end

@implementation AMGestureManager

+ (instancetype)shared {
    static AMGestureManager *inst = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        inst = [[AMGestureManager alloc] init];
    });
    return inst;
}

- (void)attachGestureToWindow:(UIWindow *)window {
    if (!window || ![window isKindOfClass:[UIWindow class]]) return;
    if (objc_getAssociatedObject(window, kAMGestureAttachedKey)) return;

    // 跳过键盘或输入法私有窗口，避免干扰打字
    NSString *clsName = NSStringFromClass([window class]);
    if ([clsName containsString:@"Keyboard"] || [clsName containsString:@"TextEffects"]) {
        return;
    }

    UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(handleTriggerGesture:)];
    tap.numberOfTouchesRequired = 3;
    tap.numberOfTapsRequired = 2;
    tap.cancelsTouchesInView = NO;
    tap.delaysTouchesBegan = NO;
    tap.delaysTouchesEnded = NO;
    tap.delegate = self;

    [window addGestureRecognizer:tap];
    objc_setAssociatedObject(window, kAMGestureAttachedKey, tap, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

- (void)attachGestureToAllWindows {
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [self attachGestureToAllWindows];
        });
        return;
    }

    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if ([scene isKindOfClass:[UIWindowScene class]]) {
            UIWindowScene *ws = (UIWindowScene *)scene;
            for (UIWindow *win in ws.windows) {
                [self attachGestureToWindow:win];
            }
        }
    }
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer
shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)otherGestureRecognizer {
    return YES;
}

- (void)handleTriggerGesture:(UITapGestureRecognizer *)sender {
    if (sender.state == UIGestureRecognizerStateRecognized) {
        [self presentSettingsIfNeeded];
    }
}

- (UIWindow *)findActiveKeyWindow {
    UIWindow *fallback = nil;
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:[UIWindowScene class]]) continue;
        UIWindowScene *ws = (UIWindowScene *)scene;
        for (UIWindow *win in ws.windows) {
            if (win.hidden || win.alpha <= 0.01) continue;
            if (win.isKeyWindow && ws.activationState == UISceneActivationStateForegroundActive) {
                return win;
            }
            if (!fallback && win.rootViewController) {
                fallback = win;
            }
        }
    }
    return fallback;
}

- (UIViewController *)topMostControllerFrom:(UIViewController *)root {
    UIViewController *cur = root;
    while (cur.presentedViewController && !cur.presentedViewController.isBeingDismissed) {
        cur = cur.presentedViewController;
    }
    return cur;
}

- (void)presentSettingsIfNeeded {
    dispatch_async(dispatch_get_main_queue(), ^{
        UIWindow *win = [self findActiveKeyWindow];
        if (!win || !win.rootViewController) return;

        UIViewController *top = [self topMostControllerFrom:win.rootViewController];
        if ([top isKindOfClass:[UINavigationController class]]) {
            UIViewController *vis = ((UINavigationController *)top).visibleViewController;
            if ([vis isKindOfClass:[AMSettingsViewController class]]) {
                return; // 已打开，避免重复弹出
            }
        } else if ([top isKindOfClass:[AMSettingsViewController class]]) {
            return;
        }

        AMSettingsViewController *vc = [[AMSettingsViewController alloc] init];
        UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:vc];
        nav.modalPresentationStyle = UIModalPresentationPageSheet;
        [top presentViewController:nav animated:YES completion:nil];
    });
}

@end

// Swizzle UIWindow 来保证新创建的窗口也能挂载手势
typedef void (*WinVoidIMP)(id, SEL);
static WinVoidIMP orig_UIWindow_makeKeyAndVisible = NULL;
static WinVoidIMP orig_UIWindow_becomeKeyWindow = NULL;

static void hook_UIWindow_makeKeyAndVisible(id self, SEL _cmd) {
    if (orig_UIWindow_makeKeyAndVisible) orig_UIWindow_makeKeyAndVisible(self, _cmd);
    [[AMGestureManager shared] attachGestureToWindow:(UIWindow *)self];
}

static void hook_UIWindow_becomeKeyWindow(id self, SEL _cmd) {
    if (orig_UIWindow_becomeKeyWindow) orig_UIWindow_becomeKeyWindow(self, _cmd);
    [[AMGestureManager shared] attachGestureToWindow:(UIWindow *)self];
}

static void swizzleWindowMethod(SEL sel, IMP newImp, IMP *outOrig) {
    Method m = class_getInstanceMethod([UIWindow class], sel);
    if (!m) return;
    if (outOrig) *outOrig = method_getImplementation(m);
    if (!class_addMethod([UIWindow class], sel, newImp, method_getTypeEncoding(m))) {
        method_setImplementation(m, newImp);
    }
}

__attribute__((constructor))
static void AMJailedEntry(void) {
    @autoreleasepool {
        // 1. 最早时机读取沙盒配置并安装所有 C / OC 层伪装 Hook
        NSDictionary *cfg = [[AMConfig shared] loadConfig];
        AMHooksApplyConfig(cfg);
        AMHooksInstall();

        // 2. 注册全局手势挂载（三指双击呼出设置面板）
        swizzleWindowMethod(@selector(makeKeyAndVisible),
                            (IMP)hook_UIWindow_makeKeyAndVisible,
                            (IMP *)&orig_UIWindow_makeKeyAndVisible);
        swizzleWindowMethod(@selector(becomeKeyWindow),
                            (IMP)hook_UIWindow_becomeKeyWindow,
                            (IMP *)&orig_UIWindow_becomeKeyWindow);

        [[NSNotificationCenter defaultCenter] addObserverForName:UIApplicationDidBecomeActiveNotification
                                                          object:nil
                                                           queue:[NSOperationQueue mainQueue]
                                                      usingBlock:^(NSNotification *note) {
            [[AMGestureManager shared] attachGestureToAllWindows];
        }];
    }
}
