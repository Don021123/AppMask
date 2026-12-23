#import "AppConfigViewController.h"
#import "ConfigManager.h"

typedef NS_ENUM(NSInteger, AMSection) {
    AMSectionToggle = 0,
    AMSectionPreset,
    AMSectionDevice,
    AMSectionNetwork,
    AMSectionActions,
    AMSectionCount
};

@interface AppConfigViewController () <UITextFieldDelegate>
@property (nonatomic, copy) NSString *bundleID;
@property (nonatomic, copy) NSString *appName;

@property (nonatomic, strong) UISwitch *enabledSwitch;
@property (nonatomic, strong) NSArray<NSDictionary<NSString *, NSString *> *> *fieldDefs;
@property (nonatomic, strong) NSMutableArray<UITextField *> *textFields;
@property (nonatomic, strong) UISegmentedControl *networkSegment;
@property (nonatomic, strong) UISegmentedControl *radioSegment;
@property (nonatomic, copy) NSString *selectedPresetTitle;
@end

@implementation AppConfigViewController

- (instancetype)initWithBundleID:(NSString *)bundleID displayName:(NSString *)displayName {
    self = [super initWithStyle:UITableViewStyleInsetGrouped];
    if (self) {
        _bundleID = [bundleID copy];
        _appName = [displayName copy];
    }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = self.appName.length ? self.appName : self.bundleID;
    self.navigationItem.largeTitleDisplayMode = UINavigationItemLargeTitleDisplayModeNever;
    self.tableView.keyboardDismissMode = UIScrollViewKeyboardDismissModeOnDrag;

    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"保存"
                                                                              style:UIBarButtonItemStyleDone
                                                                             target:self
                                                                             action:@selector(onSaveOnly)];

    self.fieldDefs = @[
        @{ @"key": @"deviceModel",   @"label": @"设备类型", @"placeholder": @"留空则保持原样 (如 iPhone)" },
        @{ @"key": @"machine",       @"label": @"hw.machine", @"placeholder": @"如 iPhone17,2" },
        @{ @"key": @"board",         @"label": @"hw.model", @"placeholder": @"如 D94AP" },
        @{ @"key": @"osVersion",     @"label": @"iOS 版本", @"placeholder": @"留空防闪退 (如 18.2)" },
        @{ @"key": @"osBuild",       @"label": @"Build 号", @"placeholder": @"如 22C152" },
        @{ @"key": @"darwinRelease", @"label": @"Darwin 版本", @"placeholder": @"如 24.2.0" },
        @{ @"key": @"kernelVersion", @"label": @"内核字符串", @"placeholder": @"Darwin Kernel Version ..." },
    ];

    NSDictionary *cfg = [[ConfigManager shared] configForBundleID:self.bundleID] ?: @{};

    self.enabledSwitch = [[UISwitch alloc] init];
    self.enabledSwitch.on = [cfg[@"enabled"] boolValue];

    self.textFields = [NSMutableArray arrayWithCapacity:self.fieldDefs.count];
    for (NSDictionary *def in self.fieldDefs) {
        UITextField *tf = [[UITextField alloc] initWithFrame:CGRectZero];
        tf.translatesAutoresizingMaskIntoConstraints = NO;
        tf.textAlignment = NSTextAlignmentRight;
        tf.autocorrectionType = UITextAutocorrectionTypeNo;
        tf.autocapitalizationType = UITextAutocapitalizationTypeNone;
        tf.clearButtonMode = UITextFieldViewModeWhileEditing;
        tf.returnKeyType = UIReturnKeyDone;
        tf.placeholder = def[@"placeholder"];
        tf.font = [UIFont systemFontOfSize:14];
        tf.delegate = self;
        NSString *val = cfg[def[@"key"]];
        if ([val isKindOfClass:[NSString class]]) {
            tf.text = val;
        }
        [self.textFields addObject:tf];
    }

    self.networkSegment = [[UISegmentedControl alloc] initWithItems:@[@"原样", @"蜂窝", @"Wi-Fi"]];
    NSString *netMode = cfg[@"networkMode"] ?: @"default";
    if ([netMode isEqualToString:@"cellular"]) {
        self.networkSegment.selectedSegmentIndex = 1;
    } else if ([netMode isEqualToString:@"wifi"]) {
        self.networkSegment.selectedSegmentIndex = 2;
    } else {
        self.networkSegment.selectedSegmentIndex = 0;
    }
    [self.networkSegment addTarget:self action:@selector(onNetworkSegmentChanged) forControlEvents:UIControlEventValueChanged];

    self.radioSegment = [[UISegmentedControl alloc] initWithItems:@[@"5G", @"5GNSA", @"4G", @"3G"]];
    NSString *radio = cfg[@"radioTech"] ?: @"5G";
    if ([radio isEqualToString:@"5GNSA"] || [radio isEqualToString:@"NRNSA"]) {
        self.radioSegment.selectedSegmentIndex = 1;
    } else if ([radio isEqualToString:@"4G"] || [radio isEqualToString:@"LTE"]) {
        self.radioSegment.selectedSegmentIndex = 2;
    } else if ([radio isEqualToString:@"3G"]) {
        self.radioSegment.selectedSegmentIndex = 3;
    } else {
        self.radioSegment.selectedSegmentIndex = 0;
    }
    self.radioSegment.enabled = (self.networkSegment.selectedSegmentIndex == 1);

    self.selectedPresetTitle = @"点击选择预设";
}

- (void)onNetworkSegmentChanged {
    self.radioSegment.enabled = (self.networkSegment.selectedSegmentIndex == 1);
}

- (BOOL)textFieldShouldReturn:(UITextField *)textField {
    [textField resignFirstResponder];
    return YES;
}

- (NSDictionary *)collectConfigDictionary {
    [self.view endEditing:YES];
    NSMutableDictionary *dict = [NSMutableDictionary dictionary];
    dict[@"enabled"] = @(self.enabledSwitch.isOn);

    for (NSUInteger i = 0; i < self.fieldDefs.count; i++) {
        NSString *key = self.fieldDefs[i][@"key"];
        NSString *val = [self.textFields[i].text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if (val.length > 0) {
            dict[key] = val;
        }
    }

    NSInteger netIdx = self.networkSegment.selectedSegmentIndex;
    if (netIdx == 1) {
        dict[@"networkMode"] = @"cellular";
    } else if (netIdx == 2) {
        dict[@"networkMode"] = @"wifi";
    } else {
        dict[@"networkMode"] = @"default";
    }

    NSArray *radios = @[@"5G", @"5GNSA", @"4G", @"3G"];
    NSInteger rIdx = self.radioSegment.selectedSegmentIndex;
    if (rIdx >= 0 && rIdx < (NSInteger)radios.count) {
        dict[@"radioTech"] = radios[rIdx];
    }

    return dict;
}

- (BOOL)persistConfigShowingError {
    NSDictionary *dict = [self collectConfigDictionary];
    NSError *err = nil;
    BOOL ok = [[ConfigManager shared] saveConfig:dict forBundleID:self.bundleID error:&err];
    if (!ok) {
        [self showMessage:@"保存失败" body:err.localizedDescription ?: @"无法写入配置文件"];
    }
    return ok;
}

- (void)onSaveOnly {
    if ([self persistConfigShowingError]) {
        [self showMessage:@"已保存" body:@"请彻底关闭并重新打开目标 App 以应用新配置。"];
    }
}

- (void)onSaveAndRelaunchPrompt {
    if (![self persistConfigShowingError]) return;
    BOOL terminated = [[ConfigManager shared] terminateAppWithBundleID:self.bundleID];
    if (terminated) {
        [self showMessage:@"已保存并终止进程" body:@"配置已写入，目标 App 进程已尝试结束，重新打开即可生效。"];
    } else {
        [self showMessage:@"已保存" body:@"未能自动结束目标进程，请手动上滑划掉后台再重开。"];
    }
}

- (void)onDeleteConfig {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"删除此应用配置？"
                                                                   message:@"将从配置文件中移除该 Bundle ID。"
                                                            preferredStyle:UIAlertControllerStyleActionSheet];
    [alert addAction:[UIAlertAction actionWithTitle:@"删除" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action) {
        [[ConfigManager shared] removeConfigForBundleID:self.bundleID error:nil];
        [self.navigationController popViewControllerAnimated:YES];
    }]];
    [alert addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    alert.popoverPresentationController.sourceView = self.view;
    alert.popoverPresentationController.sourceRect = CGRectMake(self.view.bounds.size.width / 2.0, self.view.bounds.size.height / 2.0, 1, 1);
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)onPickPresetAtIndexPath:(NSIndexPath *)indexPath {
    NSArray *presets = [[ConfigManager shared] devicePresets];
    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:@"选择机型与系统预设"
                                                                   message:@"提示：修改系统版本可能导致部分依赖系统新 API 的应用闪退，若仅需改机型建议选“仅改机型”预设。"
                                                            preferredStyle:UIAlertControllerStyleActionSheet];
    for (NSDictionary *preset in presets) {
        [sheet addAction:[UIAlertAction actionWithTitle:preset[@"title"]
                                                  style:UIAlertActionStyleDefault
                                                handler:^(UIAlertAction *action) {
            self.selectedPresetTitle = preset[@"title"];
            for (NSUInteger i = 0; i < self.fieldDefs.count; i++) {
                NSString *key = self.fieldDefs[i][@"key"];
                self.textFields[i].text = preset[key] ?: @"";
            }
            self.enabledSwitch.on = YES;
            [self.tableView reloadSections:[NSIndexSet indexSetWithIndex:AMSectionPreset] withRowAnimation:UITableViewRowAnimationNone];
        }]];
    }
    [sheet addAction:[UIAlertAction actionWithTitle:@"清空机型与系统字段" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action) {
        self.selectedPresetTitle = @"已清空";
        for (UITextField *tf in self.textFields) {
            tf.text = @"";
        }
        [self.tableView reloadSections:[NSIndexSet indexSetWithIndex:AMSectionPreset] withRowAnimation:UITableViewRowAnimationNone];
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];

    UITableViewCell *cell = [self.tableView cellForRowAtIndexPath:indexPath];
    sheet.popoverPresentationController.sourceView = cell ?: self.view;
    sheet.popoverPresentationController.sourceRect = cell ? cell.bounds : CGRectMake(self.view.bounds.size.width / 2.0, self.view.bounds.size.height / 2.0, 1, 1);
    [self presentViewController:sheet animated:YES completion:nil];
}

- (void)showMessage:(NSString *)title body:(NSString *)body {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:title message:body preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"确定" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

#pragma mark - UITableViewDataSource

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    return AMSectionCount;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    switch (section) {
        case AMSectionToggle:  return 1;
        case AMSectionPreset:  return 1;
        case AMSectionDevice:  return self.fieldDefs.count;
        case AMSectionNetwork: return 2;
        case AMSectionActions: return 2;
        default: return 0;
    }
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    switch (section) {
        case AMSectionToggle:  return self.bundleID;
        case AMSectionPreset:  return @"快速套用预设";
        case AMSectionDevice:  return @"机型与内核参数（留空则不修改）";
        case AMSectionNetwork: return @"网络与信号伪装";
        default: return nil;
    }
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    if (section == AMSectionDevice) {
        return @"注意：将 iOS 版本改高（如 17.0 改为 18.2）可能导致部分 App 误判系统 API 可用而闪退；如遇闪退请将 iOS 版本/Build/Darwin/内核字符串留空。";
    }
    if (section == AMSectionNetwork) {
        return @"选择“蜂窝”时，将同步伪装 Reachability、NWPathMonitor、CoreTelephony，并屏蔽 Wi-Fi SSID 读取。";
    }
    return nil;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    if (indexPath.section == AMSectionToggle) {
        UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        cell.textLabel.text = @"启用伪装";
        cell.accessoryView = self.enabledSwitch;
        return cell;
    }

    if (indexPath.section == AMSectionPreset) {
        UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:nil];
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        cell.textLabel.text = @"机型 / 系统预设";
        cell.detailTextLabel.text = self.selectedPresetTitle;
        return cell;
    }

    if (indexPath.section == AMSectionDevice) {
        UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
        cell.selectionStyle = UITableViewCellSelectionStyleNone;

        UILabel *lbl = [[UILabel alloc] init];
        lbl.translatesAutoresizingMaskIntoConstraints = NO;
        lbl.text = self.fieldDefs[indexPath.row][@"label"];
        lbl.font = [UIFont systemFontOfSize:15];
        [lbl setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
        [lbl setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];

        UITextField *tf = self.textFields[indexPath.row];
        [tf removeFromSuperview];

        [cell.contentView addSubview:lbl];
        [cell.contentView addSubview:tf];

        [NSLayoutConstraint activateConstraints:@[
            [lbl.leadingAnchor constraintEqualToAnchor:cell.contentView.layoutMarginsGuide.leadingAnchor],
            [lbl.centerYAnchor constraintEqualToAnchor:cell.contentView.centerYAnchor],
            [tf.leadingAnchor constraintEqualToAnchor:lbl.trailingAnchor constant:12],
            [tf.trailingAnchor constraintEqualToAnchor:cell.contentView.layoutMarginsGuide.trailingAnchor],
            [tf.centerYAnchor constraintEqualToAnchor:cell.contentView.centerYAnchor],
            [tf.heightAnchor constraintEqualToConstant:34],
        ]];
        return cell;
    }

    if (indexPath.section == AMSectionNetwork) {
        UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        if (indexPath.row == 0) {
            cell.textLabel.text = @"网络模式";
            cell.accessoryView = self.networkSegment;
        } else {
            cell.textLabel.text = @"蜂窝制式";
            cell.accessoryView = self.radioSegment;
        }
        return cell;
    }

    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    cell.textLabel.textAlignment = NSTextAlignmentCenter;
    if (indexPath.row == 0) {
        cell.textLabel.text = @"保存并尝试重启目标 App";
        cell.textLabel.textColor = [UIColor systemBlueColor];
        cell.textLabel.font = [UIFont boldSystemFontOfSize:16];
    } else {
        cell.textLabel.text = @"删除该应用配置";
        cell.textLabel.textColor = [UIColor systemRedColor];
    }
    return cell;
}

#pragma mark - UITableViewDelegate

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (indexPath.section == AMSectionPreset) {
        [self onPickPresetAtIndexPath:indexPath];
    } else if (indexPath.section == AMSectionActions) {
        if (indexPath.row == 0) {
            [self onSaveAndRelaunchPrompt];
        } else {
            [self onDeleteConfig];
        }
    }
}

@end
