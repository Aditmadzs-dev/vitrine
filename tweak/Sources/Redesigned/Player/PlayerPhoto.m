// The picture behind the player for the Photo background: one the user picks from the photo library, scaled
// down to what fills the screen and kept as a JPEG at a fixed place in Application Support/Vitrine (no path is stored in defaults). The
// system picker runs out of process, so it needs no photo permission.
//
// Threading: main thread, but for scale(), which runs on the item provider's queue, and the first read of the file.
#import <PhotosUI/PhotosUI.h>
#import <ImageIO/ImageIO.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import "Core/SGCore.h"
#import "Core/SGGlass.h"
#import "Settings/SGPageStyle.h"
#import "Redesigned/Kit/SGRKit.h"
#import "Player.h"

static NSURL *photoURL(void) {
    NSURL *support = [NSFileManager.defaultManager URLsForDirectory:NSApplicationSupportDirectory inDomains:NSUserDomainMask].firstObject;
    return [[support URLByAppendingPathComponent:@"Vitrine/Player" isDirectory:YES] URLByAppendingPathComponent:@"Photo.jpg"];
}

static UIImage *sg_photo;
static BOOL sg_loaded;

// The player shows a picture at once when its field is already the plain one of Black and Photo.
static void showPhoto(UIImage *image) {
    sg_photo = image;
    SGRArtworkField *field = SGRPlayerField();
    if (field.solidBlack && SGRPlayerBackground() == SGRPlayerBackgroundPhoto) field.photo = image;
}

// Nil until the file has been decoded off the main thread; the player's field gets the picture then.
UIImage *SGRPlayerPhoto(void) {
    if (!sg_loaded) {
        sg_loaded = YES;
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            UIImage *image = [[UIImage imageWithContentsOfFile:photoURL().path] imageByPreparingForDisplay];
            dispatch_async(dispatch_get_main_queue(), ^{
                // A pick made meanwhile is newer.
                if (image && !sg_photo) showPhoto(image);
            });
        });
    }
    return sg_photo;
}

// The longest side, in pixels, the picture needs to aspect-fill a portrait screen of these pixels: a landscape
// picture needs its short side at the screen's height. At most twice the screen's long side, so every camera ratio
// up to 2:1 (16:9 included) stays sharp and a panorama's decoded picture stays near 55 MB on the largest phones.
static CGFloat fillSide(CGImageSourceRef source, CGSize screen) {
    NSDictionary *properties = CFBridgingRelease(CGImageSourceCopyPropertiesAtIndex(source, 0, NULL));
    CGFloat width = [properties[(id)kCGImagePropertyPixelWidth] doubleValue], height = [properties[(id)kCGImagePropertyPixelHeight] doubleValue];
    CGFloat longSide = MAX(screen.width, screen.height);
    if (width <= 0 || height <= 0) return longSide;
    // Orientations 5 to 8 turn the picture a quarter.
    if ([properties[(id)kCGImagePropertyOrientation] intValue] >= 5) {
        CGFloat turned = width;
        width = height;
        height = turned;
    }
    CGFloat fill = MAX(screen.width / width, screen.height / height);
    return MIN(MAX(width, height) * fill, 2 * longSide);
}

// Off the main thread: the picture is read from its file already scaled down (a 48 MP photo decoded whole is about
// 190 MB), turned upright, and written as a JPEG to *written, a file of its own beside the photo's. Nil when it
// could not be read or written.
static UIImage *scale(NSURL *picked, CGSize screen, NSURL **written) {
    CGImageSourceRef source = CGImageSourceCreateWithURL((__bridge CFURLRef)picked, NULL);
    if (!source) {
        SGLog(@"redesign player: photo not read");
        return nil;
    }
    NSDictionary *options = @{
        (id)kCGImageSourceCreateThumbnailFromImageAlways: @YES,
        (id)kCGImageSourceCreateThumbnailWithTransform: @YES,
        (id)kCGImageSourceThumbnailMaxPixelSize: @(fillSide(source, screen)),
    };
    CGImageRef scaled = CGImageSourceCreateThumbnailAtIndex(source, 0, (__bridge CFDictionaryRef)options);
    CFRelease(source);
    if (!scaled) {
        SGLog(@"redesign player: photo not decoded");
        return nil;
    }
    UIImage *image = [UIImage imageWithCGImage:scaled];
    CGImageRelease(scaled);
    NSURL *folder = photoURL().URLByDeletingLastPathComponent;
    NSURL *url = [folder URLByAppendingPathComponent:[NSUUID.UUID.UUIDString stringByAppendingPathExtension:@"jpg"]];
    NSError *failure = nil;
    if (![NSFileManager.defaultManager createDirectoryAtURL:folder withIntermediateDirectories:YES attributes:nil error:&failure]
        || ![UIImageJPEGRepresentation(image, 0.85) writeToURL:url options:0 error:&failure]) {
        SGLog(@"redesign player: photo not stored: %@", failure.localizedDescription);
        return nil;
    }
    *written = url;
    return image;
}

@interface SGRPhotoPicker : NSObject <PHPickerViewControllerDelegate>
@property (nonatomic, copy) void (^done)(void);
@end

@implementation SGRPhotoPicker

- (void)picker:(PHPickerViewController *)picker didFinishPicking:(NSArray<PHPickerResult *> *)results {
    [picker dismissViewControllerAnimated:YES completion:nil];
    NSItemProvider *provider = results.firstObject.itemProvider;
    if (!provider) return;
    // nativeBounds is portrait whatever way the phone is held.
    CGSize screen = UIScreen.mainScreen.nativeBounds.size;
    // A pick made while an earlier one is still being scaled wins: the earlier one is dropped, before or after its
    // file swap. The lock covers only the count and the swap, so a second pick never waits on a decode.
    static NSUInteger newest;
    NSUInteger pick;
    @synchronized(SGRPhotoPicker.class) { pick = ++newest; }
    // The file is there only inside the handler, which runs off the main thread.
    [provider loadFileRepresentationForTypeIdentifier:UTTypeImage.identifier completionHandler:^(NSURL *file, NSError *error) {
        if (!file) {
            SGLog(@"redesign player: photo not read: %@", error.localizedDescription);
            return;
        }
        NSURL *written = nil;
        UIImage *image = scale(file, screen, &written);
        if (!image) return;
        BOOL stale;
        int failure = 0;
        @synchronized(SGRPhotoPicker.class) {
            stale = pick != newest;
            if (!stale && rename(written.fileSystemRepresentation, photoURL().fileSystemRepresentation) != 0) failure = errno;
        }
        if (stale || failure) {
            if (failure) SGLog(@"redesign player: photo not stored: %s", strerror(failure));
            [NSFileManager.defaultManager removeItemAtURL:written error:nil];
            return;
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            @synchronized(SGRPhotoPicker.class) { if (pick != newest) return; }
            sg_loaded = YES;
            showPhoto(image);
            self.done();
        });
    }];
}

@end

void SGRPlayerPickPhoto(void (^done)(void)) {
    static SGRPhotoPicker *delegate;
    if (!delegate) delegate = [SGRPhotoPicker new];
    PHPickerConfiguration *configuration = [PHPickerConfiguration new];
    configuration.filter = PHPickerFilter.imagesFilter;
    configuration.selectionLimit = 1;
    PHPickerViewController *picker = [[PHPickerViewController alloc] initWithConfiguration:configuration];
    delegate.done = done;
    picker.delegate = delegate;
    SGPresentDark(picker);
    [SGTopController() presentViewController:picker animated:YES completion:nil];
}
