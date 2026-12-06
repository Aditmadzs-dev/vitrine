#import <PhotosUI/PhotosUI.h>
#import <ImageIO/ImageIO.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import "Core/SGCore.h"
#import "Core/SGGlass.h"
#import "Settings/SGPageStyle.h"
#import "SGRPhotoPick.h"

// A picture of more pixels is refused before it is decoded: ImageIO decodes some formats (PNG) whole before scaling.
static const CGFloat kMostPixels = 100e6;

// The newest pick of each destination, by its path. Taken under the lock, which also covers the file swap and a removal.
static NSMutableDictionary<NSString *, NSNumber *> *newest;

// Under the lock.
static NSUInteger bump(NSURL *destination) {
    if (!newest) newest = [NSMutableDictionary new];
    NSUInteger pick = newest[destination.path].unsignedIntegerValue + 1;
    newest[destination.path] = @(pick);
    return pick;
}

// The longest side, in pixels, a picture of `properties` needs to aspect-fill `fill` pixels, at most `cap`: a picture
// wider than `fill` needs its short side at fill's height.
static CGFloat fillSide(NSDictionary *properties, CGSize fill, CGFloat cap) {
    CGFloat width = [properties[(id)kCGImagePropertyPixelWidth] doubleValue], height = [properties[(id)kCGImagePropertyPixelHeight] doubleValue];
    if (width <= 0 || height <= 0) return cap;
    // Orientations 5 to 8 turn the picture a quarter.
    if ([properties[(id)kCGImagePropertyOrientation] intValue] >= 5) {
        CGFloat turned = width;
        width = height;
        height = turned;
    }
    CGFloat scale = MAX(fill.width / width, fill.height / height);
    return MIN(MAX(width, height) * scale, cap);
}

// Off the main thread: the picture is read from its file already scaled down (a 48 MP photo decoded whole is about
// 190 MB), turned upright, and written as a JPEG to *written, a file of its own beside `destination`. Nil when it
// could not be read or written.
static UIImage *scale(NSURL *picked, NSURL *destination, CGSize fill, CGFloat cap, NSURL **written) {
    CGImageSourceRef source = CGImageSourceCreateWithURL((__bridge CFURLRef)picked, NULL);
    if (!source) {
        SGLog(@"redesign: photo not read");
        return nil;
    }
    NSDictionary *properties = CFBridgingRelease(CGImageSourceCopyPropertiesAtIndex(source, 0, NULL));
    CGFloat pixels = [properties[(id)kCGImagePropertyPixelWidth] doubleValue] * [properties[(id)kCGImagePropertyPixelHeight] doubleValue];
    if (pixels > kMostPixels) {
        CFRelease(source);
        SGLog(@"redesign: photo of %.0f MP not decoded, more than %.0f MP", pixels / 1e6, kMostPixels / 1e6);
        return nil;
    }
    NSDictionary *options = @{
        (id)kCGImageSourceCreateThumbnailFromImageAlways: @YES,
        (id)kCGImageSourceCreateThumbnailWithTransform: @YES,
        (id)kCGImageSourceThumbnailMaxPixelSize: @(fillSide(properties, fill, cap)),
    };
    CGImageRef scaled = CGImageSourceCreateThumbnailAtIndex(source, 0, (__bridge CFDictionaryRef)options);
    CFRelease(source);
    if (!scaled) {
        SGLog(@"redesign: photo not decoded");
        return nil;
    }
    UIImage *image = [UIImage imageWithCGImage:scaled];
    CGImageRelease(scaled);
    NSURL *folder = destination.URLByDeletingLastPathComponent;
    NSURL *url = [folder URLByAppendingPathComponent:[NSUUID.UUID.UUIDString stringByAppendingPathExtension:@"part"]];
    NSError *failure = nil;
    if (![NSFileManager.defaultManager createDirectoryAtURL:folder withIntermediateDirectories:YES attributes:nil error:&failure]
        || ![UIImageJPEGRepresentation(image, 0.85) writeToURL:url options:0 error:&failure]) {
        SGLog(@"redesign: photo not stored: %@", failure.localizedDescription);
        return nil;
    }
    *written = url;
    return image;
}

@interface SGRPhotoPicker : NSObject <PHPickerViewControllerDelegate>
@property (nonatomic, copy) NSURL *destination;
@property (nonatomic) CGSize fill;
@property (nonatomic) CGFloat longSide;
@property (nonatomic, copy) void (^done)(UIImage *image);
@end

@implementation SGRPhotoPicker

- (void)picker:(PHPickerViewController *)picker didFinishPicking:(NSArray<PHPickerResult *> *)results {
    [picker dismissViewControllerAnimated:YES completion:nil];
    NSItemProvider *provider = results.firstObject.itemProvider;
    if (!provider) return;
    NSURL *destination = self.destination;
    CGSize fill = self.fill;
    CGFloat longSide = self.longSide;
    void (^done)(UIImage *) = self.done;
    // The lock covers only the count and the file swap, so a second pick never waits on a decode.
    NSUInteger pick;
    @synchronized(SGRPhotoPicker.class) { pick = bump(destination); }
    // The file is there only inside the handler, which runs off the main thread.
    [provider loadFileRepresentationForTypeIdentifier:UTTypeImage.identifier completionHandler:^(NSURL *file, NSError *error) {
        if (!file) {
            SGLog(@"redesign: photo not read: %@", error.localizedDescription);
            return;
        }
        NSURL *written = nil;
        UIImage *image = scale(file, destination, fill, longSide, &written);
        if (!image) return;
        BOOL stale;
        int failure = 0;
        @synchronized(SGRPhotoPicker.class) {
            stale = pick != newest[destination.path].unsignedIntegerValue;
            if (!stale && rename(written.fileSystemRepresentation, destination.fileSystemRepresentation) != 0) failure = errno;
        }
        if (stale || failure) {
            if (failure) SGLog(@"redesign: photo not stored: %s", strerror(failure));
            [NSFileManager.defaultManager removeItemAtURL:written error:nil];
            return;
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            @synchronized(SGRPhotoPicker.class) { if (pick != newest[destination.path].unsignedIntegerValue) return; }
            done(image);
        });
    }];
}

@end

void SGRPickPhotoToFill(NSURL *destination, CGSize fill, CGFloat longSide, void (^done)(UIImage *image)) {
    static SGRPhotoPicker *delegate;
    if (!delegate) delegate = [SGRPhotoPicker new];
    PHPickerConfiguration *configuration = [PHPickerConfiguration new];
    configuration.filter = PHPickerFilter.imagesFilter;
    configuration.selectionLimit = 1;
    PHPickerViewController *picker = [[PHPickerViewController alloc] initWithConfiguration:configuration];
    delegate.destination = destination;
    delegate.fill = fill;
    delegate.longSide = longSide;
    delegate.done = done;
    picker.delegate = delegate;
    SGPresentDark(picker);
    [SGTopController() presentViewController:picker animated:YES completion:nil];
}

// A square of `longSide` is filled by the picture at `longSide`, whatever its shape.
void SGRPickPhoto(NSURL *destination, CGFloat longSide, void (^done)(UIImage *image)) {
    SGRPickPhotoToFill(destination, CGSizeMake(longSide, longSide), longSide, done);
}

// A removal drops a pick of the same destination that has not been swapped in yet, so it cannot bring the picture back.
// The lock covers only the count and the unlink.
void SGRRemovePhoto(NSURL *destination) {
    NSError *failure = nil;
    BOOL removed;
    @synchronized(SGRPhotoPicker.class) {
        bump(destination);
        removed = [NSFileManager.defaultManager removeItemAtURL:destination error:&failure];
    }
    if (!removed) SGLog(@"redesign: photo not removed: %@", failure.localizedDescription);
}
