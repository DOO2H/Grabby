#import <Foundation/Foundation.h>
#import "GRMediaItem.h"

NS_ASSUME_NONNULL_BEGIN

@interface GRHLSParseResult : NSObject
@property (nonatomic, assign) BOOL isMasterPlaylist;
@property (nonatomic, assign) BOOL isLiveStream;
@property (nonatomic, assign) BOOL isDRMProtected;
@property (nonatomic, copy, nullable) NSString *drmReason;
@property (nonatomic, assign) NSTimeInterval totalDuration;
@property (nonatomic, strong) NSMutableArray<GRQualityVariant *> *variants;
@property (nonatomic, strong) NSMutableArray<GRSubtitleTrack *> *subtitles;
@property (nonatomic, strong) NSMutableArray<NSString *> *segmentURLs;
@property (nonatomic, copy, nullable) NSString *initSegmentURL;
- (nullable NSString *)initSegmentURL __attribute__((objc_method_family(none)));
@end

@interface GRPlaylistParser : NSObject

+ (void)inspectMediaItem:(GRMediaItem *)item
              completion:(void (^)(GRMediaItem *updatedItem))completion;

+ (void)fetchHLSSegmentsForURL:(NSString *)playlistURL
                       headers:(NSDictionary<NSString *, NSString *> *)headers
                    completion:(void (^)(GRHLSParseResult * _Nullable result, NSError * _Nullable error))completion;

+ (GRHLSParseResult *)parseM3U8Content:(NSString *)content baseURL:(NSURL *)baseURL;

+ (NSURLSession *)internalSession;

@end

NS_ASSUME_NONNULL_END
