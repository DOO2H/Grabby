#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

@interface GRFloatingButton : UIView

@property (nonatomic, copy, nullable) void (^onTap)(void);

- (void)updateBadgeCount:(NSInteger)mediaCount activeDownloads:(NSInteger)activeCount;
- (void)pulseHighlight;

@end

NS_ASSUME_NONNULL_END
