// The hidden hand: loaded into a test copy of Keel, it does what a file of commands says (click, type, menu, picture, list of what
// is there). README.md beside this file is the guide. Nothing of it reaches the owner's Mac: windows are transparent and never become
// active; the clipboard, sounds, notifications and Touch ID are stand-ins. It is no part of the app that people get.
#import <AppKit/AppKit.h>
#import <AudioToolbox/AudioToolbox.h>
#import <LocalAuthentication/LocalAuthentication.h>
#import <Security/Security.h>
#import <UserNotifications/UserNotifications.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <dlfcn.h>
#import <libproc.h>
#import <sys/resource.h>
#import <Metal/Metal.h>
#import <QuartzCore/QuartzCore.h>

static NSString *folder;
static NSMutableString *answer;
static NSMutableArray<NSString *> *todo;
static NSMenu *shownMenu;
static NSWindow *chosen, *lastKey;
static double resumeAt;
static BOOL working;
static int serial = 100;
static NSMutableSet<NSString *> *before;
static int touchID = 0;
static NSURL *fileToOpen;
static NSHashTable *hovered;
static NSPoint pointer;
static NSUInteger buttons;
static double gap;
static double now(void) { return NSProcessInfo.processInfo.systemUptime; }
static void say(NSString *f, ...) {
    va_list a;
    va_start(a, f);
    NSString *s = [[NSString alloc] initWithFormat:f arguments:a];
    va_end(a);
    @synchronized(folder) {
        [answer appendFormat:@"%@\n", s];
    }
}

// ---- a copy on a real IB Gateway (KEEL_HAND_REAL): no address and no account number leaves it, and nothing that sends is pressed
static BOOL isReal;
static NSString *place; // where the Gateway is, from the file of this copy
static NSRegularExpression *accountNumbers(void) {
    static NSRegularExpression *x;
    if (!x)
        x = [NSRegularExpression regularExpressionWithPattern:@"(?<![A-Za-z0-9])[A-Z]{1,3}[0-9]{5,10}(?![A-Za-z0-9])" options:0 error:nil];
    return x;
}
static NSString *clean(NSString *s) {
    if (!isReal || !s) return s;
    if (place.length)
        s = [s stringByReplacingOccurrencesOfString:place withString:@"(gateway)" options:NSCaseInsensitiveSearch range:NSMakeRange(0, s.length)];
    return [accountNumbers() stringByReplacingMatchesInString:s options:0 range:NSMakeRange(0, s.length) withTemplate:@"(account)"];
}
static BOOL isPrivate(NSString *s) { return s.length && ![clean(s) isEqualToString:s]; }
/// Whether a button or a menu item of this name sends, changes, cancels or exercises. Keel's own lock is what counts; this is one more.
static BOOL sends(NSString *title) {
    if (!isReal) return NO;
    for (NSString *x in @[
             @"confirm", @"cancel order", @"cancel all", @"exercise", @"lapse",
             // The same in Simplified Chinese: confirm, cancel the order, cancel all, exercise, lapse.
             @"\u786e\u8ba4", @"\u5728\u5b9e\u76d8\u786e\u8ba4", @"\u64a4\u5355", @"\u64a4\u9500\u8ba2\u5355",
             @"\u64a4\u9500\u5168\u90e8", @"\u5168\u90e8\u64a4\u5355", @"\u884c\u6743", @"\u4e0d\u884c\u6743"
         ])
        if ([title.lowercaseString hasPrefix:x]) return YES;
    // The armed Cancel All: "Cancel 2 Orders?".
    return [title rangeOfString:@"^(Cancel|\u64a4\u9500) ?[0-9]" options:NSRegularExpressionSearch].location != NSNotFound;
}
static BOOL refuses(NSString *title) {
    if (title) say(@"  REFUSED: \"%@\" is not pressed in a copy on a real IB Gateway", title);
    return title != nil;
}

// ---- windows
static NSArray<NSWindow *> *windows(void) {
    NSMutableArray *a = [NSMutableArray new];
    for (NSWindow *w in NSApp.orderedWindows)
        if (w.visible && w.contentView && w.frame.size.width > 40) [a addObject:w];
    for (NSWindow *w in NSApp.windows)
        if (w.visible && w.contentView && ![a containsObject:w] && w.frame.size.width > 40) [a addObject:w];
    return a;
}
static NSWindow *front(void) {
    if (chosen.visible) return chosen;
    if (lastKey.visible) return lastKey;
    NSWindow *big = nil;
    for (NSWindow *w in windows())
        if (!big || w.frame.size.width * w.frame.size.height > big.frame.size.width * big.frame.size.height) big = w;
    return big;
}
static void hide(NSWindow *w) {
    if (w.alphaValue != 0) w.alphaValue = 0;
    if (!w.ignoresMouseEvents) w.ignoresMouseEvents = YES;
}
static NSPoint toWindow(NSWindow *w, double x, double y) { return NSMakePoint(x, w.frame.size.height - y); }

#define SWAP(cls, sel, name, ret, ...)                                                                                           \
    static IMP old_##name;                                                                                                       \
    static ret new_##name(id self, SEL cmd, ##__VA_ARGS__)
static void put(Class c, SEL s, IMP n, IMP *o) {
    Method m = class_getInstanceMethod(c, s);
    if (!m) {
        fprintf(stderr, "hand: no %s\n", sel_getName(s));
        return;
    }
    if (!class_addMethod(c, s, n, method_getTypeEncoding(m))) {
        *o = method_setImplementation(m, n);
    } else {
        *o = method_getImplementation(m);
    }
}
static IMP o_order, o_policy, o_menu, o_play, o_auth, o_add, o_can, o_eval, o_general, o_modal, o_url, o_sheet, o_open, o_makekey, o_duration;
static void n_order(id s, SEL c, NSInteger place, NSInteger rel) {
    hide(s);
    ((void (*)(id, SEL, NSInteger, NSInteger))o_order)(s, c, place, rel);
    hide(s);
}
static void n_makekey(id s, SEL c) {
    lastKey = s;
    hide(s);
    ((void (*)(id, SEL))o_makekey)(s, c);
}
static BOOL n_policy(id s, SEL c, NSInteger p) {
    return ((BOOL (*)(id, SEL, NSInteger))o_policy)(s, c, NSApplicationActivationPolicyAccessory);
}
static BOOL n_yes(id s, SEL c) { return YES; }
static NSInteger n_regular(id s, SEL c) { return NSApplicationActivationPolicyRegular; }
static BOOL n_first(id s, SEL c, id e) { return YES; }
static void n_nothing(id s, SEL c) {}
static void n_nothing1(id s, SEL c, BOOL b) {}
static id n_key(id s, SEL c) { return front(); }
static BOOL n_iskey(id s, SEL c) { return s == front(); }
/// The window in front has the look of one; every other window answers as AppKit has it, so that a panel that speaks for its parent is heard.
static IMP o_look[5];
static BOOL n_look0(id s, SEL c) { return s == front() || (o_look[0] && ((BOOL (*)(id, SEL))o_look[0])(s, c)); }
static BOOL n_look1(id s, SEL c) { return s == front() || (o_look[1] && ((BOOL (*)(id, SEL))o_look[1])(s, c)); }
static BOOL n_look2(id s, SEL c) { return s == front() || (o_look[2] && ((BOOL (*)(id, SEL))o_look[2])(s, c)); }
static BOOL n_look3(id s, SEL c) { return s == front() || (o_look[3] && ((BOOL (*)(id, SEL))o_look[3])(s, c)); }
static BOOL n_look4(id s, SEL c) { return s == front() || (o_look[4] && ((BOOL (*)(id, SEL))o_look[4])(s, c)); }
static BOOL n_seen(id s, SEL c) { return [s isVisible]; }
static NSUInteger n_occlusion(id s, SEL c) { return [(NSWindow *)s isVisible] ? NSWindowOcclusionStateVisible : 0; }
static BOOL n_menu(NSMenu *s, SEL c, id item, NSPoint p, NSView *v) {
    shownMenu = s;
    say(@"a menu opened: %@", [[s.itemArray valueForKey:@"title"] componentsJoinedByString:@" | "]);
    return YES;
}
static void n_context(id s, SEL c, NSMenu *m, NSEvent *e, NSView *v) { n_menu(m, c, nil, NSZeroPoint, v); }
static BOOL n_play(NSSound *s, SEL c) {
    say(@"SOUND %@", s.name ?: @"(a copy)");
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 1200 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
        id d = s.delegate;
        if ([d respondsToSelector:@selector(sound:didFinishPlaying:)]) [d sound:s didFinishPlaying:YES];
    });
    return YES;
}
// The sounds of Keel (A63): its speaker says which one would begin, and no output unit of this process ever starts.
static OSStatus n_beginSound(id s, SEL c, NSString *cue) {
    say(@"SOUND %@", cue);
    return noErr;
}
static OSStatus n_endSound(id s, SEL c) { return noErr; }

// The picture in the Dock (A86): the hand says which look the app hands over; no icon of macOS is touched.
static void n_dockIcon(id s, SEL c, NSImage *icon) {
    NSBitmapImageRep *r = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:64 pixelsHigh:64 bitsPerSample:8 samplesPerPixel:4
        hasAlpha:YES isPlanar:NO colorSpaceName:NSDeviceRGBColorSpace bytesPerRow:0 bitsPerPixel:0];
    [NSGraphicsContext saveGraphicsState];
    NSGraphicsContext.currentContext = [NSGraphicsContext graphicsContextWithBitmapImageRep:r];
    [icon drawInRect:NSMakeRect(0, 0, 64, 64)];
    [NSGraphicsContext restoreGraphicsState];
    say(@"DOCK ICON %@", [r colorAtX:21 y:15].brightnessComponent > 0.5 ? @"light" : @"dark");
}
static OSStatus n_startUnit(AudioUnit unit) {
    say(@"SOUND past the stand-in: a fault of the hand");
    return noErr;
}
__attribute__((used, section("__DATA,__interpose"))) static struct {
    const void *stand_in, *original;
} noUnitStarts = {(const void *)n_startUnit, (const void *)AudioOutputUnitStart};
static void n_auth(id s, SEL c, NSUInteger o, void (^done)(BOOL, NSError *)) {
    say(@"asked for permission to notify: granted by the stand-in");
    done(YES, nil);
}
static NSSet<UNNotificationCategory *> *offered; // the buttons that the app registered, by category
static UNNotificationRequest *lastNotice;
static NSArray<UNNotificationAction *> *noticeButtons(void) {
    for (UNNotificationCategory *k in offered)
        if ([k.identifier isEqualToString:lastNotice.content.categoryIdentifier]) return k.actions;
    return @[];
}
static void n_offer(id s, SEL c, NSSet<UNNotificationCategory *> *k) { offered = k; }
static void n_add(id s, SEL c, UNNotificationRequest *r, void (^done)(NSError *)) {
    lastNotice = r;
    NSString *with = [[noticeButtons() valueForKey:@"title"] componentsJoinedByString:@"] ["];
    say(@"NOTIFICATION \"%@\" — \"%@\"%@", r.content.title, r.content.body, with.length ? [NSString stringWithFormat:@" [%@]", with] : @"");
    if (done) done(nil);
}
// What macOS hands to the app when somebody answers a notice: macOS lets nobody make one, so these two only look like it.
@interface HandNotice : NSObject
@property UNNotificationRequest *request;
@end
@implementation HandNotice
@end
@interface HandAnswer : NSObject
@property HandNotice *notification;
@property NSString *actionIdentifier;
@end
@implementation HandAnswer
@end
static void answerNotice(NSString *title) {
    if (!lastNotice) return say(@"no notice came yet");
    NSString *action = title.length ? nil : UNNotificationDefaultActionIdentifier;
    for (UNNotificationAction *b in noticeButtons())
        if ([b.title isEqualToString:title]) action = b.identifier;
    if (!action) return say(@"the last notice has no button \"%@\"", title);
    if (sends(title) && refuses(title)) return;
    HandAnswer *a = HandAnswer.new;
    a.notification = HandNotice.new;
    a.notification.request = lastNotice;
    a.actionIdentifier = action;
    UNUserNotificationCenter *center = UNUserNotificationCenter.currentNotificationCenter;
    [center.delegate userNotificationCenter:center didReceiveNotificationResponse:(id)a withCompletionHandler:^{}];
}
static BOOL n_can(id s, SEL c, NSInteger p, NSError **e) {
    if (touchID == 0 && e) *e = [NSError errorWithDomain:LAErrorDomain code:LAErrorBiometryNotAvailable userInfo:nil];
    return touchID != 0;
}
static void n_eval(id s, SEL c, NSInteger p, NSString *why, void (^done)(BOOL, NSError *)) {
    say(@"TOUCH ID asked: \"%@\" -> %@", why, touchID == 1 ? @"finger right" : @"cancelled");
    BOOL ok = touchID == 1;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 300 * NSEC_PER_MSEC), dispatch_get_global_queue(0, 0),
                   ^{ done(ok, ok ? nil : [NSError errorWithDomain:LAErrorDomain code:LAErrorUserCancel userInfo:nil]); });
}
static id n_general(id s, SEL c) {
    return [NSPasteboard pasteboardWithName:[@"keel-hand-" stringByAppendingString:folder.lastPathComponent]];
}
static NSInteger n_modal(id s, SEL c) {
    say(@"FILE PANEL %@ -> %@", NSStringFromClass([s class]), fileToOpen ?: @"cancelled");
    return fileToOpen ? NSModalResponseOK : NSModalResponseCancel;
}
static id n_url(id s, SEL c) { return fileToOpen; }
static void n_sheet(id s, SEL c, NSWindow *over, void (^done)(NSModalResponse)) {
    NSInteger answer = n_modal(s, c);
    dispatch_async(dispatch_get_main_queue(), ^{ done(answer); });
}
static BOOL n_open(id s, SEL c, NSURL *url) {
    say(@"OPENS %@", url.absoluteString);
    return YES;
}
static NSPoint n_pointer(id s, SEL c) { return pointer; }
static NSPoint n_pointerInWindow(id s, SEL c) { return [(NSWindow *)s convertPointFromScreen:pointer]; }
static NSUInteger n_buttons(id s, SEL c) { return buttons; }
static void n_duration(id s, SEL c, NSTimeInterval d) { ((void (*)(id, SEL, NSTimeInterval))o_duration)(s, c, 0); }
static NSTimeInterval n_noTime(id s, SEL c) { return 0; }

// ---- the Keychain: Keel does not use it (rule 21). Whoever asks gets nothing, and the answer names them.
static OSStatus rings(const char *what, void *caller) {
    Dl_info who = {0};
    dladdr(caller, &who);
    NSString *image = who.dli_fname ? @(who.dli_fname).lastPathComponent : @"somebody";
    say(@"KEYCHAIN %s was asked for by %@", what, image);
    fprintf(stderr, "hand: KEYCHAIN %s was asked for by %s\n", what, image.UTF8String);
    return errSecNotAvailable;
}
#define RINGS(what) rings(what, __builtin_return_address(0))
static OSStatus k_add(CFDictionaryRef q, CFTypeRef *r) { return RINGS("SecItemAdd"); }
static OSStatus k_get(CFDictionaryRef q, CFTypeRef *r) { return RINGS("SecItemCopyMatching"); }
static OSStatus k_set(CFDictionaryRef q, CFDictionaryRef n) { return RINGS("SecItemUpdate"); }
static OSStatus k_del(CFDictionaryRef q) { return RINGS("SecItemDelete"); }
#define INTERPOSE(n, o)                                                                                                          \
    __attribute__((used)) static struct {                                                                                        \
        const void *a;                                                                                                           \
        const void *b;                                                                                                           \
    } i_##o __attribute__((section("__DATA,__interpose"))) = {(const void *)&n, (const void *)&o};
INTERPOSE(k_add, SecItemAdd)
INTERPOSE(k_get, SecItemCopyMatching) INTERPOSE(k_set, SecItemUpdate) INTERPOSE(k_del, SecItemDelete)

    // ---- what is on the screen
    static NSString *str(id o, SEL s) {
    if (![o respondsToSelector:s]) return nil;
    @try {
        id v = ((id (*)(id, SEL))objc_msgSend)(o, s);
        if ([v isKindOfClass:NSString.class]) return v;
        if ([v isKindOfClass:NSAttributedString.class]) return [v string];
        if ([v isKindOfClass:NSNumber.class]) return [v stringValue];
    } @catch (NSException *e) {}
    return nil;
}
static NSString *one(NSString *s) { return [s stringByReplacingOccurrencesOfString:@"\n" withString:@" / "]; }
static BOOL overrides(id e) {
    if (![e isKindOfClass:NSView.class]) return NO;
    static IMP base;
    if (!base) base = class_getMethodImplementation(NSView.class, @selector(isAccessibilityEnabled));
    if (class_getMethodImplementation([e class], @selector(isAccessibilityEnabled)) != base) return YES;
    return NO;
}
typedef void (^Visit)(id e, NSString *role, NSString *name, NSString *value, NSRect r, BOOL enabled, int depth);
static void walk(id e, NSWindow *w, int depth, NSMutableSet *seen, Visit v) {
    if (depth > 40 || !e || [seen containsObject:[NSValue valueWithNonretainedObject:e]]) return;
    [seen addObject:[NSValue valueWithNonretainedObject:e]];
    NSString *role = str(e, @selector(accessibilityRole));
    NSString *name = str(e, @selector(accessibilityLabel));
    NSString *title = str(e, @selector(accessibilityTitle));
    NSString *value = str(e, @selector(accessibilityValue));
    if (!name.length) name = title;
    NSRect r = NSZeroRect;
    if ([e respondsToSelector:@selector(accessibilityFrame)]) {
        r = [e accessibilityFrame];
        r.origin.x -= w.frame.origin.x;
        r.origin.y = NSMaxY(w.frame) - NSMaxY(r);
    }
    BOOL on = YES;
    if ([e isKindOfClass:NSControl.class])
        on = [(NSControl *)e isEnabled];
    else if ([e isKindOfClass:NSAccessibilityElement.class] || overrides(e))
        on = [e isAccessibilityEnabled];
    BOOL ignored = [e respondsToSelector:@selector(isAccessibilityElement)] ? ![e isAccessibilityElement] : NO;
    if (!ignored)
        v(e, [role stringByReplacingOccurrencesOfString:@"AX" withString:@""] ?: @"?", name ?: @"", value ?: @"", r, on, depth);
    NSArray *kids = [e respondsToSelector:@selector(accessibilityChildren)] ? [e accessibilityChildren] : nil;
    for (id k in kids) walk(k, w, depth + 1, seen, v);
}
static void elements(NSWindow *w, Visit v) { walk(w, w, 0, [NSMutableSet new], v); }
static NSString *describe(NSString *role, NSString *name, NSString *value, NSRect r, BOOL on) {
    NSMutableString *s = [NSMutableString stringWithFormat:@"%@ \"%@\"", role, one(name)];
    if (value.length && ![value isEqualToString:name]) [s appendFormat:@" = \"%@\"", one(value)];
    [s appendFormat:@"  @%.0f,%.0f %.0fx%.0f", r.origin.x, r.origin.y, r.size.width, r.size.height];
    if (!on) [s appendString:@" (disabled)"];
    return s;
}
static NSString *plain(NSString *s) {
    NSMutableString *o = [NSMutableString new];
    BOOL digit = NO;
    for (NSUInteger i = 0; i < s.length; i++) {
        unichar c = [s characterAtIndex:i];
        if ((c >= '0' && c <= '9') || c == '.' || c == ',' || c == '+' || c == 0x2212 || c == '-') {
            if (!digit) [o appendString:@"#"];
            digit = YES;
        } else {
            [o appendFormat:@"%C", c];
            digit = NO;
        }
    }
    return o;
}
static NSMutableSet *snapshot(void) {
    NSMutableSet *s = [NSMutableSet new];
    for (NSWindow *w in windows()) {
        NSString *t = [NSString stringWithFormat:@"[%@] ", NSStringFromClass(w.class)];
        elements(w, ^(id e, NSString *role, NSString *name, NSString *value, NSRect r, BOOL on, int d) {
            if ([role isEqualToString:@"Group"] && !name.length && !value.length) return;
            [s addObject:[t stringByAppendingString:[NSString stringWithFormat:@"%@ \"%@\" = \"%@\"%@", role, plain(one(name)),
                                                                               plain(one(value)), on ? @"" : @" (disabled)"]]];
        });
    }
    return s;
}

// ---- hands
/// The button at a point, or anywhere in the window, that a real copy does not press.
static NSString *forbidden(NSWindow *w, const NSPoint *p) {
    if (!isReal || !w) return nil;
    __block NSString *found = nil;
    elements(w, ^(id e, NSString *role, NSString *name, NSString *value, NSRect r, BOOL on, int d) {
        if (found || !on || [role isEqualToString:@"StaticText"]) return;
        if (p && !NSPointInRect(NSMakePoint(p->x, w.frame.size.height - p->y), r)) return;
        if (sends(name)) found = name;
        else if (sends(value)) found = value;
    });
    return found;
}
static void mouse(NSWindow *w, NSPoint p, NSEventType t, int clicks, NSUInteger flags) {
    static BOOL isRefused; // and so is the release that follows
    if (t == NSEventTypeLeftMouseDown) isRefused = refuses(forbidden(w, &p));
    if (isRefused && (t == NSEventTypeLeftMouseDown || t == NSEventTypeLeftMouseUp || t == NSEventTypeLeftMouseDragged)) return;
    NSEvent *e = [NSEvent mouseEventWithType:t
                                    location:p
                               modifierFlags:flags
                                   timestamp:now()
                                windowNumber:w.windowNumber
                                     context:nil
                                 eventNumber:serial++
                                  clickCount:clicks
                                    pressure:(t == NSEventTypeLeftMouseDown || t == NSEventTypeLeftMouseDragged) ? 1 : 0];
    pointer = [w convertPointToScreen:p];
    buttons = t == NSEventTypeLeftMouseDown || t == NSEventTypeLeftMouseDragged ? 1 : t == NSEventTypeRightMouseDown ? 2 : 0;
    [NSApp postEvent:e atStart:NO];
}
static NSView *under(NSWindow *w, NSPoint p) {
    NSView *root = w.contentView.superview ?: w.contentView;
    return [root hitTest:root.superview ? [root.superview convertPoint:p fromView:nil] : p];
}
static void hover(NSWindow *w, NSPoint p) {
    NSMutableArray *stack = [NSMutableArray arrayWithObject:w.contentView.superview ?: w.contentView];
    NSMutableArray *found = [NSMutableArray new];
    while (stack.count) {
        NSView *v = stack.lastObject;
        [stack removeLastObject];
        if (v.hidden) continue;
        NSPoint at = [v convertPoint:p fromView:nil];
        if (NSPointInRect(at, v.bounds)) [v updateTrackingAreas];
        for (NSTrackingArea *a in v.trackingAreas) {
            NSRect r = NSIntersectionRect((a.options & NSTrackingInVisibleRect) ? v.bounds : a.rect, v.visibleRect);
            if (a.owner && NSPointInRect(at, r)) [found addObject:a];
        }
        [stack addObjectsFromArray:v.subviews];
    }
    for (NSTrackingArea *a in hovered.allObjects)
        if (![found containsObject:a]) {
            [hovered removeObject:a];
            if (a.owner && (a.options & NSTrackingMouseEnteredAndExited) && [a.owner respondsToSelector:@selector(mouseExited:)])
                [(id)a.owner mouseExited:[NSEvent enterExitEventWithType:NSEventTypeMouseExited
                                                                location:p
                                                           modifierFlags:0
                                                               timestamp:now()
                                                            windowNumber:w.windowNumber
                                                                 context:nil
                                                             eventNumber:serial++
                                                          trackingNumber:0
                                                                userData:NULL]];
        }
    for (NSTrackingArea *a in found) {
        if (![hovered containsObject:a]) {
            [hovered addObject:a];
            if ((a.options & NSTrackingMouseEnteredAndExited) && [a.owner respondsToSelector:@selector(mouseEntered:)])
                [(id)a.owner mouseEntered:[NSEvent enterExitEventWithType:NSEventTypeMouseEntered
                                                                 location:p
                                                            modifierFlags:0
                                                                timestamp:now()
                                                             windowNumber:w.windowNumber
                                                                  context:nil
                                                              eventNumber:serial++
                                                           trackingNumber:0
                                                                 userData:NULL]];
        }
        if ((a.options & NSTrackingMouseMoved) && [a.owner respondsToSelector:@selector(mouseMoved:)])
            [(id)a.owner mouseMoved:[NSEvent mouseEventWithType:NSEventTypeMouseMoved
                                                       location:p
                                                  modifierFlags:0
                                                      timestamp:now()
                                                   windowNumber:w.windowNumber
                                                        context:nil
                                                    eventNumber:serial++
                                                     clickCount:0
                                                       pressure:0]];
    }
}
// ---- what the app costs
// Seconds of processor time and millions of instructions. The time depends on what else the Mac does and on which of its processors
// the app runs; the instructions hardly do.
typedef struct { double seconds, instructions; } Cost;
static Cost cost(void) {
    struct rusage u;
    getrusage(RUSAGE_SELF, &u);
    struct rusage_info_v4 more = {0};
    proc_pid_rusage(getpid(), RUSAGE_INFO_V4, (rusage_info_t *)&more);
    return (Cost){u.ru_utime.tv_sec + u.ru_stime.tv_sec + (u.ru_utime.tv_usec + u.ru_stime.tv_usec) / 1e6, more.ri_instructions / 1e6};
}
// Sixty moves a second, only to those who are under the pointer at the start: looking for them each time would cost more than the app.
static void sweep(NSWindow *w, NSPoint a, NSPoint b, double seconds) {
    hover(w, a);
    NSArray<NSTrackingArea *> *who = hovered.allObjects;
    int steps = MAX(1, (int)(seconds * 60));
    __block int i = 0;
    __block Cost first = {0};
    NSTimer *t = [NSTimer timerWithTimeInterval:1.0 / 60 repeats:YES block:^(NSTimer *timer) {
        double part = fmod(i * 4.0 / steps, 2), at = part > 1 ? 2 - part : part;
        if (i == 0) first = cost();
        NSPoint p = NSMakePoint(a.x + (b.x - a.x) * at, a.y + (b.y - a.y) * at);
        pointer = [w convertPointToScreen:p];
        NSEvent *e = [NSEvent mouseEventWithType:NSEventTypeMouseMoved
                                        location:p
                                   modifierFlags:0
                                       timestamp:now()
                                    windowNumber:w.windowNumber
                                         context:nil
                                     eventNumber:serial++
                                      clickCount:0
                                        pressure:0];
        for (NSTrackingArea *z in who)
            if ((z.options & NSTrackingMouseMoved) && [z.owner respondsToSelector:@selector(mouseMoved:)]) [(id)z.owner mouseMoved:e];
        if (i++ < steps) return;
        [timer invalidate];
        // What the app draws after the event counts too, and so does what it does by itself in that time.
        Cost last = cost();
        say(@"  %d moves, each %.2f ms of processor time, %.1f million instructions", steps, (last.seconds - first.seconds) / steps * 1000,
            (last.instructions - first.instructions) / steps);
    }];
    [NSRunLoop.mainRunLoop addTimer:t forMode:NSRunLoopCommonModes];
}
// A person holds the button for a moment. The app gets its turn between press and release: what is rebuilt under the pointer loses the
// click here as it does in life.
static void click(NSWindow *w, NSPoint p, int times, BOOL right, NSUInteger flags) {
    NSView *v = under(w, p);
    say(@"  hits %@", v ? NSStringFromClass(v.class) : @"nothing");
    hover(w, p);
    NSMutableArray *more = [NSMutableArray new];
    for (int i = 1; i <= times; i++)
        for (NSNumber *t in right ? @[ @(NSEventTypeRightMouseDown), @(NSEventTypeRightMouseUp) ]
                                  : @[ @(NSEventTypeLeftMouseDown), @(NSEventTypeLeftMouseUp) ])
            [more addObject:[NSString stringWithFormat:@"-button %f %f %@ %d %lu", p.x, w.frame.size.height - p.y, t, i,
                                                       (unsigned long)flags]];
    [todo insertObjects:more atIndexes:[NSIndexSet indexSetWithIndexesInRange:NSMakeRange(0, more.count)]];
}
static NSUInteger flagsOf(NSString *s, NSString **rest) {
    NSUInteger f = 0;
    NSMutableArray *a = [[s componentsSeparatedByString:@"+"] mutableCopy];
    if ([s hasSuffix:@"++"]) {
        a = [[[s substringToIndex:s.length - 2] componentsSeparatedByString:@"+"] mutableCopy];
        [a addObject:@"+"];
    }
    while (a.count > 1) {
        NSString *m = a[0];
        if ([m isEqualToString:@"cmd"])
            f |= NSEventModifierFlagCommand;
        else if ([m isEqualToString:@"shift"])
            f |= NSEventModifierFlagShift;
        else if ([m isEqualToString:@"alt"])
            f |= NSEventModifierFlagOption;
        else if ([m isEqualToString:@"ctrl"])
            f |= NSEventModifierFlagControl;
        else
            break;
        [a removeObjectAtIndex:0];
    }
    *rest = [a componentsJoinedByString:@"+"];
    return f;
}
static NSMenuItem *item(NSMenu *m, NSArray *path, NSUInteger i) {
    [m update];
    for (NSMenuItem *it in m.itemArray) {
        NSString *a = [path[i] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
        if ([it.title isEqualToString:a] || [it.title hasPrefix:a]) {
            if (i + 1 == path.count) return it;
            return it.submenu ? item(it.submenu, path, i + 1) : nil;
        }
    }
    return nil;
}
/// A press that lasts `hold` seconds while the main thread stands still for `block` seconds, from a twentieth of a second after the press on:
/// the end of the press waits in the queue of events until Keel moves again, as it does for a person whose Keel hangs.
static void stall(NSWindow *w, NSPoint p, double hold, double block, NSUInteger flags) {
    if (refuses(forbidden(w, &p))) return;
    say(@"  presses %@", NSStringFromClass(under(w, p).class));
    hover(w, p);
    mouse(w, p, NSEventTypeLeftMouseDown, 1, flags);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.05 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ usleep((useconds_t)(block * 1e6)); });
    NSInteger number = w.windowNumber;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(hold * NSEC_PER_SEC)), dispatch_get_global_queue(QOS_CLASS_USER_INTERACTIVE, 0), ^{
        NSEvent *e = [NSEvent mouseEventWithType:NSEventTypeLeftMouseUp location:p modifierFlags:flags timestamp:NSProcessInfo.processInfo.systemUptime
                                    windowNumber:number context:nil eventNumber:0 clickCount:1 pressure:0];
        buttons = 0;
        [NSApp postEvent:e atStart:NO];
    });
}
static void press(NSMenuItem *it) {
    if (!it) {
        say(@"  no such item");
        return;
    }
    if (!it.enabled) {
        say(@"  \"%@\" is dimmed", it.title);
        return;
    }
    if (sends(it.title) && refuses(it.title)) return;
    id t = it.target ?: [NSApp targetForAction:it.action to:nil from:it];
    say(@"  \"%@\" -> %@ %@", it.title, NSStringFromSelector(it.action) ?: @"no action",
        t ? NSStringFromClass([t class]) : @"NOBODY");
    if (it.action) [NSApp sendAction:it.action to:it.target from:it];
}
static NSMenuItem *byKey(NSMenu *m, NSString *k, NSUInteger f) {
    [m update];
    for (NSMenuItem *it in m.itemArray) {
        if (it.submenu) {
            NSMenuItem *x = byKey(it.submenu, k, f);
            if (x) return x;
            continue;
        }
        if (!it.keyEquivalent.length) continue;
        NSUInteger g = it.keyEquivalentModifierMask & (NSEventModifierFlagCommand | NSEventModifierFlagControl |
                                                       NSEventModifierFlagOption | NSEventModifierFlagShift);
        NSString *q = it.keyEquivalent;
        if (![q isEqualToString:q.lowercaseString]) {
            g |= NSEventModifierFlagShift;
            q = q.lowercaseString;
        }
        NSDictionary *n = @{
            @"left" : @"\uF702",
            @"right" : @"\uF703",
            @"up" : @"\uF700",
            @"down" : @"\uF701",
            @"return" : @"\r",
            @"delete" : @"\x08",
            @"esc" : @"\e",
            @"space" : @" "
        };
        if ([q isEqualToString:n[k] ?: k.lowercaseString] && g == f) return it;
    }
    return nil;
}
static void key(NSString *spec) {
    NSString *k;
    NSUInteger f = flagsOf(spec, &k);
    NSDictionary *names = @{
        @"esc" : @[ @"\e", @53 ],
        @"return" : @[ @"\r", @36 ],
        @"enter" : @[ @"\3", @76 ],
        @"space" : @[ @" ", @49 ],
        @"tab" : @[ @"\t", @48 ],
        @"delete" : @[ @"\x7f", @51 ],
        @"up" : @[ @"\uF700", @126 ],
        @"down" : @[ @"\uF701", @125 ],
        @"left" : @[ @"\uF702", @123 ],
        @"right" : @[ @"\uF703", @124 ],
        @"home" : @[ @"\uF729", @115 ],
        @"end" : @[ @"\uF72B", @119 ],
        @"pageup" : @[ @"\uF72C", @116 ],
        @"pagedown" : @[ @"\uF72D", @121 ]
    };
    NSArray *n = names[k];
    if (!n && k.length != 1) {  // a wrong name would arrive as a letter of its own, on the lock screen as a character of the PIN
        say(@"  no key has the name %@: %@, or one character", k, [[names.allKeys sortedArrayUsingSelector:@selector(compare:)] componentsJoinedByString:@" "]);
        return;
    }
    NSString *c = n ? n[0] : k;
    NSString *shown = c;
    int code = n ? [n[1] intValue] : 0;
    if (!n) {
        NSString *row = @"asdfhgzxcv\u00a7bqweryt123465=97-80]ou[ip\rlj'k;\\,/nm.\t `";
        NSRange r = [row rangeOfString:k.lowercaseString];
        if (r.location != NSNotFound) code = (int)r.location;
    }
    if ([k isEqualToString:@"tab"] && (f & NSEventModifierFlagShift))
        shown = c = @"\x19";
    else if (!n && (f & NSEventModifierFlagShift))
        shown = c = k.uppercaseString;
    if (n && code >= 115) f |= NSEventModifierFlagFunction | (code >= 123 ? NSEventModifierFlagNumericPad : 0);
    NSWindow *w = front();
    // They press the button that waits for them.
    if (([c isEqualToString:@"\r"] || [c isEqualToString:@"\3"] || [c isEqualToString:@" "]) && refuses(forbidden(w, NULL))) return;
    NSEvent * (^make)(NSEventType) = ^(NSEventType t) {
        return [NSEvent keyEventWithType:t
                                location:NSZeroPoint
                           modifierFlags:f
                               timestamp:now()
                            windowNumber:w.windowNumber
                                 context:nil
                              characters:shown
             charactersIgnoringModifiers:c
                               isARepeat:NO
                                 keyCode:code];
    };
    NSEvent *e = make(NSEventTypeKeyDown);
    BOOL done = NO;
    if (f & (NSEventModifierFlagCommand | NSEventModifierFlagControl)) {
        done = [w performKeyEquivalent:e];
        if (done)
            say(@"  taken by a view of the window");
        else {
            NSMenuItem *it = byKey(NSApp.mainMenu, k, f);
            if (it) {
                done = YES;
                say(@"  the menu bar:");
                press(it);
            } else
                say(@"  no item of the menu bar has it");
        }
    }
    if (!done) {
        [w sendEvent:e];
        [w sendEvent:make(NSEventTypeKeyUp)];
    }
}
static void dump(NSMenu *m, int d) {
    [m update];
    for (NSMenuItem *it in m.itemArray) {
        if (it.separatorItem) continue;
        NSMutableString *k = [NSMutableString new];
        if (it.keyEquivalent.length) {
            NSUInteger f = it.keyEquivalentModifierMask;
            if (f & NSEventModifierFlagControl) [k appendString:@"ctrl+"];
            if (f & NSEventModifierFlagOption) [k appendString:@"alt+"];
            if (f & NSEventModifierFlagShift) [k appendString:@"shift+"];
            if (f & NSEventModifierFlagCommand) [k appendString:@"cmd+"];
            [k appendString:it.keyEquivalent];
        }
        id t = it.target ?: (it.action ? [NSApp targetForAction:it.action to:nil from:it] : nil);
        say(@"%*s%@%@%@%@%@", d * 3, "", it.title, k.length ? [@"  " stringByAppendingString:k] : @"",
            it.state == NSControlStateValueOn ? @"  (checked)" : @"",
            it.submenu   ? @""
            : it.enabled ? @""
                         : @"  (dimmed)",
            !it.submenu && it.enabled && !t ? @"  NO EFFECT" : @"");
        if (it.submenu) dump(it.submenu, d + 1);
    }
}
static NSBitmapImageRep *drawn(NSWindow *w) {
    NSView *v = w.contentView.superview ?: w.contentView;
    NSBitmapImageRep *r = [v bitmapImageRepForCachingDisplayInRect:v.bounds];
    [v cacheDisplayInRect:v.bounds toBitmapImageRep:r];
    return r;
}
static NSBitmapImageRep *scaled(NSBitmapImageRep *r, NSRect from, NSInteger wide, NSInteger high) {
    NSBitmapImageRep *o = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL
                                                                  pixelsWide:wide
                                                                  pixelsHigh:high
                                                               bitsPerSample:8
                                                             samplesPerPixel:4
                                                                    hasAlpha:YES
                                                                    isPlanar:NO
                                                              colorSpaceName:NSDeviceRGBColorSpace
                                                                 bytesPerRow:0
                                                                bitsPerPixel:0];
    [NSGraphicsContext saveGraphicsState];
    NSGraphicsContext *g = [NSGraphicsContext graphicsContextWithBitmapImageRep:o];
    g.imageInterpolation = NSImageInterpolationHigh;
    NSGraphicsContext.currentContext = g;
    [r drawInRect:NSMakeRect(0, 0, wide, high)
              fromRect:from
             operation:NSCompositingOperationCopy
              fraction:1
        respectFlipped:NO
                 hints:nil];
    [NSGraphicsContext restoreGraphicsState];
    return o;
}
static NSString *save(NSBitmapImageRep *r, NSString *name) {
    NSString *p = [folder stringByAppendingPathComponent:[name stringByAppendingString:@".png"]];
    [[r representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:p atomically:YES];
    return p;
}
/// Pictures cannot be cleaned: there is none while an address or an account number stands in a window.
static BOOL showsPrivate(void) {
    if (!isReal) return NO;
    __block BOOL found = NO;
    for (NSWindow *w in windows()) {
        found = found || isPrivate(w.title) || isPrivate(w.subtitle);
        elements(w, ^(id e, NSString *role, NSString *name, NSString *value, NSRect r, BOOL on, int d) {
            found = found || isPrivate(name) || isPrivate(value) || isPrivate(str(e, @selector(accessibilityHelp)));
        });
    }
    if (found) say(@"  NO PICTURE: the address or an account number can be read in a window");
    return found;
}
/// Glass and system controls draw themselves anew when AppKit tells them that their window came to the front; here nobody else does.
static void keyStateChanged(NSView *v) {
    SEL told = NSSelectorFromString(@"_windowChangedKeyState");
    if ([v respondsToSelector:told]) ((void (*)(id, SEL))objc_msgSend)(v, told);
    for (NSView *x in v.subviews) keyStateChanged(x);
}
/// The content of a window as the screen would show it, glass included: Core Animation draws its layers once more, into a picture of ours.
/// `cacheDisplay` (drawn) asks the views to draw themselves, and glass is not drawn by any view: it leaves black fields.
static NSBitmapImageRep *photographed(NSView *v, CGFloat scale) {
    NSWindow *w = v.window;
    CALayer *layer = v.layer, *above = layer.superlayer;
    id<MTLDevice> device = MTLCreateSystemDefaultDevice();
    id<MTLCommandQueue> queue = [device newCommandQueue];
    if (!layer || !above || !queue) return nil;
    keyStateChanged(v.superview ?: v);
    [w layoutIfNeeded];
    [w displayIfNeeded];
    [CATransaction flush];
    NSUInteger wide = MAX(1, lround(v.bounds.size.width * scale)), high = MAX(1, lround(v.bounds.size.height * scale));
    MTLTextureDescriptor *d = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm
                                                                                 width:wide
                                                                                height:high
                                                                             mipmapped:NO];
    d.usage = MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead | MTLTextureUsageShaderWrite;
    d.storageMode = MTLStorageModeShared;
    id<MTLTexture> t = [device newTextureWithDescriptor:d];
    CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CARenderer *r = [CARenderer rendererWithMTLTexture:t
                                               options:@{kCARendererMetalCommandQueue : queue, kCARendererColorSpace : (__bridge id)space}];
    NSUInteger place = [above.sublayers indexOfObject:layer];
    CGPoint anchor = layer.anchorPoint, position = layer.position;
    CATransform3D transform = layer.transform;
    [CATransaction begin];
    CATransaction.disableActions = YES;
    r.layer = layer;
    r.bounds = CGRectMake(0, 0, wide, high);
    layer.anchorPoint = layer.position = CGPointZero;
    layer.transform = CATransform3DMakeScale(scale, scale, 1);
    [CATransaction commit];
    [CATransaction flush];
    [r beginFrameAtTime:CACurrentMediaTime() timeStamp:NULL];
    [r addUpdateRect:r.bounds];
    [r render];
    [r endFrame];
    id<MTLCommandBuffer> last = [queue commandBuffer];
    [last commit];
    [last waitUntilCompleted];
    r.layer = nil;
    [CATransaction begin];
    CATransaction.disableActions = YES;
    layer.anchorPoint = anchor;
    layer.position = position;
    layer.transform = transform;
    [above insertSublayer:layer atIndex:(unsigned)MIN(place, above.sublayers.count)];
    [CATransaction commit];
    NSMutableData *bytes = [NSMutableData dataWithLength:wide * high * 4];
    [t getBytes:bytes.mutableBytes bytesPerRow:wide * 4 fromRegion:MTLRegionMake2D(0, 0, wide, high) mipmapLevel:0];
    CGContextRef c = CGBitmapContextCreate(bytes.mutableBytes, wide, high, 8, wide * 4, space,
                                           kCGBitmapByteOrder32Little | (CGBitmapInfo)kCGImageAlphaPremultipliedFirst);
    CGImageRef flat = CGBitmapContextCreateImage(c);
    CGContextRef o = CGBitmapContextCreate(NULL, wide, high, 8, wide * 4, space,
                                           kCGBitmapByteOrder32Little | (CGBitmapInfo)kCGImageAlphaPremultipliedFirst);
    CGContextTranslateCTM(o, 0, high);   // what Core Animation draws first stands at the top of the texture and at the foot of a window
    CGContextScaleCTM(o, 1, -1);
    CGContextDrawImage(o, CGRectMake(0, 0, wide, high), flat);
    CGImageRef right = CGBitmapContextCreateImage(o);
    NSBitmapImageRep *picture = [[NSBitmapImageRep alloc] initWithCGImage:right];
    CGImageRelease(flat);
    CGImageRelease(right);
    CGContextRelease(c);
    CGContextRelease(o);
    CGColorSpaceRelease(space);
    return picture;
}
/// The three buttons of the system stand in the title bar, which lies beside the content in the frame of the window: no picture of the content
/// has them. This one draws the layers of the title bar in the same way and lays them over the content, where the title bar really is.
static NSBitmapImageRep *withTitlebar(NSBitmapImageRep *content, NSWindow *w, CGFloat scale) {
    NSView *bar = [w standardWindowButton:NSWindowCloseButton];
    while (bar && bar.superview != w.contentView.superview) bar = bar.superview;
    NSBitmapImageRep *p = bar ? photographed(bar, scale) : nil;
    if (!p) return content;
    NSRect at = [bar convertRect:bar.bounds toView:nil];
    CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef o = CGBitmapContextCreate(NULL, content.pixelsWide, content.pixelsHigh, 8, content.pixelsWide * 4, space,
                                           kCGBitmapByteOrder32Little | (CGBitmapInfo)kCGImageAlphaPremultipliedFirst);
    CGContextDrawImage(o, CGRectMake(0, 0, content.pixelsWide, content.pixelsHigh), content.CGImage);
    CGContextDrawImage(o, CGRectMake(at.origin.x * scale, at.origin.y * scale, at.size.width * scale, at.size.height * scale), p.CGImage);
    CGImageRef both = CGBitmapContextCreateImage(o);
    NSBitmapImageRep *picture = [[NSBitmapImageRep alloc] initWithCGImage:both];
    CGImageRelease(both);
    CGContextRelease(o);
    CGColorSpaceRelease(space);
    return picture;
}
static void camera(NSString *name, BOOL frame) {
    if (showsPrivate()) return;
    int n = 0;
    for (NSWindow *w in windows()) {
        NSBitmapImageRep *r = photographed(w.contentView, 2);
        if (r && frame) r = withTitlebar(r, w, 2);
        NSString *p = r ? save(r, [NSString stringWithFormat:@"%@%@", name, n ? [NSString stringWithFormat:@"-%d", n + 1] : @""]) : nil;
        say(@"  photograph %@ (two pixels are one point; %@)", p ?: @"NONE: no layer", NSStringFromClass(w.class));
        n++;
    }
}
/// What AppKit itself says of the three buttons in the frame of each window, in points from the upper left corner of the window.
static void lights(void) {
    NSString *names[] = {@"close", @"minimize", @"zoom"};
    for (NSWindow *w in windows()) {
        say(@"  %@ \"%@\" %g x %g", NSStringFromClass(w.class), w.title, w.frame.size.width, w.frame.size.height);
        for (int i = 0; i < 3; i++) {
            NSButton *b = [w standardWindowButton:(NSWindowButton)i];
            if (!b) {
                say(@"    %@: none", names[i]);
                continue;
            }
            CGFloat a = 1;
            for (NSView *v = b; v; v = v.superview) a *= v.alphaValue;
            NSRect f = [b convertRect:b.bounds toView:nil];
            say(@"    %@: %gx%g at %g,%g, hidden %d (or an ancestor %d), alpha %g, enabled %d, in %@", names[i], f.size.width, f.size.height, f.origin.x,
                w.frame.size.height - NSMaxY(f), b.hidden, b.hiddenOrHasHiddenAncestor, a, b.enabled, NSStringFromClass(b.superview.class));
        }
    }
}
static void shot(NSString *name) {
    if (showsPrivate()) return;
    int n = 0;
    for (NSWindow *w in windows()) {
        NSBitmapImageRep *r = drawn(w);
        NSRect all = NSMakeRect(0, 0, r.size.width, r.size.height);
        NSString *p = save(scaled(r, all, (NSInteger)w.frame.size.width, (NSInteger)w.frame.size.height),
                           [NSString stringWithFormat:@"%@%@", name, n ? [NSString stringWithFormat:@"-%d", n + 1] : @""]);
        say(@"  picture %@ (one pixel is one point; %@)", p, NSStringFromClass(w.class));
        n++;
    }
}
/// The windows of the app from front to back as the window server has them, minimized ones after them (A167).
static void stackOfWindows(void) {
    NSMutableArray<NSWindow *> *left = [NSMutableArray array], *all = [NSMutableArray array];
    for (NSWindow *w in NSApp.windows)
        if (w.contentView && w.frame.size.width > 40 && (w.visible || w.miniaturized)) [left addObject:w];
    for (NSNumber *n in [NSWindow windowNumbersWithOptions:NSWindowNumberListAllSpaces])
        for (NSWindow *w in left)
            if (w.windowNumber == n.integerValue && ![all containsObject:w]) [all addObject:w];
    for (NSWindow *w in left)
        if (![all containsObject:w]) [all addObject:w];
    for (NSWindow *w in all)
        say(@"  %@ \"%@\"%@ in the Dock: \"%@\", %@; content %@", NSStringFromClass(w.class), w.title, w.miniaturized ? @" MINIMIZED" : @"",
            w.miniwindowTitle, w.miniwindowImage ? @"a picture of its own" : @"the window itself", w.contentView.hidden ? @"HIDDEN" : @"shown");
}
static void run(NSString *line) {
    NSRange sp = [line rangeOfString:@" "];
    NSString *c = sp.location == NSNotFound ? line : [line substringToIndex:sp.location];
    NSString *r = sp.location == NSNotFound ? @""
                                            : [[line substringFromIndex:sp.location + 1]
                                                  stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
    NSArray<NSString *> *a = [r componentsSeparatedByString:@" "];
    double (^n)(NSUInteger) = ^double(NSUInteger i) { return i < a.count ? a[i].doubleValue : 0; };
    NSWindow *w = front();
    double pause = 0.35;
    if (![line hasPrefix:@"-"] && gap == 0) say(@"> %@", line);
    if ([c isEqualToString:@"wait"])
        pause = n(0);
    else if ([c isEqualToString:@"windows"]) {
        for (NSWindow *x in windows())
            say(@"  %@ \"%@\" %.0f x %.0f%@%@", NSStringFromClass(x.class), x.title, x.frame.size.width, x.frame.size.height,
                x == w ? @"  <- commands go here" : @"", x.sheetParent ? @" (sheet)" : @"");
    } else if ([c isEqualToString:@"stack"])
        stackOfWindows();
    else if ([c isEqualToString:@"minimize"]) {
        [w miniaturize:nil];
        pause = 1.5;
    } else if ([c isEqualToString:@"unminimize"]) {
        for (NSWindow *x in NSApp.windows)
            if (x.miniaturized) { hide(x); [x deminiaturize:nil]; }
        pause = 1.5;
    } else if ([c isEqualToString:@"front"]) {
        NSArray *all = windows();
        NSUInteger i = r.integerValue;
        chosen = i && i <= all.count ? all[i - 1] : nil;
        say(@"  %@", NSStringFromClass(front().class));
    } else if ([c isEqualToString:@"ax"] || [c isEqualToString:@"find"]) {
        __block int k = 0;
        elements(w, ^(id e, NSString *role, NSString *name, NSString *value, NSRect q, BOOL on, int d) {
            if ([role isEqualToString:@"Group"] && !name.length && !value.length) return;
            if (r.length && [name rangeOfString:r options:NSCaseInsensitiveSearch].location == NSNotFound &&
                [value rangeOfString:r options:NSCaseInsensitiveSearch].location == NSNotFound && ![role isEqualToString:r])
                return;
            k++;
            say(@"  %@", describe(role, name, value, q, on));
        });
        if (!k) say(@"  nothing");
    } else if ([c isEqualToString:@"tree"]) {
        __block void (^go)(NSView *, int);
        void (^__block __weak weak)(NSView *, int);
        go = ^(NSView *v, int d) {
            NSRect q = [v convertRect:v.bounds toView:nil];
            NSString *l = [v accessibilityLabel];
            say(@"%*s%@%@ @%.0f,%.0f %.0fx%.0f  element %d, children %lu", d * 2, "", NSStringFromClass(v.class),
                l.length ? [NSString stringWithFormat:@" \"%@\"", l] : @"", q.origin.x, w.frame.size.height - NSMaxY(q),
                q.size.width, q.size.height, v.isAccessibilityElement, (unsigned long)[v accessibilityChildren].count);
            for (NSView *s in v.subviews)
                if (!s.hidden) weak(s, d + 1);
        };
        weak = go;
        NSView *root = under(w, toWindow(w, n(0), n(1)));
        for (int i = 0; i < (int)n(2) && root.superview; i++) root = root.superview;
        if (root) go(root, 0);
    } else if ([c isEqualToString:@"mark"])
        before = snapshot();
    else if ([c isEqualToString:@"changes"]) {
        NSMutableSet *s = snapshot();
        NSMutableSet *plus = [s mutableCopy], *minus = [before ?: [NSSet new] mutableCopy];
        [plus minusSet:before ?: [NSSet new]];
        [minus minusSet:s];
        for (NSString *x in [plus.allObjects sortedArrayUsingSelector:@selector(compare:)]) say(@"  + %@", x);
        for (NSString *x in [minus.allObjects sortedArrayUsingSelector:@selector(compare:)]) say(@"  - %@", x);
        if (!plus.count && !minus.count) say(@"  NOTHING CHANGED");
        before = s;
    } else if ([c isEqualToString:@"tap"] || [c isEqualToString:@"righttap"] || [c isEqualToString:@"dbltap"]) {
        NSString *text = r;
        int nth = 1;
        NSRange bar = [r rangeOfString:@"|" options:NSBackwardsSearch];
        if (bar.location != NSNotFound) {
            nth = [[r substringFromIndex:bar.location + 1] intValue];
            text = [r substringToIndex:bar.location];
        }
        __block int k = 0;
        __block NSRect at = NSZeroRect;
        __block NSString *what = nil;
        for (int pass = 0; pass < 3 && !what; pass++) {
            k = 0;
            elements(w, ^(id e, NSString *role, NSString *name, NSString *value, NSRect q, BOOL on, int d) {
                if (what || q.size.width < 1 || [role isEqualToString:@"Window"]) return;
                BOOL match = pass == 0   ? ([name isEqualToString:text] || [value isEqualToString:text])
                             : pass == 1 ? [name hasPrefix:text] || [value hasPrefix:text]
                                         : [name rangeOfString:text].location != NSNotFound ||
                                               [value rangeOfString:text].location != NSNotFound;
                if (match && ++k == nth) {
                    at = q;
                    what = describe(role, name, value, q, on);
                }
            });
        }
        if (!what)
            say(@"  nothing is called \"%@\"", text);
        else {
            say(@"  %@", what);
            click(w, toWindow(w, NSMidX(at), NSMidY(at)), [c isEqualToString:@"dbltap"] ? 2 : 1, [c isEqualToString:@"righttap"],
                  0);
        }
    } else if ([c isEqualToString:@"click"])
        click(w, toWindow(w, n(0), n(1)), 1, NO,
              a.count > 2 ? flagsOf([a[2] stringByAppendingString : @"+x"], &(NSString *) { nil }) : 0);
    else if ([c isEqualToString:@"dbl"])
        click(w, toWindow(w, n(0), n(1)), 2, NO, 0);
    else if ([c isEqualToString:@"right"])
        click(w, toWindow(w, n(0), n(1)), 1, YES, 0);
    else if ([c isEqualToString:@"hover"]) {
        NSPoint p = toWindow(w, n(0), n(1));
        say(@"  over %@", NSStringFromClass(under(w, p).class));
        hover(w, p);
        NSMutableSet *who = [NSMutableSet new];
        for (NSTrackingArea *z in hovered)
            if (z.owner) [who addObject:NSStringFromClass([(id)z.owner class])];
        say(@"  told: %@", [who.allObjects componentsJoinedByString:@", "]);
    } else if ([c isEqualToString:@"stall"] && a.count > 3) {
        stall(w, toWindow(w, n(0), n(1)), n(2), n(3), a.count > 4 ? (NSUInteger)n(4) : 0);
        pause = MAX(n(2), n(3)) + 1.5;
    } else if ([c isEqualToString:@"sweep"]) {
        sweep(w, toWindow(w, n(0), n(1)), toWindow(w, n(2), n(3)), n(4));
        pause = n(4) * 1.5 + 1;
    } else if ([c isEqualToString:@"repeat"] && a.count > 2) {
        NSString *what = [[a subarrayWithRange:NSMakeRange(2, a.count - 2)] componentsJoinedByString:@" "];
        NSMutableArray *more = [NSMutableArray arrayWithObject:[NSString stringWithFormat:@"-gap %f", n(1)]];
        for (int i = 0; i < n(0); i++) [more addObject:what];
        [more addObject:@"-gap 0"];
        [todo insertObjects:more atIndexes:[NSIndexSet indexSetWithIndexesInRange:NSMakeRange(0, more.count)]];
        pause = 0;
    } else if ([c isEqualToString:@"-gap"]) {
        gap = n(0), pause = 0;
    } else if ([c isEqualToString:@"cpu"]) {
        static double lastTime;
        static Cost last;
        double t = now(), used;
        Cost c = cost();
        used = c.seconds - last.seconds;
        if (lastTime > 0)
            say(@"  %.2f s: %.3f s of processor time, %.2f percent of a core, %.0f million instructions", t - lastTime, used,
                used / (t - lastTime) * 100, c.instructions - last.instructions);
        lastTime = t, last = c, pause = 0;
    } else if ([c isEqualToString:@"drag"]) {
        int steps = 14;
        NSMutableArray *more = [NSMutableArray new];
        NSPoint p = toWindow(w, n(0), n(1));
        say(@"  from %@", NSStringFromClass(under(w, p).class));
        hover(w, p);
        mouse(w, p, NSEventTypeLeftMouseDown, 1, 0);
        for (int i = 1; i <= steps; i++)
            [more addObject:[NSString stringWithFormat:@"-move %f %f", n(0) + (n(2) - n(0)) * i / steps,
                                                       n(1) + (n(3) - n(1)) * i / steps]];
        [more addObject:[NSString stringWithFormat:@"-move %f %f", n(2), n(3)]];
        if (![r hasSuffix:@"hold"]) [more addObject:[NSString stringWithFormat:@"-letgo %f %f", n(2), n(3)]];
        [todo insertObjects:more atIndexes:[NSIndexSet indexSetWithIndexesInRange:NSMakeRange(0, more.count)]];
        pause = 0.08;
    } else if ([c isEqualToString:@"-button"]) {
        NSEventType type = (NSEventType)n(2);
        mouse(w, toWindow(w, n(0), n(1)), type, (int)n(3), (NSUInteger)n(4));
        pause = type == NSEventTypeLeftMouseUp || type == NSEventTypeRightMouseUp ? 0.3 : 0.09;
        if (n(3) == 1 && todo.count && [todo.firstObject hasPrefix:@"-button"]) pause = 0.09;
    } else if ([c isEqualToString:@"-move"]) {
        mouse(w, toWindow(w, n(0), n(1)), NSEventTypeLeftMouseDragged, 1, 0);
        pause = 0.04;
    } else if ([c isEqualToString:@"-letgo"] || [c isEqualToString:@"drop"])
        mouse(w, toWindow(w, n(0), n(1)), NSEventTypeLeftMouseUp, 1, 0);
    else if ([c isEqualToString:@"scroll"]) {
        NSPoint p = toWindow(w, n(0), n(1));
        NSView *v = under(w, p);
        CGEventRef e = CGEventCreateScrollWheelEvent(NULL, kCGScrollEventUnitPixel, 2, (int)n(3), (int)n(2));
        // An event made like this has no window, and gives its place on the screen as the one in the window: so it gets that of the window.
        CGEventSetLocation(e, CGPointMake(p.x, NSMaxY(NSScreen.screens.firstObject.frame) - p.y));
        NSEvent *ev = [NSEvent eventWithCGEvent:e];
        CFRelease(e);
        say(@"  over %@", NSStringFromClass(v.class));
        [v scrollWheel:ev];
    } else if ([c isEqualToString:@"key"])
        key(r);
    else if ([c isEqualToString:@"type"]) {
        NSResponder *f = w.firstResponder;
        if ([f isKindOfClass:NSTextView.class]) {
            [(NSTextView *)f insertText:r replacementRange:NSMakeRange(NSNotFound, 0)];
            say(@"  into %@", NSStringFromClass([[(NSTextView *)f delegate] class]));
        } else {
            say(@"  no text field has the keyboard (%@): sent as keys", NSStringFromClass(f.class));
            for (NSUInteger i = 0; i < r.length; i++) key([r substringWithRange:NSMakeRange(i, 1)]);
        }
    } else if ([c isEqualToString:@"clear"]) {
        NSResponder *f = w.firstResponder;
        if ([f isKindOfClass:NSTextView.class]) {
            [(NSTextView *)f selectAll:nil];
            [(NSTextView *)f deleteBackward:nil];
        } else
            say(@"  no text field has the keyboard");
    } else if ([c isEqualToString:@"focus"])
        say(@"  %@ in %@",
            NSStringFromClass([w.firstResponder isKindOfClass:NSTextView.class]
                                  ? [[(NSTextView *)w.firstResponder delegate] class]
                                  : w.firstResponder.class),
            NSStringFromClass(w.class));
    else if ([c isEqualToString:@"menu"])
        press(item(NSApp.mainMenu, [r componentsSeparatedByString:@">"], 0));
    else if ([c isEqualToString:@"menus"])
        dump(NSApp.mainMenu, 0);
    else if ([c isEqualToString:@"pick"]) {
        NSMenuItem *it = shownMenu ? item(shownMenu, [r componentsSeparatedByString:@">"], 0) : nil;
        shownMenu = nil;
        press(it);
    } else if ([c isEqualToString:@"size"]) {
        NSRect f = w.frame;
        f.size = NSMakeSize(n(0), n(1));
        [w setFrame:f display:YES];
        say(@"  now %.0f x %.0f (smallest %.0f x %.0f)", w.frame.size.width, w.frame.size.height, w.minSize.width,
            w.minSize.height);
    } else if ([c isEqualToString:@"camera"])
        camera(r.length ? r : @"camera", NO);
    else if ([c isEqualToString:@"frame"])
        camera(r.length ? r : @"frame", YES);
    else if ([c isEqualToString:@"lights"])
        lights();
    else if ([c isEqualToString:@"shot"])
        shot(r.length ? r : @"shot");
    else if ([c isEqualToString:@"zoom"]) {
        if (a.count < 5)
            say(@"  zoom NAME X Y WIDTH HEIGHT");
        else if (!showsPrivate()) {
            NSBitmapImageRep *r = drawn(w);
            NSRect q = NSMakeRect(n(1), w.frame.size.height - n(2) - n(4), n(3), n(4));
            say(@"  picture %@ (two pixels are one point, begins at %.0f,%.0f)",
                save(scaled(r, q, (NSInteger)(n(3) * 2), (NSInteger)(n(4) * 2)), a[0]), n(1), n(2));
        }
    } else if ([c isEqualToString:@"touchid"])
        touchID = [r isEqualToString:@"yes"] ? 1 : [r isEqualToString:@"no"] ? 2 : 0;
    else if ([c isEqualToString:@"notice"])
        answerNotice(r);
    else if ([c isEqualToString:@"background"]) {
        NSNotification *n = [NSNotification notificationWithName:@"hand" object:NSApp];
        if ([r isEqualToString:@"no"]) [NSApp.delegate applicationDidBecomeActive:n];
        else [NSApp.delegate applicationDidResignActive:n];
    } else if ([c isEqualToString:@"file"])
        fileToOpen = r.length ? [NSURL fileURLWithPath:r] : nil;
    else if ([c isEqualToString:@"clipboard"])
        say(@"  \"%@\"", [n_general(nil, nil) stringForType:NSPasteboardTypeString]);
    else
        say(@"  unknown command");
    resumeAt = now() + pause;
}
// macOS tells an app which of its windows has the keyboard; windows that never become active are not told, so the hand does it.
static void tellFront(void) {
    static __weak NSWindow *told;
    NSWindow *w = front(), *was = told;
    if (w == was) return;
    told = w;
    if (was) [NSNotificationCenter.defaultCenter postNotificationName:NSWindowDidResignKeyNotification object:was];
    if (w) [NSNotificationCenter.defaultCenter postNotificationName:NSWindowDidBecomeKeyNotification object:w];
    if (was) keyStateChanged(was.contentView.superview ?: was.contentView);
    if (w) keyStateChanged(w.contentView.superview ?: w.contentView);
}
static void tick(void) {
    for (NSWindow *w in NSApp.windows)
        if (w.visible) hide(w);
    tellFront();
    if (now() < resumeAt) return;
    if (todo.count) {
        NSString *l = todo.firstObject;
        [todo removeObjectAtIndex:0];
        @try {
            run(l);
        } @catch (NSException *e) { say(@"  EXCEPTION %@", e.reason); }
        return;
    }
    NSString *ask = [folder stringByAppendingPathComponent:@"ask"], *back = [folder stringByAppendingPathComponent:@"answer"];
    if (working) {
        @synchronized(folder) {
            [clean(answer) writeToFile:back atomically:YES encoding:NSUTF8StringEncoding error:nil];
            [answer setString:@""];
        }
        working = NO;
        return;
    }
    NSString *t = [NSString stringWithContentsOfFile:ask encoding:NSUTF8StringEncoding error:nil];
    if (!t) return;
    [NSFileManager.defaultManager removeItemAtPath:ask error:nil];
    for (NSString *l in [t componentsSeparatedByString:@"\n"])
        if (l.length) [todo addObject:l];
    working = YES;
}
__attribute__((constructor)) static void start(void) {
    @autoreleasepool {
        folder = @(getenv("KEEL_HAND") ?: "/tmp");
        answer = [NSMutableString new];
        isReal = getenv("KEEL_HAND_REAL") != NULL;
        if (isReal) {
            NSData *d = [NSData dataWithContentsOfFile:[folder stringByAppendingPathComponent:@"home/Library/Application Support/Keel/config/gateway.json"]];
            NSDictionary *j = d ? [NSJSONSerialization JSONObjectWithData:d options:0 error:nil] : nil;
            if ([j isKindOfClass:NSDictionary.class] && [j[@"host"] isKindOfClass:NSString.class]) place = [j[@"host"] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
            if (!place.length) {
                fprintf(stderr, "hand: a real copy without an address to keep to itself\n");
                exit(3);
            }
        }
        todo = [NSMutableArray new];
        hovered = [NSHashTable hashTableWithOptions:NSHashTableObjectPointerPersonality | NSHashTableStrongMemory];
        put(NSApplication.class, @selector(setActivationPolicy:), (IMP)n_policy, &o_policy);
        IMP x;
        put(NSApplication.class, @selector(activationPolicy), (IMP)n_regular, &x);
        put(NSApplication.class, @selector(isActive), (IMP)n_yes, &x);
        put(NSApplication.class, @selector(activate), (IMP)n_nothing, &x);
        put(NSApplication.class, @selector(activateIgnoringOtherApps:), (IMP)n_nothing1, &x);
        put(NSApplication.class, @selector(keyWindow), (IMP)n_key, &x);
        put(NSApplication.class, @selector(mainWindow), (IMP)n_key, &x);
        put(NSWindow.class, @selector(isKeyWindow), (IMP)n_iskey, &x);
        put(NSWindow.class, @selector(isMainWindow), (IMP)n_iskey, &x);
        put(NSWindow.class, @selector(occlusionState), (IMP)n_occlusion, &x);
        for (NSString *name in @[ @"_reallyIsVisible", @"_isEffectivelyVisible" ])
            put(NSWindow.class, NSSelectorFromString(name), (IMP)n_seen, &x);
        // Glass and coloured buttons look at these: without them the system draws every window as one that lies behind another app.
        IMP looks[] = {(IMP)n_look0, (IMP)n_look1, (IMP)n_look2, (IMP)n_look3, (IMP)n_look4};
        NSArray<NSString *> *names = @[ @"_hasActiveAppearance", @"_hasKeyAppearance", @"_hasMainAppearance", @"hasKeyAppearance", @"hasMainAppearance" ];
        for (int i = 0; i < 5; i++) put(NSWindow.class, NSSelectorFromString(names[i]), looks[i], &o_look[i]);
        put(NSWindow.class, @selector(orderWindow:relativeTo:), (IMP)n_order, &o_order);
        put(NSWindow.class, @selector(makeKeyWindow), (IMP)n_makekey, &o_makekey);
        put(NSView.class, @selector(acceptsFirstMouse:), (IMP)n_first, &x);
        put(NSMenu.class, @selector(popUpMenuPositioningItem:atLocation:inView:), (IMP)n_menu, &o_menu);
        put(object_getClass(NSMenu.class), @selector(popUpContextMenu:withEvent:forView:), (IMP)n_context, &x);
        put(NSSound.class, @selector(play), (IMP)n_play, &o_play);
        put(NSClassFromString(@"KeelSpeaker"), @selector(begin:), (IMP)n_beginSound, &x);
        put(NSClassFromString(@"KeelSpeaker"), @selector(end), (IMP)n_endSound, &x);
        put(NSApplication.class, @selector(setApplicationIconImage:), (IMP)n_dockIcon, &x);
        put(object_getClass(NSPasteboard.class), @selector(generalPasteboard), (IMP)n_general, &o_general);
        put(NSSavePanel.class, @selector(runModal), (IMP)n_modal, &o_modal);
        put(NSSavePanel.class, @selector(URL), (IMP)n_url, &o_url);
        for (Class panel in @[NSSavePanel.class, NSOpenPanel.class])
            put(panel, @selector(beginSheetModalForWindow:completionHandler:), (IMP)n_sheet, &o_sheet);
        put(NSWorkspace.class, @selector(openURL:), (IMP)n_open, &o_open);
        put(UNUserNotificationCenter.class, @selector(requestAuthorizationWithOptions:completionHandler:), (IMP)n_auth, &o_auth);
        put(UNUserNotificationCenter.class, @selector(addNotificationRequest:withCompletionHandler:), (IMP)n_add, &o_add);
        put(UNUserNotificationCenter.class, @selector(setNotificationCategories:), (IMP)n_offer, &x);
        put(LAContext.class, @selector(canEvaluatePolicy:error:), (IMP)n_can, &o_can);
        put(LAContext.class, @selector(evaluatePolicy:localizedReason:reply:), (IMP)n_eval, &o_eval);
        put(object_getClass(NSEvent.class), @selector(mouseLocation), (IMP)n_pointer, &x);
        put(object_getClass(NSEvent.class), @selector(pressedMouseButtons), (IMP)n_buttons, &x);
        put(NSWindow.class, @selector(mouseLocationOutsideOfEventStream), (IMP)n_pointerInWindow, &x);
        // Nobody looks at the screen, which may be asleep: then no animation runs to its end. Moves happen at once.
        put(NSAnimationContext.class, @selector(setDuration:), (IMP)n_duration, &o_duration);
        put(NSAnimationContext.class, @selector(duration), (IMP)n_noTime, &x);
        NSTimer *t = [NSTimer timerWithTimeInterval:0.05 repeats:YES block:^(NSTimer *_) { tick(); }];
        [NSRunLoop.mainRunLoop addTimer:t forMode:NSRunLoopCommonModes];
        [NSRunLoop.mainRunLoop addTimer:t forMode:NSEventTrackingRunLoopMode];
        [NSRunLoop.mainRunLoop addTimer:t forMode:NSModalPanelRunLoopMode];
    }
}
