#import "NFPListController.h"
#import "../Source/h/UIKeyboardInputMode.h"
#import "../Source/h/UIKBTree.h"
#import "../Source/h/TUIKeyboardLayoutFactory.h"

@interface NFPKeyboardController : NFPListController
{
	UIKBTree *_keyboard;

	UIKBTree *_smallLettersKeyplane, *_capitalLettersKeyplane;
	PSSpecifier *_separateSpecifier;
	PSSpecifier *_capitalLettersKeyplaneSpecifier;
}
@end

