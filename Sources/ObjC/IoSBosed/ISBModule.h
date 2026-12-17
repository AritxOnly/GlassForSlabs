//
//  ISBModule.h
//  IoSBosed —— 统一的 App 业务模块协议 + 注册表
//
//  类比 LSPosed 的 IXposedHookLoadPackage：每个目标 App（QQ / 微信 / 小红书 …）实现
//  同一个 ISBModule，框架以统一方式 inspect / apply / restore，不再为每个 App 约定
//  不同的方法签名（现状是 setEnabled: / applyMode: / performBundle:restore: 混用）。
//
//  四个方法签名统一为单参 (ISBContext *)ctx —— 开启变体走 ctx.variant，不再塞进参数列表。
//  现有的 ZBQQStore 等可先包一层薄 adapter 接入，不改内部实现；注册表 ISBModuleRegistry
//  取代 Swift 里 run(module:action:) 的大 switch。
//

#import <Foundation/Foundation.h>
#import "IoSBosed.h"
#import "ISBContext.h"

NS_ASSUME_NONNULL_BEGIN

@protocol ISBModule <NSObject>

/// 稳定模块标识，对应 Swift 的 AppModule.id，如 @"qq" / @"biliIntl"。
@property (class, nonatomic, readonly) NSString *moduleID;

/// 该模块处理的目标包名（支持多个：B 站国内 / 国际版拆成两个模块各一个包）。
@property (class, nonatomic, readonly) NSArray<NSString *> *bundleIDs;

/// 只读检查当前状态（不写文件）。
- (ISBModuleState)inspect:(ISBContext *)ctx;

/// 开启。开启变体读 ctx.variant。首次写入前应 ensureBackup。
- (ISBResult *)apply:(ISBContext *)ctx;

/// 还原到首次操作前保存的原始状态（找不到备份则尽力写回关闭值）。
- (ISBResult *)restore:(ISBContext *)ctx;

@optional
/// 「关闭但不还原备份」。未实现时框架默认等价于 restore:。
/// 对应现状里只有部分模块支持 disable（见 Models.swift 的 canDisable 判定）。
- (ISBResult *)disable:(ISBContext *)ctx;

@end

#pragma mark - 注册表（类比 xposed_init 清单）

@interface ISBModuleRegistry : NSObject

/// 注册一个实现了 ISBModule 的类（启动时集中注册，或各模块 +load 自注册）。
+ (void)registerModuleClass:(Class)moduleClass;

/// 按 moduleID 取模块单例。
+ (nullable id<ISBModule>)moduleForID:(NSString *)moduleID;
/// 按包名反查模块。
+ (nullable id<ISBModule>)moduleForBundle:(NSString *)bundleID;

/// 已注册的全部 moduleID。
+ (NSArray<NSString *> *)registeredModuleIDs;

@end

NS_ASSUME_NONNULL_END
