#import "GRFloatingButton.h"

@interface GRFloatingButton ()
@property (nonatomic, strong) UIVisualEffectView *blurView;
@property (nonatomic, strong) UIImageView *iconView;
@property (nonatomic, strong) UILabel *titleLabel;
@property (nonatomic, strong) UILabel *badgeLabel;
@end

@implementation GRFloatingButton

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:CGRectMake(frame.origin.x, frame.origin.y, 118, 44)];
    if (self) {
        [self setupUI];
    }
    return self;
}

- (void)setupUI {
    self.backgroundColor = [UIColor clearColor];
    self.layer.shadowColor = [UIColor blackColor].CGColor;
    self.layer.shadowOpacity = 0.25;
    self.layer.shadowRadius = 10;
    self.layer.shadowOffset = CGSizeMake(0, 4);

    UIBlurEffect *blur = [UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemChromeMaterial];
    _blurView = [[UIVisualEffectView alloc] initWithEffect:blur];
    _blurView.frame = self.bounds;
    _blurView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    _blurView.layer.cornerRadius = 22;
    _blurView.layer.masksToBounds = YES;
    _blurView.layer.borderWidth = 1.0;
    _blurView.layer.borderColor = [[UIColor colorWithRed:0.15 green:0.55 blue:1.0 alpha:0.45] CGColor];
    [self addSubview:_blurView];

    UIImageSymbolConfiguration *symCfg = [UIImageSymbolConfiguration configurationWithPointSize:18 weight:UIImageSymbolWeightSemibold];
    _iconView = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"arrow.down.circle.fill" withConfiguration:symCfg]];
    _iconView.tintColor = [UIColor systemBlueColor];
    _iconView.frame = CGRectMake(12, 11, 22, 22);
    [_blurView.contentView addSubview:_iconView];

    _titleLabel = [[UILabel alloc] initWithFrame:CGRectMake(38, 0, 50, 44)];
    _titleLabel.text = @"Grabby";
    _titleLabel.font = [UIFont systemFontOfSize:13 weight:UIFontWeightBold];
    _titleLabel.textColor = [UIColor labelColor];
    [_blurView.contentView addSubview:_titleLabel];

    _badgeLabel = [[UILabel alloc] initWithFrame:CGRectMake(90, 11, 22, 22)];
    _badgeLabel.backgroundColor = [UIColor systemBlueColor];
    _badgeLabel.textColor = [UIColor whiteColor];
    _badgeLabel.font = [UIFont monospacedDigitSystemFontOfSize:12 weight:UIFontWeightBold];
    _badgeLabel.textAlignment = NSTextAlignmentCenter;
    _badgeLabel.layer.cornerRadius = 11;
    _badgeLabel.layer.masksToBounds = YES;
    _badgeLabel.text = @"0";
    [_blurView.contentView addSubview:_badgeLabel];

    UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(handleTap)];
    [self addGestureRecognizer:tap];

    UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(handlePan:)];
    [self addGestureRecognizer:pan];
}

- (void)handleTap {
    UIImpactFeedbackGenerator *haptic = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleMedium];
    [haptic impactOccurred];
    if (self.onTap) self.onTap();
}

- (void)handlePan:(UIPanGestureRecognizer *)pan {
    UIView *parent = self.superview;
    if (!parent) return;
    CGPoint translation = [pan translationInView:parent];
    CGPoint center = CGPointMake(self.center.x + translation.x, self.center.y + translation.y);

    CGFloat halfW = self.bounds.size.width / 2.0 + 8;
    CGFloat halfH = self.bounds.size.height / 2.0 + 48;
    center.x = MAX(halfW, MIN(parent.bounds.size.width - halfW, center.x));
    center.y = MAX(halfH, MIN(parent.bounds.size.height - halfH - 40, center.y));
    self.center = center;
    [pan setTranslation:CGPointZero inView:parent];

    if (pan.state == UIGestureRecognizerStateEnded) {
        BOOL snapRight = (self.center.x > parent.bounds.size.width / 2.0);
        CGFloat targetX = snapRight ? (parent.bounds.size.width - halfW) : halfW;
        [UIView animateWithDuration:0.32 delay:0 usingSpringWithDamping:0.75 initialSpringVelocity:0.5 options:UIViewAnimationOptionCurveEaseOut animations:^{
            self.center = CGPointMake(targetX, self.center.y);
        } completion:nil];
    }
}

- (void)updateBadgeCount:(NSInteger)mediaCount activeDownloads:(NSInteger)activeCount {
    dispatch_async(dispatch_get_main_queue(), ^{
        self.badgeLabel.text = [NSString stringWithFormat:@"%ld", (long)mediaCount];
        if (activeCount > 0) {
            self.badgeLabel.backgroundColor = [UIColor systemGreenColor];
            self.iconView.tintColor = [UIColor systemGreenColor];
        } else if (mediaCount > 0) {
            self.badgeLabel.backgroundColor = [UIColor systemBlueColor];
            self.iconView.tintColor = [UIColor systemBlueColor];
        } else {
            self.badgeLabel.backgroundColor = [UIColor systemGrayColor];
            self.iconView.tintColor = [UIColor secondaryLabelColor];
        }
        self.alpha = (mediaCount > 0 || activeCount > 0) ? 1.0 : 0.65;
    });
}

- (void)pulseHighlight {
    dispatch_async(dispatch_get_main_queue(), ^{
        [UIView animateWithDuration:0.18 animations:^{
            self.transform = CGAffineTransformMakeScale(1.08, 1.08);
        } completion:^(BOOL finished) {
            [UIView animateWithDuration:0.22 animations:^{
                self.transform = CGAffineTransformIdentity;
            }];
        }];
    });
}

@end
