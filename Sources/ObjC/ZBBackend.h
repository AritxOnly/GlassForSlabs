//
//  ZBBackend.h
//  直板也要玻璃
//
//  混合沙盒访问后端：hotd0g（Simon Münch，GPL-3.0-or-later）优先，
//  worse_query（Taj C，GPL-3.0-or-later）作为非 mobile 路径的回退。
//

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// 追加写入本 App Documents/zb_debug.log 的调试日志（用于排查）。
void ZBDebugLog(NSString *fmt, ...) NS_FORMAT_FUNCTION(1, 2);

/// 将结果字典整理为便于界面展示的日志行。
NSString *ZBJoinLog(NSArray<NSString *> *lines);

@interface ZBBackend : NSObject

+ (instancetype)shared;

/// 混合路由申请沙盒访问（已消费的扩展句柄，>= 0 成功；-1 失败）。
- (int64_t)grantAccess:(NSString *)path;
- (void)releaseAccess:(int64_t)handle;

/// 在 get-task-allow 环境下读取自身签名里的 App Group 列表。
- (NSArray<NSString *> *)entitledAppGroups;
/// 选出一个可用 App Group（可能为 nil）。
- (nullable NSString *)resolvedAppGroup;

/// 定位目标 App 的 Data 容器（LSApplicationProxy → container_query → inode 扫描）。
- (nullable NSString *)containerForBundle:(NSString *)bundleID log:(NSMutableString *_Nullable)log;
/// 只尝试快速通道（LSApplicationProxy / container_query），不进行 inode 扫描。
- (nullable NSString *)fastContainerForBundle:(NSString *)bundleID log:(NSMutableString *_Nullable)log;

/// 后端自检摘要。
- (NSString *)diagnostic;

/// 校验容器元数据是否属于 bundleID（内部使用）。
- (BOOL)container:(NSString *)container belongsToBundle:(NSString *)bundleID;

@end

#pragma mark - 文件辅助

NSData *_Nullable ZBReadData(NSString *path, NSError *_Nullable *_Nullable err);
BOOL ZBWriteData(NSString *path, NSData *data, NSError *_Nullable *_Nullable err);
/// 原子写：先写同目录临时文件再 rename，失败回退直接覆盖。
BOOL ZBWriteDataAtomic(NSString *path, NSData *data, NSError *_Nullable *_Nullable err);
BOOL ZBFileExists(NSString *path);
BOOL ZBIsDirectory(NSString *path);
/// 冻结/解冻：UF_IMMUTABLE + chmod 0444 / 0 + 0644。
BOOL ZBSetFrozen(NSString *path, BOOL frozen);
BOOL ZBIsFrozen(NSString *path);
NSString *ZBNormalizePath(NSString *_Nullable path);
NSString *ZBTimestamp(void);

NS_ASSUME_NONNULL_END
