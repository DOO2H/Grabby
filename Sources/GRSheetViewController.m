#import "GRSheetViewController.h"
#import "GRMediaSniffer.h"
#import "GRDownloadManager.h"
#import "GRRootPath.h"

@interface GRSheetViewController () <UITableViewDelegate, UITableViewDataSource>
@property (nonatomic, strong) UISegmentedControl *tabControl;
@property (nonatomic, strong) UITableView *tableView;
@property (nonatomic, strong) UILabel *emptyLabel;
@property (nonatomic, strong) NSArray<GRMediaItem *> *mediaItems;
@property (nonatomic, strong) NSArray<GRDownloadTaskInfo *> *downloadTasks;
@end

@implementation GRSheetViewController

+ (void)presentFromViewController:(UIViewController *)presenter {
    if (!presenter) return;
    GRSheetViewController *sheetVC = [[GRSheetViewController alloc] init];
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:sheetVC];
    nav.modalPresentationStyle = UIModalPresentationPageSheet;
    if (@available(iOS 15.0, *)) {
        UISheetPresentationController *sheet = nav.sheetPresentationController;
        sheet.detents = @[
            [UISheetPresentationControllerDetent mediumDetent],
            [UISheetPresentationControllerDetent largeDetent]
        ];
        sheet.prefersGrabberVisible = YES;
        sheet.preferredCornerRadius = 24.0;
    }
    [presenter presentViewController:nav animated:YES completion:nil];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [UIColor systemGroupedBackgroundColor];
    self.title = @"Grabby";

    self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"مسح القائمة"
                                                                             style:UIBarButtonItemStylePlain
                                                                            target:self
                                                                            action:@selector(clearListTapped)];
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemClose
                                                                                           target:self
                                                                                           action:@selector(closeTapped)];

    [self setupLayout];
    [self reloadData];

    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(reloadData) name:GRMediaItemsDidUpdateNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(reloadData) name:GRDownloadTasksDidUpdateNotification object:nil];
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)setupLayout {
    _tabControl = [[UISegmentedControl alloc] initWithItems:@[@"المكتشفة", @"التحميلات"]];
    _tabControl.selectedSegmentIndex = 0;
    _tabControl.translatesAutoresizingMaskIntoConstraints = NO;
    [_tabControl addTarget:self action:@selector(tabChanged) forControlEvents:UIControlEventValueChanged];
    [self.view addSubview:_tabControl];

    _tableView = [[UITableView alloc] initWithFrame:CGRectZero style:UITableViewStyleInsetGrouped];
    _tableView.translatesAutoresizingMaskIntoConstraints = NO;
    _tableView.delegate = self;
    _tableView.dataSource = self;
    _tableView.separatorStyle = UITableViewCellSeparatorStyleNone;
    _tableView.rowHeight = UITableViewAutomaticDimension;
    _tableView.estimatedRowHeight = 220;
    [self.view addSubview:_tableView];

    _emptyLabel = [[UILabel alloc] init];
    _emptyLabel.translatesAutoresizingMaskIntoConstraints = NO;
    _emptyLabel.numberOfLines = 0;
    _emptyLabel.textAlignment = NSTextAlignmentCenter;
    _emptyLabel.textColor = [UIColor secondaryLabelColor];
    _emptyLabel.font = [UIFont systemFontOfSize:15 weight:UIFontWeightMedium];
    [self.view addSubview:_emptyLabel];

    [NSLayoutConstraint activateConstraints:@[
        [_tabControl.topAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.topAnchor constant:8],
        [_tabControl.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor constant:16],
        [_tabControl.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor constant:-16],

        [_tableView.topAnchor constraintEqualToAnchor:_tabControl.bottomAnchor constant:8],
        [_tableView.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [_tableView.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [_tableView.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],

        [_emptyLabel.centerXAnchor constraintEqualToAnchor:self.view.centerXAnchor],
        [_emptyLabel.centerYAnchor constraintEqualToAnchor:self.view.centerYAnchor],
        [_emptyLabel.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor constant:32],
        [_emptyLabel.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor constant:-32]
    ]];
}

- (void)presentSheet:(UIAlertController *)sheet fromView:(UIView *)sourceView {
    if (sheet.popoverPresentationController && sourceView) {
        sheet.popoverPresentationController.sourceView = sourceView;
        sheet.popoverPresentationController.sourceRect = sourceView.bounds;
    }
    [self presentViewController:sheet animated:YES completion:nil];
}

- (void)closeTapped {
    [self dismissViewControllerAnimated:YES completion:nil];
}

- (void)clearListTapped {
    if (self.tabControl.selectedSegmentIndex == 0) {
        [[GRMediaSniffer sharedSniffer] clearDetectedItems];
    }
    [self reloadData];
}

- (void)tabChanged {
    [self reloadData];
}

- (void)reloadData {
    self.mediaItems = [[GRMediaSniffer sharedSniffer] detectedItems];
    self.downloadTasks = [[GRDownloadManager sharedManager] allTasks];

    [self.tabControl setTitle:[NSString stringWithFormat:@"المكتشفة (%lu)", (unsigned long)self.mediaItems.count] forSegmentAtIndex:0];
    [self.tabControl setTitle:[NSString stringWithFormat:@"التحميلات (%lu)", (unsigned long)self.downloadTasks.count] forSegmentAtIndex:1];

    BOOL isEmpty = (self.tabControl.selectedSegmentIndex == 0) ? (self.mediaItems.count == 0) : (self.downloadTasks.count == 0);
    self.emptyLabel.hidden = !isEmpty;
    if (isEmpty) {
        self.emptyLabel.text = (self.tabControl.selectedSegmentIndex == 0)
            ? @"لم يتم التقاط فيديوهات بعد.\nشغّل أي فيديو في سفاري وسيظهر هنا تلقائياً بجميع الجودات والترجمات."
            : @"لا توجد تحميلات حالياً.";
    }

    [self.tableView reloadData];
}

#pragma mark - TableView DataSource

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    return (self.tabControl.selectedSegmentIndex == 0) ? self.mediaItems.count : self.downloadTasks.count;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return 1;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    if (self.tabControl.selectedSegmentIndex == 0) {
        return [self buildMediaCellForItem:self.mediaItems[indexPath.section] index:indexPath.section];
    } else {
        return [self buildDownloadCellForTask:self.downloadTasks[indexPath.section] index:indexPath.section];
    }
}

#pragma mark - Media Card Cell

- (UITableViewCell *)buildMediaCellForItem:(GRMediaItem *)item index:(NSInteger)idx {
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    cell.selectionStyle = UITableViewCellSelectionStyleNone;
    cell.backgroundColor = [UIColor secondarySystemGroupedBackgroundColor];
    cell.layer.cornerRadius = 16;

    UIStackView *stack = [[UIStackView alloc] init];
    stack.axis = UILayoutConstraintAxisVertical;
    stack.spacing = 10;
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    [cell.contentView addSubview:stack];

    [NSLayoutConstraint activateConstraints:@[
        [stack.topAnchor constraintEqualToAnchor:cell.contentView.topAnchor constant:14],
        [stack.leadingAnchor constraintEqualToAnchor:cell.contentView.leadingAnchor constant:14],
        [stack.trailingAnchor constraintEqualToAnchor:cell.contentView.trailingAnchor constant:-14],
        [stack.bottomAnchor constraintEqualToAnchor:cell.contentView.bottomAnchor constant:-14]
    ]];

    UIStackView *topRow = [[UIStackView alloc] init];
    topRow.axis = UILayoutConstraintAxisHorizontal;
    topRow.spacing = 8;
    topRow.alignment = UIStackViewAlignmentCenter;

    UILabel *badge = [self pillLabelWithText:item.formatBadgeText
                                       color:(item.isDRMProtected ? [UIColor systemRedColor] : [UIColor systemBlueColor])];
    [topRow addArrangedSubview:badge];

    UILabel *meta = [[UILabel alloc] init];
    meta.font = [UIFont monospacedDigitSystemFontOfSize:12 weight:UIFontWeightMedium];
    meta.textColor = [UIColor secondaryLabelColor];
    meta.text = [NSString stringWithFormat:@"⏱ %@   •   📦 %@", item.formattedDuration, item.formattedEstimatedSize];
    [topRow addArrangedSubview:meta];

    UIView *spacer = [[UIView alloc] init];
    [topRow addArrangedSubview:spacer];

    UIButton *renameBtn = [UIButton buttonWithType:UIButtonTypeSystem];
    [renameBtn setImage:[UIImage systemImageNamed:@"pencil.circle.fill"] forState:UIControlStateNormal];
    [renameBtn setTitle:@" تعديل الاسم" forState:UIControlStateNormal];
    renameBtn.titleLabel.font = [UIFont systemFontOfSize:12 weight:UIFontWeightSemibold];
    renameBtn.tag = idx;
    [renameBtn addTarget:self action:@selector(renameTapped:) forControlEvents:UIControlEventTouchUpInside];
    [topRow addArrangedSubview:renameBtn];
    [stack addArrangedSubview:topRow];

    UILabel *titleLbl = [[UILabel alloc] init];
    titleLbl.text = item.customFilename.length ? item.customFilename : item.title;
    titleLbl.font = [UIFont systemFontOfSize:15 weight:UIFontWeightBold];
    titleLbl.textColor = [UIColor labelColor];
    titleLbl.numberOfLines = 2;
    [stack addArrangedSubview:titleLbl];

    UILabel *urlLbl = [[UILabel alloc] init];
    urlLbl.text = [item activeDownloadURL];
    urlLbl.font = [UIFont monospacedSystemFontOfSize:11 weight:UIFontWeightRegular];
    urlLbl.textColor = [UIColor tertiaryLabelColor];
    urlLbl.lineBreakMode = NSLineBreakByTruncatingMiddle;
    urlLbl.numberOfLines = 1;
    [stack addArrangedSubview:urlLbl];

    if (item.isDRMProtected) {
        UILabel *drmLbl = [[UILabel alloc] init];
        drmLbl.text = [NSString stringWithFormat:@"🔒 %@", item.drmReason ?: @"محتوى محمي بـ DRM ولا يمكن تحميله"];
        drmLbl.font = [UIFont systemFontOfSize:13 weight:UIFontWeightSemibold];
        drmLbl.textColor = [UIColor systemRedColor];
        drmLbl.numberOfLines = 0;
        [stack addArrangedSubview:drmLbl];
    }

    if (item.variants.count > 0 || item.subtitles.count > 0) {
        UIStackView *pickerRow = [[UIStackView alloc] init];
        pickerRow.axis = UILayoutConstraintAxisHorizontal;
        pickerRow.spacing = 8;
        pickerRow.distribution = UIStackViewDistributionFillEqually;

        if (item.variants.count > 0) {
            GRQualityVariant *selV = item.variants[MIN(item.selectedVariantIndex, (NSInteger)item.variants.count - 1)];
            UIButton *qualBtn = [self secondaryActionButtonWithTitle:[NSString stringWithFormat:@"الجودة: %@ ▾", selV.label]
                                                                icon:@"slider.horizontal.3"
                                                                 tag:idx
                                                              action:@selector(chooseQualityTapped:)];
            [pickerRow addArrangedSubview:qualBtn];
        }
        if (item.subtitles.count > 0) {
            NSString *subText = @"الترجمة: بدون ▾";
            if (item.selectedSubtitleIndex >= 0 && item.selectedSubtitleIndex < (NSInteger)item.subtitles.count) {
                subText = [NSString stringWithFormat:@"الترجمة: %@ ▾", item.subtitles[item.selectedSubtitleIndex].label];
            }
            UIButton *subBtn = [self secondaryActionButtonWithTitle:subText
                                                               icon:@"captions.bubble"
                                                                tag:idx
                                                             action:@selector(chooseSubtitleTapped:)];
            [pickerRow addArrangedSubview:subBtn];
        }
        [stack addArrangedSubview:pickerRow];
    }

    UIStackView *actionRow = [[UIStackView alloc] init];
    actionRow.axis = UILayoutConstraintAxisHorizontal;
    actionRow.spacing = 8;
    actionRow.distribution = UIStackViewDistributionFillProportionally;

    UIButton *dlBtn = [UIButton buttonWithType:UIButtonTypeSystem];
    dlBtn.backgroundColor = item.isDRMProtected ? [UIColor systemGray3Color] : [UIColor systemBlueColor];
    dlBtn.enabled = !item.isDRMProtected;
    [dlBtn setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    [dlBtn setImage:[UIImage systemImageNamed:@"arrow.down.to.line.compact"] forState:UIControlStateNormal];
    dlBtn.tintColor = [UIColor whiteColor];
    [dlBtn setTitle:@" تحميل" forState:UIControlStateNormal];
    dlBtn.titleLabel.font = [UIFont systemFontOfSize:14 weight:UIFontWeightBold];
    dlBtn.layer.cornerRadius = 11;
    dlBtn.contentEdgeInsets = UIEdgeInsetsMake(10, 12, 10, 12);
    dlBtn.tag = idx;
    [dlBtn addTarget:self action:@selector(downloadMenuTapped:) forControlEvents:UIControlEventTouchUpInside];
    [actionRow addArrangedSubview:dlBtn];

    UIButton *copyBtn = [self secondaryActionButtonWithTitle:@"نسخ الرابط"
                                                        icon:@"doc.on.doc"
                                                         tag:idx
                                                      action:@selector(copyMenuTapped:)];
    [actionRow addArrangedSubview:copyBtn];

    UIButton *extBtn = [self secondaryActionButtonWithTitle:@"تشغيل"
                                                       icon:@"play.rectangle"
                                                        tag:idx
                                                     action:@selector(openExternalTapped:)];
    [actionRow addArrangedSubview:extBtn];

    [stack addArrangedSubview:actionRow];
    return cell;
}

#pragma mark - Active / Completed Download Card Cell

- (UITableViewCell *)buildDownloadCellForTask:(GRDownloadTaskInfo *)task index:(NSInteger)idx {
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    cell.selectionStyle = UITableViewCellSelectionStyleNone;
    cell.backgroundColor = [UIColor secondarySystemGroupedBackgroundColor];
    cell.layer.cornerRadius = 16;

    UIStackView *stack = [[UIStackView alloc] init];
    stack.axis = UILayoutConstraintAxisVertical;
    stack.spacing = 8;
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    [cell.contentView addSubview:stack];

    [NSLayoutConstraint activateConstraints:@[
        [stack.topAnchor constraintEqualToAnchor:cell.contentView.topAnchor constant:14],
        [stack.leadingAnchor constraintEqualToAnchor:cell.contentView.leadingAnchor constant:14],
        [stack.trailingAnchor constraintEqualToAnchor:cell.contentView.trailingAnchor constant:-14],
        [stack.bottomAnchor constraintEqualToAnchor:cell.contentView.bottomAnchor constant:-14]
    ]];

    UILabel *nameLbl = [[UILabel alloc] init];
    nameLbl.text = task.filename;
    nameLbl.font = [UIFont systemFontOfSize:15 weight:UIFontWeightBold];
    nameLbl.numberOfLines = 2;
    [stack addArrangedSubview:nameLbl];

    UIProgressView *prog = [[UIProgressView alloc] initWithProgressViewStyle:UIProgressViewStyleDefault];
    prog.progress = (float)task.progress;
    prog.progressTintColor = (task.state == GRDownloadStateCompleted) ? [UIColor systemGreenColor] :
                             (task.state == GRDownloadStateFailed) ? [UIColor systemRedColor] : [UIColor systemBlueColor];
    [stack addArrangedSubview:prog];

    NSMutableArray<NSString *> *parts = [NSMutableArray array];
    [parts addObject:[NSString stringWithFormat:@"%.0f%%", task.progress * 100.0]];
    if (task.speedBytesPerSec > 0) {
        [parts addObject:[NSString stringWithFormat:@"⚡ %@/s", [GRMediaItem formatByteCount:(long long)task.speedBytesPerSec]]];
    }
    if (task.etaSeconds > 0 && task.state == GRDownloadStateDownloading) {
        [parts addObject:[NSString stringWithFormat:@"⏳ %@", [GRMediaItem formatDurationSeconds:task.etaSeconds]]];
    }
    if (task.totalSegments > 0) {
        [parts addObject:[NSString stringWithFormat:@"🧩 %ld/%ld", (long)task.completedSegments, (long)task.totalSegments]];
    }
    if (task.downloadedBytes > 0) {
        NSString *dlStr = [GRMediaItem formatByteCount:task.downloadedBytes];
        if (task.totalBytes > 0) {
            [parts addObject:[NSString stringWithFormat:@"%@ / %@", dlStr, [GRMediaItem formatByteCount:task.totalBytes]]];
        } else {
            [parts addObject:dlStr];
        }
    }

    UILabel *statsLbl = [[UILabel alloc] init];
    statsLbl.text = [parts componentsJoinedByString:@"  •  "];
    statsLbl.font = [UIFont monospacedDigitSystemFontOfSize:12 weight:UIFontWeightMedium];
    statsLbl.textColor = [UIColor secondaryLabelColor];
    statsLbl.numberOfLines = 2;
    [stack addArrangedSubview:statsLbl];

    UILabel *statusLbl = [[UILabel alloc] init];
    statusLbl.text = task.statusMessage ?: @"";
    statusLbl.font = [UIFont systemFontOfSize:12 weight:UIFontWeightSemibold];
    statusLbl.textColor = (task.state == GRDownloadStateFailed) ? [UIColor systemRedColor] :
                          (task.state == GRDownloadStateCompleted) ? [UIColor systemGreenColor] : [UIColor systemBlueColor];
    statusLbl.numberOfLines = 0;
    [stack addArrangedSubview:statusLbl];

    UIStackView *ctrlRow = [[UIStackView alloc] init];
    ctrlRow.axis = UILayoutConstraintAxisHorizontal;
    ctrlRow.spacing = 8;

    if (task.state == GRDownloadStateDownloading) {
        [ctrlRow addArrangedSubview:[self secondaryActionButtonWithTitle:@"إيقاف مؤقت" icon:@"pause.fill" tag:idx action:@selector(pauseDownloadTapped:)]];
        [ctrlRow addArrangedSubview:[self secondaryActionButtonWithTitle:@"إلغاء" icon:@"xmark" tag:idx action:@selector(cancelDownloadTapped:)]];
    } else if (task.state == GRDownloadStatePaused) {
        [ctrlRow addArrangedSubview:[self secondaryActionButtonWithTitle:@"استئناف" icon:@"play.fill" tag:idx action:@selector(resumeDownloadTapped:)]];
        [ctrlRow addArrangedSubview:[self secondaryActionButtonWithTitle:@"إلغاء" icon:@"xmark" tag:idx action:@selector(cancelDownloadTapped:)]];
    } else if (task.state == GRDownloadStateCompleted && task.outputFilePath.length > 0) {
        [ctrlRow addArrangedSubview:[self secondaryActionButtonWithTitle:@"مشاركة / فتح" icon:@"square.and.arrow.up" tag:idx action:@selector(shareCompletedTapped:)]];
        [ctrlRow addArrangedSubview:[self secondaryActionButtonWithTitle:@"حذف" icon:@"trash" tag:idx action:@selector(removeTaskTapped:)]];
    } else {
        [ctrlRow addArrangedSubview:[self secondaryActionButtonWithTitle:@"حذف" icon:@"trash" tag:idx action:@selector(removeTaskTapped:)]];
    }
    [stack addArrangedSubview:ctrlRow];
    return cell;
}

#pragma mark - UI Helpers

- (UILabel *)pillLabelWithText:(NSString *)text color:(UIColor *)color {
    UILabel *lbl = [[UILabel alloc] init];
    lbl.text = [NSString stringWithFormat:@" %@ ", text];
    lbl.font = [UIFont systemFontOfSize:11 weight:UIFontWeightBold];
    lbl.textColor = [UIColor whiteColor];
    lbl.backgroundColor = color;
    lbl.layer.cornerRadius = 6;
    lbl.layer.masksToBounds = YES;
    return lbl;
}

- (UIButton *)secondaryActionButtonWithTitle:(NSString *)title icon:(NSString *)iconName tag:(NSInteger)tag action:(SEL)action {
    UIButton *btn = [UIButton buttonWithType:UIButtonTypeSystem];
    btn.backgroundColor = [UIColor tertiarySystemFillColor];
    [btn setTitleColor:[UIColor labelColor] forState:UIControlStateNormal];
    btn.tintColor = [UIColor systemBlueColor];
    if (iconName.length) {
        [btn setImage:[UIImage systemImageNamed:iconName] forState:UIControlStateNormal];
        [btn setTitle:[NSString stringWithFormat:@" %@", title] forState:UIControlStateNormal];
    } else {
        [btn setTitle:title forState:UIControlStateNormal];
    }
    btn.titleLabel.font = [UIFont systemFontOfSize:13 weight:UIFontWeightSemibold];
    btn.layer.cornerRadius = 11;
    btn.contentEdgeInsets = UIEdgeInsetsMake(9, 10, 9, 10);
    btn.tag = tag;
    [btn addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    return btn;
}

#pragma mark - Interactive Actions

- (void)renameTapped:(UIButton *)sender {
    if (sender.tag >= (NSInteger)self.mediaItems.count) return;
    GRMediaItem *item = self.mediaItems[sender.tag];

    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"تغيير اسم الفيديو"
                                                                   message:@"أدخل الاسم الذي تريده قبل بدء التحميل"
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addTextFieldWithConfigurationHandler:^(UITextField *tf) {
        tf.text = item.customFilename.length ? item.customFilename : item.title;
        tf.clearButtonMode = UITextFieldViewModeWhileEditing;
    }];
    [alert addAction:[UIAlertAction actionWithTitle:@"حفظ" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        NSString *newName = alert.textFields.firstObject.text;
        if (newName.length > 0) {
            item.customFilename = [GRMediaItem sanitizeFilename:newName];
            [self.tableView reloadData];
        }
    }]];
    [alert addAction:[UIAlertAction actionWithTitle:@"إلغاء" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)chooseQualityTapped:(UIButton *)sender {
    if (sender.tag >= (NSInteger)self.mediaItems.count) return;
    GRMediaItem *item = self.mediaItems[sender.tag];

    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:@"اختر الجودة المطلوبة"
                                                                   message:nil
                                                            preferredStyle:UIAlertControllerStyleActionSheet];
    for (NSUInteger i = 0; i < item.variants.count; i++) {
        GRQualityVariant *v = item.variants[i];
        NSString *sizeStr = (v.estimatedBytes > 0) ? [NSString stringWithFormat:@" (~%@)", [GRMediaItem formatByteCount:v.estimatedBytes]] : @"";
        NSString *check = ((NSInteger)i == item.selectedVariantIndex) ? @" ✓" : @"";
        NSString *label = [NSString stringWithFormat:@"%@%@%@", v.label, sizeStr, check];
        [sheet addAction:[UIAlertAction actionWithTitle:label style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
            item.selectedVariantIndex = (NSInteger)i;
            [self.tableView reloadData];
        }]];
    }
    [sheet addAction:[UIAlertAction actionWithTitle:@"إلغاء" style:UIAlertActionStyleCancel handler:nil]];
    [self presentSheet:sheet fromView:sender];
}

- (void)chooseSubtitleTapped:(UIButton *)sender {
    if (sender.tag >= (NSInteger)self.mediaItems.count) return;
    GRMediaItem *item = self.mediaItems[sender.tag];

    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:@"اختر ملف الترجمة"
                                                                   message:@"سيتم حفظه كملف .srt بجانب الفيديو (ودمجه عند الحاجة)"
                                                            preferredStyle:UIAlertControllerStyleActionSheet];
    [sheet addAction:[UIAlertAction actionWithTitle:(item.selectedSubtitleIndex == -1 ? @"بدون ترجمة ✓" : @"بدون ترجمة")
                                              style:UIAlertActionStyleDefault
                                            handler:^(UIAlertAction *a) {
        item.selectedSubtitleIndex = -1;
        [self.tableView reloadData];
    }]];
    for (NSUInteger i = 0; i < item.subtitles.count; i++) {
        GRSubtitleTrack *sub = item.subtitles[i];
        NSString *title = [NSString stringWithFormat:@"%@ (%@)%@", sub.label, sub.format.uppercaseString, ((NSInteger)i == item.selectedSubtitleIndex ? @" ✓" : @"")];
        [sheet addAction:[UIAlertAction actionWithTitle:title style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
            item.selectedSubtitleIndex = (NSInteger)i;
            [self.tableView reloadData];
        }]];
    }
    [sheet addAction:[UIAlertAction actionWithTitle:@"إلغاء" style:UIAlertActionStyleCancel handler:nil]];
    [self presentSheet:sheet fromView:sender];
}

- (void)downloadMenuTapped:(UIButton *)sender {
    if (sender.tag >= (NSInteger)self.mediaItems.count) return;
    GRMediaItem *item = self.mediaItems[sender.tag];
    NSDictionary *prefs = [GRRootPath loadPreferences];
    BOOL autoSub = prefs[@"autoDownloadSubtitles"] ? [prefs[@"autoDownloadSubtitles"] boolValue] : YES;

    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:item.sanitizedBaseFilename
                                                                   message:@"اختر صيغة التحميل ومكان الحفظ"
                                                            preferredStyle:UIAlertControllerStyleActionSheet];

    [sheet addAction:[UIAlertAction actionWithTitle:@"🎬 تحميل MP4 (الملفات + الأستوديو)" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        [self beginDownload:item format:GROutputFormatMP4 photos:YES files:YES sub:(item.selectedSubtitleIndex >= 0 || autoSub)];
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"⚡ تحميل TS مباشر (أسرع تحويل — الملفات)" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        [self beginDownload:item format:GROutputFormatTS photos:NO files:YES sub:(item.selectedSubtitleIndex >= 0 || autoSub)];
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"⚡ تحميل TS + نسخة MP4 للأستوديو" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        [self beginDownload:item format:GROutputFormatTS photos:YES files:YES sub:(item.selectedSubtitleIndex >= 0 || autoSub)];
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"📱 تحميل MP4 (الأستوديو فقط)" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        [self beginDownload:item format:GROutputFormatMP4 photos:YES files:NO sub:NO];
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"إلغاء" style:UIAlertActionStyleCancel handler:nil]];
    [self presentSheet:sheet fromView:sender];
}

- (void)beginDownload:(GRMediaItem *)item format:(GROutputFormat)fmt photos:(BOOL)photos files:(BOOL)files sub:(BOOL)sub {
    BOOL hasSub = (sub && item.selectedSubtitleIndex >= 0 && item.selectedSubtitleIndex < (NSInteger)item.subtitles.count);
    [[GRDownloadManager sharedManager] startDownloadForItem:item
                                                   filename:item.sanitizedBaseFilename
                                               outputFormat:fmt
                                               saveToPhotos:photos
                                                saveToFiles:files
                                           downloadSubtitle:hasSub
                                              embedSubtitle:hasSub];
    self.tabControl.selectedSegmentIndex = 1;
    [self reloadData];
}

- (void)copyMenuTapped:(UIButton *)sender {
    if (sender.tag >= (NSInteger)self.mediaItems.count) return;
    GRMediaItem *item = self.mediaItems[sender.tag];

    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:@"نسخ الرابط"
                                                                   message:[item activeDownloadURL]
                                                            preferredStyle:UIAlertControllerStyleActionSheet];
    [sheet addAction:[UIAlertAction actionWithTitle:@"📋 نسخ الرابط المباشر" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        [UIPasteboard generalPasteboard].string = [item activeDownloadURL];
        [self showToast:@"تم نسخ الرابط المباشر ✓"];
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"💻 نسخ أمر FFmpeg (مع الـ Headers)" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        [UIPasteboard generalPasteboard].string = [item ffmpegCommandForOutput:GROutputFormatMP4];
        [self showToast:@"تم نسخ أمر FFmpeg ✓"];
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"🌐 نسخ أمر cURL (مع الـ Headers)" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        [UIPasteboard generalPasteboard].string = [item curlCommand];
        [self showToast:@"تم نسخ أمر cURL ✓"];
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"إلغاء" style:UIAlertActionStyleCancel handler:nil]];
    [self presentSheet:sheet fromView:sender];
}

- (void)openExternalTapped:(UIButton *)sender {
    if (sender.tag >= (NSInteger)self.mediaItems.count) return;
    GRMediaItem *item = self.mediaItems[sender.tag];
    NSString *encoded = [[item activeDownloadURL] stringByAddingPercentEncodingWithAllowedCharacters:[NSCharacterSet URLQueryAllowedCharacterSet]];

    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:@"تشغيل في تطبيق خارجي"
                                                                   message:nil
                                                            preferredStyle:UIAlertControllerStyleActionSheet];
    [sheet addAction:[UIAlertAction actionWithTitle:@"VLC Player" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        NSURL *u = [NSURL URLWithString:[NSString stringWithFormat:@"vlc-x-callback://x-callback-url/stream?url=%@", encoded]];
        if (u) [[UIApplication sharedApplication] openURL:u options:@{} completionHandler:nil];
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"Infuse" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        NSURL *u = [NSURL URLWithString:[NSString stringWithFormat:@"infuse://x-callback-url/play?url=%@", encoded]];
        if (u) [[UIApplication sharedApplication] openURL:u options:@{} completionHandler:nil];
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"nPlayer" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        NSURL *u = [NSURL URLWithString:[NSString stringWithFormat:@"nplayer-%@", [item activeDownloadURL]]];
        if (u) [[UIApplication sharedApplication] openURL:u options:@{} completionHandler:nil];
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"إلغاء" style:UIAlertActionStyleCancel handler:nil]];
    [self presentSheet:sheet fromView:sender];
}

- (void)pauseDownloadTapped:(UIButton *)sender {
    if (sender.tag < (NSInteger)self.downloadTasks.count) {
        [[GRDownloadManager sharedManager] pauseTask:self.downloadTasks[sender.tag].taskID];
    }
}

- (void)resumeDownloadTapped:(UIButton *)sender {
    if (sender.tag < (NSInteger)self.downloadTasks.count) {
        [[GRDownloadManager sharedManager] resumeTask:self.downloadTasks[sender.tag].taskID];
    }
}

- (void)cancelDownloadTapped:(UIButton *)sender {
    if (sender.tag < (NSInteger)self.downloadTasks.count) {
        [[GRDownloadManager sharedManager] cancelTask:self.downloadTasks[sender.tag].taskID];
    }
}

- (void)removeTaskTapped:(UIButton *)sender {
    if (sender.tag < (NSInteger)self.downloadTasks.count) {
        [[GRDownloadManager sharedManager] removeFinishedTask:self.downloadTasks[sender.tag].taskID];
    }
}

- (void)shareCompletedTapped:(UIButton *)sender {
    if (sender.tag >= (NSInteger)self.downloadTasks.count) return;
    GRDownloadTaskInfo *task = self.downloadTasks[sender.tag];
    if (!task.outputFilePath.length) return;
    NSURL *fileURL = [NSURL fileURLWithPath:task.outputFilePath];
    UIActivityViewController *avc = [[UIActivityViewController alloc] initWithActivityItems:@[fileURL] applicationActivities:nil];
    if (avc.popoverPresentationController) {
        avc.popoverPresentationController.sourceView = sender;
        avc.popoverPresentationController.sourceRect = sender.bounds;
    }
    [self presentViewController:avc animated:YES completion:nil];
}

- (void)showToast:(NSString *)message {
    UIAlertController *toast = [UIAlertController alertControllerWithTitle:nil message:message preferredStyle:UIAlertControllerStyleAlert];
    [self presentViewController:toast animated:YES completion:nil];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.1 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [toast dismissViewControllerAnimated:YES completion:nil];
    });
}

@end
