#import "KeyboardHeaders.h"

// Finding our way around UIKit's keyboard trees. No hooks in here

// iOS 27 builds its keyboards ("Dynamic-QWERTY-Small") without key sets
bool isDynamicKeyplane(UIKBTree *keyplane);
// the rows of keys in a keylayout, top to bottom
NSArray<NSArray<UIKBTree *> *> *keyRowsOfKeylayout(UIKBTree *keylayout);
// by the name keyplanes refer to each other with, e.g. "first-alternate"
UIKBTree *keyplaneNamed(UIKBTree *keyboard, NSString *name);

// the prefs bundle uses these too
@interface UIKBTree (FlickPlus)
- (NSArray<NSArray<UIKBTree *> *> *)nfpKeyRows;
- (NSDictionary *)nfpGenerateKeylayoutConfigBasedOffKeylayout:(UIKBTree *)subLayout inKeyplane:(UIKBTree *)keyplane rewriteCapitalToSmall:(BOOL)capsToSmall;
@end
