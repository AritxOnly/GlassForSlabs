//
//  WCSandbox.h
//  直板也要玻璃 —— 微信数据容器与实验缓存目录定位（参考 WCLab，GPL-3.0-only）。
//

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

NSArray<NSString *> *WCEntitledAppGroups(void);
NSString *_Nullable WCResolvedAppGroup(void);
int64_t WCGrantAccess(NSString *path, NSString *_Nullable *_Nullable method);
void WCReleaseAccess(int64_t handle);
NSString *_Nullable WCWeChatDataContainer(NSString *_Nullable *_Nullable diagnostic);
NSArray<NSString *> *WCExptDirectories(NSString *_Nullable *_Nullable diagnostic);

/// 给 mmexpt 下的两个缓存文件加/去 UF_IMMUTABLE（WCLab 的写入后锁定机制）。
BOOL WCSetCacheFilesLocked(NSString *dir, BOOL locked);
/// 两个缓存文件当前是否带 UF_IMMUTABLE。
BOOL WCCacheFilesLocked(NSString *dir);
/// 进程是否在运行（用于提示先彻底退出微信）。
BOOL WCProcessIsRunning(NSString *name);

NS_ASSUME_NONNULL_END
