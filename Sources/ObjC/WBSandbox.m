//
//  WBSandbox.m
//  直板也要玻璃
//

#import "WBSandbox.h"
#import "ZBBackend.h"
#import <sys/stat.h>
#import <sys/sysctl.h>
#import <string.h>

static NSString *gWBGroupOverride = nil;

NSArray<NSString *> *WBEntitledAppGroups(void) {
    return [ZBBackend.shared entitledAppGroups];
}

void WBSetAppGroupOverride(NSString *group) {
    gWBGroupOverride = group.length ? [group copy] : nil;
}

NSString *WBAppGroupOverride(void) { return gWBGroupOverride; }

NSString *WBResolvedAppGroup(void) {
    if (gWBGroupOverride.length) return gWBGroupOverride;
    return [ZBBackend.shared resolvedAppGroup];
}

int64_t WBGrantAccess(NSString *path, NSString **method) {
    int64_t h = [ZBBackend.shared grantAccess:path];
    if (method) *method = h >= 0 ? @"zb-hybrid" : nil;
    return h;
}

void WBReleaseAccess(int64_t handle) {
    [ZBBackend.shared releaseAccess:handle];
}

NSString *WBWeiboDataContainer(NSString **diagnostic) {
    NSMutableString *log = [NSMutableString string];
    NSString *c = [ZBBackend.shared containerForBundle:@"com.sina.weibo" log:log];
    if (diagnostic) *diagnostic = log;
    return c;
}

NSArray<NSString *> *WBPreferencesDirectories(NSString **diagnostic) {
    NSMutableString *log = [NSMutableString string];
    NSMutableArray<NSString *> *dirs = [NSMutableArray array];
    NSString *container = WBWeiboDataContainer(&log);
    if (container.length) {
        int64_t token = WBGrantAccess(container, NULL);
        if (token >= 0) {
            NSString *prefs = [container stringByAppendingPathComponent:@"Library/Preferences"];
            BOOL isDir = NO;
            if ([NSFileManager.defaultManager fileExistsAtPath:prefs isDirectory:&isDir] && isDir) {
                [dirs addObject:prefs];
                [log appendFormat:@"Preferences: %@\n", prefs];
            }
            WBReleaseAccess(token);
        } else {
            [log appendFormat:@"无法取得微博容器访问权限：%@\n", container];
        }
    }
    if (diagnostic) *diagnostic = log;
    return dirs;
}

static BOOL WBIsABFile(NSString *name) {
    return [name isEqualToString:@"WBAB2GlobalConfiguration.plist"] ||
           [name hasSuffix:@"_WBAB2Configuration.plist"] ||
           [name isEqualToString:@"com.sina.weibo.plist"];
}

BOOL WBSetPrefsLocked(NSString *prefsDir, BOOL locked) {
    if (!prefsDir.length) return NO;
    NSFileManager *fm = NSFileManager.defaultManager;
    NSArray<NSString *> *items = [fm contentsOfDirectoryAtPath:prefsDir error:nil];
    BOOL ok = YES;
    // 只冻文件本身，不冻结 Preferences 目录（否则后续无法创建临时文件重写）。
    for (NSString *name in items) {
        if (!WBIsABFile(name)) continue;
        NSString *full = [prefsDir stringByAppendingPathComponent:name];
        if (!ZBSetFrozen(full, locked)) ok = NO;
    }
    return ok;
}

BOOL WBPrefsLocked(NSString *prefsDir) {
    if (!prefsDir.length) return NO;
    NSString *global = [prefsDir stringByAppendingPathComponent:@"WBAB2GlobalConfiguration.plist"];
    return ZBIsFrozen(global);
}

BOOL WBProcessIsRunning(NSString *name) {
    // 无私有 API 时，通过 sysctl 进程列表做名称子串匹配（保守：匹配不到就认为未运行）。
    int mib[4] = {CTL_KERN, KERN_PROC, KERN_PROC_ALL, 0};
    size_t size = 0;
    if (sysctl(mib, 4, NULL, &size, NULL, 0) != 0 || size == 0) return NO;
    struct kinfo_proc *procs = malloc(size);
    if (!procs) return NO;
    BOOL running = NO;
    if (sysctl(mib, 4, procs, &size, NULL, 0) == 0) {
        size_t count = size / sizeof(struct kinfo_proc);
        for (size_t i = 0; i < count; i++) {
            const char *comm = procs[i].kp_proc.p_comm;
            if (comm && strstr(comm, name.UTF8String)) { running = YES; break; }
        }
    }
    free(procs);
    return running;
}

NSString *WBAppGroupDiagnostics(void) {
    NSArray<NSString *> *groups = WBEntitledAppGroups();
    return [NSString stringWithFormat:@"App Groups: %@\n选用：%@",
            groups.count ? [groups componentsJoinedByString:@", "] : @"(无)",
            WBResolvedAppGroup() ?: @"无"];
}
