#import "SymbolStyle.h"
#import "KeyboardHeaders.h"

static NSString *lightSymbolsColour, *darkSymbolsColour;
static double symbolFontScale = 0.7;

%group SymbolStyle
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

static double resolveSymbolScale(NSString *name) {
	if ([name isEqualToString:@"small"]) {
		return 0.55;
	} else if ([name isEqualToString:@"large"]) {
		return 0.85;
	} else {
		return 0.7;
	}
}

void NFPSymbolStyleSync(NSDictionary *prefs) {
	lightSymbolsColour = resolveColour(prefs[@"lightSymbols"]);
	darkSymbolsColour = resolveColour(prefs[@"darkSymbols"]);
	symbolFontScale = resolveSymbolScale(prefs[@"symbolSize"]);
}

void NFPSymbolStyleInit(void) {
	%init(SymbolStyle);
}
