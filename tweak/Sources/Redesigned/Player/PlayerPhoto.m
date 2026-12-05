// The picture behind the player for the Photo background: one the user picks from the photo library, scaled
// down and kept as a JPEG at a fixed place in Application Support/Vitrine (no path is stored in defaults). The
// system picker runs out of process, so it needs no photo permission.
//
// Threading: main thread only.
#import <PhotosUI/PhotosUI.h>
#import "Core/SGCore.h"
#import "Core/SGGlass.h"
#import "Settings/SGPageStyle.h"
#import "Redesigned/Kit/SGRKit.h"
#import "Player.h"

static const CGFloat kLongSide = 2048;   // enough for a full-screen background, and a small file to decode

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

static void store(UIImage *picked) {
    CGFloat scale = MIN(1, kLongSide / MAX(picked.size.width, picked.size.height));
    UIGraphicsImageRendererFormat *format = [UIGraphicsImageRendererFormat preferredFormat];
    format.scale = 1;
    format.opaque = YES;
    // Drawing also applies the picture's orientation.
    UIImage *scaled = [[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(round(picked.size.width * scale), round(picked.size.height * scale)) format:format]
        imageWithActions:^(UIGraphicsImageRendererContext *context) {
            [picked drawInRect:context.format.bounds];
        }];
    NSURL *url = photoURL();
    NSError *failure = nil;
    if (![NSFileManager.defaultManager createDirectoryAtURL:url.URLByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:&failure]
        || ![UIImageJPEGRepresentation(scaled, 0.85) writeToURL:url options:NSDataWritingAtomic error:&failure]) {
        SGLog(@"redesign player: photo not stored: %@", failure.localizedDescription);
        return;
    }
    sg_loaded = YES;
    sg_photo = [scaled imageByPreparingForDisplay];
    // The player shows the new picture at once when its field is already the plain one of Black and Photo.
    SGRArtworkField *field = SGRPlayerField();
    if (field.solidBlack && SGRPlayerBackground() == SGRPlayerBackgroundPhoto) field.photo = sg_photo;
}

@interface SGRPhotoPicker : NSObject <PHPickerViewControllerDelegate>
@property (nonatomic, copy) void (^done)(void);
@end

@implementation SGRPhotoPicker

- (void)picker:(PHPickerViewController *)picker didFinishPicking:(NSArray<PHPickerResult *> *)results {
    [picker dismissViewControllerAnimated:YES completion:nil];
    NSItemProvider *provider = results.firstObject.itemProvider;
    if (!provider) return;
    [provider loadObjectOfClass:UIImage.class completionHandler:^(id image, NSError *error) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (![image isKindOfClass:UIImage.class]) {
                SGLog(@"redesign player: photo not read: %@", error.localizedDescription);
                return;
            }
            store(image);
            if (self.done) self.done();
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
