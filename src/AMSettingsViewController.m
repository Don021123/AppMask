#import "AMSettingsViewController.h"
#import "AMConfig.h"
#import "AMHooks.h"
#import <stdlib.h>

typedef NS_ENUM(NSInteger, AMJSection) {
    AMJSectionStatus = 0,
    AMJSectionPreset,
    AMJSectionDevice,
    AMJSectionNetwork,
    AMJSectionActions,
    AMJSectionCount
};

@interface AMSettingsViewController () <UITextFieldDelegate>
@property (nonatomic, strong) UISwitch *enabledSwitch;
@property (nonatomic, strong) NSArray<NSDictionary<NSString *, NSString *> *> *fieldDefs;
@property (nonatomic, strong) NSMutableArray<UITextField *> *textFields;
@property (nonatomic, strong) UISegmentedControl *networkSegment;
@property (nonatomic, strong) UISegmentedControl *radioSegment;
@property (nonatomic, copy) NSString *selectedPresetTitle;
@property (nonatomic, copy) NSString *realSummary;
@end

@implementation AMSettingsViewController

- (instancetype)init {
    return [super initWithStyle:UITableViewStyleInsetGrouped];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"AppMask 伪装设置";
    self.tableView.keyboardDismissMode = UIScrollViewKeyboardDismissModeOnDrag;

    self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"关闭"
                                                                             style:UIBarButtonItemStylePlain
                                                                            target:self
                                                                            action:@selector(onClose)];
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"仅保存"
                                                                              style:UIBarButtonItemStyleDone
                                                                             target:self
                                                                             action:@selector(onSaveOnly)];

    self.realSummary = AMHooksRealDeviceSummary();

    self.fieldDefs = @[
        @{ @"key": @"deviceModel", @"label": @"设备类型",   @"placeholder": @"iPhone / iPad" },
        @{ @"key": @"machine",     @"label": @"hw.machine", @"placeholder": @"如 iPhone19,7" },
        @{ @"key": @"board",       @"label": @"hw.model",   @"placeholder": @"如 V64sAP" },
    ];

    NSDictionary *cfg = [[AMConfig shared] loadConfig];

    self.enabledSwitch = [[UISwitch alloc] init];
    self.enabledSwitch.on = [cfg[@"enabled"] boolValue];

    self.textFields = [NSMutableArray arrayWithCapacity:self.fieldDefs.count];
    for (NSDictionary *def in self.fieldDefs) {
        UITextField *tf = [[UITextField alloc] initWithFrame:CGRectMake(0, 0, 0, 0)];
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

    self.selectedPresetTitle = [self matchingPresetTitleForMachine:cfg[@"machine"]] ?: @"点击选择旗舰机型";
}

- (nullable NSString *)matchingPresetTitleForMachine:(NSString *)machine {
    if (![machine isKindOfClass:[NSString class]] || !machine.length) return nil;
    for (NSDictionary *preset in [[AMConfig shared] devicePresets]) {
        if ([preset[@"machine"] isEqualToString:machine]) {
            return preset[@"title"];
        }
    }
    return @"自定义机型";
}

- (void)onClose {
    [self.view endEditing:YES];
    [self dismissViewControllerAnimated:YES completion:nil];
}

- (void)onNetworkSegmentChanged {
    self.radioSegment.enabled = (self.networkSegment.selectedSegmentIndex == 1);
}

- (BOOL)textFieldShouldReturn:(UITextField *)textField {
    [textField resignFirstResponder];
    return YES;
}

- (NSDictionary<NSString *, id> *)collectConfig {
    [self.view endEditing:YES];
    NSMutableDictionary<NSString *, id> *dict = [NSMutableDictionary dictionary];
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

- (BOOL)persistAndApplyShowingError {
    NSDictionary *cfg = [self collectConfig];
    NSError *err = nil;
    BOOL ok = [[AMConfig shared] saveConfig:cfg error:&err];
    if (!ok) {
        [self showAlert:@"保存失败" message:err.localizedDescription ?: @"无法写入沙盒配置文件"];
        return NO;
    }
    AMHooksApplyConfig(cfg);
    return YES;
}

- (void)onSaveOnly {
    if ([self persistAndApplyShowingError]) {
        [self showAlert:@"已保存" message:@"新参数已写入并实时生效；若需触发登录/在线状态重新上报，请彻底重启本应用。"];
    }
}

- (void)onSaveAndExit {
    if (![self persistAndApplyShowingError]) return;
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"配置已保存"
                                                                   message:@"点击确定将立即退出当前应用，请返回桌面重新点开图标以让服务器刷新新机型/信号。"
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:@"立即退出" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action) {
        exit(0);
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)onResetAll {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"恢复默认并关闭伪装？"
                                                                   message:@"将清空已保存的伪装参数，重启后完全恢复本机真实信息。"
                                                            preferredStyle:UIAlertControllerStyleActionSheet];
    [alert addAction:[UIAlertAction actionWithTitle:@"恢复默认" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action) {
        [[AMConfig shared] resetConfig:nil];
        self.enabledSwitch.on = NO;
        for (UITextField *tf in self.textFields) {
            tf.text = @"";
        }
        self.networkSegment.selectedSegmentIndex = 0;
        self.radioSegment.selectedSegmentIndex = 0;
        self.radioSegment.enabled = NO;
        self.selectedPresetTitle = @"点击选择旗舰机型";
        AMHooksApplyConfig([[AMConfig shared] loadConfig]);
        [self.tableView reloadData];
    }]];
    [alert addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    alert.popoverPresentationController.sourceView = self.view;
    alert.popoverPresentationController.sourceRect = CGRectMake(self.view.bounds.size.width / 2.0, self.view.bounds.size.height / 2.0, 1, 1);
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)onPickPresetAtIndexPath:(NSIndexPath *)indexPath {
    NSArray *presets = [[AMConfig shared] devicePresets];
    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:@"选择旗舰机型预设"
                                                                   message:@"仅伪装机型硬件标识，保留本机真实 iOS 版本不闪退"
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
            [self.tableView reloadSections:[NSIndexSet indexSetWithIndex:AMJSectionPreset] withRowAnimation:UITableViewRowAnimationNone];
        }]];
    }
    [sheet addAction:[UIAlertAction actionWithTitle:@"清空机型（仅伪装网络）"
                                              style:UIAlertActionStyleDestructive
                                            handler:^(UIAlertAction *action) {
        self.selectedPresetTitle = @"仅伪装网络";
        for (UITextField *tf in self.textFields) {
            tf.text = @"";
        }
        [self.tableView reloadSections:[NSIndexSet indexSetWithIndex:AMJSectionPreset] withRowAnimation:UITableViewRowAnimationNone];
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];

    UITableViewCell *cell = [self.tableView cellForRowAtIndexPath:indexPath];
    sheet.popoverPresentationController.sourceView = cell ?: self.view;
    sheet.popoverPresentationController.sourceRect = cell ? cell.bounds : CGRectMake(self.view.bounds.size.width / 2.0, self.view.bounds.size.height / 2.0, 1, 1);
    [self presentViewController:sheet animated:YES completion:nil];
}

- (void)showAlert:(NSString *)title message:(NSString *)message {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:title message:message preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"确定" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

#pragma mark - UITableViewDataSource

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    return AMJSectionCount;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    switch (section) {
        case AMJSectionStatus:  return 1;
        case AMJSectionPreset:  return 1;
        case AMJSectionDevice:  return self.fieldDefs.count;
        case AMJSectionNetwork: return 2;
        case AMJSectionActions: return 2;
        default: return 0;
    }
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    switch (section) {
        case AMJSectionStatus:  return self.realSummary;
        case AMJSectionPreset:  return @"快速选择旗舰机型";
        case AMJSectionDevice:  return @"机型参数（可自定义，留空保持真实）";
        case AMJSectionNetwork: return @"网络与信号伪装";
        default: return nil;
    }
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    if (section == AMJSectionStatus) {
        return [NSString stringWithFormat:@"当前宿主：%@\n呼出方式：任意页面三指双击屏幕", NSBundle.mainBundle.bundleIdentifier ?: @"未知"];
    }
    if (section == AMJSectionNetwork) {
        return @"提示：修改 QQ 在线状态后，建议点击“保存并退出”重开；若好友侧未刷新，可手动切一次“离开 → 在线”。";
    }
    return nil;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    if (indexPath.section == AMJSectionStatus) {
        UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        cell.textLabel.text = @"启用伪装";
        cell.accessoryView = self.enabledSwitch;
        return cell;
    }

    if (indexPath.section == AMJSectionPreset) {
        UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:nil];
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        cell.textLabel.text = @"旗舰机型预设";
        cell.detailTextLabel.text = self.selectedPresetTitle;
        return cell;
    }

    if (indexPath.section == AMJSectionDevice) {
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

    if (indexPath.section == AMJSectionNetwork) {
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
        cell.textLabel.text = @"保存并退出应用（重启生效）";
        cell.textLabel.textColor = [UIColor systemBlueColor];
        cell.textLabel.font = [UIFont boldSystemFontOfSize:16];
    } else {
        cell.textLabel.text = @"恢复默认配置";
        cell.textLabel.textColor = [UIColor systemRedColor];
    }
    return cell;
}

#pragma mark - UITableViewDelegate

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (indexPath.section == AMJSectionPreset) {
        [self onPickPresetAtIndexPath:indexPath];
    } else if (indexPath.section == AMJSectionActions) {
        if (indexPath.row == 0) {
            [self onSaveAndExit];
        } else {
            [self onResetAll];
        }
    }
}

@end
