//
//  ISBEscapeProvider.h
//  IoSBosed —— 可插拔的沙盒逃逸后端
//
//  整套设计里最贴近 LSPosed 的部分：正如 LSPosed 把「不同 ART 版本的 hook 机制」
//  藏在统一接口后面，这里把「不同的沙盒逃逸链」抽象成一组 provider。
//  ISBBridge 把注册进来的 provider 按 priority 从高到低排序，对每个 path 依次
//  canHandlePath: 过滤 + grantPath: 尝试，命中后再由门面统一做 openable 校验。
//
//  新增一条逃逸链 = 新写一个 ISBEscapeProvider 并 registerProvider:，核心代码不改。
//

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// grantPath: 失败时的返回值（句柄恒 < 0）。
static const int64_t ISBGrantFailed = -1;

@protocol ISBEscapeProvider <NSObject>

/// 诊断用稳定标识，如 @"hotd0g-photos" / @"hotd0g-fid" / @"worse_query"。
/// 命中后门面会把它记入 ISBScope.routeUsed —— 因此 provider 无需在返回值里重复带路由。
@property (nonatomic, readonly) NSString *identifier;

/// 优先级，数值越大越先尝试。内置约定：photos=100、fid=90、worse_query=10。
@property (nonatomic, readonly) NSInteger priority;

/// 该 provider 是否适用于此（已归一化的）路径。
/// 例：hotd0g-photos 只接受 /private/var/mobile/Containers/ 之下的路径。
- (BOOL)canHandlePath:(NSString *)normalizedPath;

/// 发起授权，返回已消费的 sandbox extension 句柄；失败返回 ISBGrantFailed。
/// 实现内部不做 openable 校验（交给门面统一做），只负责申请句柄。
- (int64_t)grantPath:(NSString *)normalizedPath;

@optional
/// 释放句柄。缺省下 IoSBosed 全程持有句柄（进程内复用，与现状一致），一般无需实现。
- (void)releaseHandle:(int64_t)handle;

@end

#pragma mark - 内置 provider（封装现有 ZBBackend.grantAccess: 的三段逻辑）

/// hotd0g PhotosFileProvider 相对穿越路由。仅接受 Containers 子树（及 /var/mobile 下）。
@interface ISBHotd0gPhotosProvider : NSObject <ISBEscapeProvider>
@end

/// hotd0g LocalStorage fid=<inode> 路由。Containers 子树已被 photos 覆盖，这里跳过。
@interface ISBHotd0gFidProvider : NSObject <ISBEscapeProvider>
@end

/// worse_query App Group 回退路由（iOS 27.3 beta2 起已被修补，仅作兜底）。
/// 需要可用的 App Group 容器；候选 group 由门面注入。
@interface ISBWorseQueryProvider : NSObject <ISBEscapeProvider>
@property (nonatomic, copy) NSArray<NSString *> *candidateGroups;
@end

NS_ASSUME_NONNULL_END
