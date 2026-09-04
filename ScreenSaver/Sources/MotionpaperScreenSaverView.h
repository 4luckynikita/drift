#import <ScreenSaver/ScreenSaver.h>

NS_ASSUME_NONNULL_BEGIN

/// The system-hosted Motionpaper lock-screen companion.
///
/// The view intentionally has no controls and never creates an audio track.
/// macOS may create a separate full-size instance for each display; actual
/// multi-display hosting remains OS-dependent, especially on macOS 26.
@interface MotionpaperScreenSaverView : ScreenSaverView
@end

NS_ASSUME_NONNULL_END
