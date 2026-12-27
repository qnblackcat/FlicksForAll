#import "FlickConfig.h"
#import "KeyboardLayout.h"
#import "Utils.h"

static NSDictionary *preferences;
static NSMutableDictionary *kbPropCache;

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
		value = preferences[key];
		kbCacheSet(key, value);
	}
	return value;
}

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

%group FlickConfig
%hook UIKBTree
- (void)updateFlickKeycapOnKeys {
	applyFlicksToKeyplane(self);
}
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

void NFPFlickConfigSync(NSDictionary *prefs) {
	static dispatch_once_t onceToken;
	dispatch_once(&onceToken, ^{
		kbPropCache = [NSMutableDictionary dictionary];
		dynamicDefaults = [NSMutableDictionary dictionary];
		dynamicTags = [NSMutableDictionary dictionary];
	});
	// before the cache is emptied, or it could fill up with old values again
	preferences = prefs;
	@synchronized (kbPropCache) {
		[kbPropCache removeAllObjects];
	}
}

void NFPFlickConfigInit(void) {
	if ([%c(UIKBTree) instancesRespondToSelector:@selector(updateFlickKeycapOnKeysWithLayoutInfo:)])
		%init(DynamicKeyboards);
	%init(FlickConfig);
}
