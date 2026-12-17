//
//  ISBBridge.h
//  IoSBosed —— 稳定门面（类比 XposedBridge）
//
//  上层（模块、SwiftUI）只跟 ISBBridge 打交道：申请访问、定位容器。至于背后命中的是
//  hotd0g 还是 worse_query，门面内部按 provider 优先级决定，调用方不感知。
//
//  迁移策略藏在实现里：第 0 步 ISBBridge.m 可直接转调现有 ZBBackend；第 1 步再把
//  ZBBackend.grantAccess: 的三段逻辑搬进三个 ISBEscapeProvider，并让 WCSandbox /
//  WBSandbox 的平行实现改为复用本门面。接口在整个过程中保持不变。
//

#import <Foundation/Foundation.h>
#import "ISBLog.h"
#import "ISBEscapeProvider.h"

NS_ASSUME_NONNULL_BEGIN

@class ISBScope;

@interface ISBBridge : NSObject

+ (instancetype)shared;

#pragma mark - Provider 装配（类比 LSPosed 探测并装配 hook 后端）

/// 注册一个逃逸 provider。三个内置 provider 在首次使用时自动装配。
- (void)registerProvider:(id<ISBEscapeProvider>)provider;
/// 当前已装配的 provider（按 priority 降序），诊断用。
@property (nonatomic, readonly) NSArray<id<ISBEscapeProvider>> *providers;

#pragma mark - 授权

/// 申请对 path 的访问，返回作用域（nil 表示所有 provider 均失败）。
/// 已被祖先目录授权覆盖的子路径会直接复用，不重复申请。
- (nullable ISBScope *)openPath:(NSString *)path;

/// 便捷：只判定能否访问（等价旧 grantAccess: >= 0），不持有作用域引用。
- (BOOL)canAccessPath:(NSString *)path;

#pragma mark - 容器定位（原 ZBBackend containerForBundle:）
//  模块一般无需直接调用：ISBContext 构造时已定位好 containerPath。此处主要供诊断与特殊场景。

/// 完整定位：容器列表直读 → LSApplicationProxy → container_query → inode 扫描。
- (nullable NSString *)containerForBundle:(NSString *)bundleID log:(nullable ISBLog *)log;
/// 仅快速通道，不做 inode 扫描。
- (nullable NSString *)fastContainerForBundle:(NSString *)bundleID log:(nullable ISBLog *)log;

#pragma mark - App Group（worse_query 回退所需）

- (NSArray<NSString *> *)entitledAppGroups;
- (nullable NSString *)resolvedAppGroup;

#pragma mark - 诊断

/// 自检摘要：已装配 provider、App Group 等。
- (NSString *)diagnostic;

@end

#pragma mark - 作用域

/// 一次成功授权的作用域。把原来裸露的 int64 句柄封装起来，并带出命中的路由便于诊断。
/// 语义：持有即有效，进程生命周期内复用；不提供手动释放（见设计说明：释放会破坏后续读）。
@interface ISBScope : NSObject
@property (nonatomic, readonly) NSString *path;       ///< 归一化后的授权路径
@property (nonatomic, readonly) NSString *routeUsed;  ///< 命中的 provider identifier
@property (nonatomic, readonly) int64_t handle;       ///< 底层句柄（>= 0）
@end

NS_ASSUME_NONNULL_END
