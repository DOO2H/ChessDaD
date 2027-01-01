#pragma once
#import <Foundation/Foundation.h>
#ifdef __APPLE__
#import <UIKit/UIKit.h>
#else
#import <Foundation/Foundation.h>
typedef struct { double x,y; } CDPointStub;
#endif
#import <objc/runtime.h>
#import <objc/message.h>

NS_ASSUME_NONNULL_BEGIN

#ifdef __cplusplus
extern "C" {
#endif

// Single gate for messages to objects ChessDaD does not own (host windows/views/web views/models).
// Checks use the C runtime only (no ObjC messages): object_getClass, superclass chain reaches NSObject,
// class_getInstanceMethod exists, IMP != _objc_msgForward, return type matches the caller.
// On failure the message is NOT sent, nil/default is returned, and
// "blocked unsafe send <class> <selector>" is logged (rate limited).
BOOL CDObjectIsSafeNSObject(id _Nullable obj);
BOOL CDClassIsSafeNSObject(Class _Nullable cls);
BOOL CDObjectIsKindOfClassNamed(id _Nullable obj, const char *className);
BOOL CDCanSend(id _Nullable obj, SEL sel, char expectedReturn);

id _Nullable CDSafeSendObject(id _Nullable obj, const char *selName);
BOOL CDSafeSendBool(id _Nullable obj, const char *selName, BOOL fallback);
double CDSafeSendDouble(id _Nullable obj, const char *selName, double fallback);
#ifdef __APPLE__
CGRect CDSafeSendRect(id _Nullable obj, const char *selName);
CGRect CDSafeConvertRectToView(UIView * _Nullable view, CGRect rect, UIView * _Nullable toView);
#endif
NSString *CDSafeClassName(id _Nullable obj);

#ifdef __cplusplus
}
#endif

NS_ASSUME_NONNULL_END
