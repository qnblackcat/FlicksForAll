#include "NFPRootListController.h"
#import "NFPKeyboardController.h"
#import "NFPCells.h"
#import <Preferences/PSSpecifier.h>
#import <Preferences/PSTableCell.h>
#import "../Source/h/UIKeyboardInputMode.h"
#import "../Source/h/UIKeyboardInputModeController.h"
#import "../Source/h/UIKeyboardCache.h"
#import "../Source/NFPPrefs.h"
#include <objc/runtime.h>

@implementation NFPRootListController

// settings used to go through cfprefsd, carry them over to NFPPrefs once
+ (void)migrateOldPreferences {
	if ([[NSFileManager defaultManager] fileExistsAtPath:[NFPPrefs path]])
		return;
	NSDictionary *old = CFBridgingRelease(CFPreferencesCopyMultiple(NULL, CFSTR("org.wuffs.flickplus"), kCFPreferencesCurrentUser, kCFPreferencesAnyHost));
	if (old.count > 0)
		[NFPPrefs replaceAll:old];
}

// tapping anywhere else, or scrolling, hides the Arbitrary Text Field's keyboard
- (void)viewDidLoad {
	[super viewDidLoad];
	[self addBanner];
	self.table.keyboardDismissMode = UIScrollViewKeyboardDismissModeOnDrag;

	UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(hideKeyboard)];
	tap.cancelsTouchesInView = NO; // switches, links etc. still get the tap
	tap.delegate = self;
	[self.view addGestureRecognizer:tap];
}

// the tweak's icon, name and description above the first group, in place of
// the navigation bar title
- (void)addBanner {
	self.navigationItem.titleView = [UIView new];

	CGFloat width = self.view.bounds.size.width;
	UIView *header = [[UIView alloc] initWithFrame:CGRectMake(0, 0, width, 196)];

	UIImage *image = [UIImage imageNamed:@"banner" inBundle:[NSBundle bundleForClass:self.class] compatibleWithTraitCollection:nil];
	UIImageView *logo = [[UIImageView alloc] initWithImage:image];
	logo.frame = CGRectMake((width - 112) / 2, 8, 112, 112);
	logo.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleRightMargin;
	[header addSubview:logo];

	UILabel *title = [[UILabel alloc] initWithFrame:CGRectMake(0, 126, width, 38)];
	title.text = @"FlicksForAll";
	title.font = [UIFont systemFontOfSize:30 weight:UIFontWeightBold];
	title.textAlignment = NSTextAlignmentCenter;
	title.autoresizingMask = UIViewAutoresizingFlexibleWidth;
	[header addSubview:title];

	UILabel *subtitle = [[UILabel alloc] initWithFrame:CGRectMake(0, 166, width, 20)];
	subtitle.text = @"iPad-like key flicks on iPhone";
	subtitle.font = [UIFont systemFontOfSize:13];
	if (@available(iOS 13.0, *))
		subtitle.textColor = UIColor.secondaryLabelColor;
	else
		subtitle.textColor = UIColor.grayColor;
	subtitle.textAlignment = NSTextAlignmentCenter;
	subtitle.autoresizingMask = UIViewAutoresizingFlexibleWidth;
	[header addSubview:subtitle];

	self.table.tableHeaderView = header;
}

- (void)hideKeyboard {
	[self.view endEditing:YES];
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)recognizer shouldReceiveTouch:(UITouch *)touch {
	for (UIView *view = touch.view; view != nil; view = view.superview) {
		if ([view isKindOfClass:[UITextField class]])
			return NO;
	}
	return YES;
}

- (NSArray *)specifiers {
	if (!_specifiers) {
		[NFPRootListController migrateOldPreferences];

		NSMutableArray *specs = [[self loadSpecifiersFromPlistName:@"Root" target:self] mutableCopy];

		NSArray *inputModeIDs = [[UIKeyboardInputModeController sharedInputModeController] activeInputModeIdentifiers];
		NSSet *layouts = [[objc_getClass("UIKeyboardCache") sharedInstance] uniqueLayoutsFromInputModes:inputModeIDs];
		// layouts go right after the "Active Layouts" group header
		NSUInteger listIndex = [specs indexOfObjectPassingTest:^BOOL(PSSpecifier *spec, NSUInteger idx, BOOL *stop) {
			return [spec.identifier isEqualToString:@"activeLayouts"];
		}] + 1;

		// this can maybe be made nicer by using PSListController methods
		for (NSString *layout in layouts) {
			if ([layout isEqualToString:@"Emoji"])
				continue;

			PSSpecifier *spec = [PSSpecifier
				preferenceSpecifierNamed:layout
				target:self
				set:NULL
				get:NULL
				detail:[NFPKeyboardController class]
				cell:PSLinkCell
				edit:Nil];
			[spec setProperty:@YES forKey:@"enabled"];
			[spec setProperty:layout forKey:@"fp-keyboard-layout"];
			[spec setProperty:@"globe" forKey:@"symbol"];
			[specs insertObject:spec atIndex:listIndex++];
		}

		for (PSSpecifier *spec in specs)
			NFPAddRowIcon(spec);

		_specifiers = specs;
	}

	return _specifiers;
}

// "Feedback on Slide" is one menu over two settings: whether there's feedback,
// and how strong it is
- (id)readPreferenceValue:(PSSpecifier *)specifier {
	if (![specifier.identifier isEqualToString:@"haptic"])
		return [super readPreferenceValue:specifier];

	NSDictionary *prefs = [NFPPrefs load];
	if (prefs[@"hapticFeedback"] != nil && ![prefs[@"hapticFeedback"] boolValue])
		return @"off";
	return prefs[@"hapticStrength"] ?: [specifier propertyForKey:@"default"];
}

- (void)setPreferenceValue:(id)value specifier:(PSSpecifier *)specifier {
	if (![specifier.identifier isEqualToString:@"haptic"]) {
		[super setPreferenceValue:value specifier:specifier];
		return;
	}

	BOOL on = ![value isEqual:@"off"];
	if (on)
		[NFPPrefs setObject:value forKey:@"hapticStrength"];
	[NFPPrefs setObject:@(on) forKey:@"hapticFeedback"];
}


- (void)showAlertWithTitle:(NSString *)title message:(NSString *)message {
	UIAlertController *alert = [UIAlertController alertControllerWithTitle:title message:message preferredStyle:UIAlertControllerStyleAlert];
	[alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
	[self presentViewController:alert animated:YES completion:nil];
}

- (void)backupTapped:(PSSpecifier *)specifier {
	UIAlertController *sheet = [UIAlertController alertControllerWithTitle:nil message:nil preferredStyle:UIAlertControllerStyleActionSheet];
	[sheet addAction:[UIAlertAction actionWithTitle:@"Export" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
		[self exportPreset];
	}]];
	[sheet addAction:[UIAlertAction actionWithTitle:@"Import" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
		[self importPreset];
	}]];
	[sheet addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];

	// iPad shows it as a popover pointing at the row
	UIView *source = [specifier propertyForKey:@"cellObject"] ?: self.view;
	sheet.popoverPresentationController.sourceView = source;
	sheet.popoverPresentationController.sourceRect = source.bounds;
	[self presentViewController:sheet animated:YES completion:nil];
}

// presets are a plist wrapping every stored preference, custom flick
// symbols included, plus a marker so we don't import random plists
- (void)exportPreset {
	NSDictionary *preset = @{
		@"FlicksForAllPreset": @1,
		@"preferences": [NFPPrefs load]
	};

	NSError *error = nil;
	NSData *data = [NSPropertyListSerialization dataWithPropertyList:preset format:NSPropertyListXMLFormat_v1_0 options:0 error:&error];
	NSURL *url = [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:@"FlicksForAll Preset.plist"]];
	if (data == nil || ![data writeToURL:url options:NSDataWritingAtomic error:&error]) {
		[self showAlertWithTitle:@"Export Failed" message:error.localizedDescription];
		return;
	}

	UIActivityViewController *share = [[UIActivityViewController alloc] initWithActivityItems:@[url] applicationActivities:nil];
	share.popoverPresentationController.sourceView = self.view;
	share.popoverPresentationController.sourceRect = CGRectMake(CGRectGetMidX(self.view.bounds), CGRectGetMidY(self.view.bounds), 0, 0);
	[self presentViewController:share animated:YES completion:nil];
}

- (void)importPreset {
	UIDocumentPickerViewController *picker = [[UIDocumentPickerViewController alloc] initWithDocumentTypes:@[@"com.apple.property-list"] inMode:UIDocumentPickerModeImport];
	picker.delegate = self;
	[self presentViewController:picker animated:YES completion:nil];
}

- (void)documentPicker:(UIDocumentPickerViewController *)controller didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
	NSData *data = [NSData dataWithContentsOfURL:urls.firstObject];
	id preset = data ? [NSPropertyListSerialization propertyListWithData:data options:NSPropertyListImmutable format:NULL error:NULL] : nil;
	NSDictionary *values = [preset isKindOfClass:[NSDictionary class]] ? preset[@"preferences"] : nil;
	if (preset[@"FlicksForAllPreset"] == nil || ![values isKindOfClass:[NSDictionary class]]) {
		[self showAlertWithTitle:@"Import Failed" message:@"This file isn't a FlicksForAll preset."];
		return;
	}

	UIAlertController *confirm = [UIAlertController
		alertControllerWithTitle:@"Import Preset"
		message:@"All of your current FlicksForAll settings will be replaced by this preset. Are you sure?"
		preferredStyle:UIAlertControllerStyleAlert];
	[confirm addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
	[confirm addAction:[UIAlertAction actionWithTitle:@"Import" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action) {
		[NFPPrefs replaceAll:values];
		[self reloadSpecifiers];
	}]];
	// the picker may still be dismissing, so present once it's gone
	dispatch_async(dispatch_get_main_queue(), ^{
		[self presentViewController:confirm animated:YES completion:nil];
	});
}


- (void)resetSettingsTapped:(PSSpecifier *)specifier {
	[NFPPrefs replaceAll:@{}];
	[self reloadSpecifiers];
}


- (NSString *)tweakVersion:(PSSpecifier *)specifier {
	return @FFA_VERSION;
}

- (void)donateTapped:(PSSpecifier *)specifier {
	UIAlertController *sheet = [UIAlertController alertControllerWithTitle:nil message:nil preferredStyle:UIAlertControllerStyleActionSheet];
	for (NSArray *way in @[
		@[@"PayPal.me", @"https://paypal.me/trashcurl"],
		@[@"Ko-fi", @"https://ko-fi.com/ninji_"],
		@[@"Monzo (UK only)", @"https://monzo.me/ninji"]
	]) {
		[sheet addAction:[UIAlertAction actionWithTitle:way[0] style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
			[[UIApplication sharedApplication] openURL:[NSURL URLWithString:way[1]]];
		}]];
	}
	[sheet addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];

	UIView *source = [specifier propertyForKey:@"cellObject"] ?: self.view;
	sheet.popoverPresentationController.sourceView = source;
	sheet.popoverPresentationController.sourceRect = source.bounds;
	[self presentViewController:sheet animated:YES completion:nil];
}

- (void)openURL:(PSSpecifier *)specifier {
	NSURL *url = [NSURL URLWithString:specifier.properties[@"url"]];
	[[UIApplication sharedApplication] openURL:url];
}

@end
