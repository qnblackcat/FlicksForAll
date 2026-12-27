#import "FlickGesture.h"
#import "KeyboardHeaders.h"

static bool hapticFeedbackEnabled = YES;
// -1 means UISelectionFeedbackGenerator, anything else is a UIImpactFeedbackStyle
static NSInteger hapticStyle = -1;
static bool hapticCancelEnabled = NO;
static double flickBias = 1.0;

static bool lieAboutGestureKeys = false;
static bool doingDragOnKey = false;
static UIFeedbackGenerator *clickFeedback = nil;
static UINotificationFeedbackGenerator *cancelFeedback = nil;
// true while a flick symbol is selected, so we know there's a flick to cancel
static bool flickArmed = false;

static UIFeedbackGenerator *makeClickFeedback() {
	if (hapticStyle < 0)
		return [UISelectionFeedbackGenerator new];
	return [[UIImpactFeedbackGenerator alloc] initWithStyle:(UIImpactFeedbackStyle)hapticStyle];
}

static void playClickFeedback() {
	if ([clickFeedback isKindOfClass:[UIImpactFeedbackGenerator class]])
		[(UIImpactFeedbackGenerator *)clickFeedback impactOccurred];
	else
		[(UISelectionFeedbackGenerator *)clickFeedback selectionChanged];
}

// Flicks only ever go downwards, so instead of a single radius we check where
// the finger has gone relative to the size of the key it landed on.
// delta is measured from the touch-down point; positive y is downwards.
static bool movementRulesOutFlick(UIKBTree *key, CGPoint delta) {
	CGSize size = key.frame.size;
	double keyWidth = MIN(MAX(size.width, 20.0), 80.0);
	double keyHeight = MIN(MAX(size.height, 30.0), 60.0);
	double sideways = fabs(delta.x), down = delta.y;

	// moving up can never be a flick
	if (down < -0.35 * keyHeight * flickBias)
		return true;

	// a flick doesn't travel much further than a row
	if (down > 1.75 * keyHeight * flickBias)
		return true;

	// flicks stay within a cone below the key (~40 degrees either side);
	// dual keys get a wider one as they're flicked down-left or down-right
	double coneSlope = ([key.secondaryRepresentedStrings count] > 1) ? 1.73 : 0.84;
	if (sideways > 0.5 * keyWidth * flickBias && sideways > coneSlope * flickBias * MAX(down, 0.0))
		return true;

	return false;
}

%group FlickGesture
%hook UIKeyboardTouchInfo
%property (nonatomic, assign) bool fpAllow;
%property (nonatomic, retain) UIKBTree *fpFlickKey;
- (id)init {
	self = %orig;
	if (self)
		self.fpAllow = false;
	return self;
}
%end

%hook UIKeyboardLayoutStar
- (void)touchDragged:(UIKBTouchState *)state executionContext:(UIKeyboardTaskExecutionContext *)ctx {
	UIKeyboardTouchInfo *touchInfo = [self infoForTouch:state];

	// are we gonna let this one become a continuous path?
	// once we've said yes, it stays that way for the rest of the touch
	if (!touchInfo.fpAllow && touchInfo.fpFlickKey == nil) {
		// only a touch that lands on a flick key can turn into a flick
		UIKBTree *key = touchInfo.key;
		if (key.displayTypeHint == 10)
			touchInfo.fpFlickKey = key;
		else
			touchInfo.fpAllow = true;
	}

	if (!touchInfo.fpAllow) {
		CGPoint initial = touchInfo.initialPoint;
		CGPoint now = [state respondsToSelector:@selector(locationInView:)] ? [state locationInView:self] : touchInfo.initialDragPoint;
		if (movementRulesOutFlick(touchInfo.fpFlickKey, CGPointMake(now.x - initial.x, now.y - initial.y)))
			touchInfo.fpAllow = true;
	}

	if (touchInfo.fpAllow) {
		// this lets a continuous path happen
		if (flickArmed && cancelFeedback != nil) {
			// a flick symbol was selected, signal that the flick is now off-limits
			[cancelFeedback notificationOccurred:UINotificationFeedbackTypeWarning];
		}
		flickArmed = false;

		// cancel any pending haptic generators
		clickFeedback = nil;
		cancelFeedback = nil;

		lieAboutGestureKeys = true;
		%orig;
		lieAboutGestureKeys = false;
	} else {
		%orig;
	}
}

-(void)updatePanAlternativesForTouchInfo:(UIKeyboardTouchInfo *)touchInfo {
	if (clickFeedback == nil && hapticFeedbackEnabled) {
		// feedback while sliding through variants, at the chosen strength
		clickFeedback = makeClickFeedback();
		[clickFeedback prepare];
	}
	if (cancelFeedback == nil && hapticCancelEnabled) {
		cancelFeedback = [UINotificationFeedbackGenerator new];
		[cancelFeedback prepare];
	}

	doingDragOnKey = true;
	%orig;
	doingDragOnKey = false;
}

// deliberately no %orig: the original reset makes the flick preview appear late
- (void)resetPanAlternativesForEndedTouch:(id)touch {
	clickFeedback = nil;
	cancelFeedback = nil;
	flickArmed = false;
}
%end

%hook UIKBTree
- (void)setSelectedVariantIndex:(long long)index {
	if (doingDragOnKey && self.selectedVariantIndex != index) {
		// 0 and 1 are the flick symbols, anything else means none is selected
		flickArmed = (index == 0 || index == 1);

		if (clickFeedback != nil) {
			// tick while sliding through variants
			playClickFeedback();
			[clickFeedback prepare];
		}
	}
	%orig;
}

- (int)displayTypeHint {
	int type = %orig;
	if (lieAboutGestureKeys && type == 10)
		return 0;
	else
		return type;
}
%end

%hook TIPreferencesController
- (bool)boolForPreferenceKey:(NSString *)key {
	if ([key isEqualToString:@"GesturesEnabled"]) {
		return YES;
	} else {
		return %orig;
	}
}
%end
%end

// "Flick Sensitivity" in the prefs, still stored under the old "flickRadius"
// key so existing choices carry over. it scales every threshold in
// movementRulesOutFlick (lower = more eager to start a swipe)
static double resolveFlickBias(NSString *name) {
	// evenly spaced; anything below 0.7 made flicks nearly impossible to trigger
	if ([name isEqualToString:@"vshort"]) {
		return 0.7;
	} else if ([name isEqualToString:@"short"]) {
		return 0.925;
	} else if ([name isEqualToString:@"long"]) {
		return 1.375;
	} else if ([name isEqualToString:@"wide"]) {
		return 1.6;
	} else {
		return 1.15;
	}
}

static NSInteger resolveHapticStyle(NSString *name) {
	if ([name isEqualToString:@"soft"]) {
		// Soft only exists on iOS 13+, fall back to light on iOS 12
		if (@available(iOS 13.0, *))
			return UIImpactFeedbackStyleSoft;
		return UIImpactFeedbackStyleLight;
	} else if ([name isEqualToString:@"light"]) {
		return UIImpactFeedbackStyleLight;
	} else if ([name isEqualToString:@"medium"]) {
		return UIImpactFeedbackStyleMedium;
	} else if ([name isEqualToString:@"heavy"]) {
		return UIImpactFeedbackStyleHeavy;
	} else {
		return -1;
	}
}

void NFPFlickGestureSync(NSDictionary *prefs) {
	hapticFeedbackEnabled = [prefs[@"hapticFeedback"] boolValue];
	hapticStyle = resolveHapticStyle(prefs[@"hapticStrength"]);
	hapticCancelEnabled = [prefs[@"hapticCancelFeedback"] boolValue];
	flickBias = resolveFlickBias(prefs[@"flickRadius"]);
}

void NFPFlickGestureInit(void) {
	%init(FlickGesture);
}
