#import "GRRootListController.h"

@implementation GRRootListController

- (NSArray *)specifiers {
    if (!_specifiers) {
        _specifiers = [self loadSpecifiersFromPlistName:@"Root" target:self];
    }
    return _specifiers;
}

- (void)clearTempCache {
    NSString *root = [NSTemporaryDirectory() stringByAppendingPathComponent:@"GrabbyTemp"];
    [[NSFileManager defaultManager] removeItemAtPath:root error:nil];

    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Grabby"
                                                                   message:@"تم تنظيف الملفات المؤقتة بنجاح ✓"
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"حسناً" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

@end
