#import "NFPCells.h"

// every symbol is drawn on the same canvas so the labels line up
static UIImage *rowIcon(NSString *name, UIColor *color) API_AVAILABLE(ios(13.0)) {
	UIImage *symbol = [UIImage systemImageNamed:name withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:19]];
	symbol = [symbol imageWithTintColor:color renderingMode:UIImageRenderingModeAlwaysOriginal];
	return [[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(29, 29)] imageWithActions:^(UIGraphicsImageRendererContext *context) {
		CGSize size = symbol.size;
		[symbol drawInRect:CGRectMake((29 - size.width) / 2, (29 - size.height) / 2, size.width, size.height)];
	}];
}

void NFPAddRowIcon(PSSpecifier *specifier) {
	NSString *symbol = [specifier propertyForKey:@"symbol"];
	if (symbol == nil)
		return;
	if (@available(iOS 13.0, *)) {
		// cellClass may already be the class itself, its description is the name either way
		BOOL destructive = [[[specifier propertyForKey:@"cellClass"] description] isEqualToString:@"NFPDestructiveCell"];
		[specifier setProperty:rowIcon(symbol, destructive ? UIColor.systemRedColor : UIColor.systemBlueColor) forKey:@"iconImage"];
	}
}

@interface PSEditableTableCell (NFPTextField)
- (UITextField *)textField;
@end

@implementation NFPButtonCell
@end

@implementation NFPDestructiveCell
// here, as the cell paints its title again after it is made
- (void)layoutSubviews {
	[super layoutSubviews];
	self.textLabel.textColor = UIColor.systemRedColor;
	self.textLabel.highlightedTextColor = UIColor.systemRedColor;
}
@end

@implementation NFPFieldCell
- (void)layoutSubviews {
	[super layoutSubviews];
	[self textField].placeholder = [self.specifier propertyForKey:@"hint"];
}
@end

static void pickValue(PSSpecifier *specifier, id value) {
	PSListController *controller = specifier.target;
	[controller setPreferenceValue:value specifier:specifier];
	[controller reloadSpecifier:specifier];
}

@implementation NFPMenuCell {
	UIButton *_menuButton;
}

- (void)refreshCellContentsWithSpecifier:(PSSpecifier *)specifier {
	[super refreshCellContentsWithSpecifier:specifier];
	self.detailTextLabel.text = nil; // the button shows the value
	self.selectionStyle = UITableViewCellSelectionStyleNone;

	NSArray *values = [specifier propertyForKey:@"menuValues"];
	NSArray *titles = [specifier propertyForKey:@"menuTitles"];
	NSArray *shortTitles = [specifier propertyForKey:@"menuShortTitles"] ?: titles;
	id current = [(PSListController *)specifier.target readPreferenceValue:specifier] ?: [specifier propertyForKey:@"default"];
	NSUInteger index = [values indexOfObject:current];

	if (_menuButton == nil) {
		_menuButton = [UIButton buttonWithType:UIButtonTypeSystem];
		_menuButton.titleLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleBody];
		_menuButton.contentHorizontalAlignment = UIControlContentHorizontalAlignmentRight;
	}

	[_menuButton setTitle:(index == NSNotFound ? @"" : shortTitles[index]) forState:UIControlStateNormal];
	if (@available(iOS 13.0, *)) {
		// the chevrons go after the title
		UIImageSymbolConfiguration *size = [UIImageSymbolConfiguration configurationWithPointSize:12];
		[_menuButton setImage:[UIImage systemImageNamed:@"chevron.up.chevron.down" withConfiguration:size] forState:UIControlStateNormal];
		_menuButton.semanticContentAttribute = UISemanticContentAttributeForceRightToLeft;
		_menuButton.imageEdgeInsets = UIEdgeInsetsMake(0, 6, 0, -6);
		_menuButton.contentEdgeInsets = UIEdgeInsetsMake(0, 0, 0, 6);
		_menuButton.tintColor = UIColor.secondaryLabelColor;
	}

	if (@available(iOS 14.0, *)) {
		NSMutableArray *actions = [NSMutableArray array];
		__weak PSSpecifier *weakSpecifier = specifier;
		for (NSUInteger i = 0; i < values.count; i++) {
			id value = values[i];
			UIAction *action = [UIAction actionWithTitle:titles[i] image:nil identifier:nil handler:^(UIAction *a) {
				pickValue(weakSpecifier, value);
			}];
			action.state = (i == index) ? UIMenuElementStateOn : UIMenuElementStateOff;
			[actions addObject:action];
		}
		_menuButton.menu = [UIMenu menuWithTitle:@"" children:actions];
		_menuButton.showsMenuAsPrimaryAction = YES;
	} else {
		[_menuButton addTarget:self action:@selector(showChoices) forControlEvents:UIControlEventTouchUpInside];
	}

	[_menuButton sizeToFit];
	_menuButton.frame = CGRectMake(0, 0, MAX(_menuButton.bounds.size.width, 130), 44);
	self.accessoryView = _menuButton;
}

// iOS 12 and 13 have no button menus
- (void)showChoices {
	PSSpecifier *specifier = self.specifier;
	NSArray *values = [specifier propertyForKey:@"menuValues"];
	NSArray *titles = [specifier propertyForKey:@"menuTitles"];
	UIAlertController *sheet = [UIAlertController alertControllerWithTitle:specifier.name message:nil preferredStyle:UIAlertControllerStyleActionSheet];
	for (NSUInteger i = 0; i < values.count; i++) {
		id value = values[i];
		[sheet addAction:[UIAlertAction actionWithTitle:titles[i] style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
			pickValue(specifier, value);
		}]];
	}
	[sheet addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
	sheet.popoverPresentationController.sourceView = _menuButton;
	sheet.popoverPresentationController.sourceRect = _menuButton.bounds;
	[(UIViewController *)specifier.target presentViewController:sheet animated:YES completion:nil];
}

@end
