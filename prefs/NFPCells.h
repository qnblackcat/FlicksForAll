#import <Preferences/PSListController.h>
#import <Preferences/PSSpecifier.h>
#import <Preferences/PSTableCell.h>
#import <Preferences/PSEditableTableCell.h>

// Puts the row's "symbol" in front of it, red on an NFPDestructiveCell
void NFPAddRowIcon(PSSpecifier *specifier);

// A plain cell: newer iOS drops the symbol from the stock button cell
@interface NFPButtonCell : PSTableCell
@end

// A button with a red title, for what cannot be undone
@interface NFPDestructiveCell : NFPButtonCell
@end

// A text field with the "hint" property as its grey placeholder
@interface NFPFieldCell : PSEditableTableCell
@end

// A row whose value is picked from a menu, in place of a page of its own.
// The choices are "menuValues" and "menuTitles", with optional "menuShortTitles"
// for the row itself. Values are read and written through the specifier's target
@interface NFPMenuCell : PSTableCell
@end
