// One photo or video from the system picker (it runs out of process, so it needs no photo permission), scaled down and
// kept as a JPEG. Used by the player's Photo background and by an album's own cover.
//
// Threading: main thread; the scaling and the write run on the item provider's queue.
#import <UIKit/UIKit.h>

// Presents the picker, reads the pick scaled down with ImageIO so its longest side is at most `longSide` pixels (a 48 MP
// photo decoded whole is about 190 MB), turned upright, and writes it atomically to `destination` as a JPEG, creating the
// folder. `done` runs on the main thread with the stored image, and not at all when the pick could not be read or
// written. A pick made while an earlier one is still being scaled wins: the earlier one is dropped, before or after its write.
// A video of the same name beside `destination` (SGRPickVideo) is removed.
void SGRPickPhoto(NSURL *destination, CGFloat longSide, void (^done)(UIImage *image));
// The same, with the file's bytes made by `encode` from the scaled picture, off the main thread (an artist's logo is a
// PNG with its background cut out). `done` still gets the scaled picture, not what was written.
void SGRPickPhotoAs(NSURL *destination, CGFloat longSide, NSData *(^encode)(UIImage *scaled), void (^done)(UIImage *image));

// The same for one video of at most a minute (a longer one gets an alert and changes nothing). The file is copied as it
// is, only a .mov, .mp4 or .m4v, beside `destination` with the same name; its first frame, scaled like a photo, is written
// to `destination`. `done` gets that frame and the copy. The same ordering as SGRPickPhoto.
void SGRPickVideo(NSURL *destination, CGFloat longSide, void (^done)(UIImage *still, NSURL *clip));

// The video beside `still` (up to three file checks), or nil.
NSURL *SGRClipBeside(NSURL *still);

// Deletes `still` and the video beside it, off the main thread, in order with the picks' writes.
void SGRRemovePhoto(NSURL *still);
// The same before it returns, for a caller that draws the page again at once.
void SGRRemovePhotoNow(NSURL *still);

// `identifier` when it can name a file: only Spotify's base-62 letters and digits, so nothing in a URI can leave
// the folder. nil otherwise.
NSString *SGRPlainID(NSString *identifier);
