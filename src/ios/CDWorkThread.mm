#import "CDWorkThread.h"
#import "CDLogger.h"
#include <pthread.h>
#include <signal.h>
#include <deque>

@implementation CDWorkThread {
    pthread_t _thread;
    pthread_mutex_t _mutex;
    pthread_cond_t _cond;
    std::deque<CDWorkBlock> _queue;
    NSString *_name;
    size_t _stackSize;
    BOOL _started;
    BOOL _stopping;
}

static void *CDWorkThreadMain(void *ctx) {
    CDWorkThread *self_ = (__bridge CDWorkThread *)ctx;
    CDInstallAltStackForCurrentThread();
    pthread_setname_np(self_->_name.UTF8String ?: "com.doo2h.chessdad.worker");
    for (;;) {
        CDWorkBlock block = nil;
        pthread_mutex_lock(&self_->_mutex);
        while (self_->_queue.empty() && !self_->_stopping) pthread_cond_wait(&self_->_cond, &self_->_mutex);
        if (self_->_stopping && self_->_queue.empty()) {
            pthread_mutex_unlock(&self_->_mutex);
            break;
        }
        block = self_->_queue.front();
        self_->_queue.pop_front();
        pthread_mutex_unlock(&self_->_mutex);
        @autoreleasepool {
            try {
                @try { block(); }
                @catch (NSException *e) {
                    CDLog(@"ERROR", @"worker %@ exception: %@", self_->_name, e);
                }
            } catch (...) {
                // A C++ exception leaving the block calls std::terminate and kills the app.
                CDLog(@"ERROR", @"worker %@ C++ exception", self_->_name);
            }
        }
        block = nil;
    }
    return NULL;
}

- (instancetype)initWithName:(NSString *)name stackSize:(size_t)stackSize {
    if ((self = [super init])) {
        _name = [name copy];
        _stackSize = stackSize;
        _started = NO;
        _stopping = NO;
        pthread_mutex_init(&_mutex, NULL);
        pthread_cond_init(&_cond, NULL);
        pthread_attr_t attr;
        pthread_attr_init(&attr);
        pthread_attr_setstacksize(&attr, stackSize);
        int rc = pthread_create(&_thread, &attr, CDWorkThreadMain, (__bridge void *)self);
        pthread_attr_destroy(&attr);
        if (rc != 0) {
            CDLog(@"ERROR", @"pthread_create %@ failed rc=%d", _name, rc);
        } else {
            _started = YES;
            CDLog(@"THREAD", @"Started %@ with stack %zu KB", _name, stackSize / 1024);
        }
    }
    return self;
}

- (void)dealloc {
    if (_started) {
        pthread_mutex_lock(&_mutex);
        _stopping = YES;
        _queue.clear();
        pthread_cond_broadcast(&_cond);
        pthread_mutex_unlock(&_mutex);
        if (!pthread_equal(pthread_self(), _thread)) {
            pthread_join(_thread, NULL);
        }
        _started = NO;
    }
    pthread_cond_destroy(&_cond);
    pthread_mutex_destroy(&_mutex);
}

- (size_t)stackSize { return _stackSize; }
- (NSString *)name { return _name; }

- (void)async:(CDWorkBlock)block {
    if (!block || !_started) return;
    CDWorkBlock copy = [block copy];
    pthread_mutex_lock(&_mutex);
    if (!_stopping) {
        _queue.push_back(copy);
        pthread_cond_signal(&_cond);
    }
    pthread_mutex_unlock(&_mutex);
}

@end
