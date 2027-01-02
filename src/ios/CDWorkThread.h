#pragma once
#import <Foundation/Foundation.h>

// CDWorkBlock is not declared by GNUstep; keep the same block signature.
typedef void (^CDWorkBlock)(void);

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, CDWorkQoS) {
    CDWorkQoSDefault = 0,
    CDWorkQoSPerformance = 1, // A15 P-core UserInitiated (Stockfish engine)
    CDWorkQoSBalanced = 2     // Slightly lower relative priority so 120 Hz ProMotion UIKit never drops frames
};

// Serial worker backed by a dedicated pthread with an explicit large stack (default 8 MB).
// GCD worker threads on iOS have a 512 KB stack, which overflowed in vision code on device.
@interface CDWorkThread : NSObject
- (instancetype)initWithName:(NSString *)name stackSize:(size_t)stackSize;
- (instancetype)initWithName:(NSString *)name stackSize:(size_t)stackSize qos:(CDWorkQoS)qos;
- (void)async:(CDWorkBlock)block;
@property (nonatomic, readonly) size_t stackSize;
@property (nonatomic, readonly, copy) NSString *name;
@end

// Installs a 64 KB alternate signal stack for the calling thread (needed so the crash
// handler can run after a stack overflow). Safe to call more than once per thread.
void CDInstallAltStackForCurrentThread(void);

NS_ASSUME_NONNULL_END
