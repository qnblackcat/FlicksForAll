#import "FlickAnimation.h"
#import "KeyboardHeaders.h"

// make animations less of a disaster
// TODO: might want to check the keyboard's interface idiom
// in case people decide to run this on an iPad
static bool inAnimHack = false;

@interface CALayer (FlickPlusPrivate)
@property(copy) id meshTransform;
@end

// Apple's keycap meshes are laid out for iPad glyph positions. On iPhone they
// shear and squash the glyphs (a pressed "h" turns into "ń", the flick
// preview warps), and no single set of rects suits every key, font and
// orientation. So while hacking we drop keycap meshes entirely and the flick
// becomes a plain opacity crossfade between the letter and the symbol.
static void stripKeyMeshes(UIKBKeyView *keyView) {
	NSMutableArray<CALayer *> *pending = [NSMutableArray arrayWithObject:keyView.layer];
	while (pending.count) {
		CALayer *layer = pending.lastObject;
		[pending removeLastObject];
		if ([layer respondsToSelector:@selector(meshTransform)])
			layer.meshTransform = nil;
		if (layer.sublayers)
			[pending addObjectsFromArray:layer.sublayers];
	}
}

%group FlickAnimation
%hook UIKBKeyViewAnimator
- (void)transitionKeyView:(UIKBKeyView *)keyView fromState:(int)from toState:(int)to completion:(void *)c {
	inAnimHack = true;
	%orig;
	// this is where the pressed state gets its static keycap meshes
	stripKeyMeshes(keyView);

	// force the symbol opacity to zero
	// we can't change a double constant with a simple hook, alas
	UIKBTree *key = keyView.key;
	if (to == 4 && key.displayType != 7 && key.displayTypeHint == 10) {
		CALayer *symbolLayer = [keyView layerForRenderFlags:16];
		if (symbolLayer)
			symbolLayer.opacity = 0;
	}
	inAnimHack = false;
}
- (void)updateTransitionForKeyView:(UIKBKeyView *)keyView normalizedDragSize:(CGSize)size {
	inAnimHack = true;
	%orig;
	stripKeyMeshes(keyView);
	inAnimHack = false;
}
- (void)endTransitionForKeyView:(UIKBKeyView *)keyView {
	inAnimHack = true;
	%orig;
	stripKeyMeshes(keyView);
	inAnimHack = false;
}
+ (id)normalizedAnimationWithKeyPath:(NSString *)path fromValue:(id)from toValue:(id)to {
	if (inAnimHack && [path isEqualToString:@"meshTransform"]) {
		// keep the animation (UIKit looks it up by key later) but make it a no-op
		return %orig(path, nil, nil);
	}
	// we want to force symbol opacity to 0...
	if (inAnimHack && [path isEqualToString:@"opacity"]) {
		// awful kludge alert!!
		double v = [from doubleValue];
		if (v >= 0.2 && v <= 0.35) {
			return %orig(path, @0, to);
		}
	}
	return %orig;
}
+ (id)normalizedUnwindAnimationWithKeyPath:(NSString *)path fromValue:(id)from toValue:(id)to offset:(double)offset {
	if (inAnimHack && [path isEqualToString:@"meshTransform"])
		return %orig(path, nil, nil, offset);
	return %orig;
}
+ (id)normalizedUnwindAnimationWithKeyPath:(NSString *)path originallyFromValue:(id)from toValue:(id)to offset:(double)offset {
	if (inAnimHack && [path isEqualToString:@"meshTransform"])
		return %orig(path, nil, nil, offset);
	return %orig;
}
+ (id)normalizedUnwindOpacityAnimationWithKeyPath:(NSString *)path originallyFromValue:(id)from toValue:(id)to offset:(double)offset {
	// it's a great day in UIKit, and you are a horrible goose
	if (inAnimHack && [path isEqualToString:@"opacity"]) {
		// awful kludge alert!! (part 2)
		double v = [from doubleValue];
		if (v >= 0.2 && v <= 0.35) {
			return %orig(path, @0, to, offset);
		}
	}
	return %orig;
}
%end
%end

void NFPFlickAnimationInit(void) {
	%init(FlickAnimation);
}
