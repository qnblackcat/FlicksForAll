#import "Utils.h"

@implementation NSString (FlickPlus)
- (NSString *)sliceAfterLastUnderscore {
	NSUInteger lastUnderscore = [self rangeOfString:@"_" options:NSBackwardsSearch].location;
	if (lastUnderscore != NSNotFound)
		return [self substringFromIndex:lastUnderscore + 1];
	else
		return self;
}

- (NSString *)keyplaneConfigNameForDynamic:(BOOL)isDynamic {
	NSString *name = [self sliceAfterLastUnderscore];
	if (isDynamic) {
		// iOS 27: same pages as before, under new names
		if ([name isEqualToString:@"First-Alternate"])
			return @"Numbers-And-Punctuation";
		if ([name isEqualToString:@"Second-Alternate"])
			return @"Numbers-And-Punctuation-Alternate";
	}
	return name;
}

- (NSString *)hyphensToSpaces {
	return [self stringByReplacingOccurrencesOfString:@"-" withString:@" "];
}
@end
