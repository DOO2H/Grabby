#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface GRRootPath : NSObject

/// Resolves a jailbreak-relative path (e.g. "/usr/bin/ffmpeg") safely on
/// Dopamine Rootless (/var/jb), Dopamine RootHide (jbroot), or Rootful.
+ (NSString *)jbRootPath:(NSString *)relativePath;

/// Returns full path to ffmpeg binary if installed, otherwise nil.
+ (nullable NSString *)ffmpegPath;

/// Returns the user-accessible Grabby downloads directory (visible in Files / Filza).
+ (NSString *)downloadsDirectory;

/// Returns a clean temporary workspace directory for segment downloads.
+ (NSString *)temporaryDirectoryForTaskID:(NSString *)taskID;

/// Cleans all orphaned temporary download folders.
+ (void)cleanupAllTemporaryFiles;

/// Loads Grabby user preferences safely across Rootless & RootHide.
+ (NSDictionary *)loadPreferences;

@end

NS_ASSUME_NONNULL_END
