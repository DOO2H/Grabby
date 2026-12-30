#import "GRMediaSniffer.h"
#import "GRPlaylistParser.h"
#import "GRRootPath.h"

NSNotificationName const GRMediaItemsDidUpdateNotification = @"GRMediaItemsDidUpdateNotification";
NSString *const GRScriptHandlerName = @"grabbySniffer";

@implementation GRWeakScriptMessageHandler
- (instancetype)initWithDelegate:(id<WKScriptMessageHandler>)delegate {
    self = [super init];
    if (self) { _delegate = delegate; }
    return self;
}
- (void)userContentController:(WKUserContentController *)userContentController didReceiveScriptMessage:(WKScriptMessage *)message {
    [self.delegate userContentController:userContentController didReceiveScriptMessage:message];
}
@end

@interface GRMediaSniffer ()
@property (nonatomic, strong) NSMutableArray<GRMediaItem *> *items;
@property (nonatomic, strong) NSMutableArray<GRSubtitleTrack *> *orphanedSubtitles;
@property (nonatomic, strong) NSMutableSet<NSString *> *seenURLs;
@property (nonatomic, strong) dispatch_queue_t syncQueue;
@end

@implementation GRMediaSniffer

+ (instancetype)sharedSniffer {
    static GRMediaSniffer *shared = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        shared = [[GRMediaSniffer alloc] init];
    });
    return shared;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _items = [NSMutableArray array];
        _orphanedSubtitles = [NSMutableArray array];
        _seenURLs = [NSMutableSet set];
        _syncQueue = dispatch_queue_create("com.grabby.sniffer.queue", DISPATCH_QUEUE_SERIAL);
    }
    return self;
}

+ (NSString *)snifferJavaScript {
    return @"(function() {\n"
    "  if (window.__grabbyInjected) return;\n"
    "  window.__grabbyInjected = true;\n"
    "  var MEDIA_RE = /\\.(m3u8|mpd|mp4|m4v|mov|webm|mkv|avi|flv|mp3|m4a|aac|flac|ogg|wav|opus|vtt|srt|ass)(\\?|$|#)/i;\n"
    "  var sent = new Set();\n"
    "  function resolveUrl(u) {\n"
    "    try { return new URL(u, window.location.href).href; } catch(e) { return u; }\n"
    "  }\n"
    "  function post(payload) {\n"
    "    try {\n"
    "      if (window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.grabbySniffer) {\n"
    "        window.webkit.messageHandlers.grabbySniffer.postMessage(payload);\n"
    "      }\n"
    "    } catch(e) {}\n"
    "  }\n"
    "  function reportURL(rawUrl, kind, extra) {\n"
    "    if (!rawUrl || typeof rawUrl !== 'string') return;\n"
    "    if (rawUrl.indexOf('blob:') === 0 || rawUrl.indexOf('data:') === 0) return;\n"
    "    var full = resolveUrl(rawUrl);\n"
    "    if (!full || sent.has(full)) return;\n"
    "    if (!kind && !MEDIA_RE.test(full)) return;\n"
    "    sent.add(full);\n"
    "    var msg = Object.assign({\n"
    "      url: full,\n"
    "      kind: kind || 'media',\n"
    "      title: (document.title || '').trim(),\n"
    "      pageURL: window.location.href,\n"
    "      referer: window.location.href,\n"
    "      userAgent: navigator.userAgent\n"
    "    }, extra || {});\n"
    "    post(msg);\n"
    "  }\n"
    "  if (window.fetch) {\n"
    "    var origFetch = window.fetch;\n"
    "    window.fetch = function(input, init) {\n"
    "      var u = (typeof input === 'string') ? input : (input && input.url);\n"
    "      if (u && MEDIA_RE.test(u)) reportURL(u, 'media', null);\n"
    "      var p = origFetch.apply(this, arguments);\n"
    "      p.then(function(resp) {\n"
    "        try {\n"
    "          var ct = (resp.headers && resp.headers.get('content-type')) || '';\n"
    "          if (/video\\/|audio\\/|mpegurl|dash\\+xml|text\\/vtt/i.test(ct)) {\n"
    "            reportURL(resp.url || u, /vtt|srt/i.test(ct) ? 'subtitle' : 'media', { mimeType: ct });\n"
    "          }\n"
    "        } catch(e) {}\n"
    "      }).catch(function(){});\n"
    "      return p;\n"
    "    };\n"
    "  }\n"
    "  if (window.XMLHttpRequest) {\n"
    "    var origOpen = XMLHttpRequest.prototype.open;\n"
    "    XMLHttpRequest.prototype.open = function(method, url) {\n"
    "      this.__grUrl = url;\n"
    "      if (url && MEDIA_RE.test(url)) reportURL(url, 'media', null);\n"
    "      this.addEventListener('readystatechange', function() {\n"
    "        if (this.readyState >= 2) {\n"
    "          try {\n"
    "            var ct = this.getResponseHeader('content-type') || '';\n"
    "            if (/video\\/|audio\\/|mpegurl|dash\\+xml|text\\/vtt/i.test(ct)) {\n"
    "              reportURL(this.responseURL || this.__grUrl, /vtt|srt/i.test(ct) ? 'subtitle' : 'media', { mimeType: ct });\n"
    "            }\n"
    "          } catch(e) {}\n"
    "        }\n"
    "      });\n"
    "      return origOpen.apply(this, arguments);\n"
    "    };\n"
    "  }\n"
    "  function scanDOM() {\n"
    "    try {\n"
    "      var mediaEls = document.querySelectorAll('video, audio');\n"
    "      for (var i = 0; i < mediaEls.length; i++) {\n"
    "        var el = mediaEls[i];\n"
    "        var dur = (el.duration && isFinite(el.duration)) ? el.duration : 0;\n"
    "        var src = el.currentSrc || el.src;\n"
    "        if (src) reportURL(src, 'media', { duration: dur });\n"
    "        var sources = el.querySelectorAll('source');\n"
    "        for (var j = 0; j < sources.length; j++) {\n"
    "          if (sources[j].src) reportURL(sources[j].src, 'media', { duration: dur, mimeType: sources[j].type || '' });\n"
    "        }\n"
    "        var tracks = el.querySelectorAll('track');\n"
    "        for (var k = 0; k < tracks.length; k++) {\n"
    "          if (tracks[k].src) {\n"
    "            reportURL(tracks[k].src, 'subtitle', {\n"
    "              subLabel: tracks[k].label || tracks[k].srclang || 'ترجمة',\n"
    "              subLang: tracks[k].srclang || ''\n"
    "            });\n"
    "          }\n"
    "        }\n"
    "      }\n"
    "    } catch(e) {}\n"
    "  }\n"
    "  function scanResources() {\n"
    "    try {\n"
    "      if (window.performance && performance.getEntriesByType) {\n"
    "        var entries = performance.getEntriesByType('resource');\n"
    "        for (var i = 0; i < entries.length; i++) {\n"
    "          if (entries[i].name && MEDIA_RE.test(entries[i].name)) {\n"
    "            reportURL(entries[i].name, 'media', null);\n"
    "          }\n"
    "        }\n"
    "      }\n"
    "    } catch(e) {}\n"
    "  }\n"
    "  document.addEventListener('play', scanDOM, true);\n"
    "  document.addEventListener('loadedmetadata', scanDOM, true);\n"
    "  var observer = new MutationObserver(function() { scanDOM(); });\n"
    "  if (document.documentElement) {\n"
    "    observer.observe(document.documentElement, { childList: true, subtree: true, attributes: true, attributeFilter: ['src'] });\n"
    "  }\n"
    "  setInterval(function() { scanDOM(); scanResources(); }, 2500);\n"
    "  scanDOM();\n"
    "})();";
}

- (void)attachToConfiguration:(WKWebViewConfiguration *)configuration {
    if (!configuration) return;
    WKUserContentController *ucc = configuration.userContentController;
    if (!ucc) {
        ucc = [[WKUserContentController alloc] init];
        configuration.userContentController = ucc;
    }

    [ucc removeScriptMessageHandlerForName:GRScriptHandlerName];
    GRWeakScriptMessageHandler *proxy = [[GRWeakScriptMessageHandler alloc] initWithDelegate:self];
    [ucc addScriptMessageHandler:proxy name:GRScriptHandlerName];

    BOOL alreadyAdded = NO;
    for (WKUserScript *script in ucc.userScripts) {
        if ([script.source containsString:@"__grabbyInjected"]) {
            alreadyAdded = YES;
            break;
        }
    }
    if (!alreadyAdded) {
        WKUserScript *script = [[WKUserScript alloc] initWithSource:[GRMediaSniffer snifferJavaScript]
                                                      injectionTime:WKUserScriptInjectionTimeAtDocumentStart
                                                   forMainFrameOnly:NO];
        [ucc addUserScript:script];
    }
}

- (BOOL)isDomainBlocked:(NSString *)urlString {
    NSDictionary *prefs = [GRRootPath loadPreferences];
    NSString *blockedStr = prefs[@"blockedDomains"];
    if (!blockedStr.length) return NO;
    NSURL *url = [NSURL URLWithString:urlString];
    NSString *host = url.host.lowercaseString ?: @"";
    for (NSString *raw in [blockedStr componentsSeparatedByString:@","]) {
        NSString *dom = [[raw stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] lowercaseString];
        if (dom.length && [host containsString:dom]) {
            return YES;
        }
    }
    return NO;
}

- (GRMediaFormat)detectFormatForURL:(NSString *)urlStr mimeType:(nullable NSString *)mime {
    NSString *lowerURL = urlStr.lowercaseString ?: @"";
    NSString *cleanPath = [NSURL URLWithString:lowerURL].path.lowercaseString ?: lowerURL;
    NSString *lowerMime = mime.lowercaseString ?: @"";

    if ([cleanPath hasSuffix:@".vtt"] || [cleanPath hasSuffix:@".srt"] || [cleanPath hasSuffix:@".ass"] || [lowerMime containsString:@"text/vtt"] || [lowerMime containsString:@"subrip"]) {
        return GRMediaFormatSubtitle;
    }
    if ([cleanPath hasSuffix:@".m3u8"] || [lowerURL containsString:@".m3u8"] || [lowerMime containsString:@"mpegurl"]) {
        return GRMediaFormatHLS;
    }
    if ([cleanPath hasSuffix:@".mpd"] || [lowerURL containsString:@".mpd"] || [lowerMime containsString:@"dash+xml"]) {
        return GRMediaFormatDASH;
    }
    if ([cleanPath hasSuffix:@".mp4"] || [cleanPath hasSuffix:@".m4v"] || [lowerMime containsString:@"video/mp4"]) {
        return GRMediaFormatMP4;
    }
    if ([cleanPath hasSuffix:@".webm"] || [lowerMime containsString:@"video/webm"]) {
        return GRMediaFormatWEBM;
    }
    if ([cleanPath hasSuffix:@".mkv"] || [lowerMime containsString:@"x-matroska"]) {
        return GRMediaFormatMKV;
    }
    if ([cleanPath hasSuffix:@".mov"] || [lowerMime containsString:@"quicktime"]) {
        return GRMediaFormatMOV;
    }
    if ([cleanPath hasSuffix:@".mp3"] || [cleanPath hasSuffix:@".m4a"] || [cleanPath hasSuffix:@".aac"] || [cleanPath hasSuffix:@".flac"] || [cleanPath hasSuffix:@".ogg"] || [cleanPath hasSuffix:@".wav"] || [cleanPath hasSuffix:@".opus"] || [lowerMime hasPrefix:@"audio/"]) {
        return GRMediaFormatAudio;
    }
    if ([lowerMime hasPrefix:@"video/"]) {
        return GRMediaFormatMP4;
    }
    return GRMediaFormatUnknown;
}

- (BOOL)isMediaSegmentURL:(NSString *)urlStr {
    NSString *path = [NSURL URLWithString:urlStr].path.lowercaseString ?: urlStr.lowercaseString;
    if ([path hasSuffix:@".ts"] || [path hasSuffix:@".m4s"] || [path hasSuffix:@".cmfv"] || [path hasSuffix:@".cmfa"]) {
        return YES;
    }
    return NO;
}

- (void)registerCandidateURL:(NSString *)urlStr
                       title:(nullable NSString *)title
                     pageURL:(nullable NSString *)pageURL
                    mimeType:(nullable NSString *)mimeType
                    duration:(NSTimeInterval)duration
                     headers:(nullable NSDictionary<NSString *, NSString *> *)headers
                    subLabel:(nullable NSString *)subLabel
                     subLang:(nullable NSString *)subLang {
    if (!urlStr.length) return;
    if ([urlStr hasPrefix:@"blob:"] || [urlStr hasPrefix:@"data:"]) return;
    if ([self isMediaSegmentURL:urlStr]) return;
    if ([self isDomainBlocked:pageURL ?: urlStr]) return;

    GRMediaFormat fmt = [self detectFormatForURL:urlStr mimeType:mimeType];
    if (fmt == GRMediaFormatUnknown) return;

    NSDictionary *prefs = [GRRootPath loadPreferences];
    BOOL ignoreShort = prefs[@"ignoreShortClips"] ? [prefs[@"ignoreShortClips"] boolValue] : YES;
    if (ignoreShort && duration > 0 && duration < 5.0 && fmt != GRMediaFormatSubtitle) {
        return;
    }

    dispatch_async(self.syncQueue, ^{
        if ([self.seenURLs containsObject:urlStr]) return;
        [self.seenURLs addObject:urlStr];

        if (fmt == GRMediaFormatSubtitle) {
            GRSubtitleTrack *sub = [[GRSubtitleTrack alloc] init];
            sub.url = urlStr;
            sub.label = subLabel.length ? subLabel : ([NSURL URLWithString:urlStr].lastPathComponent ?: @"ترجمة");
            sub.language = subLang;
            sub.format = [urlStr.lowercaseString containsString:@".srt"] ? @"srt" : @"vtt";
            [self.orphanedSubtitles addObject:sub];
            for (GRMediaItem *existing in self.items) {
                [existing.subtitles addObject:sub];
            }
            dispatch_async(dispatch_get_main_queue(), ^{
                [[NSNotificationCenter defaultCenter] postNotificationName:GRMediaItemsDidUpdateNotification object:nil];
            });
            return;
        }

        GRMediaItem *item = [[GRMediaItem alloc] init];
        item.url = urlStr;
        item.pageURL = pageURL;
        item.mimeType = mimeType;
        item.format = fmt;
        item.duration = duration;

        NSString *cleanTitle = title.length ? title : [[NSURL URLWithString:urlStr].lastPathComponent stringByDeletingPathExtension];
        item.title = cleanTitle.length ? cleanTitle : @"فيديو مكتشف";
        item.customFilename = [GRMediaItem sanitizeFilename:item.title];

        if (headers) {
            [item.headers addEntriesFromDictionary:headers];
        }
        for (GRSubtitleTrack *sub in self.orphanedSubtitles) {
            [item.subtitles addObject:sub];
        }

        [self.items insertObject:item atIndex:0];
        if (self.items.count > 40) {
            [self.items removeLastObject];
        }

        dispatch_async(dispatch_get_main_queue(), ^{
            [[NSNotificationCenter defaultCenter] postNotificationName:GRMediaItemsDidUpdateNotification object:nil];
        });

        [GRPlaylistParser inspectMediaItem:item completion:^(GRMediaItem *updatedItem) {
            [[NSNotificationCenter defaultCenter] postNotificationName:GRMediaItemsDidUpdateNotification object:nil];
        }];
    });
}

- (void)userContentController:(WKUserContentController *)userContentController didReceiveScriptMessage:(WKScriptMessage *)message {
    if (![message.name isEqualToString:GRScriptHandlerName]) return;
    if (![message.body isKindOfClass:[NSDictionary class]]) return;

    NSDictionary *body = (NSDictionary *)message.body;
    NSString *urlStr = body[@"url"];
    if (![urlStr isKindOfClass:[NSString class]] || !urlStr.length) return;

    NSMutableDictionary<NSString *, NSString *> *headers = [NSMutableDictionary dictionary];
    if ([body[@"referer"] isKindOfClass:[NSString class]] && [body[@"referer"] length]) {
        headers[@"Referer"] = body[@"referer"];
        NSURL *refURL = [NSURL URLWithString:body[@"referer"]];
        if (refURL.scheme && refURL.host) {
            headers[@"Origin"] = [NSString stringWithFormat:@"%@://%@", refURL.scheme, refURL.host];
        }
    }
    if ([body[@"userAgent"] isKindOfClass:[NSString class]] && [body[@"userAgent"] length]) {
        headers[@"User-Agent"] = body[@"userAgent"];
    }

    NSTimeInterval dur = [body[@"duration"] isKindOfClass:[NSNumber class]] ? [body[@"duration"] doubleValue] : 0;
    [self registerCandidateURL:urlStr
                         title:[body[@"title"] isKindOfClass:[NSString class]] ? body[@"title"] : nil
                       pageURL:[body[@"pageURL"] isKindOfClass:[NSString class]] ? body[@"pageURL"] : nil
                      mimeType:[body[@"mimeType"] isKindOfClass:[NSString class]] ? body[@"mimeType"] : nil
                      duration:dur
                       headers:headers
                      subLabel:[body[@"subLabel"] isKindOfClass:[NSString class]] ? body[@"subLabel"] : nil
                       subLang:[body[@"subLang"] isKindOfClass:[NSString class]] ? body[@"subLang"] : nil];
}

- (void)inspectNativeRequest:(NSURLRequest *)request response:(nullable NSURLResponse *)response {
    if (!request.URL.absoluteString.length) return;
    if ([request valueForHTTPHeaderField:@"X-Grabby-Internal"] != nil) return;

    NSString *urlStr = response.URL.absoluteString ?: request.URL.absoluteString;
    NSString *mime = response.MIMEType;
    if ([response isKindOfClass:[NSHTTPURLResponse class]]) {
        NSDictionary *allHdrs = ((NSHTTPURLResponse *)response).allHeaderFields;
        NSString *ct = allHdrs[@"Content-Type"] ?: allHdrs[@"content-type"];
        if (ct.length) mime = ct;
    }

    NSMutableDictionary<NSString *, NSString *> *headers = [NSMutableDictionary dictionary];
    [request.allHTTPHeaderFields enumerateKeysAndObjectsUsingBlock:^(NSString *key, NSString *val, BOOL *stop) {
        NSString *lk = key.lowercaseString;
        if ([lk isEqualToString:@"referer"] || [lk isEqualToString:@"origin"] || [lk isEqualToString:@"user-agent"]) {
            headers[key] = val;
        }
    }];

    [self registerCandidateURL:urlStr
                         title:nil
                       pageURL:headers[@"Referer"]
                      mimeType:mime
                      duration:0
                       headers:headers
                      subLabel:nil
                       subLang:nil];
}

- (NSArray<GRMediaItem *> *)detectedItems {
    __block NSArray<GRMediaItem *> *snapshot = nil;
    dispatch_sync(self.syncQueue, ^{
        snapshot = [self.items copy];
    });
    return snapshot ?: @[];
}

- (void)clearDetectedItems {
    dispatch_async(self.syncQueue, ^{
        [self.items removeAllObjects];
        [self.orphanedSubtitles removeAllObjects];
        [self.seenURLs removeAllObjects];
        dispatch_async(dispatch_get_main_queue(), ^{
            [[NSNotificationCenter defaultCenter] postNotificationName:GRMediaItemsDidUpdateNotification object:nil];
        });
    });
}

- (void)removeItemWithID:(NSString *)itemID {
    dispatch_async(self.syncQueue, ^{
        NSIndexSet *idx = [self.items indexesOfObjectsPassingTest:^BOOL(GRMediaItem *obj, NSUInteger i, BOOL *stop) {
            return [obj.itemID isEqualToString:itemID];
        }];
        [self.items removeObjectsAtIndexes:idx];
        dispatch_async(dispatch_get_main_queue(), ^{
            [[NSNotificationCenter defaultCenter] postNotificationName:GRMediaItemsDidUpdateNotification object:nil];
        });
    });
}

@end
