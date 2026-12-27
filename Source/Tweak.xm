// Loads the prefs and starts the flick features, which each have their own file.
// OtherSettings.xm has its own constructor, which also starts ShiftDelete.xm
#import "KeyboardHeaders.h"
#import "FlickConfig.h"
#import "FlickGesture.h"
#import "SymbolStyle.h"
#import "FlickAnimation.h"
#import "NFPPrefs.h"
#import <dlfcn.h>
#import <notify.h>

static NSDictionary *preferenceDefaults;

%group SpringBoard
%hook SpringBoard
// clear the KB cache on respring
- (void)applicationDidFinishLaunching:(id)application {
	[[%c(UIKeyboardCache) sharedInstance] purge];
	%orig;
}
%end
%end

static void syncPreferences() {
	NSMutableDictionary *prefs = [preferenceDefaults mutableCopy];
	[prefs addEntriesFromDictionary:[NFPPrefs load]];

	NFPSymbolStyleSync(prefs);
	NFPFlickGestureSync(prefs);
	NFPFlickConfigSync(prefs);
	// last, so keyboards get rebuilt with the new settings
	[[%c(UIKeyboardCache) sharedInstance] purge];
	// maybe also [UIKBRenderer clearInternalCaches] ??
}

// Features only hook from their Init functions: they need TextInputUI loaded
// first, and mustn't run in druid
%ctor {
	// druid is only here for Other Settings (OtherSettings.xm)
	if ([[[NSProcessInfo processInfo] processName] isEqualToString:@"druid"])
		return;

	preferenceDefaults = @{
		@"lightSymbols": @"lgrey",
		@"darkSymbols": @"lgrey",
		@"hapticFeedback": @YES,
		@"hapticStrength": @"selection",
		@"hapticCancelFeedback": @NO,
		@"symbolSize": @"medium"
	};
	syncPreferences();
	int token;
	notify_register_dispatch(NFP_PREFS_CHANGED, &token, dispatch_get_main_queue(), ^(int t) {
		syncPreferences();
	});

	// trick thanks to poomsmart
	// https://github.com/PoomSmart/EmojiPort-Legacy/blob/8573de11226ac2e1c4108c044078109dbfb07a02/KBResizeLegacy.xm
	dlopen("/System/Library/PrivateFrameworks/TextInputUI.framework/TextInputUI", RTLD_LAZY);

	NSString *bundleID = [[NSBundle mainBundle] bundleIdentifier];
	if ([bundleID isEqualToString:@"com.apple.springboard"]) {
		%init(SpringBoard);
	}

	NFPFlickConfigInit();
	NFPFlickGestureInit();
	NFPSymbolStyleInit();
	NFPFlickAnimationInit();
}
