#import "KeyboardLayout.h"
#import "Utils.h"

// iOS 27 builds its keyboards ("Dynamic-QWERTY-Small") without key sets
bool isDynamicKeyplane(UIKBTree *keyplane) {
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
NSArray<NSArray<UIKBTree *> *> *keyRowsOfKeylayout(UIKBTree *keylayout) {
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

// keyplanes refer to each other as "first-alternate" for "..._First-Alternate"
UIKBTree *keyplaneNamed(UIKBTree *keyboard, NSString *name) {
	if (name == nil)
		return nil;
	for (UIKBTree *keyplane in keyboard.subtrees) {
		if ([[keyplane.name sliceAfterLastUnderscore] caseInsensitiveCompare:name] == NSOrderedSame)
			return keyplane;
	}
	return nil;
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
