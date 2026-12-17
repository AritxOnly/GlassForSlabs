//
//  ISBModule.h
//  IoSBosed —— App 业务模块的动作、处理块与注册表（类比 LSPosed 的 xposed_init 自注册）
//
//  现实里每个「模块」只是对现有 ZB*Store 的薄转发，且每个操作返回同一个 ISBResult 形状，
//  所以最贴合的模型是：一个 ISBAction 动作 + 每模块注册一个处理块。各 store 在 +load 里
//  自注册（LSPosed「模块自己登记」的精髓），Swift 侧由此只需一次统一分发调用，取代原来
//  run(module:action:) 里按 kind 展开的大 switch；新增一个 App 不再需要改 Swift。
//

#import <Foundation/Foundation.h>
#import "IoSBosed.h"   // ISBResult
#import "ISBContext.h"

NS_ASSUME_NONNULL_BEGIN

/// 一次模块操作的动作。
typedef NS_ENUM(NSInteger, ISBAction) {
    ISBActionInspect = 0,  ///< 只读检查当前状态（结果 info[@"enabled"] 承载开关态）
    ISBActionEnable,       ///< 开启（变体读 ctx.variant）
    ISBActionDisable,      ///< 关闭但不还原备份（不支持的模块内部回落到还原）
    ISBActionRestore,      ///< 还原到首次操作前的原始状态
};

/// 模块处理块：对给定动作与上下文执行并返回结果。block 内部通常转发给现有 ZB*Store 方法，
/// 用 ctx.log 作为日志缓冲、ctx.variant / ctx.bundleID 作为入参。
typedef ISBResult * _Nonnull (^ISBModuleHandler)(ISBAction action, ISBContext *ctx);

@interface ISBModuleRegistry : NSObject

/// 登记一个模块（通常在该 store 的 +load 中调用）。
/// moduleID 对应 Swift 的 AppModule.id；bundleIDs 为其目标包名；
/// supportsDisable 表示是否提供「关闭但不还原」（对应原 Models.swift 的 canDisable）。
+ (void)registerModuleID:(NSString *)moduleID
               bundleIDs:(NSArray<NSString *> *)bundleIDs
         supportsDisable:(BOOL)supportsDisable
                 handler:(ISBModuleHandler)handler;

/// 统一分发：找到 moduleID 的处理块并执行。未注册时返回一个 ok=NO 的 ISBResult。
+ (ISBResult *)perform:(ISBAction)action
              moduleID:(NSString *)moduleID
               context:(ISBContext *)ctx;

/// 该模块是否支持 disable（Swift 的 setToggle 据此决定关闭失败后是否再尝试 disable）。
+ (BOOL)supportsDisable:(NSString *)moduleID;

/// 按包名反查 moduleID。
+ (nullable NSString *)moduleIDForBundle:(NSString *)bundleID;

/// 已注册的全部 moduleID。
+ (NSArray<NSString *> *)registeredModuleIDs;

@end

NS_ASSUME_NONNULL_END
