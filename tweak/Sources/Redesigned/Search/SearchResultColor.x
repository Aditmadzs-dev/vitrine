// Search redesign: the results page takes the color of its top result. A wash the height Home's is (480pt), the
// color the top result's cover gives (SGRHomeTintForCover: the palette call and strength of Home's wash, so white text
// keeps its contrast), at the top of the list fading to clear, behind the rows. Off with the switch (read at launch).
//
// Tree (9.1.78 and 9.2.4, serp.txt:15-41, serp924.txt:15-41): the results page's list is a
// Search_FeatureImpl.TouchCancellingCollectionView id=search.results, bg=#000000, full screen, with no backgroundView, so
// the wash is that: a collection view keeps its backgroundView at its bounds while the rows scroll, as Home's wash stays
// put. The list typed into (AutocompleteSERPViewController) is the same class without the identifier, and its top rows
// are suggestions, so it is left alone. The first row's cover is a UIImageView 48x48 deep in the cell
// (Element_List.CollectionViewCell). A row whose cover has not loaded shows a grey 48x48 UIView instead, which says
// nothing about the color: no image yet means wait, and the wash keeps what it had.
//
// The list's layout pass finds item 0's cell and its cover (the cell for the index path, so a reused cell showing
// another row is never mistaken for it) and asks the cover for its picture whenever that changes, which setting an image
// does not lay anything out for. The palette is read once per image, by pointer. Item 0 scrolled off screen keeps the
// color; a list with no items takes the wash away.
// Threading: main thread only.
#import "Core/SGCore.h"
#import "Redesigned/Kit/SGRKit.h"
#import "Redesigned/Home/Home.h"
#import "Settings/SGModPage.h"
#import "Search.h"

// Home's wash is 480pt tall (HomeHeader.x).
static const CGFloat kWashHeight = 480;
static NSString *const kListIdentifier = @"search.results";

@interface SGRSearchWash : UIView
@end
@implementation SGRSearchWash
+ (Class)layerClass {
    return CAGradientLayer.class;
}
- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat height = self.bounds.size.height;
    ((CAGradientLayer *)self.layer).endPoint = CGPointMake(0.5, height > 0 ? MIN(1, kWashHeight / height) : 1);
}
@end

static char kWashKey, kShownKey;
// The cover of item 0 (one results list is alive at a time).
static __weak UIImageView *sg_cover;

static void paint(UICollectionView *list, UIColor *color) {
    SGRSearchWash *wash = objc_getAssociatedObject(list, &kWashKey);
    if (!wash) {
        if (!color) return;
        wash = [SGRSearchWash new];
        wash.userInteractionEnabled = NO;
        CAGradientLayer *layer = (CAGradientLayer *)wash.layer;
        layer.startPoint = CGPointMake(0.5, 0);
        objc_setAssociatedObject(list, &kWashKey, wash, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        list.backgroundView = wash;
    }
    CAGradientLayer *layer = (CAGradientLayer *)wash.layer;
    UIColor *top = color ?: UIColor.blackColor;
    NSArray *colors = @[(id)top.CGColor, (id)[top colorWithAlphaComponent:0].CGColor];
    if ([layer.colors isEqualToArray:colors]) return;
    if (wash.window) {
        CABasicAnimation *fade = [CABasicAnimation animationWithKeyPath:@"colors"];
        fade.fromValue = layer.colors;
        fade.duration = SGRCrossfade;
        [layer addAnimation:fade forKey:@"colors"];
    }
    layer.colors = colors;
}

// The cover in the cell: the UIImageView about the size of the 48pt picture. Row kinds without one (a grey placeholder
// view) have none.
static UIImageView *coverIn(UIView *cell) {
    __block UIImageView *found = nil;
    SGForEachView(cell, ^(UIView *v) {
        if (found || ![v isKindOfClass:UIImageView.class]) return;
        if (v.bounds.size.width >= 40 && v.bounds.size.width <= 64 && v.bounds.size.height >= 40 && v.bounds.size.height <= 64) found = (UIImageView *)v;
    });
    return found;
}

static void refresh(UICollectionView *list) {
    UIImage *shown = objc_getAssociatedObject(list, &kShownKey);
    UICollectionViewCell *cell = [list cellForItemAtIndexPath:[NSIndexPath indexPathForItem:0 inSection:0]];
    if (!cell) {
        // Scrolled off screen keeps the color; only a list with nothing in it loses it.
        if (shown && (list.numberOfSections == 0 || [list numberOfItemsInSection:0] == 0)) {
            objc_setAssociatedObject(list, &kShownKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            paint(list, nil);
        }
        return;
    }
    UIImageView *cover = sg_cover;
    if (!cover || ![cover isDescendantOfView:cell]) {
        cover = coverIn(cell);
        sg_cover = cover;
        if (cover) {
            __weak UICollectionView *weakList = list;
            SGRObserveImage(cover, ^(UIImageView *view) {
                (void)view;
                UICollectionView *strongList = weakList;
                if (strongList) refresh(strongList);
            });
        }
    }
    UIImage *image = cover.image;
    if (!image || image == shown) return;
    objc_setAssociatedObject(list, &kShownKey, image, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    __weak UICollectionView *weakList = list;
    SGRHomeTintForCover(image, ^(UIColor *color) {
        UICollectionView *strongList = weakList;
        // A newer cover has been asked for in the meantime.
        if (!strongList || objc_getAssociatedObject(strongList, &kShownKey) != image) return;
        paint(strongList, color);
    });
}

SGModRow *SGRSearchResultColorRow(void) {
    return SGSwitchRow(@"Top result's color", @"Search results take the color of the first result", SGRKeySearchResultColor);
}

%ctor {
    if (!SGRedesignedUI() || !SGEnabled(SGRKeySearchResultColor)) return;
    Class list = SGRSwiftClass(@"Search_FeatureImpl", @"TouchCancellingCollectionView");
    if (!list) {
        SGLog(@"class Search_FeatureImpl TouchCancellingCollectionView not found, the results page keeps its black");
        return;
    }
    SGRPassView(list, ^(UIView *view) {
        if ([view.accessibilityIdentifier isEqualToString:kListIdentifier]) refresh((UICollectionView *)view);
    });
}
