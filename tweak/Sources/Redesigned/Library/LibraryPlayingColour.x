// Library redesign: the playing song's color at the top of Your Library (SGRKeyLibraryPlayingColour), shaped as Home's
// wash behind its title is (HomeHeader.x): the cover's tint at the page's top edge, fading to clear down 480pt. It is a
// view of the mod's own at the back of the page, under the header and the list, with no touches. It stays where it is
// as the list scrolls under it, as Home's does. With nothing in the player there is no view at all.
//
// The list and its content view are cleared of any background of their own, as Home clears its feed, so the wash
// shows through; the page's own black stays behind it.
#import <objc/runtime.h>
#import "Core/SGCore.h"
#import "Redesigned/Kit/SGRKit.h"
#import "Library.h"

@interface SGRLibraryWashView : UIView
@end

@implementation SGRLibraryWashView
+ (Class)layerClass {
    return CAGradientLayer.class;
}
@end

static const CGFloat kWashHeight = 480;   // Home's (HomeHeader.x kTintHeight)
static char kWashKey, kListKey;
static BOOL sg_follows;
static __weak UIView *sg_page;

static void paint(SGRLibraryWashView *wash, UIColor *color, BOOL animated) {
    CAGradientLayer *layer = (CAGradientLayer *)wash.layer;
    NSArray *colors = @[(id)color.CGColor, (id)[color colorWithAlphaComponent:0].CGColor];
    if ([layer.colors isEqualToArray:colors]) return;
    if (animated && wash.window) {
        CABasicAnimation *fade = [CABasicAnimation animationWithKeyPath:@"colors"];
        fade.fromValue = layer.colors;
        fade.duration = SGRCrossfade;
        [layer addAnimation:fade forKey:@"colors"];
    }
    layer.colors = colors;
}

static void clearBackground(UIView *view) {
    if (view && ![view.backgroundColor isEqual:UIColor.clearColor]) view.backgroundColor = UIColor.clearColor;
}

static void apply(UIView *page, BOOL animated) {
    UIColor *color = SGRPlayingColour();
    SGRLibraryWashView *wash = objc_getAssociatedObject(page, &kWashKey);
    if (!color) {
        [wash removeFromSuperview];
        objc_setAssociatedObject(page, &kWashKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        return;
    }
    BOOL fresh = !wash;
    if (fresh) {
        wash = [SGRLibraryWashView new];
        wash.userInteractionEnabled = NO;
        objc_setAssociatedObject(page, &kWashKey, wash, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (wash.superview != page) [page insertSubview:wash atIndex:0];
    else if (page.subviews.firstObject != wash) [page sendSubviewToBack:wash];
    CGRect frame = CGRectMake(0, 0, page.bounds.size.width, kWashHeight);
    if (!CGRectEqualToRect(wash.frame, frame)) wash.frame = frame;

    UIView *content = nil;
    for (UIView *sub in page.subviews) {
        if ([NSStringFromClass(sub.class) hasSuffix:@"YourLibraryContentView"]) content = sub;
    }
    clearBackground(content);
    clearBackground(SGRFindByIdentifier(content, SGRLibraryListIdentifier, &kListKey));
    // Coming in, it fades up from nothing.
    if (fresh) paint(wash, [color colorWithAlphaComponent:0], NO);
    paint(wash, color, animated || fresh);
}

void SGRLibraryWash(UIView *page) {
    if (!sg_follows) return;
    sg_page = page;
    apply(page, NO);
}

%ctor {
    if (!SGRedesignedUI()) return;
    sg_follows = SGHidden(SGRKeyLibraryPlayingColour);
    if (!sg_follows) return;
    [NSNotificationCenter.defaultCenter addObserverForName:SGRPlayingColourDidChangeNotification object:nil queue:nil usingBlock:^(NSNotification *note) {
        UIView *page = sg_page;
        if (page) apply(page, YES);
    }];
}
