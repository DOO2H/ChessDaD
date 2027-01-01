#import "../src/ios/CDAppProfile.h"
#import "CDLogViewController.h"
#import "../src/ios/CDLogger.h"

@interface CDLogViewController ()
@property (nonatomic, strong) UITextView *textView;
@property (nonatomic, copy) NSString *currentReport;
@end

@implementation CDLogViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"سجل التشخيص";
    self.view.backgroundColor = [UIColor systemBackgroundColor];

    // Toolbar buttons at top
    UIButton *copyBtn = [self makeActionButton:@"نسخ • Copy" color:[UIColor systemBlueColor] action:@selector(copyTapped)];
    UIButton *exportBtn = [self makeActionButton:@"تصدير • Export" color:[UIColor systemGreenColor] action:@selector(exportTapped)];
    UIButton *refreshBtn = [self makeActionButton:@"تحديث" color:[UIColor systemGrayColor] action:@selector(refreshReport)];
    UIButton *clearBtn = [self makeActionButton:@"مسح" color:[UIColor systemRedColor] action:@selector(clearTapped)];
    UIButton *safeBtn = [self makeActionButton:@"إعادة ضبط الاستراتيجيات ووضع الأمان • Reset strategies" color:[UIColor systemOrangeColor] action:@selector(resetSafeModeTapped)];

    UIStackView *bar = [[UIStackView alloc] initWithArrangedSubviews:@[copyBtn, exportBtn, refreshBtn, clearBtn]];
    safeBtn.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:safeBtn];
    bar.axis = UILayoutConstraintAxisHorizontal;
    bar.spacing = 8;
    bar.distribution = UIStackViewDistributionFillProportionally;
    bar.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:bar];

    self.textView = [[UITextView alloc] init];
    self.textView.editable = NO;
    self.textView.selectable = YES;
    self.textView.font = [UIFont monospacedSystemFontOfSize:11.5 weight:UIFontWeightRegular];
    self.textView.backgroundColor = [UIColor secondarySystemBackgroundColor];
    self.textView.textColor = [UIColor labelColor];
    self.textView.layer.cornerRadius = 10;
    self.textView.textContainerInset = UIEdgeInsetsMake(10, 10, 10, 10);
    self.textView.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:self.textView];

    UILayoutGuide *safe = self.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [bar.topAnchor constraintEqualToAnchor:safe.topAnchor constant:10],
        [bar.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:12],
        [bar.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-12],
        [bar.heightAnchor constraintEqualToConstant:38],

        [safeBtn.topAnchor constraintEqualToAnchor:bar.bottomAnchor constant:8],
        [safeBtn.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:12],
        [safeBtn.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-12],
        [safeBtn.heightAnchor constraintEqualToConstant:34],

        [self.textView.topAnchor constraintEqualToAnchor:safeBtn.bottomAnchor constant:10],
        [self.textView.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:12],
        [self.textView.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-12],
        [self.textView.bottomAnchor constraintEqualToAnchor:safe.bottomAnchor constant:-10],
    ]];

    [self refreshReport];
}

- (UIButton *)makeActionButton:(NSString *)title color:(UIColor *)color action:(SEL)action {
    UIButton *btn = [UIButton buttonWithType:UIButtonTypeSystem];
    [btn setTitle:title forState:UIControlStateNormal];
    [btn setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    btn.backgroundColor = color;
    btn.titleLabel.font = [UIFont systemFontOfSize:12.5 weight:UIFontWeightSemibold];
    btn.layer.cornerRadius = 8;
    [btn addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    return btn;
}

- (void)refreshReport {
    self.currentReport = [CDLogger buildDiagnosticReportWithJailbreakRoot:nil];
    self.textView.text = self.currentReport;
}

- (void)copyTapped {
    [self refreshReport];
    UIPasteboard.generalPasteboard.string = self.currentReport ?: @"";
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:@"تم النسخ • Copied"
                                                                message:@"تم نسخ سجل التشخيص بالكامل إلى الحافظة.\nDiagnostic log copied to clipboard."
                                                         preferredStyle:UIAlertControllerStyleAlert];
    [ac addAction:[UIAlertAction actionWithTitle:@"حسناً • OK" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:ac animated:YES completion:nil];
}

- (void)exportTapped {
    [self refreshReport];
    NSString *err = nil;
    NSString *path = [CDLogger exportDiagnosticReportWithJailbreakRoot:nil error:&err];
    NSMutableArray *items = [NSMutableArray array];
    if (path.length) {
        [items addObject:[NSURL fileURLWithPath:path]];
    }
    if (self.currentReport.length) {
        [items addObject:self.currentReport];
    }
    if (!items.count) return;
    UIActivityViewController *avc = [[UIActivityViewController alloc] initWithActivityItems:items applicationActivities:nil];
    if (avc.popoverPresentationController) {
        avc.popoverPresentationController.sourceView = self.view;
        avc.popoverPresentationController.sourceRect = CGRectMake(self.view.bounds.size.width / 2, 60, 1, 1);
    }
    [self presentViewController:avc animated:YES completion:nil];
}

- (void)resetSafeModeTapped {
    [CDLogger resetAllSafeModesWithJailbreakRoot:nil];
    [CDAppProfile resetProfilesWithJailbreakRoot:nil];
    [self refreshReport];
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:@"وضع الأمان • Safe mode"
                                                                message:@"تمت إعادة ضبط وضع الأمان لكل التطبيقات. أغلق التطبيق المستهدف وافتحه من جديد.\nSafe mode reset for all apps. Close and reopen the target app."
                                                         preferredStyle:UIAlertControllerStyleAlert];
    [ac addAction:[UIAlertAction actionWithTitle:@"حسناً • OK" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:ac animated:YES completion:nil];
}

- (void)clearTapped {
    [CDLogger clearLogsWithJailbreakRoot:nil];
    [self refreshReport];
}

@end
