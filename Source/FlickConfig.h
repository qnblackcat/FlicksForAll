#import <Foundation/Foundation.h>

// Which symbols go on which key: custom ones from the prefs, or defaults taken
// from the keyboard's other pages

void NFPFlickConfigInit(void);
// call before Init, and again whenever prefs change
void NFPFlickConfigSync(NSDictionary *prefs);
