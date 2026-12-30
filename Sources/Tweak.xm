#import <UIKit/UIKit.h>
#import <WebKit/WebKit.h>
#import "GRRootPath.h"
#import "GRMediaSniffer.h"
#import "GRDownloadManager.h"
#import "GRFloatingButton.h"
#import "GRSheetViewController.h"

static BOOL gGrabbyEnabled = YES;
static GRFloatingButton *gFloatingButton = nil;

static void GRLoadPreferences(void) {
    NSDictionary *prefs = [GRRootPath loadPreferences];
    gGrabbyEnabled = prefs[@"enabled"] ? [prefs[@"enabled"] boolValue] : YES;
}

static UIWindow *GRFindKeyWindow(void) {
    for (UIScene *scene in [UIApplication sharedApplication].connectedScenes) {
        if (scene.activationState == UISceneActivationStateForegroundActive && [scene isKindOfClass:[UIWindowScene class]]) {
            UIWindowScene *ws = (UIWindowScene *)scene;
            for (UIWindow *w in ws.windows) {
                if (w.isKeyWindow) return w;
            }
            if (ws.windows.firstObject) return ws.windows.firstObject;
        }
    }
    return nil;
}

static UIViewController *GRTopViewController(UIViewController *root) {
    while (root.presentedViewController) {
        root = root.presentedViewController;
    }
    return root;
}

static void GRUpdateFloatingBadge(void) {
    if (!gFloatingButton) return;
    NSInteger mediaCount = [[GRMediaSniffer sharedSniffer] detectedItems].count;
    NSInteger activeDownloads = 0;
    for (GRDownloadTaskInfo *t in [[GRDownloadManager sharedManager] allTasks]) {
        if (t.state == GRDownloadStateDownloading || t.state == GRDownloadStateRemuxing || t.state == GRDownloadStatePreparing) {
            activeDownloads++;
        }
    }
    [gFloatingButton updateBadgeCount:mediaCount activeDownloads:activeDownloads];
}

static void GREnsureFloatingButtonAttached(void) {
    if (!gGrabbyEnabled) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        UIWindow *win = GRFindKeyWindow();
        if (!win) return;
        if (!gFloatingButton) {
            CGRect bounds = win.bounds;
            gFloatingButton = [[GRFloatingButton alloc] initWithFrame:CGRectMake(bounds.size.width - 130, bounds.size.height - 165, 118, 44)];
            gFloatingButton.onTap = ^{
                UIWindow *w = GRFindKeyWindow();
                UIViewController *top = GRTopViewController(w.rootViewController);
                if (top) {
                    [GRSheetViewController presentFromViewController:top];
                }
            };
        }
        if (gFloatingButton.superview != win) {
            [win addSubview:gFloatingButton];
        }
        [win bringSubviewToFront:gFloatingButton];
        GRUpdateFloatingBadge();
    });
}

%hook WKWebView

- (instancetype)initWithFrame:(CGRect)frame configuration:(WKWebViewConfiguration *)configuration {
    if (gGrabbyEnabled && configuration) {
        @try {
            [[GRMediaSniffer sharedSniffer] attachToConfiguration:configuration];
        } @catch (NSException *e) {
            NSLog(@"[Grabby] attachToConfiguration warning: %@", e);
        }
    }
    return %orig(frame, configuration);
}

%end

%hook NSURLSession

- (NSURLSessionDataTask *)dataTaskWithRequest:(NSURLRequest *)request completionHandler:(void (^)(NSData *data, NSURLResponse *response, NSError *error))completionHandler {
    if (!gGrabbyEnabled || !request || [request valueForHTTPHeaderField:@"X-Grabby-Internal"] != nil) {
        return %orig;
    }
    NSURLRequest *reqCopy = [request copy];
    if (completionHandler) {
        void (^wrapped)(NSData *, NSURLResponse *, NSError *) = ^(NSData *data, NSURLResponse *response, NSError *error) {
            if (!error && response) {
                [[GRMediaSniffer sharedSniffer] inspectNativeRequest:reqCopy response:response];
            }
            completionHandler(data, response, error);
        };
        return %orig(request, wrapped);
    } else {
        [[GRMediaSniffer sharedSniffer] inspectNativeRequest:reqCopy response:nil];
        return %orig;
    }
}

%end

%hook UIWindow

- (void)makeKeyAndVisible {
    %orig;
    if (gGrabbyEnabled) {
        GREnsureFloatingButtonAttached();
    }
}

%end

%ctor {
    @autoreleasepool {
        GRLoadPreferences();
        if (!gGrabbyEnabled) return;

        [[NSNotificationCenter defaultCenter] addObserverForName:GRMediaItemsDidUpdateNotification
                                                          object:nil
                                                           queue:[NSOperationQueue mainQueue]
                                                      usingBlock:^(NSNotification *note) {
            GREnsureFloatingButtonAttached();
            GRUpdateFloatingBadge();
            [gFloatingButton pulseHighlight];
        }];

        [[NSNotificationCenter defaultCenter] addObserverForName:GRDownloadTasksDidUpdateNotification
                                                          object:nil
                                                           queue:[NSOperationQueue mainQueue]
                                                      usingBlock:^(NSNotification *note) {
            GRUpdateFloatingBadge();
        }];

        [[NSNotificationCenter defaultCenter] addObserverForName:UIApplicationDidBecomeActiveNotification
                                                          object:nil
                                                           queue:[NSOperationQueue mainQueue]
                                                      usingBlock:^(NSNotification *note) {
            GRLoadPreferences();
            GREnsureFloatingButtonAttached();
        }];
    }
}
