//
//  IoSBosed.h
//  直板也要玻璃 —— IoSBosed 框架总入口（umbrella header）
//
//  IoSBosed = iOS + Sandbox + (X)posed。把「沙盒逃逸访问」与「App 业务模块分发」
//  抽象成稳定 API 的小框架，设计思路借鉴 LSPosed。表面只暴露 ISB*，底层原语
//  （hd_* / worse_query / ZB* 容器定位与文件读写）全部挡在实现层。
//
//  两组都被真正使用的 API：
//    逃逸层 —— ISBEscapeProvider（可插拔逃逸后端）/ ISBBridge（门面）/ ISBScope（授权作用域）
//    分发层 —— ISBContext（下发上下文）/ ISBAction + ISBModuleRegistry（模块自注册与统一分发）
//
//  上游版权：hotd0g（Simon Münch, GPL-3.0-or-later）、worse_query（Taj C, GPL-3.0-or-later）。
//

#ifndef IoSBosed_h
#define IoSBosed_h

#import <Foundation/Foundation.h>
#import "ZBStores.h"   // ZBResult 本体（下方别名为 ISBResult）

NS_ASSUME_NONNULL_BEGIN

/// 写操作结果。IoSBosed 复用现有 ZBResult 本体，仅以 ISBResult 之名对外，使整套公开
/// API 命名自洽；二者可完全互换，用 ISBRes() 构造。info[@"enabled"] 约定承载当前开关态。
typedef ZBResult ISBResult;
NS_INLINE ISBResult *ISBRes(BOOL ok, NSString *_Nullable msg,
                            NSString *_Nullable log, NSDictionary *_Nullable info) {
    return ZBRes(ok, msg ?: @"", log ?: @"", info);
}

NS_ASSUME_NONNULL_END

#import "ISBEscapeProvider.h"
#import "ISBBridge.h"
#import "ISBContext.h"
#import "ISBModule.h"

#endif /* IoSBosed_h */
