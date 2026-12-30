#import "GRDownloadManager.h"
#import "GRPlaylistParser.h"
#import "GRRootPath.h"
#import <UIKit/UIKit.h>
#import <Photos/Photos.h>
#import <UserNotifications/UserNotifications.h>
#import <spawn.h>
#import <sys/wait.h>
#import <signal.h>
#import <math.h>
#import <stdlib.h>
#import <string.h>

extern char **environ;

NSNotificationName const GRDownloadTasksDidUpdateNotification = @"GRDownloadTasksDidUpdateNotification";

static NSString *const kGRInternalHeaderKey = @"X-Grabby-Internal";

@interface GRTaskRuntime : NSObject
@property (nonatomic, strong) GRDownloadTaskInfo *info;
@property (atomic, assign) BOOL paused;
@property (atomic, assign) BOOL cancelled;
@property (nonatomic, strong) NSString *tempDir;
@property (nonatomic, strong) NSMutableArray<NSURLSessionTask *> *activeURLTasks;
@property (nonatomic, assign) NSTimeInterval lastTickTime;
@property (nonatomic, assign) long long lastTickBytes;
@property (nonatomic, assign) double smoothedSpeed;
@property (nonatomic, assign) pid_t ffmpegPID;
@end

@implementation GRTaskRuntime
- (instancetype)init {
    self = [super init];
    if (self) {
        _activeURLTasks = [NSMutableArray array];
        _ffmpegPID = -1;
    }
    return self;
}
@end

@interface GRDownloadManager ()
@property (nonatomic, strong) NSMutableArray<GRTaskRuntime *> *runtimes;
@property (nonatomic, strong) dispatch_queue_t stateQueue;
@property (nonatomic, strong) NSURLSession *downloadSession;
@property (nonatomic, assign) UIBackgroundTaskIdentifier bgTaskID;
@end

@implementation GRDownloadManager

+ (instancetype)sharedManager {
    static GRDownloadManager *mgr = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        mgr = [[GRDownloadManager alloc] init];
    });
    return mgr;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _runtimes = [NSMutableArray array];
        _stateQueue = dispatch_queue_create("com.grabby.download.state", DISPATCH_QUEUE_SERIAL);
        _bgTaskID = UIBackgroundTaskInvalid;

        NSURLSessionConfiguration *cfg = [NSURLSessionConfiguration defaultSessionConfiguration];
        cfg.timeoutIntervalForRequest = 25.0;
        cfg.timeoutIntervalForResource = 60.0 * 60.0 * 3.0;
        cfg.HTTPMaximumConnectionsPerHost = 12;
        cfg.waitsForConnectivity = YES;
        cfg.HTTPAdditionalHeaders = @{ kGRInternalHeaderKey: @"1" };
        _downloadSession = [NSURLSession sessionWithConfiguration:cfg];
    }
    return self;
}

- (NSInteger)parallelConnectionsLimit {
    NSDictionary *prefs = [GRRootPath loadPreferences];
    NSNumber *num = prefs[@"parallelConnections"];
    NSInteger val = num ? [num integerValue] : 6;
    if (val < 2) val = 2;
    if (val > 8) val = 8;
    return val;
}

- (void)beginBackgroundProtection {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (self.bgTaskID == UIBackgroundTaskInvalid) {
            self.bgTaskID = [[UIApplication sharedApplication] beginBackgroundTaskWithName:@"GrabbyDownloadTask" expirationHandler:^{
                if (self.bgTaskID != UIBackgroundTaskInvalid) {
                    [[UIApplication sharedApplication] endBackgroundTask:self.bgTaskID];
                    self.bgTaskID = UIBackgroundTaskInvalid;
                }
            }];
        }
    });
}

- (void)endBackgroundProtectionIfIdle {
    dispatch_async(self.stateQueue, ^{
        BOOL hasActive = NO;
        for (GRTaskRuntime *rt in self.runtimes) {
            if (rt.info.state == GRDownloadStatePreparing ||
                rt.info.state == GRDownloadStateDownloading ||
                rt.info.state == GRDownloadStateRemuxing) {
                hasActive = YES;
                break;
            }
        }
        if (!hasActive) {
            dispatch_async(dispatch_get_main_queue(), ^{
                if (self.bgTaskID != UIBackgroundTaskInvalid) {
                    [[UIApplication sharedApplication] endBackgroundTask:self.bgTaskID];
                    self.bgTaskID = UIBackgroundTaskInvalid;
                }
            });
        }
    });
}

- (void)notifyUpdate {
    dispatch_async(dispatch_get_main_queue(), ^{
        [[NSNotificationCenter defaultCenter] postNotificationName:GRDownloadTasksDidUpdateNotification object:nil];
    });
}

- (void)updateSpeedMetricsForRuntime:(GRTaskRuntime *)rt bytesAdded:(long long)delta {
    @synchronized (rt) {
        rt.info.downloadedBytes += delta;
        NSTimeInterval now = CFAbsoluteTimeGetCurrent();
        if (rt.lastTickTime == 0) {
            rt.lastTickTime = now;
            rt.lastTickBytes = rt.info.downloadedBytes;
            return;
        }
        NSTimeInterval dt = now - rt.lastTickTime;
        if (dt >= 0.45) {
            long long dBytes = rt.info.downloadedBytes - rt.lastTickBytes;
            double instantSpeed = (dt > 0) ? ((double)dBytes / dt) : 0;
            if (rt.smoothedSpeed <= 0) {
                rt.smoothedSpeed = instantSpeed;
            } else {
                rt.smoothedSpeed = (rt.smoothedSpeed * 0.65) + (instantSpeed * 0.35);
            }
            rt.info.speedBytesPerSec = rt.smoothedSpeed;

            if (rt.info.totalBytes > 0 && rt.smoothedSpeed > 1.0) {
                long long remaining = MAX(0, rt.info.totalBytes - rt.info.downloadedBytes);
                rt.info.etaSeconds = (double)remaining / rt.smoothedSpeed;
            } else if (rt.info.totalSegments > 0 && rt.info.completedSegments > 0) {
                double progress = (double)rt.info.completedSegments / (double)rt.info.totalSegments;
                if (progress > 0.01 && rt.smoothedSpeed > 1.0) {
                    double estTotal = (double)rt.info.downloadedBytes / progress;
                    rt.info.etaSeconds = MAX(0, (estTotal - rt.info.downloadedBytes) / rt.smoothedSpeed);
                }
            }
            rt.lastTickTime = now;
            rt.lastTickBytes = rt.info.downloadedBytes;
            [self notifyUpdate];
        }
    }
}

- (NSMutableURLRequest *)buildRequest:(NSString *)urlStr headers:(NSDictionary<NSString *, NSString *> *)headers {
    NSURL *url = [NSURL URLWithString:urlStr];
    if (!url) return nil;
    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:url];
    [req setValue:@"1" forHTTPHeaderField:kGRInternalHeaderKey];
    [headers enumerateKeysAndObjectsUsingBlock:^(NSString *k, NSString *v, BOOL *stop) {
        if (k.length && v.length) [req setValue:v forHTTPHeaderField:k];
    }];
    if (![req valueForHTTPHeaderField:@"User-Agent"]) {
        [req setValue:@"Mozilla/5.0 (iPhone; CPU iPhone OS 16_6 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/16.6 Mobile/15E148 Safari/604.1" forHTTPHeaderField:@"User-Agent"];
    }
    return req;
}

- (GRDownloadTaskInfo *)startDownloadForItem:(GRMediaItem *)item
                                    filename:(NSString *)filename
                                outputFormat:(GROutputFormat)outputFormat
                                saveToPhotos:(BOOL)saveToPhotos
                                 saveToFiles:(BOOL)saveToFiles
                            downloadSubtitle:(BOOL)downloadSubtitle
                               embedSubtitle:(BOOL)embedSubtitle {
    GRDownloadTaskInfo *info = [[GRDownloadTaskInfo alloc] init];
    info.taskID = [[NSUUID UUID] UUIDString];
    info.mediaItem = item;
    info.filename = [GRMediaItem sanitizeFilename:filename.length ? filename : item.sanitizedBaseFilename];
    info.outputFormat = outputFormat;
    info.saveToPhotos = (item.format == GRMediaFormatAudio) ? NO : saveToPhotos;
    info.saveToFiles = (item.format == GRMediaFormatAudio) ? YES : saveToFiles;
    info.downloadSubtitle = downloadSubtitle;
    info.embedSubtitle = embedSubtitle;
    info.state = GRDownloadStatePreparing;
    info.statusMessage = @"جاري تجهيز الاتصال...";

    GRTaskRuntime *rt = [[GRTaskRuntime alloc] init];
    rt.info = info;
    rt.tempDir = [GRRootPath temporaryDirectoryForTaskID:info.taskID];

    dispatch_sync(self.stateQueue, ^{
        [self.runtimes insertObject:rt atIndex:0];
    });

    [self beginBackgroundProtection];
    [self notifyUpdate];

    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        [self executeRuntime:rt];
    });

    return info;
}

- (void)executeRuntime:(GRTaskRuntime *)rt {
    GRMediaItem *item = rt.info.mediaItem;

    if (item.isDRMProtected) {
        [self failRuntime:rt message:(item.drmReason ?: @"المحتوى محمي بتقنية DRM ولا يمكن تحميله")];
        return;
    }

    NSString *subPath = nil;
    if (rt.info.downloadSubtitle && item.selectedSubtitleIndex >= 0 && item.selectedSubtitleIndex < (NSInteger)item.subtitles.count) {
        GRSubtitleTrack *sub = item.subtitles[item.selectedSubtitleIndex];
        subPath = [self downloadSubtitleSync:sub headers:item.headers filename:rt.info.filename tempDir:rt.tempDir];
        rt.info.subtitleFilePath = subPath;
    }

    if (rt.cancelled) return;

    if (item.format == GRMediaFormatHLS) {
        [self executeHLSDownload:rt subtitlePath:subPath];
    } else if (item.format == GRMediaFormatDASH) {
        [self executeFFmpegStreamDownload:rt url:[item activeDownloadURL] subtitlePath:subPath];
    } else {
        [self executeDirectDownload:rt subtitlePath:subPath];
    }
}

#pragma mark - Subtitle Download & VTT->SRT Conversion

- (nullable NSString *)downloadSubtitleSync:(GRSubtitleTrack *)sub
                                    headers:(NSDictionary<NSString *, NSString *> *)headers
                                   filename:(NSString *)baseName
                                    tempDir:(NSString *)tempDir {
    NSMutableURLRequest *req = [self buildRequest:sub.url headers:headers];
    if (!req) return nil;

    dispatch_semaphore_t sem = dispatch_semaphore_create(0);
    __block NSData *subData = nil;
    NSURLSessionDataTask *t = [self.downloadSession dataTaskWithRequest:req completionHandler:^(NSData *data, NSURLResponse *resp, NSError *err) {
        if (!err && data.length > 0) subData = data;
        dispatch_semaphore_signal(sem);
    }];
    [t resume];
    dispatch_semaphore_wait(sem, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(20 * NSEC_PER_SEC)));

    if (!subData.length) return nil;
    NSString *text = [[NSString alloc] initWithData:subData encoding:NSUTF8StringEncoding];
    if (!text) return nil;

    NSString *srtText = text;
    if ([text hasPrefix:@"WEBVTT"] || [sub.format.lowercaseString isEqualToString:@"vtt"]) {
        srtText = [self convertVTTToSRT:text];
    }

    NSString *outSub = [[GRRootPath downloadsDirectory] stringByAppendingPathComponent:[NSString stringWithFormat:@"%@.srt", baseName]];
    [srtText writeToFile:outSub atomically:YES encoding:NSUTF8StringEncoding error:nil];
    return outSub;
}

- (NSString *)convertVTTToSRT:(NSString *)vtt {
    NSArray<NSString *> *lines = [vtt componentsSeparatedByCharactersInSet:[NSCharacterSet newlineCharacterSet]];
    NSMutableString *srt = [NSMutableString string];
    NSInteger cueIndex = 1;
    BOOL inCue = NO;

    for (NSString *raw in lines) {
        NSString *line = [raw stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if ([line hasPrefix:@"WEBVTT"] || [line hasPrefix:@"NOTE"] || [line hasPrefix:@"STYLE"]) continue;
        if ([line containsString:@"-->"]) {
            if (inCue) [srt appendString:@"\n"];
            NSString *fixed = [line stringByReplacingOccurrencesOfString:@"." withString:@","];
            NSArray<NSString *> *tokens = [fixed componentsSeparatedByString:@" "];
            if (tokens.count >= 3) {
                fixed = [NSString stringWithFormat:@"%@ %@ %@", tokens[0], tokens[1], tokens[2]];
            }
            [srt appendFormat:@"%ld\n%@\n", (long)cueIndex++, fixed];
            inCue = YES;
        } else if (inCue) {
            if (!line.length) {
                [srt appendString:@"\n"];
                inCue = NO;
            } else {
                [srt appendFormat:@"%@\n", line];
            }
        }
    }
    return srt;
}

#pragma mark - High-Speed Parallel HLS Downloader

- (void)executeHLSDownload:(GRTaskRuntime *)rt subtitlePath:(nullable NSString *)subPath {
    GRMediaItem *item = rt.info.mediaItem;
    NSString *targetURL = [item activeDownloadURL];

    rt.info.statusMessage = @"جاري تحليل قائمة البث HLS...";
    [self notifyUpdate];

    dispatch_semaphore_t parseSem = dispatch_semaphore_create(0);
    __block GRHLSParseResult *hls = nil;
    __block NSError *parseErr = nil;

    [GRPlaylistParser fetchHLSSegmentsForURL:targetURL headers:item.headers completion:^(GRHLSParseResult *res, NSError *err) {
        hls = res;
        parseErr = err;
        dispatch_semaphore_signal(parseSem);
    }];
    dispatch_semaphore_wait(parseSem, DISPATCH_TIME_FOREVER);

    if (rt.cancelled) return;
    if (parseErr || !hls) {
        [self failRuntime:rt message:@"تعذر قراءة قائمة التشغيل HLS"];
        return;
    }
    if (hls.isDRMProtected) {
        [self failRuntime:rt message:(hls.drmReason ?: @"البث محمي بتقنية DRM ولا يمكن تحميله")];
        return;
    }

    if (hls.isMasterPlaylist && hls.variants.count > 0) {
        NSString *subURL = hls.variants.firstObject.url;
        dispatch_semaphore_t subSem = dispatch_semaphore_create(0);
        [GRPlaylistParser fetchHLSSegmentsForURL:subURL headers:item.headers completion:^(GRHLSParseResult *res, NSError *err) {
            hls = res;
            parseErr = err;
            dispatch_semaphore_signal(subSem);
        }];
        dispatch_semaphore_wait(subSem, DISPATCH_TIME_FOREVER);
        if (parseErr || !hls || hls.segmentURLs.count == 0) {
            [self failRuntime:rt message:@"تعذر جلب مقاطع الجودة المختارة"];
            return;
        }
        if (hls.isDRMProtected) {
            [self failRuntime:rt message:(hls.drmReason ?: @"البث محمي بتقنية DRM")];
            return;
        }
    }

    NSArray<NSString *> *segments = hls.segmentURLs;
    if (segments.count == 0) {
        [self executeFFmpegStreamDownload:rt url:targetURL subtitlePath:subPath];
        return;
    }

    rt.info.state = GRDownloadStateDownloading;
    rt.info.totalSegments = (NSInteger)segments.count;
    rt.info.completedSegments = 0;
    rt.info.statusMessage = @"جاري التحميل السريع متعدد الاتصالات...";
    [self notifyUpdate];

    NSString *initPath = nil;
    if (hls.mapSegmentURL.length > 0) {
        initPath = [rt.tempDir stringByAppendingPathComponent:@"init.mp4"];
        [self downloadSingleFileWithRetry:hls.mapSegmentURL headers:item.headers destPath:initPath runtime:rt maxRetries:4];
    }

    NSInteger maxConcurrent = [self parallelConnectionsLimit];
    dispatch_semaphore_t concurrencySem = dispatch_semaphore_create(maxConcurrent);
    dispatch_group_t group = dispatch_group_create();
    __block BOOL fatalFailure = NO;
    __block NSString *failureReason = nil;

    for (NSUInteger idx = 0; idx < segments.count; idx++) {
        if (rt.cancelled || fatalFailure) break;

        while (rt.paused && !rt.cancelled) {
            [NSThread sleepForTimeInterval:0.25];
        }
        if (rt.cancelled) break;

        dispatch_semaphore_wait(concurrencySem, DISPATCH_TIME_FOREVER);
        if (rt.cancelled || fatalFailure) {
            dispatch_semaphore_signal(concurrencySem);
            break;
        }

        NSString *segURL = segments[idx];
        NSString *segPath = [rt.tempDir stringByAppendingPathComponent:[NSString stringWithFormat:@"seg_%06lu.ts", (unsigned long)idx]];

        dispatch_group_enter(group);
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            BOOL ok = [self downloadSingleFileWithRetry:segURL headers:item.headers destPath:segPath runtime:rt maxRetries:5];
            if (!ok && !rt.cancelled) {
                fatalFailure = YES;
                failureReason = [NSString stringWithFormat:@"فشل تحميل المقطع رقم %lu بعد عدة محاولات", (unsigned long)(idx + 1)];
            } else if (ok) {
                @synchronized (rt) {
                    rt.info.completedSegments += 1;
                    rt.info.progress = (double)rt.info.completedSegments / (double)segments.count * 0.92;
                }
                [self notifyUpdate];
            }
            dispatch_semaphore_signal(concurrencySem);
            dispatch_group_leave(group);
        });
    }

    dispatch_group_wait(group, DISPATCH_TIME_FOREVER);

    if (rt.cancelled) {
        [self cleanupRuntimeTemp:rt];
        [self endBackgroundProtectionIfIdle];
        return;
    }

    if (fatalFailure) {
        [self failRuntime:rt message:(failureReason ?: @"انقطع الاتصال أثناء التحميل")];
        return;
    }

    rt.info.state = GRDownloadStateRemuxing;
    rt.info.progress = 0.94;
    rt.info.statusMessage = @"جاري دمج المقاطع وتجهيز الملف...";
    [self notifyUpdate];

    NSString *stitchedTS = [rt.tempDir stringByAppendingPathComponent:@"merged.ts"];
    [[NSFileManager defaultManager] createFileAtPath:stitchedTS contents:nil attributes:nil];
    NSFileHandle *outHandle = [NSFileHandle fileHandleForWritingAtPath:stitchedTS];

    if (initPath && [[NSFileManager defaultManager] fileExistsAtPath:initPath]) {
        NSData *initData = [NSData dataWithContentsOfFile:initPath];
        if (initData) [outHandle writeData:initData];
    }

    for (NSUInteger idx = 0; idx < segments.count; idx++) {
        @autoreleasepool {
            NSString *segPath = [rt.tempDir stringByAppendingPathComponent:[NSString stringWithFormat:@"seg_%06lu.ts", (unsigned long)idx]];
            NSData *segData = [NSData dataWithContentsOfFile:segPath];
            if (segData.length > 0) {
                [outHandle writeData:segData];
            }
            [[NSFileManager defaultManager] removeItemAtPath:segPath error:nil];
        }
    }
    [outHandle closeFile];

    NSString *separateAudioPath = nil;
    if (item.variants.count > 0 && item.selectedVariantIndex >= 0 && item.selectedVariantIndex < (NSInteger)item.variants.count) {
        NSString *audioM3U8 = item.variants[item.selectedVariantIndex].audioURL;
        if (audioM3U8.length > 0) {
            separateAudioPath = [self downloadAudioHLSTrack:audioM3U8 headers:item.headers runtime:rt];
        }
    }

    [self finalizeOutputFromInputFile:stitchedTS
                           audioTrack:separateAudioPath
                         subtitlePath:subPath
                              runtime:rt];
}

- (nullable NSString *)downloadAudioHLSTrack:(NSString *)audioPlaylistURL headers:(NSDictionary<NSString *, NSString *> *)headers runtime:(GRTaskRuntime *)rt {
    dispatch_semaphore_t sem = dispatch_semaphore_create(0);
    __block GRHLSParseResult *res = nil;
    [GRPlaylistParser fetchHLSSegmentsForURL:audioPlaylistURL headers:headers completion:^(GRHLSParseResult *r, NSError *e) {
        res = r;
        dispatch_semaphore_signal(sem);
    }];
    dispatch_semaphore_wait(sem, DISPATCH_TIME_FOREVER);
    if (!res || res.segmentURLs.count == 0) return nil;

    NSString *audioOut = [rt.tempDir stringByAppendingPathComponent:@"audio_track.aac"];
    [[NSFileManager defaultManager] createFileAtPath:audioOut contents:nil attributes:nil];
    NSFileHandle *fh = [NSFileHandle fileHandleForWritingAtPath:audioOut];
    for (NSUInteger i = 0; i < res.segmentURLs.count; i++) {
        if (rt.cancelled) break;
        NSString *p = [rt.tempDir stringByAppendingPathComponent:[NSString stringWithFormat:@"aud_%lu.ts", (unsigned long)i]];
        if ([self downloadSingleFileWithRetry:res.segmentURLs[i] headers:headers destPath:p runtime:rt maxRetries:4]) {
            NSData *d = [NSData dataWithContentsOfFile:p];
            if (d) [fh writeData:d];
            [[NSFileManager defaultManager] removeItemAtPath:p error:nil];
        }
    }
    [fh closeFile];
    return audioOut;
}

- (BOOL)downloadSingleFileWithRetry:(NSString *)urlStr
                            headers:(NSDictionary<NSString *, NSString *> *)headers
                           destPath:(NSString *)destPath
                            runtime:(GRTaskRuntime *)rt
                         maxRetries:(NSInteger)maxRetries {
    for (NSInteger attempt = 0; attempt <= maxRetries; attempt++) {
        if (rt.cancelled) return NO;
        while (rt.paused && !rt.cancelled) {
            [NSThread sleepForTimeInterval:0.25];
        }
        if (rt.cancelled) return NO;

        NSMutableURLRequest *req = [self buildRequest:urlStr headers:headers];
        if (!req) return NO;

        dispatch_semaphore_t sem = dispatch_semaphore_create(0);
        __block BOOL success = NO;
        __block long long receivedBytes = 0;

        NSURLSessionDataTask *task = [self.downloadSession dataTaskWithRequest:req completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
            NSInteger status = [response isKindOfClass:[NSHTTPURLResponse class]] ? ((NSHTTPURLResponse *)response).statusCode : 200;
            if (!error && status >= 200 && status < 300 && data.length > 0) {
                if ([data writeToFile:destPath atomically:YES]) {
                    receivedBytes = (long long)data.length;
                    success = YES;
                }
            }
            dispatch_semaphore_signal(sem);
        }];

        @synchronized (rt.activeURLTasks) { [rt.activeURLTasks addObject:task]; }
        [task resume];
        dispatch_semaphore_wait(sem, DISPATCH_TIME_FOREVER);
        @synchronized (rt.activeURLTasks) { [rt.activeURLTasks removeObject:task]; }

        if (success) {
            [self updateSpeedMetricsForRuntime:rt bytesAdded:receivedBytes];
            return YES;
        }

        if (attempt < maxRetries && !rt.cancelled) {
            @synchronized (rt) { rt.info.retryCount += 1; }
            double backoff = MIN(5.0, 0.6 * pow(1.8, (double)attempt));
            [NSThread sleepForTimeInterval:backoff];
        }
    }
    return NO;
}

#pragma mark - High-Speed Multi-Range Direct Downloader

- (void)executeDirectDownload:(GRTaskRuntime *)rt subtitlePath:(nullable NSString *)subPath {
    GRMediaItem *item = rt.info.mediaItem;
    NSString *urlStr = [item activeDownloadURL];

    NSMutableURLRequest *headReq = [self buildRequest:urlStr headers:item.headers];
    headReq.HTTPMethod = @"HEAD";

    dispatch_semaphore_t headSem = dispatch_semaphore_create(0);
    __block long long contentLength = item.estimatedSizeBytes;
    __block BOOL supportsRanges = NO;

    NSURLSessionDataTask *headTask = [self.downloadSession dataTaskWithRequest:headReq completionHandler:^(NSData *d, NSURLResponse *resp, NSError *err) {
        if ([resp isKindOfClass:[NSHTTPURLResponse class]]) {
            NSHTTPURLResponse *http = (NSHTTPURLResponse *)resp;
            if (http.expectedContentLength > 0) contentLength = http.expectedContentLength;
            NSString *acceptRanges = http.allHeaderFields[@"Accept-Ranges"] ?: http.allHeaderFields[@"accept-ranges"];
            if ([acceptRanges.lowercaseString containsString:@"bytes"]) {
                supportsRanges = YES;
            }
        }
        dispatch_semaphore_signal(headSem);
    }];
    [headTask resume];
    dispatch_semaphore_wait(headSem, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(15 * NSEC_PER_SEC)));

    if (rt.cancelled) return;

    rt.info.state = GRDownloadStateDownloading;
    rt.info.totalBytes = contentLength;
    rt.info.statusMessage = supportsRanges ? @"جاري التحميل المسرّع متعدد الأجزاء..." : @"جاري التحميل المباشر...";
    [self notifyUpdate];

    NSString *ext = [NSURL URLWithString:urlStr].pathExtension.lowercaseString;
    if (!ext.length || ext.length > 5) {
        ext = (item.format == GRMediaFormatAudio) ? @"m4a" : @"mp4";
    }
    NSString *tempMediaPath = [rt.tempDir stringByAppendingPathComponent:[NSString stringWithFormat:@"direct.%@", ext]];

    if (supportsRanges && contentLength > 4 * 1024 * 1024) {
        NSInteger chunks = [self parallelConnectionsLimit];
        long long chunkSize = contentLength / chunks;
        rt.info.totalSegments = (NSInteger)chunks;

        dispatch_group_t group = dispatch_group_create();
        __block BOOL chunkFailed = NO;

        for (NSInteger i = 0; i < chunks; i++) {
            long long start = i * chunkSize;
            long long end = (i == chunks - 1) ? (contentLength - 1) : ((i + 1) * chunkSize - 1);
            NSString *chunkPath = [rt.tempDir stringByAppendingPathComponent:[NSString stringWithFormat:@"chunk_%ld.part", (long)i]];

            dispatch_group_enter(group);
            dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
                BOOL ok = [self downloadRangeStart:start end:end url:urlStr headers:item.headers destPath:chunkPath runtime:rt];
                if (!ok) {
                    chunkFailed = YES;
                } else {
                    @synchronized (rt) {
                        rt.info.completedSegments += 1;
                    }
                }
                dispatch_group_leave(group);
            });
        }
        dispatch_group_wait(group, DISPATCH_TIME_FOREVER);

        if (rt.cancelled) {
            [self cleanupRuntimeTemp:rt];
            [self endBackgroundProtectionIfIdle];
            return;
        }

        if (!chunkFailed) {
            rt.info.state = GRDownloadStateRemuxing;
            rt.info.progress = 0.95;
            rt.info.statusMessage = @"جاري تجميع الأجزاء...";
            [self notifyUpdate];

            [[NSFileManager defaultManager] createFileAtPath:tempMediaPath contents:nil attributes:nil];
            NSFileHandle *outFH = [NSFileHandle fileHandleForWritingAtPath:tempMediaPath];
            for (NSInteger i = 0; i < chunks; i++) {
                @autoreleasepool {
                    NSString *chunkPath = [rt.tempDir stringByAppendingPathComponent:[NSString stringWithFormat:@"chunk_%ld.part", (long)i]];
                    NSFileHandle *inFH = [NSFileHandle fileHandleForReadingAtPath:chunkPath];
                    NSData *buf = nil;
                    while ((buf = [inFH readDataOfLength:1024 * 1024]).length > 0) {
                        [outFH writeData:buf];
                    }
                    [inFH closeFile];
                    [[NSFileManager defaultManager] removeItemAtPath:chunkPath error:nil];
                }
            }
            [outFH closeFile];

            [self finalizeOutputFromInputFile:tempMediaPath audioTrack:nil subtitlePath:subPath runtime:rt];
            return;
        }
        rt.info.downloadedBytes = 0;
        rt.info.completedSegments = 0;
        rt.info.totalSegments = 0;
    }

    BOOL ok = [self downloadRangeStart:0 end:(contentLength > 0 ? contentLength - 1 : -1) url:urlStr headers:item.headers destPath:tempMediaPath runtime:rt];
    if (rt.cancelled) {
        [self cleanupRuntimeTemp:rt];
        [self endBackgroundProtectionIfIdle];
        return;
    }
    if (!ok) {
        [self failRuntime:rt message:@"تعذر إكمال التحميل بعد عدة محاولات اتصال"];
        return;
    }

    [self finalizeOutputFromInputFile:tempMediaPath audioTrack:nil subtitlePath:subPath runtime:rt];
}

- (BOOL)downloadRangeStart:(long long)rangeStart
                       end:(long long)rangeEnd
                       url:(NSString *)urlStr
                   headers:(NSDictionary<NSString *, NSString *> *)headers
                  destPath:(NSString *)destPath
                   runtime:(GRTaskRuntime *)rt {
    __block long long currentOffset = 0;
    [[NSFileManager defaultManager] createFileAtPath:destPath contents:nil attributes:nil];

    for (NSInteger attempt = 0; attempt <= 5; attempt++) {
        if (rt.cancelled) return NO;
        while (rt.paused && !rt.cancelled) {
            [NSThread sleepForTimeInterval:0.25];
        }
        if (rt.cancelled) return NO;

        NSMutableURLRequest *req = [self buildRequest:urlStr headers:headers];
        if (!req) return NO;

        long long reqStart = rangeStart + currentOffset;
        if (rangeEnd >= reqStart) {
            [req setValue:[NSString stringWithFormat:@"bytes=%lld-%lld", reqStart, rangeEnd] forHTTPHeaderField:@"Range"];
        } else if (reqStart > 0) {
            [req setValue:[NSString stringWithFormat:@"bytes=%lld-", reqStart] forHTTPHeaderField:@"Range"];
        }

        dispatch_semaphore_t sem = dispatch_semaphore_create(0);
        __block BOOL success = NO;

        NSURLSessionDownloadTask *dlTask = [self.downloadSession downloadTaskWithRequest:req completionHandler:^(NSURL *location, NSURLResponse *response, NSError *error) {
            NSInteger status = [response isKindOfClass:[NSHTTPURLResponse class]] ? ((NSHTTPURLResponse *)response).statusCode : 200;
            if (!error && location && (status == 200 || status == 206)) {
                NSFileHandle *inFH = [NSFileHandle fileHandleForReadingFromURL:location error:nil];
                NSFileHandle *outFH = [NSFileHandle fileHandleForWritingAtPath:destPath];
                [outFH seekToEndOfFile];
                long long written = 0;
                NSData *buf = nil;
                while ((buf = [inFH readDataOfLength:512 * 1024]).length > 0) {
                    [outFH writeData:buf];
                    written += (long long)buf.length;
                    [self updateSpeedMetricsForRuntime:rt bytesAdded:(long long)buf.length];
                    if (rt.info.totalBytes > 0) {
                        rt.info.progress = MIN(0.93, (double)rt.info.downloadedBytes / (double)rt.info.totalBytes * 0.93);
                    }
                }
                [inFH closeFile];
                [outFH closeFile];
                currentOffset += written;
                if (rangeEnd < 0 || (rangeStart + currentOffset) > rangeEnd) {
                    success = YES;
                }
            }
            dispatch_semaphore_signal(sem);
        }];

        @synchronized (rt.activeURLTasks) { [rt.activeURLTasks addObject:dlTask]; }
        [dlTask resume];
        dispatch_semaphore_wait(sem, DISPATCH_TIME_FOREVER);
        @synchronized (rt.activeURLTasks) { [rt.activeURLTasks removeObject:dlTask]; }

        if (success) return YES;
        if (attempt < 5 && !rt.cancelled) {
            @synchronized (rt) { rt.info.retryCount += 1; }
            [NSThread sleepForTimeInterval:MIN(5.0, 0.8 * (attempt + 1))];
        }
    }
    return NO;
}

#pragma mark - FFmpeg Stream & Remux Engine

- (void)executeFFmpegStreamDownload:(GRTaskRuntime *)rt url:(NSString *)streamURL subtitlePath:(nullable NSString *)subPath {
    NSString *ffmpeg = [GRRootPath ffmpegPath];
    if (!ffmpeg) {
        [self failRuntime:rt message:@"لتحميل بثوث DASH يجب تثبيت حزمة ffmpeg من Sileo/Zebra"];
        return;
    }

    rt.info.state = GRDownloadStateDownloading;
    rt.info.statusMessage = @"جاري تحميل ودمج البث عبر FFmpeg...";
    [self notifyUpdate];

    NSString *ext = (rt.info.outputFormat == GROutputFormatTS) ? @"ts" : @"mp4";
    NSString *tempOut = [rt.tempDir stringByAppendingPathComponent:[NSString stringWithFormat:@"stream.%@", ext]];

    NSMutableArray<NSString *> *args = [NSMutableArray arrayWithObjects:ffmpeg, @"-y", @"-reconnect", @"1", @"-reconnect_streamed", @"1", @"-reconnect_delay_max", @"5", nil];
    NSMutableString *hdrBlob = [NSMutableString string];
    [rt.info.mediaItem.headers enumerateKeysAndObjectsUsingBlock:^(NSString *k, NSString *v, BOOL *stop) {
        if (k.length && v.length) [hdrBlob appendFormat:@"%@: %@\r\n", k, v];
    }];
    if (hdrBlob.length > 0) {
        [args addObject:@"-headers"];
        [args addObject:hdrBlob];
    }
    [args addObjectsFromArray:@[@"-i", streamURL, @"-c", @"copy", tempOut]];

    int exitCode = [self runFFmpegArgs:args runtime:rt];
    if (rt.cancelled) {
        [self cleanupRuntimeTemp:rt];
        [self endBackgroundProtectionIfIdle];
        return;
    }
    if (exitCode != 0 || ![[NSFileManager defaultManager] fileExistsAtPath:tempOut]) {
        [self failRuntime:rt message:@"فشل FFmpeg في جلب البث (قد يكون الرابط منتهي الصلاحية)"];
        return;
    }
    [self finalizeOutputFromInputFile:tempOut audioTrack:nil subtitlePath:subPath runtime:rt];
}

- (int)runFFmpegArgs:(NSArray<NSString *> *)args runtime:(GRTaskRuntime *)rt {
    if (args.count == 0) return -1;
    NSUInteger count = args.count;
    char **argv = (char **)calloc(count + 1, sizeof(char *));
    for (NSUInteger i = 0; i < count; i++) {
        argv[i] = strdup(args[i].UTF8String);
    }
    argv[count] = NULL;

    pid_t pid = -1;
    int status = -1;
    int spawnRes = posix_spawn(&pid, argv[0], NULL, NULL, argv, environ);
    if (spawnRes == 0) {
        rt.ffmpegPID = pid;
        waitpid(pid, &status, 0);
        rt.ffmpegPID = -1;
    }

    for (NSUInteger i = 0; i < count; i++) {
        free(argv[i]);
    }
    free(argv);

    if (spawnRes != 0) return -1;
    return WIFEXITED(status) ? WEXITSTATUS(status) : -1;
}

#pragma mark - Finalization (TS/MP4 Remux + Softsub + Files & Photos Save)

- (void)finalizeOutputFromInputFile:(NSString *)inputPath
                         audioTrack:(nullable NSString *)audioPath
                       subtitlePath:(nullable NSString *)subPath
                            runtime:(GRTaskRuntime *)rt {
    rt.info.state = GRDownloadStateRemuxing;
    rt.info.progress = 0.96;
    rt.info.statusMessage = @"جاري التغليف النهائي والحفظ...";
    [self notifyUpdate];

    NSString *downloadsDir = [GRRootPath downloadsDirectory];
    NSString *baseName = rt.info.filename;
    NSString *ffmpeg = [GRRootPath ffmpegPath];

    NSString *desiredExt = @"mp4";
    if (rt.info.mediaItem.format == GRMediaFormatAudio || rt.info.outputFormat == GROutputFormatOriginal) {
        desiredExt = inputPath.pathExtension.length ? inputPath.pathExtension : @"mp4";
    } else if (rt.info.outputFormat == GROutputFormatTS) {
        desiredExt = @"ts";
    }

    NSString *finalFile = [self uniquePathInDirectory:downloadsDir baseName:baseName extension:desiredExt];
    NSString *photosMP4File = nil;

    BOOL needsRemux = NO;
    if (audioPath.length > 0) needsRemux = YES;
    if (rt.info.embedSubtitle && subPath.length > 0) needsRemux = YES;
    if (![inputPath.pathExtension.lowercaseString isEqualToString:desiredExt.lowercaseString]) needsRemux = YES;

    if (needsRemux && ffmpeg.length > 0) {
        NSMutableArray<NSString *> *args = [NSMutableArray arrayWithObjects:ffmpeg, @"-y", @"-i", inputPath, nil];
        if (audioPath.length > 0) {
            [args addObjectsFromArray:@[@"-i", audioPath]];
        }
        if (rt.info.embedSubtitle && subPath.length > 0 && [desiredExt isEqualToString:@"mp4"]) {
            [args addObjectsFromArray:@[@"-i", subPath, @"-c", @"copy", @"-c:s", @"mov_text"]];
        } else {
            [args addObjectsFromArray:@[@"-c", @"copy"]];
        }
        if ([desiredExt isEqualToString:@"mp4"]) {
            [args addObjectsFromArray:@[@"-movflags", @"+faststart"]];
        }
        [args addObject:finalFile];

        int code = [self runFFmpegArgs:args runtime:rt];
        if (code != 0 || ![[NSFileManager defaultManager] fileExistsAtPath:finalFile]) {
            [[NSFileManager defaultManager] copyItemAtPath:inputPath toPath:finalFile error:nil];
        }
    } else {
        [[NSFileManager defaultManager] copyItemAtPath:inputPath toPath:finalFile error:nil];
    }

    if (rt.info.saveToPhotos) {
        if ([finalFile.pathExtension.lowercaseString isEqualToString:@"mp4"] ||
            [finalFile.pathExtension.lowercaseString isEqualToString:@"mov"]) {
            photosMP4File = finalFile;
        } else if (ffmpeg.length > 0) {
            NSString *tempPhotosMP4 = [rt.tempDir stringByAppendingPathComponent:@"photos_export.mp4"];
            int code = [self runFFmpegArgs:@[ffmpeg, @"-y", @"-i", finalFile, @"-c", @"copy", @"-movflags", @"+faststart", tempPhotosMP4] runtime:rt];
            if (code == 0 && [[NSFileManager defaultManager] fileExistsAtPath:tempPhotosMP4]) {
                photosMP4File = tempPhotosMP4;
            }
        }
    }

    if (rt.info.saveToPhotos && photosMP4File.length > 0) {
        rt.info.savedToPhotosSuccess = [self saveVideoToPhotosSync:photosMP4File];
    }

    if (!rt.info.saveToFiles && rt.info.savedToPhotosSuccess) {
        [[NSFileManager defaultManager] removeItemAtPath:finalFile error:nil];
    }

    rt.info.outputFilePath = finalFile;
    rt.info.progress = 1.0;
    rt.info.speedBytesPerSec = 0;
    rt.info.etaSeconds = 0;
    rt.info.state = GRDownloadStateCompleted;

    if (rt.info.saveToFiles && rt.info.savedToPhotosSuccess) {
        rt.info.statusMessage = @"تم الحفظ في الملفات والأستوديو ✓";
    } else if (rt.info.savedToPhotosSuccess) {
        rt.info.statusMessage = @"تم الحفظ في الأستوديو ✓";
    } else {
        rt.info.statusMessage = [NSString stringWithFormat:@"تم الحفظ في الملفات (%@) ✓", finalFile.lastPathComponent];
    }

    [self cleanupRuntimeTemp:rt];
    [self notifyUpdate];
    [self sendCompletionNotificationForInfo:rt.info];
    [self endBackgroundProtectionIfIdle];
}

- (NSString *)uniquePathInDirectory:(NSString *)dir baseName:(NSString *)base extension:(NSString *)ext {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *candidate = [dir stringByAppendingPathComponent:[NSString stringWithFormat:@"%@.%@", base, ext]];
    NSInteger counter = 2;
    while ([fm fileExistsAtPath:candidate]) {
        candidate = [dir stringByAppendingPathComponent:[NSString stringWithFormat:@"%@ (%ld).%@", base, (long)counter++, ext]];
    }
    return candidate;
}

- (BOOL)saveVideoToPhotosSync:(NSString *)videoPath {
    if (!videoPath.length) return NO;
    dispatch_semaphore_t sem = dispatch_semaphore_create(0);
    __block BOOL saved = NO;

    void (^performSave)(void) = ^{
        [[PHPhotoLibrary sharedPhotoLibrary] performChanges:^{
            [PHAssetChangeRequest creationRequestForAssetFromVideoAtFileURL:[NSURL fileURLWithPath:videoPath]];
        } completionHandler:^(BOOL success, NSError *error) {
            saved = success;
            dispatch_semaphore_signal(sem);
        }];
    };

    PHAuthorizationStatus status = [PHPhotoLibrary authorizationStatusForAccessLevel:PHAccessLevelAddOnly];
    if (status == PHAuthorizationStatusAuthorized || status == PHAuthorizationStatusLimited) {
        performSave();
    } else if (status == PHAuthorizationStatusNotDetermined) {
        [PHPhotoLibrary requestAuthorizationForAccessLevel:PHAccessLevelAddOnly handler:^(PHAuthorizationStatus newStatus) {
            if (newStatus == PHAuthorizationStatusAuthorized || newStatus == PHAuthorizationStatusLimited) {
                performSave();
            } else {
                dispatch_semaphore_signal(sem);
            }
        }];
    } else {
        return NO;
    }

    dispatch_semaphore_wait(sem, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(30 * NSEC_PER_SEC)));
    return saved;
}

- (void)sendCompletionNotificationForInfo:(GRDownloadTaskInfo *)info {
    UNUserNotificationCenter *center = [UNUserNotificationCenter currentNotificationCenter];
    [center requestAuthorizationWithOptions:(UNAuthorizationOptionAlert | UNAuthorizationOptionSound) completionHandler:^(BOOL granted, NSError *error) {
        if (!granted) return;
        UNMutableNotificationContent *content = [[UNMutableNotificationContent alloc] init];
        content.title = @"Grabby — اكتمل التحميل";
        content.body = [NSString stringWithFormat:@"%@ (%@)", info.filename, info.statusMessage ?: @""];
        content.sound = [UNNotificationSound defaultSound];
        UNNotificationRequest *req = [UNNotificationRequest requestWithIdentifier:info.taskID content:content trigger:nil];
        [center addNotificationRequest:req withCompletionHandler:nil];
    }];
}

- (void)failRuntime:(GRTaskRuntime *)rt message:(NSString *)msg {
    rt.info.state = GRDownloadStateFailed;
    rt.info.errorMessage = msg;
    rt.info.statusMessage = msg;
    rt.info.speedBytesPerSec = 0;
    [self cleanupRuntimeTemp:rt];
    [self notifyUpdate];
    [self endBackgroundProtectionIfIdle];
}

- (void)cleanupRuntimeTemp:(GRTaskRuntime *)rt {
    if (rt.tempDir.length) {
        [[NSFileManager defaultManager] removeItemAtPath:rt.tempDir error:nil];
    }
}

#pragma mark - Controls

- (nullable GRTaskRuntime *)runtimeForID:(NSString *)taskID {
    __block GRTaskRuntime *found = nil;
    dispatch_sync(self.stateQueue, ^{
        for (GRTaskRuntime *rt in self.runtimes) {
            if ([rt.info.taskID isEqualToString:taskID]) {
                found = rt;
                break;
            }
        }
    });
    return found;
}

- (void)pauseTask:(NSString *)taskID {
    GRTaskRuntime *rt = [self runtimeForID:taskID];
    if (!rt) return;
    rt.paused = YES;
    rt.info.state = GRDownloadStatePaused;
    rt.info.speedBytesPerSec = 0;
    rt.info.statusMessage = @"متوقف مؤقتاً";
    [self notifyUpdate];
}

- (void)resumeTask:(NSString *)taskID {
    GRTaskRuntime *rt = [self runtimeForID:taskID];
    if (!rt) return;
    rt.paused = NO;
    rt.info.state = GRDownloadStateDownloading;
    rt.info.statusMessage = @"جاري استئناف التحميل...";
    [self notifyUpdate];
}

- (void)cancelTask:(NSString *)taskID {
    GRTaskRuntime *rt = [self runtimeForID:taskID];
    if (!rt) return;
    rt.cancelled = YES;
    rt.paused = NO;
    rt.info.state = GRDownloadStateCancelled;
    rt.info.speedBytesPerSec = 0;
    rt.info.statusMessage = @"تم الإلغاء";
    @synchronized (rt.activeURLTasks) {
        for (NSURLSessionTask *t in rt.activeURLTasks) { [t cancel]; }
    }
    if (rt.ffmpegPID > 0) {
        kill(rt.ffmpegPID, SIGTERM);
    }
    [self cleanupRuntimeTemp:rt];
    [self notifyUpdate];
    [self endBackgroundProtectionIfIdle];
}

- (void)removeFinishedTask:(NSString *)taskID {
    dispatch_sync(self.stateQueue, ^{
        NSIndexSet *idx = [self.runtimes indexesOfObjectsPassingTest:^BOOL(GRTaskRuntime *obj, NSUInteger i, BOOL *stop) {
            return [obj.info.taskID isEqualToString:taskID];
        }];
        [self.runtimes removeObjectsAtIndexes:idx];
    });
    [self notifyUpdate];
}

- (NSArray<GRDownloadTaskInfo *> *)allTasks {
    __block NSMutableArray<GRDownloadTaskInfo *> *list = [NSMutableArray array];
    dispatch_sync(self.stateQueue, ^{
        for (GRTaskRuntime *rt in self.runtimes) {
            [list addObject:rt.info];
        }
    });
    return list;
}

@end
