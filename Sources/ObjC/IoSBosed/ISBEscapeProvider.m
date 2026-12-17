//
//  ISBEscapeProvider.m
//  IoSBosed —— 三个内置逃逸 provider（实现 · S2）
//
//  由 ZBBackend.grantAccess: 的三段逻辑原样搬运而来，逐字节保持行为等价：
//    * 每个 grantPath: 内部自带 openable 校验，拿不到可打开的句柄就按各自方式释放并失败；
//    * 门面（ISBBridge）只负责按 priority 依次 canHandlePath: + grantPath:，命中即缓存。
//  原来「photos → fid → worse_query，每步都做 openable 校验」的顺序与语义因此完全不变。
//

#import "ISBEscapeProvider.h"
#import "ISBBridge.h"
#import "ZBBackend.h"          // ZBDebugLog / ZBNormalizePath
#import "Hotd0gShim.h"         // hd_photos_grant / hd_fid_grant / hd_set_logger
#import "worse_query_legacy.h" // worse_query_legacy / _release
#import <fcntl.h>
#import <unistd.h>
#import <sys/stat.h>

extern int sandbox_extension_release(int64_t handle);

#pragma mark - 共享辅助

/// 与原 ZBBackend.ZBPathIsOpenable 完全一致：能以只读打开（文件或目录）即视为授权生效。
static BOOL ISBPathIsOpenable(NSString *path) {
    int fd = open(path.fileSystemRepresentation, O_RDONLY | O_CLOEXEC);
    if (fd >= 0) { close(fd); return YES; }
    struct stat st;
    if (lstat(path.fileSystemRepresentation, &st) == 0 && S_ISDIR(st.st_mode)) {
        fd = open(path.fileSystemRepresentation, O_RDONLY | O_DIRECTORY | O_CLOEXEC);
        if (fd >= 0) { close(fd); return YES; }
    }
    return NO;
}

/// hotd0g 日志桥接只需装一次（原 ZBBackend.setupHotd0gLocked）。
static void ISBEnsureHotd0gLogger(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        hd_set_logger(^(NSString *line) {
            if (line.length) NSLog(@"[ZB] [hotd0g] %@", line);
        });
    });
}

static BOOL ISBUnderContainers(NSString *path) {
    return [path hasPrefix:@"/private/var/mobile/Containers"] ||
           [path isEqualToString:@"/private/var/mobile/Containers"];
}
static BOOL ISBUnderMobile(NSString *path) {
    return [path hasPrefix:@"/private/var/mobile/"];
}

#pragma mark - hotd0g PhotosFileProvider

@implementation ISBHotd0gPhotosProvider

- (NSString *)identifier { return @"hotd0g-photos"; }
- (NSInteger)priority   { return 100; }

- (BOOL)canHandlePath:(NSString *)path {
    // 原条件：underMobile || !underContainers。
    return ISBUnderMobile(path) || !ISBUnderContainers(path);
}

- (int64_t)grantPath:(NSString *)path {
    ISBEnsureHotd0gLogger();
    NSDictionary *p = hd_photos_grant(path);
    int64_t ph = [p[@"scopeHandle"] longLongValue];
    if ([p[@"ok"] boolValue] && ph >= 0) {
        if (ISBPathIsOpenable(path)) {
            ZBDebugLog(@"route=hotd0g-photos path=%@ handle=%lld", path, (long long)ph);
            return ph;
        }
        ZBDebugLog(@"hotd0g-photos handle=%lld 但无法打开 path=%@，继续尝试", (long long)ph, path);
        [self releaseHandle:ph];
    } else {
        ZBDebugLog(@"hotd0g-photos refused path=%@ (%@)", path, p[@"error"] ?: p[@"state"] ?: @"?");
    }
    return ISBGrantFailed;
}

- (void)releaseHandle:(int64_t)handle { sandbox_extension_release(handle); }

@end

#pragma mark - hotd0g LocalStorage fid

@implementation ISBHotd0gFidProvider

- (NSString *)identifier { return @"hotd0g-fid"; }
- (NSInteger)priority   { return 90; }

- (BOOL)canHandlePath:(NSString *)path {
    // 原条件：!underContainers && (underMobile || !underContainers) ≡ !underContainers。
    return !ISBUnderContainers(path);
}

- (int64_t)grantPath:(NSString *)path {
    ISBEnsureHotd0gLogger();
    NSDictionary *f = hd_fid_grant(path);
    int64_t fh = [f[@"handle"] longLongValue];
    if ([f[@"ok"] boolValue] && fh >= 0) {
        if (ISBPathIsOpenable(path)) {
            ZBDebugLog(@"route=hotd0g-fid path=%@ handle=%lld", path, (long long)fh);
            return fh;
        }
        ZBDebugLog(@"hotd0g-fid handle=%lld 但无法打开 path=%@（%@），继续尝试", (long long)fh, path, f[@"detail"] ?: @"?");
        [self releaseHandle:fh];
    } else {
        ZBDebugLog(@"hotd0g-fid refused path=%@ (%@)", path, f[@"detail"] ?: f[@"stage"] ?: @"?");
    }
    return ISBGrantFailed;
}

- (void)releaseHandle:(int64_t)handle { sandbox_extension_release(handle); }

@end

#pragma mark - worse_query App Group 回退

@implementation ISBWorseQueryProvider

- (NSString *)identifier { return @"worse_query"; }
- (NSInteger)priority   { return 10; }

- (BOOL)canHandlePath:(NSString *)path { return YES; }

/// wcduoglass 优先，其余随后（原 ZBBackend.candidateGroups 的顺序）。
- (NSArray<NSString *> *)groups {
    if (_candidateGroups.count) return _candidateGroups;
    NSMutableArray<NSString *> *out = [NSMutableArray array];
    NSArray<NSString *> *groups = [ISBBridge.shared entitledAppGroups];
    for (NSString *g in groups) {
        if ([g rangeOfString:@"wcduoglass" options:NSCaseInsensitiveSearch].location != NSNotFound)
            [out addObject:g];
    }
    for (NSString *g in groups) {
        if (![out containsObject:g]) [out addObject:g];
    }
    return out;
}

- (int64_t)grantPath:(NSString *)path {
    NSArray<NSString *> *groups = [self groups];
    for (NSString *group in groups) {
        for (int alt = 0; alt <= 1; alt++) {
            int64_t wh = worse_query_legacy(path, group, alt != 0, false);
            if (wh >= 0) {
                if (ISBPathIsOpenable(path)) {
                    ZBDebugLog(@"route=worse_query group=%@ alt=%d path=%@ handle=%lld", group, alt, path, (long long)wh);
                    return wh;
                }
                ZBDebugLog(@"worse_query handle=%lld 但无法打开 path=%@，继续尝试", (long long)wh, path);
                [self releaseHandle:wh];
            } else {
                ZBDebugLog(@"worse_query failed group=%@ alt=%d path=%@ ret=%lld", group, alt, path, (long long)wh);
            }
        }
    }
    return ISBGrantFailed;
}

- (void)releaseHandle:(int64_t)handle { worse_query_legacy_release(handle); }

@end
