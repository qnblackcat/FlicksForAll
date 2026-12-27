#include "h/UIKBTree.h"
#include "h/UIKeyboardCache.h"
#include "h/UIKBTouchState.h"
#include "h/UIKeyboardTaskExecutionContext.h"
#include "h/UIKeyboardTouchInfo.h"
#include "h/UIKeyboardLayout.h"
#include "h/UIKeyboardLayoutStar.h"
#include "h/UIKBTextStyle.h"
#include "h/UIKBRenderTraits.h"
#include "h/UIKBRenderConfig.h"
#include "h/UIKBRenderFactory.h"
#include "h/UIKBRenderFactoryiPhone.h"
#include "h/UIKBKeyView.h"
#include "h/UIKBKeyViewAnimator.h"
#include <dlfcn.h>
#include <objc/runtime.h>

#include "Utils.h"
#include "NFPPrefs.h"
#include <notify.h>

static NSDictionary *preferences, *preferenceDefaults;
static NSMutableDictionary *kbPropCache;
static NSString *lightSymbolsColour, *darkSymbolsColour;
static bool hapticFeedbackEnabled = YES;
// -1 means UISelectionFeedbackGenerator, anything else is a UIImpactFeedbackStyle
static NSInteger hapticStyle = -1;
static bool hapticCancelEnabled = NO;
static double symbolFontScale = 0.7;
static double flickBias = 1.0;

static id prefValue(NSString *key) {
	return preferences[key] ?: preferenceDefaults[key];
}

// kbPropCache is touched from the keyboard's threads and cleared from the
// main queue when prefs change, so every access goes through these
static id kbCacheGet(NSString *key) {
	@synchronized (kbPropCache) {
		return kbPropCache[key];
	}
}

static void kbCacheSet(NSString *key, id value) {
	@synchronized (kbPropCache) {
		kbPropCache[key] = value;
	}
}

static id kbFetchProp(NSString *key) {
	id value = kbCacheGet(key);
	if (value == nil) {
		value = prefValue(key);
		kbCacheSet(key, value);
	}
	return value;
}



static bool lieAboutGestureKeys = false;
static bool doingDragOnKey = false;
static UIFeedbackGenerator *clickFeedback = nil;
static UINotificationFeedbackGenerator *cancelFeedback = nil;
// true while a flick symbol is selected, so we know there's a flick to cancel
static bool flickArmed = false;

static UIFeedbackGenerator *makeClickFeedback() {
	if (hapticStyle < 0)
		return [UISelectionFeedbackGenerator new];
	return [[UIImpactFeedbackGenerator alloc] initWithStyle:(UIImpactFeedbackStyle)hapticStyle];
}

static void playClickFeedback() {
	if ([clickFeedback isKindOfClass:[UIImpactFeedbackGenerator class]])
		[(UIImpactFeedbackGenerator *)clickFeedback impactOccurred];
	else
		[(UISelectionFeedbackGenerator *)clickFeedback selectionChanged];
}

%hook UIKeyboardTouchInfo
%property (nonatomic, assign) bool fpAllow;
%property (nonatomic, retain) UIKBTree *fpFlickKey;
- (id)init {
	self = %orig;
	if (self)
		self.fpAllow = false;
	return self;
}
%end

// Flicks only ever go downwards, so instead of a single radius we check where
// the finger has gone relative to the size of the key it landed on.
// delta is measured from the touch-down point; positive y is downwards.
static bool movementRulesOutFlick(UIKBTree *key, CGPoint delta) {
	CGSize size = key.frame.size;
	double keyWidth = MIN(MAX(size.width, 20.0), 80.0);
	double keyHeight = MIN(MAX(size.height, 30.0), 60.0);
	double sideways = fabs(delta.x), down = delta.y;

	// moving up can never be a flick
	if (down < -0.35 * keyHeight * flickBias)
		return true;

	// a flick doesn't travel much further than a row
	if (down > 1.75 * keyHeight * flickBias)
		return true;

	// flicks stay within a cone below the key (~40 degrees either side);
	// dual keys get a wider one as they're flicked down-left or down-right
	double coneSlope = ([key.secondaryRepresentedStrings count] > 1) ? 1.73 : 0.84;
	if (sideways > 0.5 * keyWidth * flickBias && sideways > coneSlope * flickBias * MAX(down, 0.0))
		return true;

	return false;
}

%hook UIKeyboardLayoutStar
- (void)touchDragged:(UIKBTouchState *)state executionContext:(UIKeyboardTaskExecutionContext *)ctx {
	UIKeyboardTouchInfo *touchInfo = [self infoForTouch:state];

	// are we gonna let this one become a continuous path?
	// once we've said yes, it stays that way for the rest of the touch
	if (!touchInfo.fpAllow && touchInfo.fpFlickKey == nil) {
		// only a touch that lands on a flick key can turn into a flick
		UIKBTree *key = touchInfo.key;
		if (key.displayTypeHint == 10)
			touchInfo.fpFlickKey = key;
		else
			touchInfo.fpAllow = true;
	}

	if (!touchInfo.fpAllow) {
		CGPoint initial = touchInfo.initialPoint;
		CGPoint now = [state respondsToSelector:@selector(locationInView:)] ? [state locationInView:self] : touchInfo.initialDragPoint;
		if (movementRulesOutFlick(touchInfo.fpFlickKey, CGPointMake(now.x - initial.x, now.y - initial.y)))
			touchInfo.fpAllow = true;
	}

	if (touchInfo.fpAllow) {
		// this lets a continuous path happen
		if (flickArmed && cancelFeedback != nil) {
			// a flick symbol was selected, signal that the flick is now off-limits
			[cancelFeedback notificationOccurred:UINotificationFeedbackTypeWarning];
		}
		flickArmed = false;

		// cancel any pending haptic generators
		clickFeedback = nil;
		cancelFeedback = nil;

		lieAboutGestureKeys = true;
		%orig;
		lieAboutGestureKeys = false;
	} else {
		%orig;
	}
}

-(void)updatePanAlternativesForTouchInfo:(UIKeyboardTouchInfo *)touchInfo {
	if (clickFeedback == nil && hapticFeedbackEnabled) {
		// feedback while sliding through variants, at the chosen strength
		clickFeedback = makeClickFeedback();
		[clickFeedback prepare];
	}
	if (cancelFeedback == nil && hapticCancelEnabled) {
		cancelFeedback = [UINotificationFeedbackGenerator new];
		[cancelFeedback prepare];
	}

	doingDragOnKey = true;
	%orig;
	doingDragOnKey = false;
}

// deliberately no %orig: the original reset makes the flick preview appear late
- (void)resetPanAlternativesForEndedTouch:(id)touch {
	clickFeedback = nil;
	cancelFeedback = nil;
	flickArmed = false;
}
%end

// iOS 27 builds its keyboards ("Dynamic-QWERTY-Small") without key sets
static bool isDynamicKeyplane(UIKBTree *keyplane) {
	UIKBTree *keylayout = keyplane.subtrees.firstObject;
	return keylayout.type == 3 && [keylayout keySet] == nil;
}

static void collectCharacterKeys(UIKBTree *tree, NSMutableArray<UIKBTree *> *keys) {
	if (tree.type == 8) {
		// leaves out Shift, Delete and the padding at either end of a row
		if (tree.displayType == 0 || tree.displayType == 8)
			[keys addObject:tree];
		return;
	}
	for (UIKBTree *subtree in tree.subtrees)
		collectCharacterKeys(subtree, keys);
}

// the rows of keys in a keylayout, top to bottom
static NSArray<NSArray<UIKBTree *> *> *keyRowsOfKeylayout(UIKBTree *keylayout) {
	NSMutableArray *rows = [NSMutableArray array];
	UIKBTree *keySet = [keylayout keySet];
	if (keySet != nil) {
		for (UIKBTree *list in keySet.subtrees)
			[rows addObject:list.subtrees ?: @[]];
		return rows;
	}

	// iOS 27: the first subtree is the default arrangement, the others only
	// swap the space row for URL, email etc.
	UIKBTree *arrangement = keylayout.subtrees.firstObject;
	for (UIKBTree *list in arrangement.subtrees) {
		if (![list.name containsString:@"_Keylist.Row"])
			continue;
		NSMutableArray *keys = [NSMutableArray array];
		collectCharacterKeys(list, keys);
		[rows addObject:keys];
	}
	return rows;
}

@implementation UIKBTree (FlickPlus)
// for the prefs bundle
- (NSArray<NSArray<UIKBTree *> *> *)nfpKeyRows {
	return keyRowsOfKeylayout(self);
}

- (NSDictionary *)nfpGenerateKeylayoutConfigBasedOffKeylayout:(UIKBTree *)subLayout inKeyplane:(UIKBTree *)keyplane rewriteCapitalToSmall:(BOOL)capsToSmall {
	// context: keylayout (NOT keyplane!)
	if (subLayout == nil) {
		NSLog(@"nfpGenerateKeylayoutConfigBasedOffKeylayout passed null sublayout!");
		return [NSDictionary dictionary];
	}

	// mostly same as pre-0.0.6 versions of the tweak
	NSMutableDictionary *result = [NSMutableDictionary dictionary];

	NSArray<NSArray<UIKBTree *> *> *thisRows = keyRowsOfKeylayout(self), *subRows = keyRowsOfKeylayout(subLayout);
	if (thisRows.count < 3 || subRows.count < 3)
		return [NSDictionary dictionary];

	NSArray<UIKBTree *> *thisTopRow = thisRows[0], *thisMiddleRow = thisRows[1], *thisBottomRow = thisRows[2];
	NSArray<UIKBTree *> *subTopRow = subRows[0], *subMiddleRow = subRows[1], *subBottomRow = subRows[2];

	// top row is mapped as-is
	int count = MIN(thisTopRow.count, subTopRow.count);
	for (int i = 0; i < count; i++) {
		UIKBTree *thisKey = thisTopRow[i], *subKey = subTopRow[i];
		NSString *cleanName = [thisKey.name stringByReplacingOccurrencesOfString:@"-Small-Display" withString:@""];
		if (capsToSmall) cleanName = [cleanName stringByReplacingOccurrencesOfString:@"-Capital-Letter" withString:@"-Small-Letter"];
		result[cleanName] = @[subKey.representedString, subKey.displayString];
	}

	// middle row is mapped as-is
	count = MIN(thisMiddleRow.count, subMiddleRow.count);
	for (int i = 0; i < count; i++) {
		UIKBTree *thisKey = thisMiddleRow[i], *subKey = subMiddleRow[i];
		NSString *cleanName = [thisKey.name stringByReplacingOccurrencesOfString:@"-Small-Display" withString:@""];
		if (capsToSmall) cleanName = [cleanName stringByReplacingOccurrencesOfString:@"-Capital-Letter" withString:@"-Small-Letter"];
		result[cleanName] = @[subKey.representedString, subKey.displayString];
	}

	// bottom row requires a bit more work
	NSMutableArray *bottomKeys = [NSMutableArray array];
	if (thisMiddleRow.count == (subMiddleRow.count - 1)) {
		// carry the last key over if it's been left behind
		UIKBTree *subKey = subMiddleRow.lastObject;
		[bottomKeys addObject:@[subKey.representedString, subKey.displayString]];
	}

	for (UIKBTree *subKey in subBottomRow) {
		[bottomKeys addObject:@[subKey.representedString, subKey.displayString]];
	}

	// add the ellipsis because it's cool
	if ([keyplane.name containsString:@"-Letters"] && bottomKeys.count < thisBottomRow.count) {
		[bottomKeys insertObject:@[@"…", @"…"] atIndex:2];
	}

	// now shove all those in
	count = MIN(thisBottomRow.count, bottomKeys.count);
	for (int i = 0; i < count; i++) {
		UIKBTree *thisKey = thisBottomRow[i];
		NSString *cleanName = [thisKey.name stringByReplacingOccurrencesOfString:@"-Small-Display" withString:@""];
		if (capsToSmall) cleanName = [cleanName stringByReplacingOccurrencesOfString:@"-Capital-Letter" withString:@"-Small-Letter"];
		if (![thisKey.representedString isEqualToString:bottomKeys[i][0]])
			result[cleanName] = bottomKeys[i];
	}

	return [NSDictionary dictionaryWithDictionary:result];
}
@end



extern "C" {
NSString *UIKeyboardGetCurrentInputMode();
NSString *UIKeyboardLocalizedString(NSString *key, NSString *language, NSString *unk, NSString *def);
id UIKeyboardLocalizedObject(NSString *key, NSString *language, NSString *unk, id def, BOOL unk2);
};

@interface NSLocale (MissingStuff)
+ (NSLocale *)preferredLocale;
@end

static NSString *currencyFix(NSString *str) {
	// based heavily off the logic in -[UIKeyboardLayoutStar setCurrencyKeysForCurrentLocaleOnKeyplane:]
	NSString *localObjName = nil, *defChar = nil;
	if ([str isEqualToString:@"¤1"]) {
		localObjName = @"UI-PrimaryCurrencySign";
		defChar = @"$";
	} else if ([str isEqualToString:@"¤2"]) {
		localObjName = @"UI-AlternateCurrencySign-1";
		defChar = @"€";
	} else if ([str isEqualToString:@"¤3"]) {
		localObjName = @"UI-AlternateCurrencySign-2";
		defChar = @"@";
	} else if ([str isEqualToString:@"¤4"]) {
		localObjName = @"UI-AlternateCurrencySign-3";
		defChar = @"¥";
	} else if ([str isEqualToString:@"¤5"]) {
		localObjName = @"UI-AlternateCurrencySign-4";
		defChar = @"₩";
	} else {
		return str;
	}

	// could probably optimise things by caching some of these calls...?
	str = UIKeyboardLocalizedObject(localObjName, [[NSLocale preferredLocale] localeIdentifier], 0, 0, NO);
	if (!str)
		str = UIKeyboardLocalizedString(localObjName, UIKeyboardGetCurrentInputMode(), 0, defChar);
	return str;
}

// Default flicks for iOS 27 keyplanes. There cachedGestureLayout is never set,
// so they're made while the whole keyboard is at hand. Not in kbPropCache, as
// that's emptied when prefs change but keyboards aren't always loaded again.
static NSMutableDictionary<NSString *, NSDictionary *> *dynamicDefaults;

static NSDictionary *dynamicDefaultGet(NSString *key) {
	@synchronized (dynamicDefaults) {
		return dynamicDefaults[key];
	}
}

static void dynamicDefaultSet(NSString *key, NSDictionary *config) {
	@synchronized (dynamicDefaults) {
		dynamicDefaults[key] = config;
	}
}

// iOS 27 shares property dictionaries, and whole number pages, between keyboards,
// so what we store in them has to be put back whenever a keyboard is shown.
// Copying the keyplanes instead breaks their bottom row.
// {keyboard name: {keyplane name: {property: value}}}
static NSMutableDictionary<NSString *, NSDictionary *> *dynamicTags;

static void tagKeyplane(UIKBTree *keyplane, NSDictionary<NSString *, NSString *> *tags) {
	for (NSString *property in tags)
		[keyplane setObject:tags[property] forProperty:property];
}

// keyplanes refer to each other as "first-alternate" for "..._First-Alternate"
static UIKBTree *keyplaneNamed(UIKBTree *keyboard, NSString *name) {
	if (name == nil)
		return nil;
	for (UIKBTree *keyplane in keyboard.subtrees) {
		if ([[keyplane.name sliceAfterLastUnderscore] caseInsensitiveCompare:name] == NSOrderedSame)
			return keyplane;
	}
	return nil;
}

static void applyFlickToKey(UIKBTree *key, NSDictionary *config, BOOL replaceCapitalBySmall) {
	if (key.displayType == 0 || key.displayType == 8) {
		NSString *checkName = [key.name stringByReplacingOccurrencesOfString:@"-Small-Display" withString:@""];
		if (replaceCapitalBySmall)
			checkName = [checkName stringByReplacingOccurrencesOfString:@"-Capital" withString:@"-Small"];

		NSArray *cfgKey = config[checkName];
		if (cfgKey == nil) {
			if (key.displayTypeHint == 10) {
				// clear existing gesture keys just in case
				key.displayTypeHint = 0;
			}
		} else if (cfgKey.count == 2) {
			// text key
			key.displayTypeHint = 10;
			NSString *rep = cfgKey[0], *disp = cfgKey[1];
			if ([rep hasPrefix:@"¤"]) rep = currencyFix(rep);
			if ([disp hasPrefix:@"¤"]) disp = currencyFix(disp);
			key.secondaryRepresentedStrings = @[rep];
			key.secondaryDisplayStrings = @[
				(disp && disp.length) ? disp : rep
			];
		} else if (cfgKey.count == 4) {
			// dual key
			key.displayTypeHint = 10;
			NSString *repA = cfgKey[0], *dispA = cfgKey[1];
			NSString *repB = cfgKey[2], *dispB = cfgKey[3];
			if ([repA hasPrefix:@"¤"]) repA = currencyFix(repA);
			if ([repB hasPrefix:@"¤"]) repB = currencyFix(repB);
			if ([dispA hasPrefix:@"¤"]) dispA = currencyFix(dispA);
			if ([dispB hasPrefix:@"¤"]) dispB = currencyFix(dispB);
			key.secondaryRepresentedStrings = @[repA, repB];
			key.secondaryDisplayStrings = @[
				(dispA && dispA.length) ? dispA : repA,
				(dispB && dispB.length) ? dispB : repB
			];
		}
	}
}

static void applyFlicksToKeyplane(UIKBTree *keyplane) {
	// it's Keyboard Fun Time!
	// we are in a keyplane, we need to know what keyboard we are

	// two cases:
	//    altflag is capsAreSeparate
	//    true  -> two planes, one Capital, one Small
	//    false -> one Small plane, used for both
	//    in which case we need to do special work on Capital plane
	BOOL replaceCapitalBySmall = NO;

	NSString *kbName = [keyplane stringForProperty:@"fp-kb-name"];
	if (kbName == nil)
		return;

	if ([keyplane.name hasSuffix:@"Capital-Letters"]) {
		// we might need to fallback
		NSString *propName = [keyplane stringForProperty:@"fp-kb-altflag"];
		id flag = kbFetchProp(propName);
		if (![flag boolValue]) {
			// user is not using separate caps
			// so, use the Small plane, and pretend every key is Small
			kbName = [keyplane stringForProperty:@"fp-kb-altname"];
			replaceCapitalBySmall = YES;
			if (flag == nil)
				kbCacheSet(propName, @NO);
		}
	}

	NSDictionary *config = kbFetchProp(kbName);
	NSString *dynamicDefaultKey = [keyplane stringForProperty:@"fp-kb-default"];
	if (config == nil && dynamicDefaultKey != nil) {
		// made in keyboardForName:, under this plane's own (Capital) key names
		config = dynamicDefaultGet(dynamicDefaultKey);
		replaceCapitalBySmall = NO;
	} else if (config == nil) {
		// variants sharing a config (e.g. QWERTY and QWERTY-AlphaWithURL) can have
		// different gesture planes, so cache each keyplane's default on its own
		NSString *defaultKey = [@"default:" stringByAppendingString:keyplane.name];
		config = kbCacheGet(defaultKey);
		if (config == nil) {
			NSLog(@"Can't find config %@!! Using a default...", kbName);
			UIKBTree *keylayout = keyplane.subtrees[0];
			UIKBTree *subKeylayout = keylayout.cachedGestureLayout;
			config = [keylayout nfpGenerateKeylayoutConfigBasedOffKeylayout:subKeylayout inKeyplane:keyplane rewriteCapitalToSmall:replaceCapitalBySmall];
			// we store this in the propcache but not to preferences
			kbCacheSet(defaultKey, config);
		}
	}

	if (isDynamicKeyplane(keyplane)) {
		for (UIKBTree *key in [keyplane keys])
			applyFlickToKey(key, config, replaceCapitalBySmall);
		return;
	}

	for (UIKBTree *keylayout in keyplane.subtrees) {
		if (keylayout.type != 3)
			continue;

		UIKBTree *keySet = [keylayout keySet];
		for (UIKBTree *list in keySet.subtrees) {
			for (UIKBTree *key in list.subtrees)
				applyFlickToKey(key, config, replaceCapitalBySmall);
		}
	}
}

%hook UIKBTree
- (void)setSelectedVariantIndex:(long long)index {
	if (doingDragOnKey && self.selectedVariantIndex != index) {
		// 0 and 1 are the flick symbols, anything else means none is selected
		flickArmed = (index == 0 || index == 1);

		if (clickFeedback != nil) {
			// tick while sliding through variants
			playClickFeedback();
			[clickFeedback prepare];
		}
	}
	%orig;
}

- (int)displayTypeHint {
	int type = %orig;
	if (lieAboutGestureKeys && type == 10)
		return 0;
	else
		return type;
}

- (void)updateFlickKeycapOnKeys {
	applyFlicksToKeyplane(self);
}
%end

// iOS 27 calls this one instead of updateFlickKeycapOnKeys
%group DynamicKeyboards
%hook UIKBTree
- (void)updateFlickKeycapOnKeysWithLayoutInfo:(id)layoutInfo {
	%orig;
	if (isDynamicKeyplane(self))
		applyFlicksToKeyplane(self);
}
%end

%hook UIKeyboardLayoutStar
// runs after the keyboard is set, and calls the above
- (void)setKeyplaneName:(NSString *)name {
	UIKBTree *keyboard = MSHookIvar<UIKBTree *>(self, "_keyboard");
	NSDictionary *keyboardTags = nil;
	if (keyboard.name != nil) {
		@synchronized (dynamicTags) {
			keyboardTags = dynamicTags[keyboard.name];
		}
	}
	if (keyboardTags != nil) {
		for (UIKBTree *keyplane in keyboard.subtrees)
			tagKeyplane(keyplane, keyboardTags[keyplane.name]);
	}
	%orig;
}
%end
%end

%hook TUIKBGraphSerialization

- (UIKBTree *)keyboardForName:(NSString *)name {
	UIKBTree *tree = %orig;

	NSString *cleanName = name;

	// iOS 27: Dynamic-{layout}-{Small,Large}, make it {layout} so that configs
	// saved on older versions still apply
	bool isDynamic = [cleanName hasPrefix:@"Dynamic-"];
	if (isDynamic) {
		cleanName = [cleanName substringFromIndex:8];
		for (NSString *suffix in @[@"-Small", @"-Large"]) {
			if ([cleanName hasSuffix:suffix]) {
				cleanName = [cleanName substringToIndex:(cleanName.length - suffix.length)];
				break;
			}
		}
	}

	// for now, we exclude certain ones...
	for (NSString *suffix in @[@"-URL", @"-NumberPad", @"-PhonePad", @"-NamePhonePad", @"-Email", @"-DecimalPad"]) {
		if ([cleanName hasSuffix:suffix]) return tree;
	}
	if ([cleanName containsString:@"Emoji"]) return tree;
	if (tree == nil)
		return nil;

	// Keyboard trees are cached and may be returned by name more than once.
	static NSHashTable *patchedKeyboards;
	static dispatch_once_t onceToken;
	dispatch_once(&onceToken, ^{
		patchedKeyboards = [NSHashTable weakObjectsHashTable];
	});
	@synchronized (patchedKeyboards) {
		if ([patchedKeyboards containsObject:tree])
			return tree;
		[patchedKeyboards addObject:tree];
	}

	// Twitter keyboard just uses standard stuff
	if ([cleanName hasSuffix:@"-Twitter"])
		cleanName = [cleanName substringToIndex:(cleanName.length - 8)];
	// so does the web search one (Safari's address bar), share its config
	if ([cleanName hasSuffix:@"-AlphaWithURL"])
		cleanName = [cleanName substringToIndex:(cleanName.length - 13)];

	// take out iPhone-{variant}-
	if ([cleanName hasPrefix:@"iPhone-"]) {
		NSRange searchRange = NSMakeRange(7, cleanName.length - 7);
		NSUInteger secondHyphen = [cleanName rangeOfString:@"-" options:0 range:searchRange].location;
		if (secondHyphen != NSNotFound)
			cleanName = [cleanName substringFromIndex:secondHyphen + 1];
	}

	NSMutableDictionary *keyboardTags = [NSMutableDictionary dictionary];
	for (UIKBTree *keyplane in tree.subtrees) {
		NSString *cleanPlaneName = [keyplane.name keyplaneConfigNameForDynamic:isDynamic];
		cleanPlaneName = [cleanPlaneName stringByReplacingOccurrencesOfString:@"-Small-Display" withString:@""];

		NSMutableDictionary *tags = [NSMutableDictionary dictionary];
		keyboardTags[keyplane.name] = tags;

		NSString *mainName = [NSString stringWithFormat:@"kb-%@--%@--flicks", cleanName, cleanPlaneName];
		tags[@"fp-kb-name"] = mainName;
		if ([cleanPlaneName isEqualToString:@"Capital-Letters"]) {
			NSString *flagName = [NSString stringWithFormat:@"kb-%@-capsAreSeparate", cleanName];
			tags[@"fp-kb-altflag"] = flagName;
			NSString *altName = [NSString stringWithFormat:@"kb-%@--Small-Letters--flicks", cleanName];
			tags[@"fp-kb-altname"] = altName;
		}

		// this is necessary so that cachedGestureLayout will be set
		// which we need when calling nfpGenerateKeylayoutConfigBasedOffKeylayout
		// to generate a default config
		NSString *gesturePlaneName = nil;
		if ([cleanPlaneName hasSuffix:@"Letters"])
			gesturePlaneName = [keyplane alternateKeyplaneName];
		else if ([cleanPlaneName isEqualToString:@"Numbers-And-Punctuation"])
			gesturePlaneName = [keyplane shiftAlternateKeyplaneName];
		else
			continue;
		tags[@"gesture-keyplane"] = gesturePlaneName;

		if (isDynamic && isDynamicKeyplane(keyplane)) {
			UIKBTree *gesturePlane = keyplaneNamed(tree, gesturePlaneName);
			UIKBTree *keylayout = keyplane.subtrees.firstObject;
			NSString *defaultKey = [NSString stringWithFormat:@"%@/%@", name, keyplane.name];
			dynamicDefaultSet(defaultKey, [keylayout nfpGenerateKeylayoutConfigBasedOffKeylayout:gesturePlane.subtrees.firstObject inKeyplane:keyplane rewriteCapitalToSmall:NO]);
			tags[@"fp-kb-default"] = defaultKey;
		}
	}

	if (isDynamic) {
		@synchronized (dynamicTags) {
			dynamicTags[name] = keyboardTags;
		}
	}
	// on iOS 27 this may be shared with the keyboard on screen, leave that one's
	// tags alone. setKeyplaneName: puts ours in when it's our turn
	for (UIKBTree *keyplane in tree.subtrees) {
		if (!isDynamic || [keyplane stringForProperty:@"fp-kb-name"] == nil)
			tagKeyplane(keyplane, keyboardTags[keyplane.name]);
	}

	return tree;
}

%end

%hook TIPreferencesController
- (bool)boolForPreferenceKey:(NSString *)key {
	if ([key isEqualToString:@"GesturesEnabled"]) {
		return YES;
	} else {
		return %orig;
	}
}
%end

%group SpringBoard
%hook SpringBoard
// clear the KB cache on respring
- (void)applicationDidFinishLaunching:(id)application {
	[[%c(UIKeyboardCache) sharedInstance] purge];
	%orig;
}
%end
%end


// recolour the symbols
%hook UIKBRenderFactoryiPhone
- (UIKBRenderTraits *)_traitsForKey:(UIKBTree *)key onKeyplane:(UIKBTree *)plane {
	UIKBRenderTraits *traits = %orig;

	NSArray *styles = traits.secondarySymbolStyles;
	if (styles != nil) {
		NSString *which = self.renderConfig.lightKeyboard ? lightSymbolsColour : darkSymbolsColour;

		for (UIKBTextStyle *style in styles) {
			style.textColor = which;
			style.textOpacity = 1.0;
			style.fontSize *= symbolFontScale;
			// the renderer draws nothing if fontSize ends up below minFontSize
			style.minFontSize = MIN(style.minFontSize, style.fontSize);
		}

		// force the blurred background to be applied to light KB
		// stops the label from showing through and making things weird
		if (!self.allowsPaddles)
			traits.blurBlending = YES;
	}

	return traits;
}
%end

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




static NSString *resolveColour(NSString *name) {
	if ([name isEqualToString:@"white"]) {
		return @"UIKBColorWhite";
	} else if ([name isEqualToString:@"lgrey"]) {
		return @"UIKBColorGray_Percent68";
	} else if ([name isEqualToString:@"dgrey"]) {
		return @"UIKBColorGray_Percent31_37";
	} else if ([name isEqualToString:@"black"]) {
		return @"UIKBColorBlack";
	} else {
		return @"UIKBColorRed";
	}
}

// "Flick Sensitivity" in the prefs, still stored under the old "flickRadius"
// key so existing choices carry over. it scales every threshold in
// movementRulesOutFlick (lower = more eager to start a swipe)
static double resolveFlickBias(NSString *name) {
	// evenly spaced; anything below 0.7 made flicks nearly impossible to trigger
	if ([name isEqualToString:@"vshort"]) {
		return 0.7;
	} else if ([name isEqualToString:@"short"]) {
		return 0.925;
	} else if ([name isEqualToString:@"long"]) {
		return 1.375;
	} else if ([name isEqualToString:@"wide"]) {
		return 1.6;
	} else {
		return 1.15;
	}
}

static double resolveSymbolScale(NSString *name) {
	if ([name isEqualToString:@"small"]) {
		return 0.55;
	} else if ([name isEqualToString:@"large"]) {
		return 0.85;
	} else {
		return 0.7;
	}
}

static NSInteger resolveHapticStyle(NSString *name) {
	if ([name isEqualToString:@"soft"]) {
		// Soft only exists on iOS 13+, fall back to light on iOS 12
		if (@available(iOS 13.0, *))
			return UIImpactFeedbackStyleSoft;
		return UIImpactFeedbackStyleLight;
	} else if ([name isEqualToString:@"light"]) {
		return UIImpactFeedbackStyleLight;
	} else if ([name isEqualToString:@"medium"]) {
		return UIImpactFeedbackStyleMedium;
	} else if ([name isEqualToString:@"heavy"]) {
		return UIImpactFeedbackStyleHeavy;
	} else {
		return -1;
	}
}

static void syncPreferences() {
	preferences = [NFPPrefs load];
	lightSymbolsColour = resolveColour(prefValue(@"lightSymbols"));
	darkSymbolsColour = resolveColour(prefValue(@"darkSymbols"));
	hapticFeedbackEnabled = [prefValue(@"hapticFeedback") boolValue];
	hapticStyle = resolveHapticStyle(prefValue(@"hapticStrength"));
	hapticCancelEnabled = [prefValue(@"hapticCancelFeedback") boolValue];
	symbolFontScale = resolveSymbolScale(prefValue(@"symbolSize"));
	flickBias = resolveFlickBias(prefValue(@"flickRadius"));
	@synchronized (kbPropCache) {
		[kbPropCache removeAllObjects];
	}
	[[%c(UIKeyboardCache) sharedInstance] purge];
	// maybe also [UIKBRenderer clearInternalCaches] ??
}


%ctor {
	// druid is only here for Other Settings (OtherSettings.xm)
	if ([[[NSProcessInfo processInfo] processName] isEqualToString:@"druid"])
		return;

	kbPropCache = [NSMutableDictionary dictionary];
	dynamicDefaults = [NSMutableDictionary dictionary];
	dynamicTags = [NSMutableDictionary dictionary];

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

	if ([%c(UIKBTree) instancesRespondToSelector:@selector(updateFlickKeycapOnKeysWithLayoutInfo:)])
		%init(DynamicKeyboards);

	%init;
}
