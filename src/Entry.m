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
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [self attachGestureToWindow:window];
        });
        return;
    }
    if (objc_getAssociatedObject(window, kAMGestureAttachedKey)) return;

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
                return;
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

__attribute__((constructor))
static void AMJailedEntry(void) {
    @autoreleasepool {
        NSDictionary *cfg = [[AMConfig shared] loadConfig];
        AMHooksApplyConfig(cfg);
        AMHooksInstall();

        NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
        NSOperationQueue *mainQ = [NSOperationQueue mainQueue];

        [nc addObserverForName:UIWindowDidBecomeKeyNotification
                        object:nil
                         queue:mainQ
                    usingBlock:^(NSNotification *note) {
            if ([note.object isKindOfClass:[UIWindow class]]) {
                [[AMGestureManager shared] attachGestureToWindow:(UIWindow *)note.object];
            }
        }];

        [nc addObserverForName:UIWindowDidBecomeVisibleNotification
                        object:nil
                         queue:mainQ
                    usingBlock:^(NSNotification *note) {
            if ([note.object isKindOfClass:[UIWindow class]]) {
                [[AMGestureManager shared] attachGestureToWindow:(UIWindow *)note.object];
            }
        }];

        [nc addObserverForName:UIApplicationDidBecomeActiveNotification
                        object:nil
                         queue:mainQ
                    usingBlock:^(NSNotification *note) {
            [[AMGestureManager shared] attachGestureToAllWindows];
        }];
    }
}
