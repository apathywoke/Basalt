// Помощник для keys.c, живёт только внутри неё: подставляет русскую раскладку и сам нажимает W A S D. Раскладку Mac не меняет.
#import <Carbon/Carbon.h>
#import <Cocoa/Cocoa.h>

static TISInputSourceRef russian(void) {
    NSDictionary *want = @{(__bridge id)kTISPropertyInputSourceID: @"com.apple.keylayout.RussianWin"};
    NSArray *all = CFBridgingRelease(TISCreateInputSourceList((__bridge CFDictionaryRef)want, true));
    return all.count ? (TISInputSourceRef)CFBridgingRetain(all[0]) : NULL;
}
__attribute__((used, section("__DATA,__interpose"))) static struct { void *replacement, *original; } pair = {(void *)russian, (void *)TISCopyCurrentKeyboardLayoutInputSource};

__attribute__((constructor)) static void begin(void) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 3 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        for (NSWindow *window in NSApp.windows) if ([NSStringFromClass(window.class) isEqual:@"WineWindow"] && window.visible) {
            unsigned short keys[] = {13, 0, 1, 2};
            for (int i = 0; i < 4; i++) for (int isUp = 0; isUp < 2; isUp++)
                [window sendEvent:[NSEvent keyEventWithType:isUp ? NSEventTypeKeyUp : NSEventTypeKeyDown location:NSZeroPoint modifierFlags:0 timestamp:NSProcessInfo.processInfo.systemUptime
                                             windowNumber:window.windowNumber context:nil characters:@"" charactersIgnoringModifiers:@"" isARepeat:NO keyCode:keys[i]]];
            break;
        }
    });
}
