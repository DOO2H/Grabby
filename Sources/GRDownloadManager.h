#import <Foundation/Foundation.h>
#import "GRMediaItem.h"

NS_ASSUME_NONNULL_BEGIN

extern NSNotificationName const GRDownloadTasksDidUpdateNotification;

@interface GRDownloadManager : NSObject

+ (instancetype)sharedManager;

- (GRDownloadTaskInfo *)startDownloadForItem:(GRMediaItem *)item
                                    filename:(NSString *)filename
                                outputFormat:(GROutputFormat)outputFormat
                                saveToPhotos:(BOOL)saveToPhotos
                                 saveToFiles:(BOOL)saveToFiles
                            downloadSubtitle:(BOOL)downloadSubtitle
                               embedSubtitle:(BOOL)embedSubtitle;

- (void)pauseTask:(NSString *)taskID;
- (void)resumeTask:(NSString *)taskID;
- (void)cancelTask:(NSString *)taskID;
- (void)removeFinishedTask:(NSString *)taskID;

- (NSArray<GRDownloadTaskInfo *> *)allTasks;

@end

NS_ASSUME_NONNULL_END
