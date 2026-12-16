//
//  ZBBackend.m
//  直板也要玻璃
//
//  混合沙盒访问：hotd0g 路由（PhotosFileProvider 相对穿越 / LocalStorage fid= inode），
//  其余路径回退到 worse_query。hotd0g 由 Simon Münch 编写（GPL-3.0-or-later），
//  worse_query 由 Taj C 编写（GPL-3.0-or-later）。
//

#import "ZBBackend.h"
#import "Hotd0gShim.h"
#import "worse_query_legacy.h"

#import <objc/message.h>
#import <dlfcn.h>
#import <xpc/xpc.h>
#import <sys/stat.h>
#import <sys/fsgetpath.h>
#include <sys/syscall.h>
#ifndef SYS_fsgetpath
#define SYS_fsgetpath 557
#endif
/// 直接调 fsgetpath() 的 libc 包装在 iOS 上可能是陷阱桩（SIGTRAP），改用裸系统调用。
static long ZBFSGetPath(char *buf, size_t len, fsid_t fsid, uint64_t objid) {
    return syscall(SYS_fsgetpath, buf, len, &fsid, objid);
}
#import <sys/mount.h>
#import <fcntl.h>
#import <unistd.h>
#import <errno.h>
#import <string.h>
#import <time.h>
#import <stdarg.h>

static NSString *const kZBTag = @"[ZB]";
extern int sandbox_extension_release(int64_t handle);

void ZBDebugLog(NSString *fmt, ...) {
    va_list ap;
    va_start(ap, fmt);
    NSString *line = [[NSString alloc] initWithFormat:fmt arguments:ap];
    va_end(ap);
    static NSRecursiveLock *logLock;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ logLock = [NSRecursiveLock new]; });
    [logLock lock];
    NSDateFormatter *df = [NSDateFormatter new];
    df.dateFormat = @"HH:mm:ss.SSS";
    df.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
    NSString *prefix = [df stringFromDate:[NSDate date]];
    NSString *path = [[NSHomeDirectory() stringByAppendingPathComponent:@"Documents"] stringByAppendingPathComponent:@"zb_debug.log"];
    NSString *text = [NSString stringWithFormat:@"[%@] %@\n", prefix, line];
    NSFileHandle *fh = [NSFileHandle fileHandleForWritingAtPath:path];
    if (!fh) {
        [[NSFileManager defaultManager] createFileAtPath:path contents:nil attributes:nil];
        fh = [NSFileHandle fileHandleForWritingAtPath:path];
    }
    if (fh) {
        @try {
            [fh seekToEndOfFile];
            [fh writeData:[text dataUsingEncoding:NSUTF8StringEncoding]];
        } @catch (__unused NSException *e) {}
        [fh closeFile];
    }
    [logLock unlock];
    NSLog(@"%@ %@", kZBTag, line);
}

@implementation ZBBackend {
    NSRecursiveLock *_lock;
    NSMutableSet<NSString *> *_refused;
    NSMutableDictionary<NSString *, NSNumber *> *_grantCache;
    NSMutableArray<NSString *> *_grantedPaths;
    NSMutableDictionary<NSString *, NSString *> *_containerCache;
    BOOL _hotd0gReady;
}

+ (instancetype)shared {
    static ZBBackend *inst;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ inst = [ZBBackend new]; });
    return inst;
}

- (instancetype)init {
    if ((self = [super init])) {
        _lock = [NSRecursiveLock new];
        _refused = [NSMutableSet new];
        _grantCache = [NSMutableDictionary new];
        _grantedPaths = [NSMutableArray new];
        _containerCache = [NSMutableDictionary new];
    }
    return self;
}

- (void)setupHotd0gLocked {
    if (_hotd0gReady) return;
    _hotd0gReady = YES;
    hd_set_logger(^(NSString *line) {
        if (line.length) {
            NSLog(@"%@ [hotd0g] %@", kZBTag, line);
        }
    });
}

#pragma mark - App Groups

- (NSArray<NSString *> *)entitledAppGroups {
    NSMutableArray<NSString *> *groups = [NSMutableArray array];
    dlopen("/System/Library/Frameworks/Security.framework/Security", RTLD_LAZY | RTLD_LOCAL);
    // SecTaskCreateFromSelf(CFAllocatorRef) 与 SecTaskCopyValueForEntitlement(SecTaskRef, CFStringRef, CFErrorRef*)：
    // 函数指针签名必须完全一致，否则寄存器传入垃圾会在 CoreFoundation 内触发 SIGTRAP。
    typedef void *(*create_fn)(CFAllocatorRef);
    typedef CFTypeRef (*copy_fn)(void *, CFStringRef, CFErrorRef *);
    create_fn create = (create_fn)dlsym(RTLD_DEFAULT, "SecTaskCreateFromSelf");
    copy_fn copy = (copy_fn)dlsym(RTLD_DEFAULT, "SecTaskCopyValueForEntitlement");
    if (!create || !copy) return groups;
    void *task = create(kCFAllocatorDefault);
    if (!task) return groups;
    CFTypeRef value = copy(task, CFSTR("com.apple.security.application-groups"), NULL);
    if (value && CFGetTypeID(value) == CFArrayGetTypeID()) {
        for (id item in (__bridge_transfer NSArray *)value) {
            if ([item isKindOfClass:NSString.class] && [item length]) [groups addObject:item];
        }
    } else if (value) {
        CFRelease(value);
    }
    CFRelease(task);
    return groups;
}

- (NSString *)resolvedAppGroup {
    // 玻璃助手验证可用的是 group.com.example.wcduoglass（worse_query 需要真实的 App Group
    // 容器，自定义名称的 group.com.vct.glassforslabs 在重签后通常并不存在）。
    NSArray<NSString *> *groups = [self entitledAppGroups];
    for (NSString *g in groups) {
        if ([g rangeOfString:@"wcduoglass" options:NSCaseInsensitiveSearch].location != NSNotFound) return g;
    }
    return groups.firstObject;
}

- (NSArray<NSString *> *)candidateGroups {
    NSMutableArray<NSString *> *out = [NSMutableArray array];
    NSArray<NSString *> *groups = [self entitledAppGroups];
    for (NSString *g in groups) {
        if ([g rangeOfString:@"wcduoglass" options:NSCaseInsensitiveSearch].location != NSNotFound) [out addObject:g];
    }
    for (NSString *g in groups) {
        if (![out containsObject:g]) [out addObject:g];
    }
    return out;
}

- (NSString *)diagnostic {
    NSArray<NSString *> *groups = [self entitledAppGroups];
    NSString *group = [self resolvedAppGroup];
    return [NSString stringWithFormat:@"groups=%@ resolved=%@", groups.count ? [groups componentsJoinedByString:@","] : @"(none)", group ?: @"(none)"];
}

#pragma mark - Grant

static NSString *ZBNorm(NSString *path) {
    if (![path isKindOfClass:NSString.class] || path.length == 0) return @"";
    if ([path isEqualToString:@"/var"]) return @"/private/var";
    if ([path hasPrefix:@"/var/"]) return [@"/private" stringByAppendingString:path];
    return path;
}

static BOOL ZBPathIsOpenable(NSString *path) {
    int fd = open(path.fileSystemRepresentation, O_RDONLY | O_CLOEXEC);
    if (fd >= 0) { close(fd); return YES; }
    struct stat st;
    if (lstat(path.fileSystemRepresentation, &st) == 0 && S_ISDIR(st.st_mode)) {
        fd = open(path.fileSystemRepresentation, O_RDONLY | O_DIRECTORY | O_CLOEXEC);
        if (fd >= 0) { close(fd); return YES; }
    }
    return NO;
}

- (int64_t)grantAccess:(NSString *)rawPath {
    NSString *path = ZBNorm(rawPath);
    if (!path.length) return -1;
    @synchronized (_lock) {
        NSNumber *cached = _grantCache[path];
        if (cached) return cached.longLongValue;
        // 已有祖先目录的授权（sandbox extension 覆盖整棵子树）时直接复用，避免对受保护子路径再次使用 worse_query。
        for (NSInteger i = (NSInteger)_grantedPaths.count - 1; i >= 0; i--) {
            NSString *granted = _grantedPaths[(NSUInteger)i];
            NSString *prefix = [granted hasSuffix:@"/"] ? granted : [granted stringByAppendingString:@"/"];
            if ([path isEqualToString:granted] || [path hasPrefix:prefix]) {
                NSNumber *h = _grantCache[granted];
                if (h && h.longLongValue >= 0) return h.longLongValue;
            }
        }
        [self setupHotd0gLocked];

        BOOL underContainers = [path hasPrefix:@"/private/var/mobile/Containers"] || [path isEqualToString:@"/private/var/mobile/Containers"];
        BOOL underMedia = [path hasPrefix:@"/private/var/mobile/Media"] || [path isEqualToString:@"/private/var/mobile/Media"];
        BOOL underMobile = [path hasPrefix:@"/private/var/mobile/"];

        // 参考 WCLab：hotd0g 为默认通道（不依赖 App Group，在 iOS 27.3 上仍有效），
        // worse_query 在 27.3 beta 2 起已被修补，仅作为回退。
        // 1) hotd0g PhotosFileProvider 路由
        if (underMobile || !underContainers) {
            NSDictionary *p = hd_photos_grant(path);
            int64_t ph = [p[@"scopeHandle"] longLongValue];
            if ([p[@"ok"] boolValue] && ph >= 0) {
                if (ZBPathIsOpenable(path)) {
                    ZBDebugLog(@"route=hotd0g-photos path=%@ handle=%lld", path, (long long)ph);
                    _grantCache[path] = @(ph);
                    [_grantedPaths addObject:path];
                    return ph;
                }
                ZBDebugLog(@"hotd0g-photos handle=%lld 但无法打开 path=%@，继续尝试", (long long)ph, path);
                sandbox_extension_release(ph);
            } else {
                ZBDebugLog(@"hotd0g-photos refused path=%@ (%@)", path, p[@"error"] ?: p[@"state"] ?: @"?");
            }
        }

        // 2) hotd0g fid（LocalStorage inode 命名空间）
        // Containers 子树已由 PhotosFileProvider 覆盖；fid 在这里常卡 10s 后仍被拒，直接跳过。
        if (!underContainers && (underMobile || !underContainers)) {
            NSDictionary *f = hd_fid_grant(path);
            int64_t fh = [f[@"handle"] longLongValue];
            if ([f[@"ok"] boolValue] && fh >= 0) {
                if (ZBPathIsOpenable(path)) {
                    ZBDebugLog(@"route=hotd0g-fid path=%@ handle=%lld", path, (long long)fh);
                    _grantCache[path] = @(fh);
                    [_grantedPaths addObject:path];
                    return fh;
                }
                ZBDebugLog(@"hotd0g-fid handle=%lld 但无法打开 path=%@（%@），继续尝试", (long long)fh, path, f[@"detail"] ?: @"?");
                sandbox_extension_release(fh);
            } else {
                ZBDebugLog(@"hotd0g-fid refused path=%@ (%@)", path, f[@"detail"] ?: f[@"stage"] ?: @"?");
            }
        }

        // 3) worse_query 回退（App Group 方案）
        NSArray<NSString *> *groups = [self candidateGroups];
        for (NSString *group in groups) {
            for (int alt = 0; alt <= 1; alt++) {
                int64_t wh = worse_query_legacy(path, group, alt != 0, false);
                if (wh >= 0) {
                    if (ZBPathIsOpenable(path)) {
                        ZBDebugLog(@"route=worse_query group=%@ alt=%d path=%@ handle=%lld", group, alt, path, (long long)wh);
                        _grantCache[path] = @(wh);
                        [_grantedPaths addObject:path];
                        return wh;
                    }
                    ZBDebugLog(@"worse_query handle=%lld 但无法打开 path=%@，继续尝试", (long long)wh, path);
                    worse_query_legacy_release(wh);
                } else {
                    ZBDebugLog(@"worse_query failed group=%@ alt=%d path=%@ ret=%lld", group, alt, path, (long long)wh);
                }
            }
        }

        ZBDebugLog(@"grant failed path=%@ (groups=%@)", path, groups.count ? [groups componentsJoinedByString:@","] : @"(none)");
        [_refused addObject:path];
        return -1;
    }
}

- (void)releaseAccess:(int64_t)handle {
    // 授权句柄在进程生命周期内复用（缓存），避免上游函数提前释放后导致后续读失败。
    (void)handle;
}

#pragma mark - Container discovery

static NSString *ZBContainerFromProxy(NSString *bundleID, NSMutableString *log) {
    dlopen("/System/Library/Frameworks/CoreServices.framework/CoreServices", RTLD_LAZY | RTLD_LOCAL);
    Class proxyClass = NSClassFromString(@"LSApplicationProxy");
    SEL sel = NSSelectorFromString(@"applicationProxyForIdentifier:");
    if (!proxyClass || ![proxyClass respondsToSelector:sel]) {
        [log appendString:@"LSApplicationProxy 不可用\n"];
        return nil;
    }
    id proxy = ((id (*)(id, SEL, NSString *))objc_msgSend)(proxyClass, sel, bundleID);
    if (!proxy) {
        [log appendFormat:@"LSApplicationProxy 未找到 %@\n", bundleID];
        return nil;
    }
    for (NSString *key in @[@"dataContainerURL", @"containerURL", @"bundleURL"]) {
        SEL getter = NSSelectorFromString(key);
        if (![proxy respondsToSelector:getter]) continue;
        id value = ((id (*)(id, SEL))objc_msgSend)(proxy, getter);
        NSString *path = nil;
        if ([value isKindOfClass:NSURL.class]) path = ((NSURL *)value).path;
        else if ([value isKindOfClass:NSString.class]) path = value;
        path = ZBNorm(path);
        if (!path.length) continue;
        [log appendFormat:@"LSApplicationProxy.%@ = %@\n", key, path];
        if ([path hasPrefix:@"/private/var/mobile/Containers/Data/Application/"] ||
            [path hasPrefix:@"/private/var/containers/Data/Application/"]) return path;
    }
    return nil;
}

typedef void *(*q_create_fn)(void);
typedef void (*q_set_class_fn)(void *, uint64_t);
typedef void (*q_set_identifiers_fn)(void *, xpc_object_t);
typedef void (*q_set_flags_fn)(void *, uint64_t);
typedef void *(*q_get_one_fn)(void *);
typedef const char *(*q_obj_path_fn)(void *);
typedef void (*q_free_fn)(void *);

static NSString *ZBContainerFromQuery(NSString *bundleID, NSMutableString *log) {
    void *mgr = dlopen("/usr/lib/system/libsystem_containermanager.dylib", RTLD_NOW | RTLD_LOCAL);
    if (!mgr) return nil;
    q_create_fn create = (q_create_fn)dlsym(mgr, "container_query_create");
    q_set_class_fn setClass = (q_set_class_fn)dlsym(mgr, "container_query_set_class");
    q_set_identifiers_fn setIDs = (q_set_identifiers_fn)dlsym(mgr, "container_query_set_identifiers");
    q_set_flags_fn setFlags = (q_set_flags_fn)dlsym(mgr, "container_query_operation_set_flags");
    q_get_one_fn getOne = (q_get_one_fn)dlsym(mgr, "container_query_get_single_result");
    q_obj_path_fn getPath = (q_obj_path_fn)dlsym(mgr, "container_object_get_path");
    q_free_fn freeQuery = (q_free_fn)dlsym(mgr, "container_query_free");
    if (!create || !setClass || !setIDs || !setFlags || !getOne || !getPath || !freeQuery) {
        dlclose(mgr);
        return nil;
    }
    NSString *found = nil;
    for (uint64_t cls = 0; cls <= 32 && !found; ++cls) {
        void *q = create();
        if (!q) continue;
        setClass(q, cls);
        setIDs(q, xpc_string_create(bundleID.UTF8String));
        setFlags(q, 0x100000000ULL);
        void *obj = getOne(q);
        const char *raw = obj ? getPath(obj) : NULL;
        NSString *path = ZBNorm(raw ? [NSString stringWithUTF8String:raw] : nil);
        freeQuery(q);
        if (path.length && ([path hasPrefix:@"/private/var/mobile/Containers/Data/Application/"] ||
                            [path hasPrefix:@"/private/var/containers/Data/Application/"])) {
            [log appendFormat:@"container_query class %llu -> %@\n", cls, path];
            found = path;
        }
    }
    dlclose(mgr);
    return found;
}

/// 读取容器元数据，确认该容器确实属于 bundleID。
- (BOOL)container:(NSString *)container belongsToBundle:(NSString *)bundleID {
    // worse_query 需要先对容器根目录 lstat 成功（容器目录元数据可见，内部文件不可见）；
    // 直接拿 metadata.plist 当 target 会被沙盒以 EPERM 拒绝（-255）。
    int64_t rootTok = [self grantAccess:container];
    NSString *metaPath = [container stringByAppendingPathComponent:@".com.apple.mobile_container_manager.metadata.plist"];
    NSData *d = ZBReadData(metaPath, nil);
    if (!d.length && rootTok >= 0) d = [NSData dataWithContentsOfFile:metaPath];
    NSDictionary *meta = d.length ? [NSPropertyListSerialization propertyListWithData:d options:0 format:NULL error:nil] : nil;
    if ([meta isKindOfClass:NSDictionary.class]) {
        id ident = meta[@"MCMMetadataIdentifier"];
        if ([ident isKindOfClass:NSString.class]) {
            ZBDebugLog(@"container identity %@ => %@", container, ident);
            return [(NSString *)ident isEqualToString:bundleID];
        }
    }
    // 兜底：容器内存在该 bundle 自己的偏好文件（根授权后可读）。
    NSString *prefs = [container stringByAppendingPathComponent:
                       [NSString stringWithFormat:@"Library/Preferences/%@.plist", bundleID]];
    struct stat st;
    if (rootTok >= 0 && lstat(prefs.fileSystemRepresentation, &st) == 0) return YES;
    // 无法读取元数据时，信任 inode 路径匹配（路径里已包含 bundleID），避免误杀导致 20 秒超时。
    ZBDebugLog(@"container identity unreadable %@ rootTok=%lld；按 inode 匹配接受", container, (long long)rootTok);
    return YES;
}

static NSString *ZBContainerFromInodeScan(NSString *bundleID, NSMutableString *log, NSTimeInterval budget) {
    struct statfs volume;
    if (statfs(NSHomeDirectory().fileSystemRepresentation, &volume) != 0) return nil;
    uint64_t top = 0;
    NSString *probe = [NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString];
    int fd = open(probe.fileSystemRepresentation, O_CREAT | O_EXCL | O_WRONLY | O_CLOEXEC, 0600);
    if (fd >= 0) {
        struct stat st;
        if (fstat(fd, &st) == 0) top = st.st_ino;
        close(fd);
        unlink(probe.fileSystemRepresentation);
    }
    const uint64_t margin = 262144, fallbackTop = 40000000;
    uint64_t start = top ? top + margin : fallbackTop;
    ZBDebugLog(@"inode scan bundle=%@ top=%llu start=%llu budget=%.1f", bundleID, top, start, budget);
    [log appendFormat:@"inode 扫描：top=%llu，从 %llu 向下\n", top, start];
    char path[PATH_MAX];
    NSTimeInterval began = NSProcessInfo.processInfo.systemUptime;
    NSMutableSet<NSString *> *tried = [NSMutableSet set];
    uint64_t scanned = 0;
    for (uint64_t inode = start; inode >= 16; --inode) {
        if ((inode & 2047) == 0 && NSProcessInfo.processInfo.systemUptime - began > budget) {
            ZBDebugLog(@"inode scan timeout scanned=%llu last=%llu", scanned, inode);
            [log appendFormat:@"inode 扫描超时（已扫 %llu 个）\n", scanned];
            break;
        }
        scanned++;
        if (ZBFSGetPath(path, sizeof(path), volume.f_fsid, inode) <= 0) continue;
        if (!strstr(path, "Containers/Data/Application/")) continue;
        if (!strstr(path, bundleID.UTF8String)) continue;
        NSString *full = ZBNorm([NSString stringWithUTF8String:path]);
        NSArray<NSString *> *parts = [full componentsSeparatedByString:@"/"];
        NSUInteger idx = [parts indexOfObject:@"Application"];
        if (idx == NSNotFound || idx + 1 >= parts.count) continue;
        NSString *uuid = parts[idx + 1];
        if (![[NSUUID alloc] initWithUUIDString:uuid]) continue;
        NSString *container = [@"/private/var/mobile/Containers/Data/Application" stringByAppendingPathComponent:uuid];
        if ([full hasPrefix:@"/private/var/containers/Data/Application/"]) {
            container = [@"/private/var/containers/Data/Application" stringByAppendingPathComponent:uuid];
        }
        if ([tried containsObject:container]) continue;
        [tried addObject:container];
        [log appendFormat:@"inode %llu -> %@\n", inode, full];
        if ([ZBBackend.shared container:container belongsToBundle:bundleID]) {
            ZBDebugLog(@"inode scan hit inode=%llu path=%@ container=%@ scanned=%llu", inode, full, container, scanned);
            [log appendFormat:@"inode 扫描命中：%@（扫描 %llu 个 inode，用 %.2fs）\n", container, scanned, NSProcessInfo.processInfo.systemUptime - began];
            return container;
        }
        ZBDebugLog(@"inode candidate mismatch %@ path=%@", container, full);
        [log appendFormat:@"候选容器不匹配，继续：%@\n", container];
    }
    ZBDebugLog(@"inode scan no match bundle=%@ scanned=%llu", bundleID, scanned);
    [log appendString:@"inode 扫描未命中\n"];
    return nil;
}

/// 参考 WCLab 的容器树逃逸：hotd0g 申请一次 /private/var/mobile/Containers 后，
/// 就能直接列出所有容器并读取 metadata.plist，不必每次 inode 扫描。
- (NSString *)directContainerForBundle:(NSString *)bundleID log:(NSMutableString *)log {
    static BOOL containersTreeGranted = NO;
    NSFileManager *fm = NSFileManager.defaultManager;
    const NSString *dataRoot = @"/private/var/mobile/Containers/Data/Application";
    NSArray<NSString *> *names = [fm contentsOfDirectoryAtPath:(NSString *)dataRoot error:nil];
    if (!names.count && !containersTreeGranted) {
        // hotd0g Photos 路由只接受 /private/var/mobile/Containers/ 之下的路径，直接授权 Data/Application。
        int64_t tok = [self grantAccess:(NSString *)dataRoot];
        if (tok >= 0) {
            containersTreeGranted = YES;
            names = [fm contentsOfDirectoryAtPath:(NSString *)dataRoot error:nil];
        }
        ZBDebugLog(@"containers root grant tok=%lld entries=%lu", (long long)tok, (unsigned long)names.count);
    }
    if (!names.count) return nil;
    NSString *fallback = nil;
    for (NSString *name in names) {
        if (![[NSUUID alloc] initWithUUIDString:name]) continue;
        NSString *container = [(NSString *)dataRoot stringByAppendingPathComponent:name];
        NSString *metaPath = [container stringByAppendingPathComponent:@".com.apple.mobile_container_manager.metadata.plist"];
        NSData *d = ZBReadData(metaPath, nil);
        NSDictionary *meta = d.length ? [NSPropertyListSerialization propertyListWithData:d options:0 format:NULL error:nil] : nil;
        if ([meta isKindOfClass:NSDictionary.class] &&
            [meta[@"MCMMetadataIdentifier"] isKindOfClass:NSString.class] &&
            [meta[@"MCMMetadataIdentifier"] isEqualToString:bundleID]) {
            ZBDebugLog(@"direct container %@ -> %@", bundleID, container);
            [log appendFormat:@"容器列表命中：%@\n", container];
            return container;
        }
        if (!fallback) {
            NSString *prefs = [container stringByAppendingPathComponent:
                               [NSString stringWithFormat:@"Library/Preferences/%@.plist", bundleID]];
            struct stat st;
            if (lstat(prefs.fileSystemRepresentation, &st) == 0) fallback = container;
        }
    }
    if (fallback) {
        ZBDebugLog(@"direct container (prefs) %@ -> %@", bundleID, fallback);
        return fallback;
    }
    return nil;
}

- (NSString *)fastContainerForBundle:(NSString *)bundleID log:(NSMutableString *)log {
    NSMutableString *local = log ?: [NSMutableString string];
    NSString *direct = [self directContainerForBundle:bundleID log:local];
    if (direct) return direct;
    NSString *path = ZBContainerFromProxy(bundleID, local);
    if (path) { ZBDebugLog(@"proxy container %@ -> %@", bundleID, path); return path; }
    path = ZBContainerFromQuery(bundleID, local);
    if (path) ZBDebugLog(@"query container %@ -> %@", bundleID, path);
    return path;
}

- (NSString *)containerForBundle:(NSString *)bundleID log:(NSMutableString *)log {
    NSMutableString *local = log ?: [NSMutableString string];
    NSString *cached = _containerCache[bundleID];
    if (cached.length) {
        struct stat st;
        if (lstat(cached.fileSystemRepresentation, &st) == 0) {
            ZBDebugLog(@"container cache %@ -> %@", bundleID, cached);
            return cached;
        }
        [_containerCache removeObjectForKey:bundleID];
    }
    ZBDebugLog(@"locating container for %@", bundleID);
    NSString *path = [self fastContainerForBundle:bundleID log:local];
    if (!path) path = ZBContainerFromInodeScan(bundleID, local, 20.0);
    if (path.length) _containerCache[bundleID] = path;
    ZBDebugLog(@"container %@ => %@", bundleID, path ?: @"(nil)");
    return path;
}

@end

#pragma mark - File helpers

NSString *ZBNormalizePath(NSString *path) { return ZBNorm(path); }

NSString *ZBJoinLog(NSArray<NSString *> *lines) {
    return lines.count ? [lines componentsJoinedByString:@"\n"] : @"";
}

NSData *ZBReadData(NSString *path, NSError **err) {
    int fd = open(ZBNorm(path).fileSystemRepresentation, O_RDONLY | O_CLOEXEC);
    if (fd < 0) {
        if (err) *err = [NSError errorWithDomain:NSPOSIXErrorDomain code:errno userInfo:@{NSLocalizedDescriptionKey: @(strerror(errno))}];
        return nil;
    }
    struct stat st;
    if (fstat(fd, &st) != 0) { close(fd); return nil; }
    NSMutableData *data = [NSMutableData dataWithLength:(NSUInteger)MAX(st.st_size, 0)];
    uint8_t *buf = data.mutableBytes;
    NSUInteger want = data.length, got = 0;
    while (got < want) {
        ssize_t n = read(fd, buf + got, want - got);
        if (n <= 0) break;
        got += (NSUInteger)n;
    }
    close(fd);
    data.length = got;
    return data;
}

BOOL ZBWriteData(NSString *path, NSData *data, NSError **err) {
    NSString *p = ZBNorm(path);
    int fd = open(p.fileSystemRepresentation, O_WRONLY | O_CREAT | O_TRUNC | O_CLOEXEC, 0644);
    if (fd < 0) {
        if (err) *err = [NSError errorWithDomain:NSPOSIXErrorDomain code:errno userInfo:@{NSLocalizedDescriptionKey: @(strerror(errno))}];
        return NO;
    }
    const uint8_t *bytes = data.bytes;
    NSUInteger remaining = data.length;
    while (remaining > 0) {
        ssize_t w = write(fd, bytes, remaining);
        if (w < 0) {
            if (errno == EINTR) continue;
            close(fd);
            if (err) *err = [NSError errorWithDomain:NSPOSIXErrorDomain code:errno userInfo:@{NSLocalizedDescriptionKey: @(strerror(errno))}];
            return NO;
        }
        bytes += w; remaining -= (NSUInteger)w;
    }
    fsync(fd);
    close(fd);
    return YES;
}

BOOL ZBWriteDataAtomic(NSString *path, NSData *data, NSError **err) {
    NSString *p = ZBNorm(path);
    NSString *tmp = [[p stringByDeletingLastPathComponent] stringByAppendingPathComponent:
                     [NSString stringWithFormat:@".%@.zbtmp", p.lastPathComponent]];
    if (ZBWriteData(tmp, data, err)) {
        if (rename(tmp.fileSystemRepresentation, p.fileSystemRepresentation) == 0) return YES;
        unlink(tmp.fileSystemRepresentation);
    }
    return ZBWriteData(p, data, err);
}

BOOL ZBFileExists(NSString *path) {
    struct stat st;
    return lstat(ZBNorm(path).fileSystemRepresentation, &st) == 0;
}

BOOL ZBIsDirectory(NSString *path) {
    struct stat st;
    return stat(ZBNorm(path).fileSystemRepresentation, &st) == 0 && S_ISDIR(st.st_mode);
}

BOOL ZBIsFrozen(NSString *path) {
    struct stat st;
    if (lstat(ZBNorm(path).fileSystemRepresentation, &st) != 0) return NO;
    return (st.st_flags & UF_IMMUTABLE) != 0 || (st.st_mode & 0222) == 0;
}

BOOL ZBSetFrozen(NSString *path, BOOL frozen) {
    NSString *p = ZBNorm(path);
    struct stat st;
    if (lstat(p.fileSystemRepresentation, &st) != 0) return NO;
    // 只用 UF_IMMUTABLE（与上游注释一致）。SF_IMMUTABLE 普通 App 无法清除，会导致之后还原失败、开关关不掉。
    if (frozen) {
        chmod(p.fileSystemRepresentation, 0444);
        int rc = chflags(p.fileSystemRepresentation, UF_IMMUTABLE);
        if (rc != 0) {
            int fd = open(p.fileSystemRepresentation, O_RDONLY | O_CLOEXEC);
            if (fd >= 0) { fchflags(fd, UF_IMMUTABLE); close(fd); }
        }
        lstat(p.fileSystemRepresentation, &st);
        BOOL ok = (st.st_flags & UF_IMMUTABLE) != 0;
        ZBDebugLog(@"freeze path=%@ ok=%d mode=%o flags=%u", p, ok, (unsigned)(st.st_mode & 0777), (unsigned)st.st_flags);
        return ok;
    } else {
        // 先清 UF_IMMUTABLE，再恢复写权限
        int rc = chflags(p.fileSystemRepresentation, 0);
        if (rc != 0) {
            int fd = open(p.fileSystemRepresentation, O_RDONLY | O_CLOEXEC);
            if (fd >= 0) { fchflags(fd, 0); close(fd); }
        }
        chmod(p.fileSystemRepresentation, 0644);
        lstat(p.fileSystemRepresentation, &st);
        BOOL ok = (st.st_flags & UF_IMMUTABLE) == 0 && (st.st_mode & 0222) != 0;
        ZBDebugLog(@"unfreeze path=%@ ok=%d mode=%o flags=%u", p, ok, (unsigned)(st.st_mode & 0777), (unsigned)st.st_flags);
        return ok;
    }
}

NSString *ZBTimestamp(void) {
    NSDateFormatter *df = [NSDateFormatter new];
    df.dateFormat = @"yyyyMMdd-HHmmss";
    df.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
    return [df stringFromDate:[NSDate date]];
}
