//
//  ISBLog.h
//  IoSBosed —— 面向 UI 的操作日志缓冲
//
//  取代既有代码里到处裸传的 NSMutableString *：接口更干净，语义更明确
//  （一次 line: 就是一行，自动换行）。内部仍是字符串累积，迁移期可与
//  NSMutableString 互转，不影响现有 ZBResult.log（字符串）的产出。
//

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface ISBLog : NSObject

+ (instancetype)log;

/// 追加一行（自动补换行）。
- (void)line:(NSString *)format, ... NS_FORMAT_FUNCTION(1, 2);
/// 原样追加（不补换行），便于承接上游按 NSMutableString 写入的片段。
- (void)appendRaw:(NSString *)text;

/// 当前完整文本（用于填入 ISBResult.log）。
@property (nonatomic, readonly) NSString *text;

@end

NS_ASSUME_NONNULL_END
