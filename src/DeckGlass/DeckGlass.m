#import "DeckGlass.h"
#import <QuartzCore/QuartzCore.h>

// Use the public AppKit glass selectors when available at runtime, including in builds made with the macOS 15 SDK.
@interface NSView (DeckNativeGlass)
@property CGFloat cornerRadius;
@property (nullable, strong) NSView *contentView;
@end

NSView *DeckMakeGlassSurface(CGFloat cornerRadius) {
    Class glassClass = NSClassFromString(@"NSGlassEffectView");
    if (glassClass != Nil && [glassClass isSubclassOfClass:NSView.class]) {
        NSView *glass = [[glassClass alloc] initWithFrame:NSZeroRect];
        if ([glass respondsToSelector:@selector(setCornerRadius:)] &&
            [glass respondsToSelector:@selector(setContentView:)]) {
            glass.cornerRadius = cornerRadius;
            // Clear glass stays transparent and keeps the wallpaper's hue, matching Dock.
            if ([glass respondsToSelector:NSSelectorFromString(@"setStyle:")]) {
                [glass setValue:@1 forKey:@"style"];
            }
            if ([glass respondsToSelector:NSSelectorFromString(@"setEffectIsInteractive:")]) {
                [glass setValue:@YES forKey:@"effectIsInteractive"];
            }
            NSView *content = [[NSView alloc] initWithFrame:NSZeroRect];
            content.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
            glass.contentView = content;
            return glass;
        }
    }

    NSVisualEffectView *material = [[NSVisualEffectView alloc] initWithFrame:NSZeroRect];
    material.material = NSVisualEffectMaterialHUDWindow;
    material.blendingMode = NSVisualEffectBlendingModeWithinWindow;
    material.state = NSVisualEffectStateActive;
    material.wantsLayer = YES;
    material.layer.cornerRadius = cornerRadius;
    material.layer.masksToBounds = YES;
    return material;
}

void DeckUpdateGlassRadius(NSView *view, CGFloat cornerRadius) {
    if ([view respondsToSelector:@selector(setCornerRadius:)]) {
        if (fabs(view.cornerRadius - cornerRadius) > 0.05) {
            view.cornerRadius = cornerRadius;
        }
        return;
    }
    if (view.wantsLayer && view.layer != nil) {
        if (fabs(view.layer.cornerRadius - cornerRadius) > 0.05) {
            view.layer.cornerRadius = cornerRadius;
        }
    }
}
