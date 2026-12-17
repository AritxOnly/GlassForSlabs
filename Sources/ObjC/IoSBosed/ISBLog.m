//
//  ISBLog.m
//  IoSBosed —— 面向 UI 的操作日志缓冲（实现）
//

#import "ISBLog.h"

@implementation ISBLog {
    NSMutableString *_buf;
}

+ (instancetype)log {
    return [self new];
}

- (instancetype)init {
    if ((self = [super init])) {
        _buf = [NSMutableString string];
    }
    return self;
}

- (void)line:(NSString *)format, ... {
    if (!format) return;
    va_list ap;
    va_start(ap, format);
    NSString *s = [[NSString alloc] initWithFormat:format arguments:ap];
    va_end(ap);
    [_buf appendString:s];
    [_buf appendString:@"\n"];
}

- (void)appendRaw:(NSString *)text {
    if (text.length) [_buf appendString:text];
}

- (NSString *)text {
    return [_buf copy];
}

@end
