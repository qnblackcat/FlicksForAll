#import "NFPExtrasController.h"
#import "NFPCells.h"

@implementation NFPExtrasController

- (NSArray *)specifiers {
	if (!_specifiers) {
		_specifiers = [self loadSpecifiersFromPlistName:@"Extras" target:self];
		for (PSSpecifier *specifier in _specifiers)
			NFPAddRowIcon(specifier);
	}
	return _specifiers;
}

@end
