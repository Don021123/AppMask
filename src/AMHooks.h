#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

void AMHooksInstall(void);
void AMHooksApplyConfig(NSDictionary<NSString *, id> *config);
NSString *AMHooksRealDeviceSummary(void);

NS_ASSUME_NONNULL_END
