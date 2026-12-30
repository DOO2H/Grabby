#import "GRMediaItem.h"
#import <math.h>

@implementation GRQualityVariant
@end

@implementation GRSubtitleTrack
@end

@implementation GRMediaItem

- (instancetype)init {
    self = [super init];
    if (self) {
        _itemID = [[NSUUID UUID] UUIDString];
        _headers = [NSMutableDictionary dictionary];
        _variants = [NSMutableArray array];
        _subtitles = [NSMutableArray array];
        _selectedVariantIndex = 0;
        _selectedSubtitleIndex = -1;
        _detectedAt = [NSDate date];
    }
    return self;
}

- (NSString *)formatBadgeText {
    switch (self.format) {
        case GRMediaFormatMP4:      return @"MP4";
        case GRMediaFormatHLS:      return @"HLS / M3U8";
        case GRMediaFormatDASH:     return @"DASH / MPD";
        case GRMediaFormatWEBM:     return @"WEBM";
        case GRMediaFormatMKV:      return @"MKV";
        case GRMediaFormatMOV:      return @"MOV";
        case GRMediaFormatAudio:    return @"AUDIO";
        case GRMediaFormatSubtitle: return @"SUB";
        default:                    return @"MEDIA";
    }
}

- (NSString *)formattedDuration {
    if (self.isLiveStream) return @"LIVE";
    if (self.duration <= 0) return @"--:--";
    return [GRMediaItem formatDurationSeconds:self.duration];
}

- (NSString *)formattedEstimatedSize {
    long long bytes = self.estimatedSizeBytes;
    if (self.variants.count > 0 && self.selectedVariantIndex >= 0 && self.selectedVariantIndex < (NSInteger)self.variants.count) {
        GRQualityVariant *v = self.variants[self.selectedVariantIndex];
        if (v.estimatedBytes > 0) {
            bytes = v.estimatedBytes;
        } else if (v.bandwidth > 0 && self.duration > 0) {
            bytes = (long long)((double)v.bandwidth * self.duration / 8.0);
        }
    }
    if (bytes <= 0) return @"الحجم غير محدد";
    return [GRMediaItem formatByteCount:bytes];
}

- (NSString *)activeDownloadURL {
    if (self.variants.count > 0 && self.selectedVariantIndex >= 0 && self.selectedVariantIndex < (NSInteger)self.variants.count) {
        NSString *variantURL = self.variants[self.selectedVariantIndex].url;
        if (variantURL.length > 0) return variantURL;
    }
    return self.url ?: @"";
}

- (NSString *)sanitizedBaseFilename {
    NSString *candidate = self.customFilename.length > 0 ? self.customFilename : self.title;
    if (!candidate.length) {
        candidate = [NSString stringWithFormat:@"Grabby_%ld", (long)[[NSDate date] timeIntervalSince1970]];
    }
    return [GRMediaItem sanitizeFilename:candidate];
}

- (NSString *)curlCommand {
    NSMutableString *cmd = [NSMutableString stringWithFormat:@"curl -L '%@'", [self activeDownloadURL]];
    [self.headers enumerateKeysAndObjectsUsingBlock:^(NSString *key, NSString *val, BOOL *stop) {
        if (key.length && val.length) {
            NSString *escaped = [val stringByReplacingOccurrencesOfString:@"'" withString:@"'\\''"];
            [cmd appendFormat:@" -H '%@: %@'", key, escaped];
        }
    }];
    [cmd appendFormat:@" -o '%@.mp4'", [self sanitizedBaseFilename]];
    return cmd;
}

- (NSString *)ffmpegCommandForOutput:(GROutputFormat)outputFormat {
    NSMutableString *hdr = [NSMutableString string];
    [self.headers enumerateKeysAndObjectsUsingBlock:^(NSString *key, NSString *val, BOOL *stop) {
        if (key.length && val.length) {
            [hdr appendFormat:@"%@: %@\r\n", key, val];
        }
    }];
    NSString *ext = (outputFormat == GROutputFormatTS) ? @"ts" : @"mp4";
    if (hdr.length > 0) {
        NSString *escapedHdr = [hdr stringByReplacingOccurrencesOfString:@"\"" withString:@"\\\""];
        return [NSString stringWithFormat:@"ffmpeg -headers \"%@\" -i \"%@\" -c copy \"%@.%@\"",
                escapedHdr, [self activeDownloadURL], [self sanitizedBaseFilename], ext];
    }
    return [NSString stringWithFormat:@"ffmpeg -i \"%@\" -c copy \"%@.%@\"",
            [self activeDownloadURL], [self sanitizedBaseFilename], ext];
}

+ (NSString *)formatByteCount:(long long)bytes {
    if (bytes <= 0) return @"0 B";
    double val = (double)bytes;
    NSArray<NSString *> *units = @[@"B", @"KB", @"MB", @"GB", @"TB"];
    NSUInteger idx = 0;
    while (val >= 1024.0 && idx < units.count - 1) {
        val /= 1024.0;
        idx++;
    }
    if (idx >= 2) {
        return [NSString stringWithFormat:@"%.1f %@", val, units[idx]];
    }
    return [NSString stringWithFormat:@"%.0f %@", val, units[idx]];
}

+ (NSString *)formatDurationSeconds:(NSTimeInterval)seconds {
    if (seconds <= 0 || isnan(seconds) || isinf(seconds)) return @"--:--";
    NSInteger total = (NSInteger)llround(seconds);
    NSInteger h = total / 3600;
    NSInteger m = (total % 3600) / 60;
    NSInteger s = total % 60;
    if (h > 0) {
        return [NSString stringWithFormat:@"%ld:%02ld:%02ld", (long)h, (long)m, (long)s];
    }
    return [NSString stringWithFormat:@"%02ld:%02ld", (long)m, (long)s];
}

+ (NSString *)sanitizeFilename:(NSString *)rawName {
    if (!rawName.length) return @"Grabby_Video";
    NSCharacterSet *illegal = [NSCharacterSet characterSetWithCharactersInString:@"/\\?%*|\"<>:\n\r\t"];
    NSArray *parts = [rawName componentsSeparatedByCharactersInSet:illegal];
    NSString *clean = [[parts componentsJoinedByString:@" "] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    while ([clean containsString:@"  "]) {
        clean = [clean stringByReplacingOccurrencesOfString:@"  " withString:@" "];
    }
    if (clean.length > 90) {
        clean = [clean substringToIndex:90];
    }
    return clean.length ? clean : @"Grabby_Video";
}

@end

@implementation GRDownloadTaskInfo
@end
