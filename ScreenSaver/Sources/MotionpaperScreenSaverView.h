#import <ScreenSaver/ScreenSaver.h>

NS_ASSUME_NONNULL_BEGIN

/// The system-hosted Motionpaper lock-screen companion.
///
/// The view intentionally has no controls and never creates an audio track.
/// ScreenSaverEngine creates a separate full-size instance for each display.
@interface MotionpaperScreenSaverView : ScreenSaverView
@end

NS_ASSUME_NONNULL_END
