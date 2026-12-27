#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

@interface NSString (FlickPlus)
- (NSString *)sliceAfterLastUnderscore;
- (NSString *)hyphensToSpaces;
// the part of a keyplane's name that goes in its config key
- (NSString *)keyplaneConfigNameForDynamic:(BOOL)isDynamic;
@end

