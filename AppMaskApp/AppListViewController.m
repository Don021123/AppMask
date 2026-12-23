#import "AppListViewController.h"
#import "AppConfigViewController.h"
#import "ConfigManager.h"

@interface AppListViewController () <UISearchResultsUpdating>
@property (nonatomic, strong) NSArray<AMAppInfo *> *allApps;
@property (nonatomic, strong) NSArray<AMAppInfo *> *filteredApps;
@property (nonatomic, strong) NSDictionary<NSString *, NSDictionary *> *configs;
@property (nonatomic, strong) UISearchController *searchController;
@property (nonatomic, assign) BOOL onlyEnabled;
@property (nonatomic, copy) NSString *realSummary;
@end

@implementation AppListViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"AppMask";

    UIBarButtonItem *addItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemAdd
                                                                             target:self
                                                                             action:@selector(onAddManualBundleID)];
    UIBarButtonItem *filterItem = [[UIBarButtonItem alloc] initWithTitle:@"仅已启用"
                                                                   style:UIBarButtonItemStylePlain
                                                                  target:self
                                                                  action:@selector(onToggleFilter:)];
    self.navigationItem.rightBarButtonItems = @[addItem, filterItem];

    self.searchController = [[UISearchController alloc] initWithSearchResultsController:nil];
    self.searchController.searchResultsUpdater = self;
    self.searchController.obscuresBackgroundDuringPresentation = NO;
    self.searchController.searchBar.placeholder = @"搜索应用名或 Bundle ID";
    self.navigationItem.searchController = self.searchController;
    self.definesPresentationContext = YES;

    self.refreshControl = [[UIRefreshControl alloc] init];
    [self.refreshControl addTarget:self action:@selector(reloadData) forControlEvents:UIControlEventValueChanged];

    self.tableView.rowHeight = 62.0;
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self reloadData];
}

- (void)reloadData {
    self.realSummary = [[ConfigManager shared] currentRealSummary];
    self.configs = [[ConfigManager shared] loadAllConfigs];
    self.allApps = [[ConfigManager shared] installedUserAppsIncludingConfigured];
    [self applyFilter];
    if (self.refreshControl.refreshing) {
        [self.refreshControl endRefreshing];
    }
}

- (void)applyFilter {
    NSString *query = [self.searchController.searchBar.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]].lowercaseString;
    NSMutableArray<AMAppInfo *> *out = [NSMutableArray array];

    for (AMAppInfo *app in self.allApps) {
        BOOL enabled = [self.configs[app.bundleID][@"enabled"] boolValue];
        if (self.onlyEnabled && !enabled) continue;
        if (query.length > 0) {
            BOOL hitName = [app.displayName.lowercaseString containsString:query];
            BOOL hitID = [app.bundleID.lowercaseString containsString:query];
            if (!hitName && !hitID) continue;
        }
        [out addObject:app];
    }

    self.filteredApps = out;
    [self.tableView reloadData];
}

- (void)onToggleFilter:(UIBarButtonItem *)sender {
    self.onlyEnabled = !self.onlyEnabled;
    sender.title = self.onlyEnabled ? @"显示全部" : @"仅已启用";
    [self applyFilter];
}

- (void)onAddManualBundleID {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"手动添加 Bundle ID"
                                                                   message:@"如果目标 App 未在列表中显示，可直接输入其 Bundle ID（不支持 com.apple.* 系统进程）。"
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addTextFieldWithConfigurationHandler:^(UITextField *tf) {
        tf.placeholder = @"例如：com.example.targetapp";
        tf.autocorrectionType = UITextAutocorrectionTypeNo;
        tf.autocapitalizationType = UITextAutocapitalizationTypeNone;
    }];
    [alert addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:@"配置" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        NSString *bid = [alert.textFields.firstObject.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if (!bid.length || [bid hasPrefix:@"com.apple."]) {
            UIAlertController *err = [UIAlertController alertControllerWithTitle:@"无效的 Bundle ID"
                                                                         message:@"请输入非空且不以 com.apple. 开头的 Bundle ID。"
                                                                  preferredStyle:UIAlertControllerStyleAlert];
            [err addAction:[UIAlertAction actionWithTitle:@"知道了" style:UIAlertActionStyleDefault handler:nil]];
            [self presentViewController:err animated:YES completion:nil];
            return;
        }
        AppConfigViewController *vc = [[AppConfigViewController alloc] initWithBundleID:bid displayName:bid];
        [self.navigationController pushViewController:vc animated:YES];
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}

#pragma mark - UISearchResultsUpdating

- (void)updateSearchResultsForSearchController:(UISearchController *)searchController {
    [self applyFilter];
}

#pragma mark - UITableViewDataSource

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    return 1;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return self.filteredApps.count;
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    return [NSString stringWithFormat:@"%@\n共 %lu 个应用", self.realSummary ?: @"", (unsigned long)self.filteredApps.count];
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    return [NSString stringWithFormat:@"配置文件：%@\n提示：请在 RootHide Manager 中确认目标 App 未被勾选进越狱隐藏黑名单。", [[ConfigManager shared] prefsFilePath]];
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    static NSString *const reuseID = @"AMAppCell";
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:reuseID];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:reuseID];
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        cell.imageView.layer.cornerRadius = 9.0;
        cell.imageView.layer.masksToBounds = YES;
    }

    AMAppInfo *app = self.filteredApps[indexPath.row];
    NSDictionary *cfg = self.configs[app.bundleID];
    BOOL enabled = [cfg[@"enabled"] boolValue];

    cell.textLabel.text = app.displayName;
    if (enabled) {
        NSString *machine = [cfg[@"machine"] length] ? cfg[@"machine"] : @"原机型";
        NSString *osVer = [cfg[@"osVersion"] length] ? [NSString stringWithFormat:@"iOS %@", cfg[@"osVersion"]] : @"原系统";
        NSString *net = cfg[@"networkMode"] ?: @"default";
        NSString *netLabel = [net isEqualToString:@"cellular"] ? (cfg[@"radioTech"] ?: @"蜂窝") : ([net isEqualToString:@"wifi"] ? @"Wi-Fi" : @"原网络");
        cell.detailTextLabel.text = [NSString stringWithFormat:@"已启用 · %@ · %@ · %@", machine, osVer, netLabel];
        cell.detailTextLabel.textColor = [UIColor systemGreenColor];
    } else {
        cell.detailTextLabel.text = app.bundleID;
        cell.detailTextLabel.textColor = [UIColor secondaryLabelColor];
    }

    if (app.icon) {
        CGSize size = CGSizeMake(40, 40);
        UIGraphicsBeginImageContextWithOptions(size, NO, 0.0);
        [app.icon drawInRect:CGRectMake(0, 0, size.width, size.height)];
        UIImage *scaled = UIGraphicsGetImageFromCurrentImageContext();
        UIGraphicsEndImageContext();
        cell.imageView.image = scaled;
    } else {
        UIImageSymbolConfiguration *symCfg = [UIImageSymbolConfiguration configurationWithPointSize:24 weight:UIImageSymbolWeightRegular];
        cell.imageView.image = [UIImage systemImageNamed:@"app.dashed" withConfiguration:symCfg];
        cell.imageView.tintColor = [UIColor secondaryLabelColor];
    }

    return cell;
}

#pragma mark - UITableViewDelegate

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    AMAppInfo *app = self.filteredApps[indexPath.row];
    AppConfigViewController *vc = [[AppConfigViewController alloc] initWithBundleID:app.bundleID displayName:app.displayName];
    [self.navigationController pushViewController:vc animated:YES];
}

- (BOOL)tableView:(UITableView *)tableView canEditRowAtIndexPath:(NSIndexPath *)indexPath {
    AMAppInfo *app = self.filteredApps[indexPath.row];
    return self.configs[app.bundleID] != nil;
}

- (void)tableView:(UITableView *)tableView commitEditingStyle:(UITableViewCellEditingStyle)editingStyle forRowAtIndexPath:(NSIndexPath *)indexPath {
    if (editingStyle == UITableViewCellEditingStyleDelete) {
        AMAppInfo *app = self.filteredApps[indexPath.row];
        [[ConfigManager shared] removeConfigForBundleID:app.bundleID error:nil];
        [self reloadData];
    }
}

@end
