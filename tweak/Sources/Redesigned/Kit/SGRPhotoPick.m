#import <PhotosUI/PhotosUI.h>
#import <ImageIO/ImageIO.h>
#import <AVFoundation/AVFoundation.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import "Core/SGCore.h"
#import "Core/SGGlass.h"
#import "Settings/SGPageStyle.h"
#import "SGRPhotoPick.h"

static const NSTimeInterval kLongestClip = 60;

// The newest pick, and the lock that orders a pick's write and a removal against the others.
static NSUInteger newest;

static NSArray<NSString *> *clipTypes(void) { return @[@"mov", @"mp4", @"m4v"]; }

static NSURL *clipNamed(NSURL *still, NSString *type) {
    return [still.URLByDeletingPathExtension URLByAppendingPathExtension:type];
}

NSURL *SGRClipBeside(NSURL *still) {
    for (NSString *type in clipTypes()) {
        NSURL *clip = clipNamed(still, type);
        if ([NSFileManager.defaultManager fileExistsAtPath:clip.path]) return clip;
    }
    return nil;
}

static void removeClips(NSURL *still) {
    for (NSString *type in clipTypes()) [NSFileManager.defaultManager removeItemAtURL:clipNamed(still, type) error:nil];
}

static BOOL save(NSData *data, NSURL *url) {
    NSError *failure = nil;
    if ([NSFileManager.defaultManager createDirectoryAtURL:url.URLByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:&failure]
        && [data writeToURL:url options:NSDataWritingAtomic error:&failure]) return YES;
    SGLog(@"redesign: photo not stored: %@", failure.localizedDescription);
    return NO;
}

// Off the main thread. The picture upright, its longest side `longSide` at most; nil when it could not be read.
static UIImage *scaledPicture(NSURL *picked, CGFloat longSide) {
    CGImageSourceRef source = CGImageSourceCreateWithURL((__bridge CFURLRef)picked, NULL);
    if (!source) return nil;
    NSDictionary *options = @{
        (id)kCGImageSourceCreateThumbnailFromImageAlways: @YES,
        (id)kCGImageSourceCreateThumbnailWithTransform: @YES,
        (id)kCGImageSourceThumbnailMaxPixelSize: @(longSide),
    };
    CGImageRef scaled = CGImageSourceCreateThumbnailAtIndex(source, 0, (__bridge CFDictionaryRef)options);
    CFRelease(source);
    if (!scaled) return nil;
    UIImage *image = [UIImage imageWithCGImage:scaled];
    CGImageRelease(scaled);
    return image;
}

// Off the main thread. Copies the video as it is beside `still` and writes its first frame, scaled like a photo, as `still`.
// Nil when it could not be read or written, or when it is too long (`tooLong`).
static UIImage *storeClip(NSURL *picked, NSURL *still, CGFloat longSide, NSURL **clip, BOOL *tooLong) {
    NSString *type = picked.pathExtension.lowercaseString;
    if (![clipTypes() containsObject:type]) {
        SGLog(@"redesign: video type .%@ not kept", type);
        return nil;
    }
    AVURLAsset *asset = [AVURLAsset URLAssetWithURL:picked options:nil];
    dispatch_semaphore_t loaded = dispatch_semaphore_create(0);
    [asset loadValuesAsynchronouslyForKeys:@[@"duration"] completionHandler:^{ dispatch_semaphore_signal(loaded); }];
    dispatch_semaphore_wait(loaded, DISPATCH_TIME_FOREVER);
    if (CMTimeGetSeconds(asset.duration) > kLongestClip) {
        *tooLong = YES;
        return nil;
    }
    AVAssetImageGenerator *generator = [AVAssetImageGenerator assetImageGeneratorWithAsset:asset];
    generator.appliesPreferredTrackTransform = YES;
    generator.maximumSize = CGSizeMake(longSide, longSide);
    __block CGImageRef frame = NULL;
    dispatch_semaphore_t generated = dispatch_semaphore_create(0);
    [generator generateCGImageAsynchronouslyForTime:kCMTimeZero completionHandler:^(CGImageRef image, CMTime actual, NSError *error) {
        frame = CGImageRetain(image);
        dispatch_semaphore_signal(generated);
    }];
    dispatch_semaphore_wait(generated, DISPATCH_TIME_FOREVER);
    if (!frame) return nil;
    UIImage *image = [UIImage imageWithCGImage:frame];
    CGImageRelease(frame);
    NSFileManager *files = NSFileManager.defaultManager;
    NSURL *final = clipNamed(still, type), *part = [still.URLByDeletingPathExtension URLByAppendingPathExtension:@"part"];
    NSError *failure = nil;
    [files createDirectoryAtURL:still.URLByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:nil];
    [files removeItemAtURL:part error:nil];
    if (![files copyItemAtURL:picked toURL:part error:&failure]) {
        SGLog(@"redesign: video not stored: %@", failure.localizedDescription);
        return nil;
    }
    removeClips(still);
    if (![files moveItemAtURL:part toURL:final error:&failure]) {
        SGLog(@"redesign: video not stored: %@", failure.localizedDescription);
        return nil;
    }
    if (!save(UIImageJPEGRepresentation(image, 0.85), still)) {
        [files removeItemAtURL:final error:nil];
        return nil;
    }
    *clip = final;
    return image;
}

static void showTooLong(void) {
    // The picker may still be going away, and nothing can be presented until it has.
    id<UIViewControllerTransitionCoordinator> leaving = SGTopController().isBeingDismissed ? SGTopController().transitionCoordinator : nil;
    if (leaving) {
        [leaving animateAlongsideTransition:nil completion:^(id<UIViewControllerTransitionCoordinatorContext> context) { showTooLong(); }];
        return;
    }
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Video too long" message:@"Pick a video of one minute or less." preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
    SGPresentDark(alert);
    [SGTopController() presentViewController:alert animated:YES completion:nil];
}

@interface SGRPhotoPicker : NSObject <PHPickerViewControllerDelegate>
@property (nonatomic, copy) NSURL *destination;
@property (nonatomic) CGFloat longSide;
@property (nonatomic) BOOL video;
@property (nonatomic, copy) NSData *(^encode)(UIImage *image);
@property (nonatomic, copy) void (^done)(UIImage *image, NSURL *clip);
@end

@implementation SGRPhotoPicker

- (void)picker:(PHPickerViewController *)picker didFinishPicking:(NSArray<PHPickerResult *> *)results {
    [picker dismissViewControllerAnimated:YES completion:nil];
    NSItemProvider *provider = results.firstObject.itemProvider;
    if (!provider) return;
    NSURL *destination = self.destination;
    CGFloat longSide = self.longSide;
    BOOL video = self.video;
    NSData *(^encode)(UIImage *) = self.encode;
    void (^done)(UIImage *, NSURL *) = self.done;
    NSUInteger pick;
    @synchronized(SGRPhotoPicker.class) { pick = ++newest; }
    // The file is there only inside the handler, which runs off the main thread.
    [provider loadFileRepresentationForTypeIdentifier:(video ? UTTypeMovie : UTTypeImage).identifier completionHandler:^(NSURL *file, NSError *error) {
        // A picture is scaled and encoded before the lock: an encoder can take a second, and the main thread takes the lock too.
        UIImage *image = video || !file ? nil : scaledPicture(file, longSide);
        NSData *data = !image ? nil : encode ? encode(image) : UIImageJPEGRepresentation(image, 0.85);
        NSURL *clip = nil;
        BOOL stale, tooLong = NO;
        @synchronized(SGRPhotoPicker.class) {
            stale = pick != newest;
            if (!stale && video && file) image = storeClip(file, destination, longSide, &clip, &tooLong);
            // A picture replaces a video of the same name.
            else if (!stale && image) { if (save(data, destination)) removeClips(destination); else image = nil; }
        }
        if (stale) return;
        if (!image && !tooLong) SGLog(@"redesign: photo not read: %@", error.localizedDescription);
        dispatch_async(dispatch_get_main_queue(), ^{
            if (tooLong) return showTooLong();
            if (!image) return;
            @synchronized(SGRPhotoPicker.class) { if (pick != newest) return; }
            done(image, clip);
        });
    }];
}

@end

static void present(NSURL *destination, CGFloat longSide, BOOL video, NSData *(^encode)(UIImage *), void (^done)(UIImage *image, NSURL *clip)) {
    static SGRPhotoPicker *delegate;
    if (!delegate) delegate = [SGRPhotoPicker new];
    PHPickerConfiguration *configuration = [PHPickerConfiguration new];
    configuration.filter = video ? PHPickerFilter.videosFilter : PHPickerFilter.imagesFilter;
    configuration.selectionLimit = 1;
    PHPickerViewController *picker = [[PHPickerViewController alloc] initWithConfiguration:configuration];
    delegate.destination = destination;
    delegate.longSide = longSide;
    delegate.video = video;
    delegate.encode = encode;
    delegate.done = done;
    picker.delegate = delegate;
    SGPresentDark(picker);
    [SGTopController() presentViewController:picker animated:YES completion:nil];
}

void SGRPickPhotoAs(NSURL *destination, CGFloat longSide, NSData *(^encode)(UIImage *scaled), void (^done)(UIImage *image)) {
    present(destination, longSide, NO, encode, ^(UIImage *image, NSURL *clip) { done(image); });
}

void SGRPickPhoto(NSURL *destination, CGFloat longSide, void (^done)(UIImage *image)) {
    SGRPickPhotoAs(destination, longSide, nil, done);
}

void SGRPickVideo(NSURL *destination, CGFloat longSide, void (^done)(UIImage *still, NSURL *clip)) {
    present(destination, longSide, YES, nil, done);
}

// A removal drops a pick that has not been written yet, so a late write cannot bring the picture back.
static void removeLocked(NSURL *still) {
    NSError *failure = nil;
    if (![NSFileManager.defaultManager removeItemAtURL:still error:&failure]) SGLog(@"redesign: photo not removed: %@", failure.localizedDescription);
    removeClips(still);
}

// Off the main thread, in the order of the picks' writes.
void SGRRemovePhoto(NSURL *still) {
    @synchronized(SGRPhotoPicker.class) { newest++; }
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        @synchronized(SGRPhotoPicker.class) { removeLocked(still); }
    });
}

void SGRRemovePhotoNow(NSURL *still) {
    @synchronized(SGRPhotoPicker.class) { newest++; removeLocked(still); }
}

NSString *SGRPlainID(NSString *identifier) {
    static NSCharacterSet *other;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ other = [NSCharacterSet characterSetWithCharactersInString:@"0123456789abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ"].invertedSet; });
    return identifier.length && [identifier rangeOfCharacterFromSet:other].location == NSNotFound ? identifier : nil;
}
