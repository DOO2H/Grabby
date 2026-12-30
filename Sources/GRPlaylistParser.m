#import "GRPlaylistParser.h"

static NSString *const kGRInternalHeaderKey = @"X-Grabby-Internal";

@interface GRDASHXMLDelegate : NSObject <NSXMLParserDelegate>
@property (nonatomic, strong) NSURL *baseURL;
@property (nonatomic, strong) NSMutableArray<GRQualityVariant *> *variants;
@property (nonatomic, strong) NSMutableArray<GRSubtitleTrack *> *subtitles;
@property (nonatomic, assign) NSTimeInterval duration;
@property (nonatomic, assign) BOOL isDRMProtected;
@property (nonatomic, copy, nullable) NSString *drmReason;
@property (nonatomic, copy, nullable) NSString *currentMimeType;
@property (nonatomic, copy, nullable) NSString *currentContentType;
@property (nonatomic, copy, nullable) NSString *currentLang;
@property (nonatomic, strong, nullable) GRQualityVariant *activeVariant;
@property (nonatomic, strong, nullable) NSMutableString *currentText;
@property (nonatomic, copy, nullable) NSString *mpdBaseURL;
@end

@implementation GRDASHXMLDelegate

- (instancetype)initWithBaseURL:(NSURL *)baseURL {
    self = [super init];
    if (self) {
        _baseURL = baseURL;
        _variants = [NSMutableArray array];
        _subtitles = [NSMutableArray array];
    }
    return self;
}

+ (NSTimeInterval)parseISO8601Duration:(NSString *)iso {
    if (!iso.length) return 0;
    double hours = 0, minutes = 0, seconds = 0;
    NSRegularExpression *regex = [NSRegularExpression regularExpressionWithPattern:@"PT(?:(\\d+(?:\\.\\d+)?)H)?(?:(\\d+(?:\\.\\d+)?)M)?(?:(\\d+(?:\\.\\d+)?)S)?" options:0 error:nil];
    NSTextCheckingResult *match = [regex firstMatchInString:iso options:0 range:NSMakeRange(0, iso.length)];
    if (match) {
        if ([match rangeAtIndex:1].location != NSNotFound) hours = [[iso substringWithRange:[match rangeAtIndex:1]] doubleValue];
        if ([match rangeAtIndex:2].location != NSNotFound) minutes = [[iso substringWithRange:[match rangeAtIndex:2]] doubleValue];
        if ([match rangeAtIndex:3].location != NSNotFound) seconds = [[iso substringWithRange:[match rangeAtIndex:3]] doubleValue];
    }
    return hours * 3600.0 + minutes * 60.0 + seconds;
}

- (void)parser:(NSXMLParser *)parser didStartElement:(NSString *)elementName namespaceURI:(NSString *)namespaceURI qualifiedName:(NSString *)qName attributes:(NSDictionary<NSString *,NSString *> *)attrs {
    NSString *el = elementName.lowercaseString;
    if ([el isEqualToString:@"mpd"]) {
        NSString *dur = attrs[@"mediaPresentationDuration"];
        if (dur) self.duration = [GRDASHXMLDelegate parseISO8601Duration:dur];
    } else if ([el isEqualToString:@"contentprotection"]) {
        NSString *scheme = [attrs[@"schemeIdUri"] lowercaseString] ?: @"";
        if ([scheme containsString:@"edef8ba9"] || [scheme containsString:@"9a04f079"] || [scheme containsString:@"94ce86fb"] || [scheme containsString:@"cenc"] || [scheme containsString:@"drm"]) {
            self.isDRMProtected = YES;
            self.drmReason = @"محتوى محمي بتقنية DRM (Widevine/PlayReady/FairPlay) ولا يمكن تحميله";
        }
    } else if ([el isEqualToString:@"adaptationset"]) {
        self.currentMimeType = attrs[@"mimeType"];
        self.currentContentType = attrs[@"contentType"];
        self.currentLang = attrs[@"lang"];
    } else if ([el isEqualToString:@"representation"]) {
        NSString *mime = attrs[@"mimeType"] ?: self.currentMimeType ?: @"";
        BOOL isVideo = ([mime.lowercaseString containsString:@"video"] || [self.currentContentType.lowercaseString isEqualToString:@"video"] || attrs[@"height"] != nil);
        if (isVideo) {
            GRQualityVariant *v = [[GRQualityVariant alloc] init];
            v.width = [attrs[@"width"] integerValue];
            v.height = [attrs[@"height"] integerValue];
            v.bandwidth = [attrs[@"bandwidth"] longLongValue];
            v.codecs = attrs[@"codecs"];
            v.url = self.baseURL.absoluteString;
            if (v.height > 0) {
                v.label = [NSString stringWithFormat:@"%ldp", (long)v.height];
            } else if (v.bandwidth > 0) {
                v.label = [NSString stringWithFormat:@"%lld kbps", v.bandwidth / 1000];
            } else {
                v.label = @"DASH";
            }
            if (self.duration > 0 && v.bandwidth > 0) {
                v.estimatedBytes = (long long)((double)v.bandwidth * self.duration / 8.0);
            }
            self.activeVariant = v;
            [self.variants addObject:v];
        }
    } else if ([el isEqualToString:@"baseurl"]) {
        self.currentText = [NSMutableString string];
    }
}

- (void)parser:(NSXMLParser *)parser foundCharacters:(NSString *)string {
    [self.currentText appendString:string];
}

- (void)parser:(NSXMLParser *)parser didEndElement:(NSString *)elementName namespaceURI:(NSString *)namespaceURI qualifiedName:(NSString *)qName {
    if ([elementName.lowercaseString isEqualToString:@"baseurl"]) {
        NSString *trimmed = [self.currentText stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if (trimmed.length > 0 && !self.activeVariant) {
            self.mpdBaseURL = trimmed;
        }
        self.currentText = nil;
    } else if ([elementName.lowercaseString isEqualToString:@"representation"]) {
        self.activeVariant = nil;
    }
}

@end

@implementation GRHLSParseResult
- (instancetype)init {
    self = [super init];
    if (self) {
        _variants = [NSMutableArray array];
        _subtitles = [NSMutableArray array];
        _segmentURLs = [NSMutableArray array];
    }
    return self;
}
@end

@implementation GRPlaylistParser

+ (NSURLSession *)internalSession {
    static NSURLSession *session = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        NSURLSessionConfiguration *cfg = [NSURLSessionConfiguration defaultSessionConfiguration];
        cfg.timeoutIntervalForRequest = 20.0;
        cfg.timeoutIntervalForResource = 60.0;
        cfg.HTTPAdditionalHeaders = @{ kGRInternalHeaderKey: @"1" };
        cfg.requestCachePolicy = NSURLRequestReloadIgnoringLocalCacheData;
        session = [NSURLSession sessionWithConfiguration:cfg];
    });
    return session;
}

+ (NSMutableURLRequest *)requestForURLString:(NSString *)urlStr headers:(NSDictionary<NSString *, NSString *> *)headers method:(NSString *)method {
    NSURL *url = [NSURL URLWithString:urlStr];
    if (!url) return nil;
    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:url];
    req.HTTPMethod = method ?: @"GET";
    [req setValue:@"1" forHTTPHeaderField:kGRInternalHeaderKey];
    [headers enumerateKeysAndObjectsUsingBlock:^(NSString *key, NSString *val, BOOL *stop) {
        if (key.length && val.length) {
            [req setValue:val forHTTPHeaderField:key];
        }
    }];
    if (![req valueForHTTPHeaderField:@"User-Agent"]) {
        [req setValue:@"Mozilla/5.0 (iPhone; CPU iPhone OS 16_6 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/16.6 Mobile/15E148 Safari/604.1" forHTTPHeaderField:@"User-Agent"];
    }
    return req;
}

+ (NSDictionary<NSString *, NSString *> *)parseHLSAttributes:(NSString *)line {
    NSMutableDictionary<NSString *, NSString *> *attrs = [NSMutableDictionary dictionary];
    NSRange colon = [line rangeOfString:@":"];
    if (colon.location == NSNotFound) return attrs;
    NSString *body = [line substringFromIndex:colon.location + 1];

    NSRegularExpression *regex = [NSRegularExpression regularExpressionWithPattern:@"([A-Z0-9\\-]+)=(\"[^\"]*\"|[^,]*)" options:0 error:nil];
    NSArray<NSTextCheckingResult *> *matches = [regex matchesInString:body options:0 range:NSMakeRange(0, body.length)];
    for (NSTextCheckingResult *m in matches) {
        NSString *key = [body substringWithRange:[m rangeAtIndex:1]];
        NSString *val = [body substringWithRange:[m rangeAtIndex:2]];
        if ([val hasPrefix:@"\""] && [val hasSuffix:@"\""] && val.length >= 2) {
            val = [val substringWithRange:NSMakeRange(1, val.length - 2)];
        }
        attrs[key] = val;
    }
    return attrs;
}

+ (NSString *)resolveURL:(NSString *)relative againstBase:(nullable NSURL *)baseURL {
    if (!relative.length) return @"";
    if ([relative hasPrefix:@"http://"] || [relative hasPrefix:@"https://"]) {
        return relative;
    }
    if (!baseURL) return relative;
    NSURL *resolved = [NSURL URLWithString:relative relativeToURL:baseURL];
    return resolved.absoluteString ?: relative;
}

+ (GRHLSParseResult *)parseM3U8Content:(NSString *)content baseURL:(nullable NSURL *)baseURL {
    GRHLSParseResult *result = [[GRHLSParseResult alloc] init];
    if (!content.length) return result;

    NSArray<NSString *> *lines = [content componentsSeparatedByCharactersInSet:[NSCharacterSet newlineCharacterSet]];
    NSMutableDictionary<NSString *, NSString *> *audioGroups = [NSMutableDictionary dictionary];

    BOOL hasEndList = NO;
    GRQualityVariant *pendingVariant = nil;

    for (NSString *rawLine in lines) {
        NSString *line = [rawLine stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if (!line.length) continue;

        if ([line hasPrefix:@"#EXT-X-KEY:"]) {
            NSDictionary<NSString *, NSString *> *attrs = [self parseHLSAttributes:line];
            NSString *method = [attrs[@"METHOD"] uppercaseString] ?: @"";
            NSString *keyformat = [attrs[@"KEYFORMAT"] lowercaseString] ?: @"";
            NSString *uri = [attrs[@"URI"] lowercaseString] ?: @"";
            if ([method containsString:@"SAMPLE-AES"] ||
                [method isEqualToString:@"AES-128"] ||
                [keyformat containsString:@"streamingkeydelivery"] ||
                [keyformat containsString:@"widevine"] ||
                [keyformat containsString:@"fairplay"] ||
                [uri hasPrefix:@"skd://"]) {
                result.isDRMProtected = YES;
                result.drmReason = @"هذا البث مشفر أو محمي بتقنية DRM ولا تدعم الأداة فك تشفيره";
            }
            continue;
        }

        if ([line hasPrefix:@"#EXT-X-MEDIA:"]) {
            NSDictionary<NSString *, NSString *> *attrs = [self parseHLSAttributes:line];
            NSString *type = [attrs[@"TYPE"] uppercaseString];
            NSString *uri = attrs[@"URI"];
            NSString *groupID = attrs[@"GROUP-ID"];
            if ([type isEqualToString:@"AUDIO"] && uri.length && groupID.length) {
                audioGroups[groupID] = [self resolveURL:uri againstBase:baseURL];
            } else if ([type isEqualToString:@"SUBTITLES"] && uri.length) {
                GRSubtitleTrack *sub = [[GRSubtitleTrack alloc] init];
                sub.label = attrs[@"NAME"] ?: attrs[@"LANGUAGE"] ?: @"ترجمة";
                sub.language = attrs[@"LANGUAGE"];
                sub.url = [self resolveURL:uri againstBase:baseURL];
                sub.format = @"vtt";
                [result.subtitles addObject:sub];
            }
            continue;
        }

        if ([line hasPrefix:@"#EXT-X-STREAM-INF:"]) {
            result.isMasterPlaylist = YES;
            NSDictionary<NSString *, NSString *> *attrs = [self parseHLSAttributes:line];
            GRQualityVariant *v = [[GRQualityVariant alloc] init];
            v.bandwidth = [attrs[@"BANDWIDTH"] longLongValue];
            v.codecs = attrs[@"CODECS"];
            v.audioGroupID = attrs[@"AUDIO"];
            NSString *res = attrs[@"RESOLUTION"];
            if (res.length) {
                NSArray<NSString *> *dims = [res componentsSeparatedByString:@"x"];
                if (dims.count == 2) {
                    v.width = [dims[0] integerValue];
                    v.height = [dims[1] integerValue];
                }
            }
            if (v.height > 0) {
                v.label = [NSString stringWithFormat:@"%ldp", (long)v.height];
            } else if (v.bandwidth > 0) {
                v.label = [NSString stringWithFormat:@"%lld kbps", v.bandwidth / 1000];
            } else {
                v.label = @"Auto";
            }
            pendingVariant = v;
            continue;
        }

        if ([line hasPrefix:@"#EXT-X-MAP:"]) {
            NSDictionary<NSString *, NSString *> *attrs = [self parseHLSAttributes:line];
            NSString *mapURI = attrs[@"URI"];
            if (mapURI.length) {
                result.mapSegmentURL = [self resolveURL:mapURI againstBase:baseURL];
            }
            continue;
        }

        if ([line hasPrefix:@"#EXTINF:"]) {
            NSString *rest = [line substringFromIndex:8];
            NSRange comma = [rest rangeOfString:@","];
            NSString *durStr = (comma.location != NSNotFound) ? [rest substringToIndex:comma.location] : rest;
            double segDur = [durStr doubleValue];
            if (segDur > 0) result.totalDuration += segDur;
            continue;
        }

        if ([line hasPrefix:@"#EXT-X-ENDLIST"]) {
            hasEndList = YES;
            continue;
        }

        if ([line hasPrefix:@"#"]) {
            continue;
        }

        NSString *resolved = [self resolveURL:line againstBase:baseURL];
        if (pendingVariant) {
            pendingVariant.url = resolved;
            if (pendingVariant.audioGroupID && audioGroups[pendingVariant.audioGroupID]) {
                pendingVariant.audioURL = audioGroups[pendingVariant.audioGroupID];
            }
            [result.variants addObject:pendingVariant];
            pendingVariant = nil;
        } else {
            [result.segmentURLs addObject:resolved];
        }
    }

    [result.variants sortUsingComparator:^NSComparisonResult(GRQualityVariant *a, GRQualityVariant *b) {
        if (a.height != b.height) return (b.height > a.height) ? NSOrderedDescending : NSOrderedAscending;
        if (a.bandwidth != b.bandwidth) return (b.bandwidth > a.bandwidth) ? NSOrderedDescending : NSOrderedAscending;
        return NSOrderedSame;
    }];

    if (!result.isMasterPlaylist && result.segmentURLs.count > 0 && !hasEndList) {
        result.isLiveStream = YES;
    }

    return result;
}

+ (void)fetchHLSSegmentsForURL:(NSString *)playlistURL
                       headers:(NSDictionary<NSString *, NSString *> *)headers
                    completion:(void (^)(GRHLSParseResult * _Nullable result, NSError * _Nullable error))completion {
    NSMutableURLRequest *req = [self requestForURLString:playlistURL headers:headers method:@"GET"];
    if (!req) {
        if (completion) completion(nil, [NSError errorWithDomain:@"Grabby" code:-1 userInfo:@{NSLocalizedDescriptionKey: @"رابط غير صالح"}]);
        return;
    }

    NSURLSessionDataTask *task = [[self internalSession] dataTaskWithRequest:req completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        if (error || !data.length) {
            if (completion) completion(nil, error ?: [NSError errorWithDomain:@"Grabby" code:-2 userInfo:@{NSLocalizedDescriptionKey: @"فشل جلب قائمة التشغيل"}]);
            return;
        }
        NSString *text = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
        if (!text) text = [[NSString alloc] initWithData:data encoding:NSISOLatin1StringEncoding];
        if (!text) text = @"";
        NSURL *finalURL = response.URL ?: req.URL;
        GRHLSParseResult *parsed = [self parseM3U8Content:text baseURL:finalURL];
        if (completion) completion(parsed, nil);
    }];
    [task resume];
}

+ (void)inspectMediaItem:(GRMediaItem *)item completion:(void (^)(GRMediaItem *updatedItem))completion {
    if (!item || item.isParsed) {
        if (completion) completion(item);
        return;
    }

    if (item.format == GRMediaFormatHLS) {
        [self fetchHLSSegmentsForURL:item.url headers:item.headers completion:^(GRHLSParseResult *result, NSError *error) {
            if (result) {
                item.isParsed = YES;
                if (result.isDRMProtected) {
                    item.isDRMProtected = YES;
                    item.drmReason = result.drmReason;
                }
                if (result.subtitles.count > 0) {
                    for (GRSubtitleTrack *s in result.subtitles) {
                        BOOL exists = NO;
                        for (GRSubtitleTrack *ex in item.subtitles) {
                            if ([ex.url isEqualToString:s.url]) { exists = YES; break; }
                        }
                        if (!exists) [item.subtitles addObject:s];
                    }
                }
                if (result.isMasterPlaylist && result.variants.count > 0) {
                    item.variants = result.variants;
                    item.selectedVariantIndex = 0;
                    GRQualityVariant *top = result.variants.firstObject;
                    [self fetchHLSSegmentsForURL:top.url headers:item.headers completion:^(GRHLSParseResult *subRes, NSError *subErr) {
                        if (subRes) {
                            if (subRes.isDRMProtected) {
                                item.isDRMProtected = YES;
                                item.drmReason = subRes.drmReason;
                            }
                            if (subRes.totalDuration > 0) {
                                item.duration = subRes.totalDuration;
                                for (GRQualityVariant *v in item.variants) {
                                    if (v.bandwidth > 0) {
                                        v.estimatedBytes = (long long)((double)v.bandwidth * subRes.totalDuration / 8.0);
                                    }
                                }
                                item.estimatedSizeBytes = item.variants.firstObject.estimatedBytes;
                            }
                            item.isLiveStream = subRes.isLiveStream;
                        }
                        dispatch_async(dispatch_get_main_queue(), ^{
                            if (completion) completion(item);
                        });
                    }];
                    return;
                } else {
                    if (result.totalDuration > 0) item.duration = result.totalDuration;
                    item.isLiveStream = result.isLiveStream;
                }
            }
            dispatch_async(dispatch_get_main_queue(), ^{
                if (completion) completion(item);
            });
        }];
        return;
    }

    if (item.format == GRMediaFormatDASH) {
        NSMutableURLRequest *req = [self requestForURLString:item.url headers:item.headers method:@"GET"];
        NSURLSessionDataTask *task = [[self internalSession] dataTaskWithRequest:req completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
            if (data.length > 0) {
                item.isParsed = YES;
                GRDASHXMLDelegate *del = [[GRDASHXMLDelegate alloc] initWithBaseURL:(response.URL ?: req.URL)];
                NSXMLParser *parser = [[NSXMLParser alloc] initWithData:data];
                parser.delegate = del;
                [parser parse];
                if (del.isDRMProtected) {
                    item.isDRMProtected = YES;
                    item.drmReason = del.drmReason;
                }
                if (del.duration > 0) item.duration = del.duration;
                if (del.variants.count > 0) {
                    [del.variants sortUsingComparator:^NSComparisonResult(GRQualityVariant *a, GRQualityVariant *b) {
                        return (b.height > a.height) ? NSOrderedDescending : (b.height < a.height ? NSOrderedAscending : NSOrderedSame);
                    }];
                    item.variants = del.variants;
                    item.estimatedSizeBytes = del.variants.firstObject.estimatedBytes;
                }
            }
            dispatch_async(dispatch_get_main_queue(), ^{
                if (completion) completion(item);
            });
        }];
        [task resume];
        return;
    }

    NSMutableURLRequest *req = [self requestForURLString:item.url headers:item.headers method:@"HEAD"];
    if (!req) {
        if (completion) completion(item);
        return;
    }
    NSURLSessionDataTask *task = [[self internalSession] dataTaskWithRequest:req completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        item.isParsed = YES;
        if ([response isKindOfClass:[NSHTTPURLResponse class]]) {
            NSHTTPURLResponse *http = (NSHTTPURLResponse *)response;
            if (http.URL.absoluteString.length > 0) {
                item.url = http.URL.absoluteString;
            }
            if (http.expectedContentLength > 0) {
                item.estimatedSizeBytes = http.expectedContentLength;
            }
            NSString *ct = http.allHeaderFields[@"Content-Type"] ?: http.allHeaderFields[@"content-type"];
            if (ct.length) item.mimeType = ct;
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            if (completion) completion(item);
        });
    }];
    [task resume];
}

@end
