//
//  ISBContext.h
//  IoSBosed —— 下发给模块处理块的执行上下文（类比 LSPosed 的 LoadPackageParam）
//
//  一个轻量值对象：把一次操作需要的「目标 App、用户选择的变体、日志累积缓冲」打包下发。
//  构造廉价、不做任何定位（containerPath 懒求值，失败返回 nil），因此永不在构造期失败。
//
//  现阶段只承载分发层真正用到的字段。待某个 store 改为经 ISBContext 读写文件时，再把
//  容器相对的 read/write/freeze/backup 等便捷方法按需加回（避免提前堆砌无人调用的 API）。
//

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface ISBContext : NSObject

/// bundleID 可空：固定目标包名的模块（如 B 站国内/国际）传入具体包名，其余传 nil。
/// variant：用户选择的开启变体（如小红书 0=全局/1=直板优化，TikTok 0=全开/1=仅底栏），无变体传 0。
+ (instancetype)contextForModuleID:(NSString *)moduleID
                          bundleID:(nullable NSString *)bundleID
                           variant:(NSInteger)variant;

@property (nonatomic, readonly) NSString *moduleID;
@property (nonatomic, readonly, nullable) NSString *bundleID;
@property (nonatomic, readonly) NSInteger variant;

/// 操作日志累积缓冲；模块处理块把它交给现有 store 方法填写，最终进入 ISBResult.log。
@property (nonatomic, readonly) NSMutableString *log;

/// 备份根目录 Documents/Backups/<moduleID>（懒创建）。
@property (nonatomic, readonly) NSString *backupDir;

/// 目标容器路径（懒定位，经 ISBBridge；定位失败返回 nil）。bundleID 为空时返回 nil。
@property (nonatomic, readonly, nullable) NSString *containerPath;

@end

NS_ASSUME_NONNULL_END
