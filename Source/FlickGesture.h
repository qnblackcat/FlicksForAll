#import <Foundation/Foundation.h>

// Telling a flick from swipe-typing, and the haptics while flicking

void NFPFlickGestureInit(void);
// picks up the flickRadius and haptic* settings
void NFPFlickGestureSync(NSDictionary *prefs);
