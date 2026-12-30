#import "GRRootPath.h"
#import <dlfcn.h>

#if __has_include(<roothide.h>)
#include <roothide.h>
#define GR_HAS_ROOTHIDE_HEADER 1
#else
#define GR_HAS_ROOTHIDE_HEADER 0
#endif

typedef const char *(*gr_jbroot_fn)(const char *);

@implementation GRRootPath

+ (NSString *)jbRootPath:(NSString *)relativePath {
    if (!relativePath) return @"/";
    NSString *normalized = [relativePath hasPrefix:@"/"] ? relativePath : [@"/" stringByAppendingString:relativePath];

#if GR_HAS_ROOTHIDE_HEADER
    const char *resolved = jbroot(normalized.UTF8String);
    if (resolved) {
        return [NSString stringWithUTF8String:resolved];
    }
#else
    static gr_jbroot_fn dynamic_jbroot = NULL;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        dynamic_jbroot = (gr_jbroot_fn)dlsym(RTLD_DEFAULT, "jbroot");
        if (!dynamic_jbroot) {
            void *handle = dlopen("@loader_path/.jbroot/usr/lib/libroothide.dylib", RTLD_LAZY);
            if (!handle) {
                handle = dlopen("/usr/lib/libroothide.dylib", RTLD_LAZY);
            }
            if (handle) {
                dynamic_jbroot = (gr_jbroot_fn)dlsym(handle, "jbroot");
            }
        }
    });

    if (dynamic_jbroot) {
        const char *resolved = dynamic_jbroot(normalized.UTF8String);
        if (resolved) {
            return [NSString stringWithUTF8String:resolved];
        }
    }
#endif

    NSFileManager *fm = [NSFileManager defaultManager];
    if ([fm fileExistsAtPath:@"/var/jb"]) {
        return [@"/var/jb" stringByAppendingString:normalized];
    }
    return normalized;
}

+ (nullable NSString *)ffmpegPath {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSArray<NSString *> *candidates = @[
        [self jbRootPath:@"/usr/bin/ffmpeg"],
        [self jbRootPath:@"/usr/local/bin/ffmpeg"],
        @"/var/jb/usr/bin/ffmpeg",
        @"/usr/bin/ffmpeg"
    ];
    for (NSString *path in candidates) {
        if ([fm isExecutableFileAtPath:path]) {
            return path;
        }
    }
    return nil;
}

+ (NSString *)downloadsDirectory {
    NSFileManager *fm = [NSFileManager defaultManager];

    NSString *appDocs = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject;
    NSMutableArray<NSString *> *preferredPaths = [NSMutableArray arrayWithObject:@"/var/mobile/Documents/Grabby"];
    if (appDocs.length > 0) {
        [preferredPaths addObject:[appDocs stringByAppendingPathComponent:@"Grabby"]];
    }

    for (NSString *dir in preferredPaths) {
        if (!dir.length) continue;
        NSError *err = nil;
        if ([fm createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:&err]) {
            if ([fm isWritableFileAtPath:dir]) {
                return dir;
            }
        }
    }

    NSString *fallback = [NSTemporaryDirectory() stringByAppendingPathComponent:@"GrabbyDownloads"];
    [fm createDirectoryAtPath:fallback withIntermediateDirectories:YES attributes:nil error:nil];
    return fallback;
}

+ (NSString *)temporaryDirectoryForTaskID:(NSString *)taskID {
    NSString *root = [NSTemporaryDirectory() stringByAppendingPathComponent:@"GrabbyTemp"];
    NSString *dir = [root stringByAppendingPathComponent:(taskID.length ? taskID : [[NSUUID UUID] UUIDString])];
    [[NSFileManager defaultManager] createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
    return dir;
}

+ (void)cleanupAllTemporaryFiles {
    NSString *root = [NSTemporaryDirectory() stringByAppendingPathComponent:@"GrabbyTemp"];
    [[NSFileManager defaultManager] removeItemAtPath:root error:nil];
}

+ (NSDictionary *)loadPreferences {
    NSArray<NSString *> *paths = @[
        [self jbRootPath:@"/var/mobile/Library/Preferences/com.grabby.tweak.plist"],
        @"/var/mobile/Library/Preferences/com.grabby.tweak.plist"
    ];
    for (NSString *path in paths) {
        NSDictionary *dict = [NSDictionary dictionaryWithContentsOfFile:path];
        if (dict) {
            return dict;
        }
    }
    NSDictionary *defaultsDict = [[NSUserDefaults standardUserDefaults] persistentDomainForName:@"com.grabby.tweak"];
    return defaultsDict ?: @{};
}

@end
