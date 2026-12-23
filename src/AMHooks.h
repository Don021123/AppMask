#import <Foundation/Foundation.h>
#import "AMStealth.h"

NS_ASSUME_NONNULL_BEGIN

AM_HIDDEN void AMHooksInstall(void);
AM_HIDDEN void AMHooksApplyConfig(NSDictionary<NSString *, id> *config);
AM_HIDDEN NSString *AMHooksRealDeviceSummary(void);

NS_ASSUME_NONNULL_END
