//
//  ISBBridge.m
//  IoSBosed —— 稳定门面（实现 · S1 薄壳版）
//
//  本版（迁移切片 S1）策略：门面对外提供 IoSBosed 的稳定 API，内部直接转调现有
//  ZBBackend，逻辑零改动、行为完全等价。provider 注册表已就位但尚未接入路由——
//  把 grantAccess: 的三段逻辑真正搬进 ISBEscapeProvider、并由门面遍历 providers
//  选路，是下一切片（S2）的事。届时本文件只改 openPath: 的内部实现，接口不变。
//

#import "ISBBridge.h"
#import "ZBBackend.h"

#pragma mark - ISBScope

@interface ISBScope ()
- (instancetype)initWithPath:(NSString *)path route:(NSString *)route handle:(int64_t)handle;
@end

@implementation ISBScope

- (instancetype)initWithPath:(NSString *)path route:(NSString *)route handle:(int64_t)handle {
    if ((self = [super init])) {
        _path = [path copy];
        _routeUsed = [route copy];
        _handle = handle;
    }
    return self;
}

- (NSString *)description {
    return [NSString stringWithFormat:@"<ISBScope route=%@ handle=%lld path=%@>",
            _routeUsed, (long long)_handle, _path];
}

@end

#pragma mark - ISBBridge

@implementation ISBBridge {
    NSMutableArray<id<ISBEscapeProvider>> *_providers;
}

+ (instancetype)shared {
    static ISBBridge *inst;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ inst = [ISBBridge new]; });
    return inst;
}

- (instancetype)init {
    if ((self = [super init])) {
        _providers = [NSMutableArray array];
    }
    return self;
}

#pragma mark Provider 装配

- (void)registerProvider:(id<ISBEscapeProvider>)provider {
    if (!provider) return;
    @synchronized (_providers) {
        [_providers addObject:provider];
        // 按 priority 降序：数值大者先尝试。
        [_providers sortUsingComparator:^NSComparisonResult(id<ISBEscapeProvider> a,
                                                            id<ISBEscapeProvider> b) {
            NSInteger pa = a.priority, pb = b.priority;
            if (pa == pb) return NSOrderedSame;
            return pa > pb ? NSOrderedAscending : NSOrderedDescending;
        }];
    }
}

- (NSArray<id<ISBEscapeProvider>> *)providers {
    @synchronized (_providers) {
        return [_providers copy];
    }
}

#pragma mark 授权

- (ISBScope *)openPath:(NSString *)path {
    if (path.length == 0) return nil;
    int64_t handle = [ZBBackend.shared grantAccess:path];
    if (handle < 0) return nil;
    // S1：路由归因统一记为 zbbackend；S2 provider 拆分后换成命中 provider 的 identifier。
    return [[ISBScope alloc] initWithPath:ZBNormalizePath(path) route:@"zbbackend" handle:handle];
}

- (BOOL)canAccessPath:(NSString *)path {
    if (path.length == 0) return NO;
    return [ZBBackend.shared grantAccess:path] >= 0;
}

#pragma mark 容器定位

- (NSString *)containerForBundle:(NSString *)bundleID log:(ISBLog *)log {
    NSMutableString *scratch = log ? [NSMutableString string] : nil;
    NSString *container = [ZBBackend.shared containerForBundle:bundleID log:scratch];
    if (log && scratch.length) [log appendRaw:scratch];
    return container;
}

- (NSString *)fastContainerForBundle:(NSString *)bundleID log:(ISBLog *)log {
    NSMutableString *scratch = log ? [NSMutableString string] : nil;
    NSString *container = [ZBBackend.shared fastContainerForBundle:bundleID log:scratch];
    if (log && scratch.length) [log appendRaw:scratch];
    return container;
}

#pragma mark App Group

- (NSArray<NSString *> *)entitledAppGroups {
    return [ZBBackend.shared entitledAppGroups];
}

- (NSString *)resolvedAppGroup {
    return [ZBBackend.shared resolvedAppGroup];
}

#pragma mark 诊断

- (NSString *)diagnostic {
    return [NSString stringWithFormat:@"IoSBosed(S1) providers=%lu · %@",
            (unsigned long)self.providers.count, [ZBBackend.shared diagnostic]];
}

@end
