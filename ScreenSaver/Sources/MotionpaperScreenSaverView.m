#import "MotionpaperScreenSaverView.h"

#import <AVFoundation/AVFoundation.h>
#import <QuartzCore/QuartzCore.h>
#import <pwd.h>
#import <string.h>
#import <unistd.h>

static NSString * const MotionpaperVideoRelativePath =
    @"Library/Application Support/Motionpaper/Lock Screen/current.mov";

@interface MotionpaperScreenSaverView ()

@property(nonatomic, strong) CALayer *contentLayer;
@property(nonatomic, strong) CAGradientLayer *gradientLayer;
@property(nonatomic, strong) CALayer *posterLayer;
@property(nonatomic, strong) AVPlayerLayer *playerLayer;
@property(nonatomic, strong, nullable) AVURLAsset *loadingAsset;
@property(nonatomic, strong, nullable) AVQueuePlayer *player;
@property(nonatomic, strong, nullable) AVPlayerLooper *playerLooper;
@property(nonatomic, strong, nullable) id playbackFailureObserver;
@property(nonatomic, strong, nullable) NSDate *nextVideoRetryDate;
@property(nonatomic) NSUInteger playbackGeneration;
@property(nonatomic) BOOL wantsPlayback;

@end

@implementation MotionpaperScreenSaverView

+ (BOOL)performGammaFade
{
    return YES;
}

- (instancetype)initWithFrame:(NSRect)frame isPreview:(BOOL)isPreview
{
    self = [super initWithFrame:frame isPreview:isPreview];
    if (self) {
        // Core Animation drives both the fallback and video, so the
        // ScreenSaverView timer only needs to remain a low-frequency watchdog.
        self.animationTimeInterval = 1.0;
        [self buildLayerTree];
    }
    return self;
}

- (nullable instancetype)initWithCoder:(NSCoder *)coder
{
    self = [super initWithCoder:coder];
    if (self) {
        self.animationTimeInterval = 1.0;
        [self buildLayerTree];
    }
    return self;
}

- (void)dealloc
{
    [self tearDownPlayback];
}

- (BOOL)isOpaque
{
    return YES;
}

- (void)buildLayerTree
{
    self.wantsLayer = YES;

    CALayer *contentLayer = [CALayer layer];
    contentLayer.backgroundColor = NSColor.blackColor.CGColor;
    contentLayer.masksToBounds = YES;
    self.layer = contentLayer;
    self.contentLayer = contentLayer;

    CAGradientLayer *gradientLayer = [CAGradientLayer layer];
    gradientLayer.startPoint = CGPointMake(0.08, 0.05);
    gradientLayer.endPoint = CGPointMake(0.92, 0.95);
    gradientLayer.locations = @[@0.0, @0.34, @0.68, @1.0];
    gradientLayer.colors = [self gradientColorsForPhase:0];
    // Hidden until the staged movie turns out to be missing or unplayable, so
    // its generic colors never flash ahead of the wallpaper's first frame.
    gradientLayer.hidden = YES;
    [contentLayer addSublayer:gradientLayer];
    self.gradientLayer = gradientLayer;

    CALayer *posterLayer = [CALayer layer];
    posterLayer.contentsGravity = kCAGravityResizeAspectFill;
    posterLayer.hidden = YES;
    [contentLayer addSublayer:posterLayer];
    self.posterLayer = posterLayer;

    AVPlayerLayer *playerLayer = [AVPlayerLayer playerLayerWithPlayer:nil];
    playerLayer.videoGravity = AVLayerVideoGravityResizeAspectFill;
    playerLayer.backgroundColor = NSColor.blackColor.CGColor;
    playerLayer.opacity = 0.0f;
    playerLayer.hidden = YES;
    [contentLayer addSublayer:playerLayer];
    self.playerLayer = playerLayer;

    [self updateLayerFrames];
}

- (void)layout
{
    [super layout];
    [self updateLayerFrames];
}

- (void)setFrameSize:(NSSize)newSize
{
    [super setFrameSize:newSize];
    [self updateLayerFrames];
}

- (void)viewDidMoveToWindow
{
    [super viewDidMoveToWindow];
    if (self.window == nil) {
        self.wantsPlayback = NO;
        [self tearDownPlayback];
        [self.gradientLayer removeAllAnimations];
        return;
    }
    CGFloat scale = self.window.backingScaleFactor ?: NSScreen.mainScreen.backingScaleFactor;
    self.contentLayer.contentsScale = scale;
    self.gradientLayer.contentsScale = scale;
    self.posterLayer.contentsScale = scale;
    self.playerLayer.contentsScale = scale;
    [self updateLayerFrames];
}

- (void)updateLayerFrames
{
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    CGRect bounds = NSRectToCGRect(self.bounds);
    self.contentLayer.frame = bounds;
    self.gradientLayer.frame = bounds;
    self.posterLayer.frame = bounds;
    self.playerLayer.frame = bounds;
    [CATransaction commit];
}

- (void)startAnimation
{
    [super startAnimation];
    self.wantsPlayback = YES;
    [self prepareVideo];
}

- (void)stopAnimation
{
    self.wantsPlayback = NO;
    [self tearDownPlayback];
    [self.gradientLayer removeAllAnimations];
    [super stopAnimation];
}

- (void)animateOneFrame
{
    // CAKeyframeAnimation and AVPlayer are display-clock driven. Keeping this
    // as a low-frequency lifecycle watchdog avoids needless per-frame work and
    // mitigates legacy hosts that detach a view without calling stopAnimation.
    if (self.wantsPlayback && (self.window == nil || !self.window.visible)) {
        self.wantsPlayback = NO;
        [self tearDownPlayback];
        [self.gradientLayer removeAllAnimations];
        return;
    }
    if (self.wantsPlayback && self.player == nil && self.loadingAsset == nil &&
        (self.nextVideoRetryDate == nil ||
         [self.nextVideoRetryDate compare:NSDate.date] != NSOrderedDescending)) {
        [self prepareVideo];
    }
}

#pragma mark - Video

- (NSURL *)videoURL
{
    // ScreenSaverEngine is sandboxed; NSHomeDirectory() may therefore resolve
    // to its container rather than the signed-in user's actual home directory.
    // Resolve the effective user's POSIX home so the host can find the exact
    // read-only compatibility file that Motionpaper disclosed and staged.
    struct passwd *passwordEntry = getpwuid(getuid());
    if (passwordEntry == NULL || passwordEntry->pw_dir == NULL) {
        return nil;
    }
    NSString *home = [[NSFileManager defaultManager]
        stringWithFileSystemRepresentation:passwordEntry->pw_dir
                                    length:strlen(passwordEntry->pw_dir)];
    NSString *path = [home stringByAppendingPathComponent:MotionpaperVideoRelativePath];
    return [NSURL fileURLWithPath:path isDirectory:NO];
}

- (void)prepareVideo
{
    [self tearDownPlayback];
    self.wantsPlayback = YES;
    self.nextVideoRetryDate = [NSDate dateWithTimeIntervalSinceNow:5.0];

    NSURL *videoURL = [self videoURL];
    NSNumber *isRegularFile = nil;
    NSError *resourceError = nil;
    if (videoURL == nil ||
        ![videoURL getResourceValue:&isRegularFile
                             forKey:NSURLIsRegularFileKey
                              error:&resourceError] || !isRegularFile.boolValue) {
        [self showFallback];
        return;
    }

    NSUInteger generation = ++self.playbackGeneration;
    AVURLAsset *asset = [AVURLAsset URLAssetWithURL:videoURL
                                           options:@{ AVURLAssetPreferPreciseDurationAndTimingKey: @NO }];
    self.loadingAsset = asset;
    [self loadPosterFromAsset:asset generation:generation];

    __weak MotionpaperScreenSaverView *weakSelf = self;
    [asset loadValuesAsynchronouslyForKeys:@[@"duration", @"playable"] completionHandler:^{
        NSError *statusError = nil;
        AVKeyValueStatus durationStatus = [asset statusOfValueForKey:@"duration" error:&statusError];
        AVKeyValueStatus playableStatus = [asset statusOfValueForKey:@"playable" error:&statusError];
        CMTime duration = asset.duration;

        if (durationStatus != AVKeyValueStatusLoaded ||
            playableStatus != AVKeyValueStatusLoaded ||
            !asset.playable ||
            !CMTIME_IS_NUMERIC(duration) ||
            CMTimeCompare(duration, kCMTimeZero) <= 0) {
            [weakSelf finishWithFallbackForGeneration:generation];
            return;
        }

        [asset loadTracksWithMediaType:AVMediaTypeVideo
                     completionHandler:^(NSArray<AVAssetTrack *> * _Nullable tracks,
                                         NSError * _Nullable trackError) {
            AVAssetTrack *sourceTrack = tracks.firstObject;
            if (sourceTrack == nil || trackError != nil) {
                [weakSelf finishWithFallbackForGeneration:generation];
                return;
            }

            [sourceTrack loadValuesAsynchronouslyForKeys:@[@"preferredTransform", @"timeRange"]
                                           completionHandler:^{
                // Accessing a property after its asynchronous load completed is
                // nonblocking. Identity is a safe fallback for malformed files.
                NSError *transformError = nil;
                CGAffineTransform transform = CGAffineTransformIdentity;
                if ([sourceTrack statusOfValueForKey:@"preferredTransform"
                                               error:&transformError] == AVKeyValueStatusLoaded) {
                    transform = sourceTrack.preferredTransform;
                }

                NSError *timeRangeError = nil;
                CMTimeRange sourceTimeRange = sourceTrack.timeRange;
                if ([sourceTrack statusOfValueForKey:@"timeRange"
                                               error:&timeRangeError] != AVKeyValueStatusLoaded ||
                    !CMTIMERANGE_IS_VALID(sourceTimeRange) ||
                    !CMTIME_IS_NUMERIC(sourceTimeRange.duration) ||
                    CMTimeCompare(sourceTimeRange.duration, kCMTimeZero) <= 0) {
                    [weakSelf finishWithFallbackForGeneration:generation];
                    return;
                }

                AVMutableComposition *composition = [AVMutableComposition composition];
                AVMutableCompositionTrack *videoTrack =
                    [composition addMutableTrackWithMediaType:AVMediaTypeVideo
                                             preferredTrackID:kCMPersistentTrackID_Invalid];
                NSError *insertionError = nil;
                BOOL inserted = [videoTrack insertTimeRange:sourceTimeRange
                                                    ofTrack:sourceTrack
                                                     atTime:kCMTimeZero
                                                      error:&insertionError];
                if (!inserted || insertionError != nil) {
                    [weakSelf finishWithFallbackForGeneration:generation];
                    return;
                }

                videoTrack.preferredTransform = transform;
                [weakSelf installComposition:composition generation:generation];
            }];
        }];
    }];
}

// Show the movie's first frame while the player builds, so the screen opens
// on the wallpaper itself rather than black or a placeholder.
- (void)loadPosterFromAsset:(AVAsset *)asset generation:(NSUInteger)generation
{
    // The movie may have changed since the last start, so never reuse an old poster.
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    self.posterLayer.hidden = YES;
    self.posterLayer.contents = nil;
    [CATransaction commit];

    AVAssetImageGenerator *generator = [AVAssetImageGenerator assetImageGeneratorWithAsset:asset];
    generator.appliesPreferredTrackTransform = YES;
    generator.requestedTimeToleranceBefore = kCMTimeZero;
    generator.requestedTimeToleranceAfter = kCMTimeZero;
    __weak MotionpaperScreenSaverView *weakSelf = self;
    [generator generateCGImageAsynchronouslyForTime:kCMTimeZero
                                  completionHandler:^(CGImageRef _Nullable image,
                                                      __unused CMTime actualTime,
                                                      __unused NSError * _Nullable error) {
        if (image == NULL) {
            return;
        }
        CGImageRetain(image);
        dispatch_async(dispatch_get_main_queue(), ^{
            MotionpaperScreenSaverView *strongSelf = weakSelf;
            if (strongSelf != nil && generation == strongSelf.playbackGeneration) {
                [CATransaction begin];
                [CATransaction setDisableActions:YES];
                strongSelf.posterLayer.contents = (__bridge id)image;
                strongSelf.posterLayer.hidden = NO;
                [CATransaction commit];
            }
            CGImageRelease(image);
        });
    }];
}

- (void)installComposition:(AVComposition *)composition generation:(NSUInteger)generation
{
    dispatch_async(dispatch_get_main_queue(), ^{
        if (!self.wantsPlayback || generation != self.playbackGeneration) {
            return;
        }

        // The composition contains only a video track. Even if the source file
        // has audio, no audio decoder/output or Now Playing registration is
        // created for this player.
        AVPlayerItem *templateItem = [AVPlayerItem playerItemWithAsset:composition];
        AVQueuePlayer *player = [AVQueuePlayer queuePlayerWithItems:@[]];
        player.muted = YES;
        player.volume = 0.0f;
        player.allowsExternalPlayback = NO;
        player.preventsDisplaySleepDuringVideoPlayback = NO;
        player.automaticallyWaitsToMinimizeStalling = YES;

        AVPlayerLooper *looper = [AVPlayerLooper playerLooperWithPlayer:player
                                                          templateItem:templateItem];
        if (looper.status == AVPlayerLooperStatusFailed) {
            [self tearDownPlayback];
            [self showFallback];
            self.nextVideoRetryDate = [NSDate dateWithTimeIntervalSinceNow:5.0];
            return;
        }

        self.player = player;
        self.playerLooper = looper;
        self.loadingAsset = nil;
        self.nextVideoRetryDate = nil;
        self.playerLayer.player = player;

        __weak MotionpaperScreenSaverView *weakSelf = self;
        self.playbackFailureObserver =
            [NSNotificationCenter.defaultCenter
                addObserverForName:AVPlayerItemFailedToPlayToEndTimeNotification
                            object:nil
                             queue:NSOperationQueue.mainQueue
                        usingBlock:^(__unused NSNotification *notification) {
            MotionpaperScreenSaverView *strongSelf = weakSelf;
            if (strongSelf.player != nil) {
                [strongSelf tearDownPlayback];
                [strongSelf showFallback];
                strongSelf.nextVideoRetryDate = [NSDate dateWithTimeIntervalSinceNow:5.0];
            }
        }];

        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        self.playerLayer.hidden = NO;
        self.playerLayer.opacity = 0.0f;
        [CATransaction commit];

        [player play];
        [self revealVideoWhenReadyForGeneration:generation attempt:0];
    });
}

- (void)revealVideoWhenReadyForGeneration:(NSUInteger)generation attempt:(NSUInteger)attempt
{
    if (!self.wantsPlayback || generation != self.playbackGeneration || self.player == nil) {
        return;
    }

    if (self.playerLayer.readyForDisplay) {
        [CATransaction begin];
        [CATransaction setAnimationDuration:0.35];
        [CATransaction setAnimationTimingFunction:
            [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut]];
        self.playerLayer.opacity = 1.0f;
        [CATransaction commit];

        // Once the crossfade is complete, stop the obscured fallback's GPU
        // animation. It is restarted on demand if playback later fails.
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.5 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            if (self.wantsPlayback &&
                generation == self.playbackGeneration &&
                self.playerLayer.readyForDisplay) {
                [self.gradientLayer removeAllAnimations];
            }
        });
        return;
    }

    // Keep the procedural fallback fully visible until AVFoundation has a
    // decoded frame. A corrupt or inaccessible movie never leaves a black
    // player layer covering the screen.
    if (attempt >= 300) {
        [self tearDownPlayback];
        [self showFallback];
        return;
    }

    __weak MotionpaperScreenSaverView *weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(NSEC_PER_SEC / 30)),
                   dispatch_get_main_queue(), ^{
        [weakSelf revealVideoWhenReadyForGeneration:generation attempt:attempt + 1];
    });
}

- (void)finishWithFallbackForGeneration:(NSUInteger)generation
{
    dispatch_async(dispatch_get_main_queue(), ^{
        if (generation == self.playbackGeneration) {
            self.loadingAsset = nil;
            [self showFallback];
            self.nextVideoRetryDate = [NSDate dateWithTimeIntervalSinceNow:5.0];
        }
    });
}

- (void)tearDownPlayback
{
    ++self.playbackGeneration;
    [self.loadingAsset cancelLoading];
    self.loadingAsset = nil;

    if (self.playbackFailureObserver != nil) {
        [NSNotificationCenter.defaultCenter removeObserver:self.playbackFailureObserver];
        self.playbackFailureObserver = nil;
    }

    [self.player pause];
    [self.playerLooper disableLooping];
    [self.player removeAllItems];
    self.playerLayer.player = nil;
    self.player = nil;
    self.playerLooper = nil;

    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    self.playerLayer.opacity = 0.0f;
    self.playerLayer.hidden = YES;
    [CATransaction commit];
}

#pragma mark - Procedural fallback

- (NSArray *)gradientColorsForPhase:(CGFloat)phase
{
    NSColorSpace *space = NSColorSpace.sRGBColorSpace;
    NSColor *(^color)(CGFloat, CGFloat, CGFloat) = ^NSColor *(CGFloat hue,
                                                               CGFloat saturation,
                                                               CGFloat brightness) {
        hue = hue - floor(hue);
        return [[NSColor colorWithHue:hue
                           saturation:saturation
                           brightness:brightness
                                alpha:1.0] colorUsingColorSpace:space];
    };

    NSColor *midnight = color(0.64 + phase, 0.72, 0.16);
    NSColor *violet = color(0.76 + phase, 0.70, 0.40);
    NSColor *cyan = color(0.52 + phase, 0.64, 0.52);
    NSColor *ember = color(0.93 + phase, 0.55, 0.31);
    return @[
        (__bridge id)midnight.CGColor,
        (__bridge id)violet.CGColor,
        (__bridge id)cyan.CGColor,
        (__bridge id)ember.CGColor,
    ];
}

- (void)startGradientAnimationIfNeeded
{
    if ([self.gradientLayer animationForKey:@"motionpaper.colors"] != nil) {
        return;
    }

    self.gradientLayer.colors = [self gradientColorsForPhase:0.0];

    CAKeyframeAnimation *colors = [CAKeyframeAnimation animationWithKeyPath:@"colors"];
    colors.values = @[
        [self gradientColorsForPhase:0.00],
        [self gradientColorsForPhase:0.11],
        [self gradientColorsForPhase:0.23],
        [self gradientColorsForPhase:0.00],
    ];
    colors.keyTimes = @[@0.0, @0.34, @0.70, @1.0];
    colors.duration = 24.0;
    colors.repeatCount = HUGE_VALF;
    colors.calculationMode = kCAAnimationCubic;
    colors.removedOnCompletion = NO;
    [self.gradientLayer addAnimation:colors forKey:@"motionpaper.colors"];

    CAKeyframeAnimation *startPoint = [CAKeyframeAnimation animationWithKeyPath:@"startPoint"];
    startPoint.values = @[
        [NSValue valueWithPoint:NSMakePoint(0.04, 0.02)],
        [NSValue valueWithPoint:NSMakePoint(0.32, 0.04)],
        [NSValue valueWithPoint:NSMakePoint(0.08, 0.28)],
        [NSValue valueWithPoint:NSMakePoint(0.04, 0.02)],
    ];
    startPoint.duration = 18.0;
    startPoint.repeatCount = HUGE_VALF;
    startPoint.calculationMode = kCAAnimationCubic;
    startPoint.removedOnCompletion = NO;
    [self.gradientLayer addAnimation:startPoint forKey:@"motionpaper.startPoint"];

    CAKeyframeAnimation *endPoint = [CAKeyframeAnimation animationWithKeyPath:@"endPoint"];
    endPoint.values = @[
        [NSValue valueWithPoint:NSMakePoint(0.96, 0.98)],
        [NSValue valueWithPoint:NSMakePoint(0.72, 0.88)],
        [NSValue valueWithPoint:NSMakePoint(0.94, 0.66)],
        [NSValue valueWithPoint:NSMakePoint(0.96, 0.98)],
    ];
    endPoint.duration = 21.0;
    endPoint.repeatCount = HUGE_VALF;
    endPoint.calculationMode = kCAAnimationCubic;
    endPoint.removedOnCompletion = NO;
    [self.gradientLayer addAnimation:endPoint forKey:@"motionpaper.endPoint"];
}

- (void)showFallback
{
    // A poster of the real wallpaper beats the generic gradient, so the
    // gradient only appears when no frame could be read at all.
    self.gradientLayer.hidden = !self.posterLayer.hidden;
    [self startGradientAnimationIfNeeded];
    [CATransaction begin];
    [CATransaction setAnimationDuration:0.2];
    self.playerLayer.opacity = 0.0f;
    [CATransaction commit];
}

@end
