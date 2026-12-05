// The picture behind the player for the Photo background: one the user picks from the photo library, scaled
// down to the screen's longer side and kept as a JPEG at a fixed place in Application Support/Vitrine (no path is stored in defaults). The
// system picker runs out of process, so it needs no photo permission.
//
// Threading: main thread, but for store(), which runs on the item provider's queue.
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

UIImage *SGRPlayerPhoto(void) {
    if (!sg_loaded) {
        sg_loaded = YES;
        sg_photo = [[UIImage imageWithContentsOfFile:photoURL().path] imageByPreparingForDisplay];
    }
    return sg_photo;
}

// Off the main thread: the picture is read from its file already scaled down (a 48 MP photo decoded whole is about
// 190 MB), turned upright, and written as a JPEG. Nil when it could not be read or written.
static UIImage *store(NSURL *picked, CGFloat longSide) {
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
    NSURL *url = photoURL();
    NSError *failure = nil;
    if (![NSFileManager.defaultManager createDirectoryAtURL:url.URLByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:&failure]
        || ![UIImageJPEGRepresentation(image, 0.85) writeToURL:url options:NSDataWritingAtomic error:&failure]) {
        SGLog(@"redesign player: photo not stored: %@", failure.localizedDescription);
        return nil;
    }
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
    CGRect screen = UIScreen.mainScreen.nativeBounds;
    CGFloat longSide = MAX(screen.size.width, screen.size.height);
    // A pick made while an earlier one is still being scaled wins: the earlier one is dropped, before or after its write.
    static NSUInteger newest;
    NSUInteger pick;
    @synchronized(SGRPhotoPicker.class) { pick = ++newest; }
    // The file is there only inside the handler, which runs off the main thread.
    [provider loadFileRepresentationForTypeIdentifier:UTTypeImage.identifier completionHandler:^(NSURL *file, NSError *error) {
        UIImage *image = nil;
        BOOL stale;
        @synchronized(SGRPhotoPicker.class) {
            stale = pick != newest;
            if (!stale && file) image = store(file, longSide);
        }
        if (stale) return;
        if (!image) SGLog(@"redesign player: photo not read: %@", error.localizedDescription);
        dispatch_async(dispatch_get_main_queue(), ^{
            if (!image) return;
            @synchronized(SGRPhotoPicker.class) { if (pick != newest) return; }
            sg_loaded = YES;
            sg_photo = image;
            // The player shows the new picture at once when its field is already the plain one of Black and Photo.
            SGRArtworkField *field = SGRPlayerField();
            if (field.solidBlack && SGRPlayerBackground() == SGRPlayerBackgroundPhoto) field.photo = image;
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
