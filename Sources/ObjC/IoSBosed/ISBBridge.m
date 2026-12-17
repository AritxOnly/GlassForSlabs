//
//  ISBBridge.m
//  IoSBosed —— 稳定门面（实现 · S2）
//
//  门面现在是「选路 + 授权缓存」的唯一归属：openPath: 做归一化、缓存命中、祖先授权复用，
//  然后按 priority 遍历已装配的 provider（canHandlePath: + grantPath:），命中即缓存返回。
//  这段逻辑连同三个内置 provider，逐字节对应原 ZBBackend.grantAccess:；ZBBackend.grantAccess:
//  在本切片退化为对本门面的委托，现存调用点一行不改、行为等价。
//
//  容器定位 / App Group 仍委托 ZBBackend（它们不属于逃逸路由，留待后续切片按需迁移）。
//

#import "ISBBridge.h"
#import "ZBBackend.h"   // ZBNormalizePath / 容器定位 / App Group 委托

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
    dispatch_once_t _assembleOnce;

    id _cacheToken;                                     // @synchronized 令牌
    NSMutableDictionary<NSString *, NSNumber *> *_grantCache;   // path -> handle(>=0)
    NSMutableArray<NSString *> *_grantedPaths;          // 已授权路径（供子路径复用）
    NSMutableArray<NSString *> *_refused;               // 记录被拒（不短路，保持原语义）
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
        _cacheToken = [NSObject new];
        _grantCache = [NSMutableDictionary dictionary];
        _grantedPaths = [NSMutableArray array];
        _refused = [NSMutableArray array];
    }
    return self;
}

#pragma mark Provider 装配

- (void)registerProvider:(id<ISBEscapeProvider>)provider {
    if (!provider) return;
    @synchronized (_providers) {
        [_providers addObject:provider];
        [_providers sortUsingComparator:^NSComparisonResult(id<ISBEscapeProvider> a,
                                                            id<ISBEscapeProvider> b) {
            NSInteger pa = a.priority, pb = b.priority;
            if (pa == pb) return NSOrderedSame;
            return pa > pb ? NSOrderedAscending : NSOrderedDescending;   // priority 降序
        }];
    }
}

- (NSArray<id<ISBEscapeProvider>> *)providers {
    [self ensureBuiltinProviders];
    @synchronized (_providers) {
        return [_providers copy];
    }
}

/// 首次使用时装配三个内置 provider（photos=100 / fid=90 / worse_query=10）。
- (void)ensureBuiltinProviders {
    dispatch_once(&_assembleOnce, ^{
        [self registerProvider:[ISBHotd0gPhotosProvider new]];
        [self registerProvider:[ISBHotd0gFidProvider new]];
        [self registerProvider:[ISBWorseQueryProvider new]];
    });
}

#pragma mark 授权

- (ISBScope *)openPath:(NSString *)rawPath {
    NSString *path = ZBNormalizePath(rawPath);
    if (path.length == 0) return nil;
    [self ensureBuiltinProviders];

    @synchronized (_cacheToken) {
        NSNumber *cached = _grantCache[path];
        if (cached) {
            return [[ISBScope alloc] initWithPath:path route:@"cache" handle:cached.longLongValue];
        }
        // 已有祖先目录的授权（sandbox extension 覆盖整棵子树）时直接复用。
        for (NSInteger i = (NSInteger)_grantedPaths.count - 1; i >= 0; i--) {
            NSString *granted = _grantedPaths[(NSUInteger)i];
            NSString *prefix = [granted hasSuffix:@"/"] ? granted : [granted stringByAppendingString:@"/"];
            if ([path isEqualToString:granted] || [path hasPrefix:prefix]) {
                NSNumber *h = _grantCache[granted];
                if (h && h.longLongValue >= 0)
                    return [[ISBScope alloc] initWithPath:path route:@"ancestor" handle:h.longLongValue];
            }
        }

        for (id<ISBEscapeProvider> provider in self.providers) {
            if (![provider canHandlePath:path]) continue;
            int64_t handle = [provider grantPath:path];
            if (handle >= 0) {
                _grantCache[path] = @(handle);
                [_grantedPaths addObject:path];
                return [[ISBScope alloc] initWithPath:path route:provider.identifier handle:handle];
            }
        }

        ZBDebugLog(@"grant failed path=%@ (providers=%lu)", path, (unsigned long)self.providers.count);
        [_refused addObject:path];
        return nil;
    }
}

- (BOOL)canAccessPath:(NSString *)path {
    return [self openPath:path] != nil;
}

#pragma mark 容器定位（委托 ZBBackend）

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

#pragma mark App Group（委托 ZBBackend）

- (NSArray<NSString *> *)entitledAppGroups { return [ZBBackend.shared entitledAppGroups]; }
- (NSString *)resolvedAppGroup { return [ZBBackend.shared resolvedAppGroup]; }

#pragma mark 诊断

- (NSString *)diagnostic {
    return [NSString stringWithFormat:@"IoSBosed(S2) providers=%lu · %@",
            (unsigned long)self.providers.count, [ZBBackend.shared diagnostic]];
}

@end
