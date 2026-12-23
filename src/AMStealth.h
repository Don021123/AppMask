#ifndef AM_STEALTH_H
#define AM_STEALTH_H

#define AM_HIDDEN __attribute__((visibility("hidden")))

// C 符号去特征重命名
#define AMHooksInstall           _clm_metrics_install
#define AMHooksApplyConfig       _clm_metrics_apply
#define AMHooksRealDeviceSummary _clm_metrics_summary
#define am_rebind_symbols        _clm_metrics_bind
#define am_self_image_base       _clm_metrics_base

#ifdef __OBJC__
// Objective-C 类名去特征重命名（消除 objc_copyClassList 中的 AM* 特征）
#define AMConfig                 CLMMetricStore
#define AMSettingsViewController CLMMetricPanelController
#define AMGestureManager         CLMMetricInputObserver

// 沙盒配置存储路径（相对 Library/Application Support，无 AppMask 字样）
#define AM_STORAGE_DIR_NAME      @"CoreLayoutMetrics"
#define AM_STORAGE_FILE_NAME     @"metrics.plist"
#endif

#endif /* AM_STEALTH_H */
