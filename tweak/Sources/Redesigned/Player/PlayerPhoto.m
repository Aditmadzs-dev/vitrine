// The picture behind the player for the Photo background: one the user picks from the photo library, scaled
// down to the screen's longer side and kept as a JPEG at a fixed place in Application Support/Vitrine (no path is stored in defaults).
// The picking and storing is the Kit's (SGRPhotoPick.h).
//
// Threading: main thread.
#import "Core/SGCore.h"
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

void SGRPlayerPickPhoto(void (^done)(void)) {
    CGRect screen = UIScreen.mainScreen.nativeBounds;
    SGRPickPhoto(photoURL(), MAX(screen.size.width, screen.size.height), ^(UIImage *image) {
        sg_loaded = YES;
        sg_photo = image;
        // The player shows the new picture at once when its field is already the plain one of Black and Photo.
        SGRArtworkField *field = SGRPlayerField();
        if (field.solidBlack && SGRPlayerBackground() == SGRPlayerBackgroundPhoto) field.photo = image;
        done();
    });
}
