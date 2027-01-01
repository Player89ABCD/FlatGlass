#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>

// 0 = Zero-blur flat tint (test metal2vulkan speed first)
// 1 = Standard UIVisualEffectView blur
// 2 = Raw CABackdropLayer + CAFilter gaussianBlur
static const NSInteger kFlatMode = 2;
static const CGFloat kBlurRadius = 12.0;
static const NSInteger kFlatOverlayTag = 272727;

// Forward declaration only — resolved via NSClassFromString to avoid private link errors
@interface CAFilter : NSObject
+ (instancetype)filterWithType:(NSString *)type;
@end

static void FGLogSubtree(UIView *view, NSInteger depth) {
    if (!view || depth > 4) return;
    NSMutableString *pad = [NSMutableString string];
    for (NSInteger i = 0; i < depth; i++) [pad appendString:@"  "];

    NSLog(@"[FlatGlass] %@%@ (layer: %@, frame: %@, filters: %@)",
          pad,
          NSStringFromClass([view class]),
          NSStringFromClass([view.layer class]),
          NSStringFromCGRect(view.frame),
          view.layer.filters);

    for (UIView *sub in view.subviews) {
        FGLogSubtree(sub, depth + 1);
    }
}

static BOOL FGIsGlassCandidate(UIView *view) {
    NSString *name = NSStringFromClass([view class]);
    NSString *layerName = NSStringFromClass([view.layer class]);

    // Never touch icon containers
    if ([name containsString:@"Icon"] || [name containsString:@"List"]) {
        return NO;
    }

    NSArray<NSString *> *keywords = @[@"Glass", @"Solarium", @"Backdrop", @"Material", @"Platter", @"Background"];
    for (NSString *kw in keywords) {
        if ([name containsString:kw] || [layerName containsString:kw]) {
            return YES;
        }
    }
    return NO;
}

static UIView *FGMakeFlatBackdrop(CGRect bounds, CGFloat radius, BOOL isDark) {
    UIView *container = [[UIView alloc] initWithFrame:bounds];
    container.tag = kFlatOverlayTag;
    container.userInteractionEnabled = NO;
    container.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    container.clipsToBounds = YES;
    container.layer.cornerRadius = radius;
    container.layer.cornerCurve = kCACornerCurveContinuous;

    UIColor *tint = isDark
        ? [UIColor colorWithWhite:0.12 alpha:0.84]
        : [UIColor colorWithWhite:0.94 alpha:0.82];

    if (kFlatMode == 0) {
        // Pure flat translucent tint — zero blur compute cost
        container.backgroundColor = tint;
    } else if (kFlatMode == 1) {
        UIBlurEffectStyle style = isDark ? UIBlurEffectStyleDark : UIBlurEffectStyleLight;
        UIVisualEffectView *blurView = [[UIVisualEffectView alloc] initWithEffect:[UIBlurEffect effectWithStyle:style]];
        blurView.frame = container.bounds;
        blurView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        [container addSubview:blurView];
    } else {
        // Raw Core Animation gaussianBlur on a CABackdropLayer
        Class backdropCls = NSClassFromString(@"CABackdropLayer");
        Class filterCls = NSClassFromString(@"CAFilter");
        if (backdropCls && filterCls) {
            CALayer *backdrop = [[backdropCls alloc] init];
            backdrop.frame = container.bounds;
            @try {
                [backdrop setValue:@YES forKey:@"enabled"];
                [backdrop setValue:@YES forKey:@"windowServerAware"];
                [backdrop setValue:@"FlatGlassDock" forKey:@"groupName"];
                [backdrop setValue:@0.5 forKey:@"scale"];
            } @catch (NSException *ex) {
                NSLog(@"[FlatGlass] Backdrop key error: %@", ex);
            }

            id blur = [filterCls filterWithType:@"gaussianBlur"];
            if (blur) {
                @try {
                    [blur setValue:@(kBlurRadius) forKey:@"inputRadius"];
                    [blur setValue:@YES forKey:@"inputNormalizeEdges"];
                    backdrop.filters = @[blur];
                } @catch (NSException *ex) {
                    NSLog(@"[FlatGlass] Filter key mismatch: %@", ex);
                }
            }
            [container.layer insertSublayer:backdrop atIndex:0];
        }
        // Light tint so we can clearly see whether the backdrop is actually blurring
        container.backgroundColor = [tint colorWithAlphaComponent:0.15];
    }

    return container;
}

static void FGApplyToDock(UIView *dockView) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        NSLog(@"[FlatGlass] Dumping dock hierarchy:");
        FGLogSubtree(dockView, 0);
    });

    // Hide detected glass background views without removing them (avoids Auto Layout crashes)
    for (UIView *sub in dockView.subviews) {
        if (sub.tag == kFlatOverlayTag) continue;
        if (FGIsGlassCandidate(sub)) {
            sub.hidden = YES;
        }
    }

    UIView *existing = [dockView viewWithTag:kFlatOverlayTag];
    if (!existing) {
        BOOL isDark = (dockView.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark);
        CGFloat radius = MIN(dockView.bounds.size.height * 0.32, 32.0);
        UIView *flat = FGMakeFlatBackdrop(dockView.bounds, radius, isDark);
        [dockView insertSubview:flat atIndex:0];
    } else {
        existing.frame = dockView.bounds;
    }
}

%hook SBDockView
- (void)layoutSubviews {
    %orig;
    FGApplyToDock((UIView *)self);
}
%end

%ctor {
    NSLog(@"[FlatGlass] Loaded in process: %@", [NSBundle mainBundle].bundleIdentifier);
}
