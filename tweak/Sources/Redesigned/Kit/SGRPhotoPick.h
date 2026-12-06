// One photo from the system picker (it runs out of process, so it needs no photo permission), scaled down and kept as
// a JPEG. Used by the player's Photo background and by an album's own cover.
//
// Threading: main thread; the scaling and the write run on the item provider's queue.
#import <UIKit/UIKit.h>

// Presents the picker, reads the pick scaled down with ImageIO so its longest side is at most `longSide` pixels (a 48 MP
// photo decoded whole is about 190 MB), turned upright, and writes it to `destination` as a JPEG, through a file of its
// own beside it that is then renamed, creating the folder. `done` runs on the main thread with the stored image, and not
// at all when the pick could not be read or written, or has more than 100 megapixels. A pick made while an earlier one
// of the same destination is still being scaled wins: the earlier one is dropped, before or after its write.
void SGRPickPhoto(NSURL *destination, CGFloat longSide, void (^done)(UIImage *image));
// The same, scaled to what aspect-fills `fill` pixels (its EXIF orientation counted), at most `longSide`.
void SGRPickPhotoToFill(NSURL *destination, CGSize fill, CGFloat longSide, void (^done)(UIImage *image));
// Deletes `destination` and drops a pick of it still being scaled.
void SGRRemovePhoto(NSURL *destination);
