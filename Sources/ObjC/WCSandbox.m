//
//  WCSandbox.m
//  直板也要玻璃
//
//  微信容器定位与缓存目录查找参考 WCLab（huami1314，GPL-3.0-only）的
//  WCTargetedExptSearch / WCSetCacheFilesLocked / WCProcessIsRunning 实现，
//  访问授权继续复用本 App 的 ZBBackend（hotd0g 优先，worse_query 回退）。
//

#import "WCSandbox.h"
#import "ZBBackend.h"
#import <sys/stat.h>
#import <sys/sysctl.h>
#import <dirent.h>
#import <errno.h>
#import <string.h>

NSArray<NSString *> *WCEntitledAppGroups(void) {
    return [ZBBackend.shared entitledAppGroups];
}

NSString *WCResolvedAppGroup(void) {
    return [ZBBackend.shared resolvedAppGroup];
}

int64_t WCGrantAccess(NSString *path, NSString **method) {
    int64_t handle = [ZBBackend.shared grantAccess:path];
    if (method) *method = handle >= 0 ? @"zb-hybrid" : nil;
    return handle;
}

void WCReleaseAccess(int64_t handle) {
    [ZBBackend.shared releaseAccess:handle];
}

NSString *WCWeChatDataContainer(NSString **diagnostic) {
    NSMutableString *log = [NSMutableString string];
    NSString *container = [ZBBackend.shared containerForBundle:@"com.tencent.xin" log:log];
    if (diagnostic) *diagnostic = log;
    return container;
}

#pragma mark - 缓存目录定位

static BOOL WCDirExists(NSString *path) {
    struct stat info;
    return path.length && lstat(path.fileSystemRepresentation, &info) == 0 && S_ISDIR(info.st_mode);
}

/// 在 base 下找 mmexpt：base/mmexpt、base/<账号哈希>/mmexpt，以及一层嵌套。
static void WCCollectExptInBase(NSString *base, NSMutableSet<NSString *> *found, NSMutableArray<NSString *> *logs) {
    DIR *dir = opendir(base.fileSystemRepresentation);
    if (!dir) {
        [logs addObject:[NSString stringWithFormat:@"无法打开 %@：%s", base, strerror(errno)]];
        return;
    }
    NSUInteger seen = 0;
    struct dirent *entry;
    while ((entry = readdir(dir)) != NULL && seen < 4000) {
        const char *raw = entry->d_name;
        if (raw[0] == '.' && (raw[1] == '\0' || (raw[1] == '.' && raw[2] == '\0'))) continue;
        seen++;
        NSString *name = [NSString stringWithUTF8String:raw];
        if (!name.length) continue;
        NSString *full = [base stringByAppendingPathComponent:name];
        struct stat info;
        if (lstat(full.fileSystemRepresentation, &info) != 0 || !S_ISDIR(info.st_mode)) continue;
        if ([name isEqualToString:@"mmexpt"]) {
            [found addObject:full];
            continue;
        }
        NSString *nested = [full stringByAppendingPathComponent:@"mmexpt"];
        if (WCDirExists(nested)) {
            [found addObject:nested];
            continue;
        }
        // 个别版本在账号哈希下还会再套一层（WCLab 的 WCExptInAccountDir 逻辑）
        DIR *sub = opendir(full.fileSystemRepresentation);
        if (!sub) continue;
        NSUInteger subSeen = 0;
        struct dirent *se;
        while ((se = readdir(sub)) != NULL && subSeen < 64) {
            const char *sr = se->d_name;
            if (sr[0] == '.' && (sr[1] == '\0' || (sr[1] == '.' && sr[2] == '\0'))) continue;
            subSeen++;
            NSString *subName = [NSString stringWithUTF8String:sr];
            if (!subName.length) continue;
            NSString *deep = [[full stringByAppendingPathComponent:subName] stringByAppendingPathComponent:@"mmexpt"];
            if (WCDirExists(deep)) [found addObject:deep];
        }
        closedir(sub);
    }
    closedir(dir);
}

static void WCCollectExptRecursive(NSString *root, NSMutableSet<NSString *> *found, NSUInteger depth, NSUInteger *budget) {
    if (depth == 0 || *budget == 0) return;
    DIR *dir = opendir(root.fileSystemRepresentation);
    if (!dir) return;
    struct dirent *entry;
    while ((entry = readdir(dir)) != NULL && *budget > 0) {
        const char *raw = entry->d_name;
        if (raw[0] == '.' && (raw[1] == '\0' || (raw[1] == '.' && raw[2] == '\0'))) continue;
        (*budget)--;
        NSString *name = [NSString stringWithUTF8String:raw];
        if (!name.length) continue;
        NSString *full = [root stringByAppendingPathComponent:name];
        struct stat info;
        if (lstat(full.fileSystemRepresentation, &info) != 0) continue;
        if (!S_ISDIR(info.st_mode)) continue;
        if ([name isEqualToString:@"mmexpt"]) {
            [found addObject:full];
            continue;
        }
        WCCollectExptRecursive(full, found, depth - 1, budget);
    }
    closedir(dir);
}

NSArray<NSString *> *WCExptDirectories(NSString **diagnostic) {
    NSMutableString *log = [NSMutableString string];
    NSMutableSet<NSString *> *found = [NSMutableSet set];
    NSString *container = WCWeChatDataContainer(&log);
    if (!container.length) {
        if (diagnostic) *diagnostic = log;
        return @[];
    }
    WCGrantAccess(container, NULL);
    // 微信 8.0.81：<容器>/Library/Caches/<账号哈希>/mmexpt
    // 旧版/部分分支：<容器>/Library/WechatPrivate/<账号哈希>/mmexpt
    NSArray<NSString *> *bases = @[
        @"Library/Caches",
        @"Library/WechatPrivate",
        @"Documents",
        @"Library",
        @"SystemData",
        @"tmp",
    ];
    for (NSString *relative in bases) {
        NSString *base = [container stringByAppendingPathComponent:relative];
        WCCollectExptInBase(base, found, [NSMutableArray array]);
    }
    if (!found.count) {
        // 兜底：在容器内浅层递归找名为 mmexpt 的目录，预算 5000 项避免卡顿。
        NSUInteger budget = 5000;
        WCCollectExptRecursive(container, found, 4, &budget);
    }
    NSArray<NSString *> *sorted = [[found allObjects] sortedArrayUsingSelector:@selector(compare:)];
    for (NSString *dir in sorted) [log appendFormat:@"mmexpt: %@\n", dir];
    if (!sorted.count) [log appendString:@"未找到 mmexpt 目录\n"];
    if (diagnostic) *diagnostic = log;
    return sorted;
}

#pragma mark - 缓存锁定与进程检测（来自 WCLab）

BOOL WCSetCacheFilesLocked(NSString *dir, BOOL locked) {
    if (!dir.length) return NO;
    BOOL ok = YES;
    for (NSString *name in @[@"exptappkey.cache", @"exptappitem.cache"]) {
        NSString *path = [dir stringByAppendingPathComponent:name];
        struct stat info;
        if (lstat(path.fileSystemRepresentation, &info) != 0) { ok = NO; continue; }
        u_int32_t flags = locked ? (info.st_flags | UF_IMMUTABLE) : (info.st_flags & ~UF_IMMUTABLE);
        if (flags != info.st_flags && chflags(path.fileSystemRepresentation, flags) != 0) ok = NO;
    }
    return ok;
}

BOOL WCCacheFilesLocked(NSString *dir) {
    if (!dir.length) return NO;
    NSString *path = [dir stringByAppendingPathComponent:@"exptappkey.cache"];
    struct stat info;
    if (lstat(path.fileSystemRepresentation, &info) != 0) return NO;
    return (info.st_flags & UF_IMMUTABLE) != 0;
}

BOOL WCProcessIsRunning(NSString *name) {
    if (!name.length) return NO;
    int mib[4] = {CTL_KERN, KERN_PROC, KERN_PROC_ALL, 0};
    size_t size = 0;
    if (sysctl(mib, 4, NULL, &size, NULL, 0) != 0 || size == 0) return NO;
    NSMutableData *buffer = [NSMutableData dataWithLength:size];
    if (sysctl(mib, 4, buffer.mutableBytes, &size, NULL, 0) != 0) return NO;
    struct kinfo_proc *procs = (struct kinfo_proc *)buffer.mutableBytes;
    size_t count = size / sizeof(struct kinfo_proc);
    const char *target = name.UTF8String;
    for (size_t i = 0; i < count; i++) {
        const char *comm = procs[i].kp_proc.p_comm;
        if (comm && strcmp(comm, target) == 0) return YES;
    }
    return NO;
}
