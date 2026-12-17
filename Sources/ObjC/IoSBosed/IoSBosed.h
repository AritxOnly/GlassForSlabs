//
//  IoSBosed.h
//  直板也要玻璃 —— IoSBosed 框架总入口（umbrella header）
//
//  IoSBosed = iOS + Sandbox + (X)posed。
//  把「沙盒逃逸访问」抽象成稳定 API 的小框架，设计思路借鉴 LSPosed：
//
//    * ISBEscapeProvider —— 可插拔的逃逸后端（类比 LSPosed 对不同 hook 机制的抽象）。
//    * ISBBridge         —— 稳定门面（类比 XposedBridge），上层只调它。
//    * ISBScope          —— 一次授权的作用域句柄。
//    * ISBContext        —— 下发给模块的执行上下文（类比 LoadPackageParam）。
//    * ISBHelpers        —— 数据格式工具（类比 XposedHelpers）。
//    * ISBModule         —— 统一的 App 业务模块协议（类比 IXposedHookLoadPackage）。
//    * ISBModuleRegistry —— 模块注册表（类比 xposed_init 清单）。
//
//  底层原语保持不变（hd_* / worse_query / fsgetpath），均由 provider 封装调用。
//  上游版权：hotd0g（Simon Münch, GPL-3.0-or-later）、worse_query（Taj C, GPL-3.0-or-later）。
//

#ifndef IoSBosed_h
#define IoSBosed_h

#import <Foundation/Foundation.h>
#import "ZBStores.h"   // ZBResult 本体（下方别名为 ISBResult）

NS_ASSUME_NONNULL_BEGIN

/// 目标配置当前是否已开启玻璃效果（inspect 的三态返回）。
typedef NS_ENUM(NSInteger, ISBModuleState) {
    ISBModuleStateUnknown = 0,  ///< 未检测 / 无法判定（找不到容器或配置）
    ISBModuleStateOff,          ///< 已定位配置，当前为关闭
    ISBModuleStateOn,           ///< 已定位配置，当前为开启
};

/// 写操作结果。IoSBosed 复用现有 ZBResult 本体，仅以 ISBResult 之名对外，
/// 使整套公开 API 命名自洽；二者可完全互换，用 ISBRes() 构造。
typedef ZBResult ISBResult;
NS_INLINE ISBResult *ISBRes(BOOL ok, NSString *_Nullable msg,
                            NSString *_Nullable log, NSDictionary *_Nullable info) {
    return ZBRes(ok, msg ?: @"", log ?: @"", info);
}

NS_ASSUME_NONNULL_END

#import "ISBLog.h"
#import "ISBEscapeProvider.h"
#import "ISBBridge.h"
#import "ISBContext.h"
#import "ISBHelpers.h"
#import "ISBModule.h"

#endif /* IoSBosed_h */
