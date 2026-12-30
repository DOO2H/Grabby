#import <Foundation/Foundation.h>
#import <WebKit/WebKit.h>
#import "GRMediaItem.h"

NS_ASSUME_NONNULL_BEGIN

extern NSNotificationName const GRMediaItemsDidUpdateNotification;
extern NSString *const GRScriptHandlerName;

@interface GRWeakScriptMessageHandler : NSObject <WKScriptMessageHandler>
@property (nonatomic, weak) id<WKScriptMessageHandler> delegate;
- (instancetype)initWithDelegate:(id<WKScriptMessageHandler>)delegate;
@end

@interface GRMediaSniffer : NSObject <WKScriptMessageHandler>

+ (instancetype)sharedSniffer;
+ (NSString *)snifferJavaScript;

- (void)attachToConfiguration:(WKWebViewConfiguration *)configuration;
- (void)inspectNativeRequest:(NSURLRequest *)request response:(nullable NSURLResponse *)response;

- (NSArray<GRMediaItem *> *)detectedItems;
- (void)clearDetectedItems;
- (void)removeItemWithID:(NSString *)itemID;

@end

NS_ASSUME_NONNULL_END
