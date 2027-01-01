#include <dlfcn.h>
#include <stdio.h>
#import "CDSafeSend.h"
#import "CDLogger.h"
#ifndef __APPLE__
static void *CDLookupMsgSend(void) {
    void *p = dlsym(RTLD_DEFAULT, "objc_msgSend");
    if (!p) p = dlsym(RTLD_DEFAULT, "objc_msg_lookup");
    return p;
}
#define objc_msgSend ((id (*)(id, SEL))CDLookupMsgSend())
#endif
#ifndef __APPLE__
#endif
#import <dlfcn.h>
#import <atomic>

static std::atomic<int> gBlockedLogs{0};

static void CDLogBlocked(id obj, const char *sel, const char *why) {
    if (gBlockedLogs.fetch_add(1) >= 40) return;
    const char *cn = obj ? object_getClassName(obj) : "nil";
    CDLog(@"GATE", @"blocked unsafe send %s %s (%s)", cn ?: "?", sel ?: "?", why ?: "?");
}

BOOL CDClassIsSafeNSObject(Class c) {
    if (!c) return NO;
    if (class_isMetaClass(c)) return NO;
    Class nsObj = [NSObject class];
    for (int d = 0; c && d < 64; ++d, c = class_getSuperclass(c)) {
        if (c == nsObj) return YES;
    }
    return NO;
}

BOOL CDObjectIsSafeNSObject(id obj) {
    if (!obj) return NO;
    return CDClassIsSafeNSObject(object_getClass(obj));
}

BOOL CDObjectIsKindOfClassNamed(id obj, const char *className) {
    if (!obj || !className || !CDObjectIsSafeNSObject(obj)) return NO;
    Class want = objc_getClass(className);
    if (!want) return NO;
    Class c = object_getClass(obj);
    for (int d = 0; c && d < 64; ++d, c = class_getSuperclass(c)) {
        if (c == want) return YES;
    }
    return NO;
}

NSString *CDSafeClassName(id obj) {
    if (!obj) return @"nil";
    const char *n = object_getClassName(obj);
    return n ? ([NSString stringWithUTF8String:n] ?: @"?") : @"?";
}

static char CDReturnCode(Method m) {
    const char *enc = method_getTypeEncoding(m);
    if (!enc) return 0;
    while (*enc && strchr("rnNoORV", *enc)) ++enc;
    return *enc;
}

BOOL CDCanSend(id obj, SEL sel, char expectedReturn) {
    if (!obj || !sel) return NO;
    if (!CDObjectIsSafeNSObject(obj)) { CDLogBlocked(obj, sel_getName(sel), "not an NSObject subclass"); return NO; }
    Class c = object_getClass(obj);
    Method m = class_getInstanceMethod(c, sel);
    if (!m) { CDLogBlocked(obj, sel_getName(sel), "selector not implemented"); return NO; }
    IMP imp = method_getImplementation(m);
    static IMP fwd = NULL;
    static BOOL once = NO;
    if (!once) { once = YES; fwd = (IMP)dlsym(RTLD_DEFAULT, "_objc_msgForward"); }
    if (!imp || (fwd && imp == fwd)) { CDLogBlocked(obj, sel_getName(sel), "forwarding IMP"); return NO; }
    if (expectedReturn) {
        char rc = CDReturnCode(m);
        BOOL ok = (rc == expectedReturn);
        if (expectedReturn == 'd') ok = (rc == 'd' || rc == 'f');
        if (expectedReturn == 'B') ok = (rc == 'B' || rc == 'c' || rc == 'C' || rc == 'i');
        if (expectedReturn == '{') ok = (rc == '{');
        if (!ok) { CDLogBlocked(obj, sel_getName(sel), "return type mismatch"); return NO; }
    }
    return YES;
}

id CDSafeSendObject(id obj, const char *selName) {
    if (!selName) return nil;
    SEL sel = sel_registerName(selName);
    if (!CDCanSend(obj, sel, '@')) return nil;
    @try {
        void *raw = NULL;
#ifdef __APPLE__
        raw = ((void *(*)(id, SEL))objc_msgSend)(obj, sel);
#else
        IMP imp2 = method_getImplementation(class_getInstanceMethod(object_getClass(obj), sel));
        raw = imp2 ? ((void *(*)(id, SEL))imp2)(obj, sel) : NULL;
#endif
        return raw ? (__bridge id)raw : nil;
    } @catch (NSException *e) {
        CDLogBlocked(obj, selName, "exception");
        return nil;
    }
}

BOOL CDSafeSendBool(id obj, const char *selName, BOOL fallback) {
    if (!selName) return fallback;
    SEL sel = sel_registerName(selName);
    if (!CDCanSend(obj, sel, 'B')) return fallback;
    @try {
        #ifdef __APPLE__
        return ((BOOL (*)(id, SEL))objc_msgSend)(obj, sel);
#else
        IMP imp2 = method_getImplementation(class_getInstanceMethod(object_getClass(obj), sel));
        return imp2 ? ((BOOL (*)(id, SEL))imp2)(obj, sel) : fallback;
#endif
    } @catch (NSException *e) {
        CDLogBlocked(obj, selName, "exception");
        return fallback;
    }
}

double CDSafeSendDouble(id obj, const char *selName, double fallback) {
    if (!selName) return fallback;
    SEL sel = sel_registerName(selName);
    if (!CDCanSend(obj, sel, 'd')) return fallback;
    @try {
        Method m = class_getInstanceMethod(object_getClass(obj), sel);
        if (CDReturnCode(m) == 'f') return (double)((float (*)(id, SEL))objc_msgSend)(obj, sel);
        return ((double (*)(id, SEL))objc_msgSend)(obj, sel);
    } @catch (NSException *e) {
        CDLogBlocked(obj, selName, "exception");
        return fallback;
    }
}

#ifdef __APPLE__
CGRect CDSafeSendRect(id obj, const char *selName) {
    if (!selName) return CGRectZero;
    SEL sel = sel_registerName(selName);
    if (!CDCanSend(obj, sel, '{')) return CGRectZero;
    @try {
#if defined(__arm64__)
        return ((CGRect (*)(id, SEL))objc_msgSend)(obj, sel);
#else
        CGRect r = CGRectZero;
        ((void (*)(CGRect *, id, SEL))objc_msgSend_stret)(&r, obj, sel);
        return r;
#endif
    } @catch (NSException *e) {
        CDLogBlocked(obj, selName, "exception");
        return CGRectZero;
    }
}

CGRect CDSafeConvertRectToView(UIView *view, CGRect rect, UIView *toView) {
    if (!view) return CGRectZero;
    SEL sel = sel_registerName("convertRect:toView:");
    if (!CDCanSend(view, sel, '{')) return CGRectZero;
    if (toView && !CDObjectIsSafeNSObject(toView)) { CDLogBlocked(toView, "convertRect:toView:", "target not NSObject"); return CGRectZero; }
    @try {
#if defined(__arm64__)
        return ((CGRect (*)(id, SEL, CGRect, id))objc_msgSend)(view, sel, rect, toView);
#else
        CGRect r = CGRectZero;
        ((void (*)(CGRect *, id, SEL, CGRect, id))objc_msgSend_stret)(&r, view, sel, rect, toView);
        return r;
#endif
    } @catch (NSException *e) {
        return CGRectZero;
    }
}
#endif
