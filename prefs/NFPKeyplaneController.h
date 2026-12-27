#import <Preferences/PSListController.h>
#import "../h/UIKBTree.h"
@class NFPKeyPropsController;

@interface NFPKeyplaneController : PSListController
{
	UIKBTree *_keyboard, *_keyplane;
	NSString *_prefKey;
	NSMutableDictionary *_configData;
	BOOL _isDynamic; // iOS 27 keyboard
}
- (void)saveKeyInfoBackFrom:(NFPKeyPropsController *)kpc;
@end


