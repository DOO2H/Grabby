#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, GRMediaFormat) {
    GRMediaFormatUnknown = 0,
    GRMediaFormatMP4,
    GRMediaFormatHLS,
    GRMediaFormatDASH,
    GRMediaFormatWEBM,
    GRMediaFormatMKV,
    GRMediaFormatMOV,
    GRMediaFormatAudio,
    GRMediaFormatSubtitle
};

typedef NS_ENUM(NSInteger, GROutputFormat) {
    GROutputFormatMP4 = 0,
    GROutputFormatTS,
    GROutputFormatOriginal
};

typedef NS_ENUM(NSInteger, GRDownloadState) {
    GRDownloadStateQueued = 0,
    GRDownloadStatePreparing,
    GRDownloadStateDownloading,
    GRDownloadStateRemuxing,
    GRDownloadStatePaused,
    GRDownloadStateCompleted,
    GRDownloadStateFailed,
    GRDownloadStateCancelled
};

@interface GRQualityVariant : NSObject
@property (nonatomic, copy) NSString *label;          // e.g. "1080p", "720p"
@property (nonatomic, copy) NSString *url;
@property (nonatomic, assign) NSInteger width;
@property (nonatomic, assign) NSInteger height;
@property (nonatomic, assign) long long bandwidth;    // bits per second
@property (nonatomic, assign) long long estimatedBytes;
@property (nonatomic, copy, nullable) NSString *codecs;
@property (nonatomic, copy, nullable) NSString *audioGroupID;
@property (nonatomic, copy, nullable) NSString *audioURL;
@end

@interface GRSubtitleTrack : NSObject
@property (nonatomic, copy) NSString *label;          // e.g. "العربية", "English"
@property (nonatomic, copy, nullable) NSString *language;
@property (nonatomic, copy) NSString *url;
@property (nonatomic, copy) NSString *format;         // "vtt", "srt", "ass"
@end

@interface GRMediaItem : NSObject
@property (nonatomic, copy) NSString *itemID;
@property (nonatomic, copy) NSString *title;
@property (nonatomic, copy) NSString *customFilename;
@property (nonatomic, copy) NSString *url;
@property (nonatomic, copy, nullable) NSString *pageURL;
@property (nonatomic, copy, nullable) NSString *mimeType;
@property (nonatomic, assign) GRMediaFormat format;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSString *> *headers;
@property (nonatomic, assign) NSTimeInterval duration;
@property (nonatomic, assign) long long estimatedSizeBytes;
@property (nonatomic, strong) NSMutableArray<GRQualityVariant *> *variants;
@property (nonatomic, strong) NSMutableArray<GRSubtitleTrack *> *subtitles;
@property (nonatomic, assign) NSInteger selectedVariantIndex;
@property (nonatomic, assign) NSInteger selectedSubtitleIndex; // -1 = none
@property (nonatomic, assign) BOOL isLiveStream;
@property (nonatomic, assign) BOOL isDRMProtected;
@property (nonatomic, copy, nullable) NSString *drmReason;
@property (nonatomic, assign) BOOL isParsed;
@property (nonatomic, strong) NSDate *detectedAt;

- (NSString *)formatBadgeText;
- (NSString *)formattedDuration;
- (NSString *)formattedEstimatedSize;
- (NSString *)activeDownloadURL;
- (NSString *)sanitizedBaseFilename;
- (NSString *)curlCommand;
- (NSString *)ffmpegCommandForOutput:(GROutputFormat)outputFormat;

+ (NSString *)formatByteCount:(long long)bytes;
+ (NSString *)formatDurationSeconds:(NSTimeInterval)seconds;
+ (NSString *)sanitizeFilename:(NSString *)rawName;

@end

@interface GRDownloadTaskInfo : NSObject
@property (nonatomic, copy) NSString *taskID;
@property (nonatomic, strong) GRMediaItem *mediaItem;
@property (nonatomic, copy) NSString *filename;
@property (nonatomic, assign) GROutputFormat outputFormat;
@property (nonatomic, assign) BOOL saveToPhotos;
@property (nonatomic, assign) BOOL saveToFiles;
@property (nonatomic, assign) BOOL downloadSubtitle;
@property (nonatomic, assign) BOOL embedSubtitle;
@property (nonatomic, assign) GRDownloadState state;
@property (nonatomic, assign) double progress;             // 0.0 - 1.0
@property (nonatomic, assign) long long downloadedBytes;
@property (nonatomic, assign) long long totalBytes;
@property (nonatomic, assign) double speedBytesPerSec;
@property (nonatomic, assign) NSTimeInterval etaSeconds;
@property (nonatomic, assign) NSInteger completedSegments;
@property (nonatomic, assign) NSInteger totalSegments;
@property (nonatomic, assign) NSInteger retryCount;
@property (nonatomic, copy, nullable) NSString *statusMessage;
@property (nonatomic, copy, nullable) NSString *outputFilePath;
@property (nonatomic, copy, nullable) NSString *subtitleFilePath;
@property (nonatomic, assign) BOOL savedToPhotosSuccess;
@property (nonatomic, copy, nullable) NSString *errorMessage;
@end

NS_ASSUME_NONNULL_END
