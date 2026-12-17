//
//  ISBContext.h
//  IoSBosed —— 下发给模块的执行上下文（类比 LSPosed 的 LoadPackageParam）
//
//  框架在调用某个 ISBModule 前，先用 ISBBridge 把容器定位好，连同日志、备份目录、
//  以及用户在 UI 选择的 variant 一起打包成 ISBContext。模块因此只需关心
//  「改哪个文件里的哪个键」，不再各自重复写容器定位 / 授权 / 备份目录拼接。
//
//  便捷读写方法内部自动 openPath:，复用门面的授权缓存。相对路径均相对 containerPath。
//

#import <Foundation/Foundation.h>
#import "ISBLog.h"

NS_ASSUME_NONNULL_BEGIN

@interface ISBContext : NSObject

/// 由框架构造；模块不直接 new。容器定位失败返回 nil。
+ (nullable instancetype)contextForBundle:(NSString *)bundleID
                                moduleID:(NSString *)moduleID;

@property (nonatomic, readonly) NSString *bundleID;
@property (nonatomic, readonly) NSString *moduleID;
@property (nonatomic, readonly) NSString *containerPath;   ///< 已定位好的 Data 容器
@property (nonatomic, readonly) ISBLog *log;               ///< 供 UI 展示的日志
@property (nonatomic, readonly) NSString *backupDir;       ///< Documents/Backups/<moduleID>

/// 用户选择的开启变体（替代旧 apply:option: 的裸整数）。
/// 含义由各模块自定义，例：小红书 0=全局版 / 1=直板优化版；TikTok 0=全开 / 1=仅底栏。
/// 无变体的模块忽略之（默认 0）。
@property (nonatomic, readonly) NSInteger variant;

#pragma mark - 相对容器的文件操作（内部自动授权 + 归一化）

- (NSString *)absolutePathFor:(NSString *)relativePath;
- (nullable NSData *)readRelative:(NSString *)relativePath;
- (BOOL)writeRelative:(NSString *)relativePath data:(NSData *)data;   ///< 原子写
- (BOOL)existsRelative:(NSString *)relativePath;

/// 首次保存原始快照到 backupDir（已存在则不覆盖）；返回是否已有/新建成功。
- (BOOL)ensureBackupRelative:(NSString *)relativePath as:(NSString *)backupName;
/// 从 backupDir 读取先前保存的原始快照。
- (nullable NSData *)restoreDataNamed:(NSString *)backupName;

/// 冻结 / 解冻（UF_IMMUTABLE + chmod），封装 ZBSetFrozen。
- (BOOL)setFrozenRelative:(NSString *)relativePath frozen:(BOOL)frozen;
- (BOOL)isFrozenRelative:(NSString *)relativePath;

@end

NS_ASSUME_NONNULL_END
