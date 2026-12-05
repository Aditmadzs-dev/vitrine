#import <PhotosUI/PhotosUI.h>
#import <ImageIO/ImageIO.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import "Core/SGCore.h"
#import "Core/SGGlass.h"
#import "Settings/SGPageStyle.h"
#import "SGRPhotoPick.h"

// Off the main thread. Nil when the picture could not be read or written.
static UIImage *store(NSURL *picked, NSURL *url, CGFloat longSide) {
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
    NSError *failure = nil;
    if (![NSFileManager.defaultManager createDirectoryAtURL:url.URLByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:&failure]
        || ![UIImageJPEGRepresentation(image, 0.85) writeToURL:url options:NSDataWritingAtomic error:&failure]) {
        SGLog(@"redesign: photo not stored: %@", failure.localizedDescription);
        return nil;
    }
    return image;
}

@interface SGRPhotoPicker : NSObject <PHPickerViewControllerDelegate>
@property (nonatomic, copy) NSURL *destination;
@property (nonatomic) CGFloat longSide;
@property (nonatomic, copy) void (^done)(UIImage *image);
@end

@implementation SGRPhotoPicker

- (void)picker:(PHPickerViewController *)picker didFinishPicking:(NSArray<PHPickerResult *> *)results {
    [picker dismissViewControllerAnimated:YES completion:nil];
    NSItemProvider *provider = results.firstObject.itemProvider;
    if (!provider) return;
    NSURL *destination = self.destination;
    CGFloat longSide = self.longSide;
    void (^done)(UIImage *) = self.done;
    static NSUInteger newest;
    NSUInteger pick;
    @synchronized(SGRPhotoPicker.class) { pick = ++newest; }
    // The file is there only inside the handler, which runs off the main thread.
    [provider loadFileRepresentationForTypeIdentifier:UTTypeImage.identifier completionHandler:^(NSURL *file, NSError *error) {
        UIImage *image = nil;
        BOOL stale;
        @synchronized(SGRPhotoPicker.class) {
            stale = pick != newest;
            if (!stale && file) image = store(file, destination, longSide);
        }
        if (stale) return;
        if (!image) SGLog(@"redesign: photo not read: %@", error.localizedDescription);
        dispatch_async(dispatch_get_main_queue(), ^{
            if (!image) return;
            @synchronized(SGRPhotoPicker.class) { if (pick != newest) return; }
            done(image);
        });
    }];
}

@end

void SGRPickPhoto(NSURL *destination, CGFloat longSide, void (^done)(UIImage *image)) {
    static SGRPhotoPicker *delegate;
    if (!delegate) delegate = [SGRPhotoPicker new];
    PHPickerConfiguration *configuration = [PHPickerConfiguration new];
    configuration.filter = PHPickerFilter.imagesFilter;
    configuration.selectionLimit = 1;
    PHPickerViewController *picker = [[PHPickerViewController alloc] initWithConfiguration:configuration];
    delegate.destination = destination;
    delegate.longSide = longSide;
    delegate.done = done;
    picker.delegate = delegate;
    SGPresentDark(picker);
    [SGTopController() presentViewController:picker animated:YES completion:nil];
}
