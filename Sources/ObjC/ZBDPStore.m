//
//  ZBDPStore.m
//  直板也要玻璃 —— 大众点评液态玻璃
//  逻辑移植自 DP-GlassHelper（"大众点评 · 玻璃实验 v6"），按 GPL-3.0-or-later 重写。
//  改写 Documents/com.cipstorage.archiver/public/dp_halo_config_storage/
//  com.tumblr.TMDiskCache./Halo_cip_key_newparam 里 enable_home_liquid_tabbar 的布尔引用，
//  然后 chmod 0444 + chflags UF_IMMUTABLE 冻结。
//

#import "ZBStores.h"
#import "ZBBackend.h"
#import <objc/message.h>
#import <sys/stat.h>
#import <sys/fsgetpath.h>
#include <sys/syscall.h>
#ifndef SYS_fsgetpath
#define SYS_fsgetpath 557
#endif
static long DPFSGetPath(char *buf, size_t len, fsid_t fsid, uint64_t objid) {
    return syscall(SYS_fsgetpath, buf, len, &fsid, objid);
}
#import <sys/mount.h>
#import <fcntl.h>
#import <unistd.h>

static NSString *const kDPBundle = @"com.dianping.dpscope";
static NSString *const kDPBaseRel = @"Documents/com.cipstorage.archiver/public";
static NSString *const kDPFileRel = @"dp_halo_config_storage/com.tumblr.TMDiskCache./Halo_cip_key_newparam";

static NSString *const kDPBackupName = @"Halo_backup_original.bplist";
static NSString *const kDPBackupMeta = @"backup_meta.plist";

static NSMutableString *ZBDPCurrentLog = nil;

static BOOL DPIsUIDObject(id o) { return o && [[o description] hasPrefix:@"<CFKeyedArchiverUID"]; }
static uint32_t DPUIDValue(id o) { return *(uint32_t *)((uint8_t *)(__bridge void *)o + 16); }
static void DPSetUIDValue(id o, uint32_t v) { *(uint32_t *)((uint8_t *)(__bridge void *)o + 16) = v; }
static BOOL DPIsBool(id o, BOOL want) {
    if (!o) return NO;
    if (CFGetTypeID((__bridge CFTypeRef)o) != CFBooleanGetTypeID()) return NO;
    return [(NSNumber *)o boolValue] == want;
}

static NSData *DPPatchHaloTo(NSData *orig, BOOL want, NSMutableString *log) {
    NSError *err = nil;
    id root = [NSPropertyListSerialization propertyListWithData:orig options:NSPropertyListMutableContainers format:NULL error:&err];
    if (![root isKindOfClass:NSDictionary.class]) { [log appendFormat:@"解析 plist 失败：%@\n", err.localizedDescription ?: @"unknown"]; return nil; }
    NSMutableArray *objs = [root objectForKey:@"$objects"];
    if (![objs isKindOfClass:NSMutableArray.class] || objs.count < 10) { [log appendString:@"$objects 异常\n"]; return nil; }
    NSUInteger n = objs.count; NSInteger trueIdx = -1, falseIdx = -1;
    for (NSUInteger i = 0; i < n; i++) {
        id o = objs[i];
        if (DPIsBool(o, YES) && trueIdx < 0) trueIdx = (NSInteger)i;
        if (DPIsBool(o, NO) && falseIdx < 0) falseIdx = (NSInteger)i;
        if (trueIdx >= 0 && falseIdx >= 0) break;
    }
    [log appendFormat:@"对象数 %lu，true 对象 #%ld，false 对象 #%ld\n", (unsigned long)n, (long)trueIdx, (long)falseIdx];
    if (trueIdx < 0 || falseIdx < 0) { [log appendString:@"未找到布尔单例对象\n"]; return nil; }
    BOOL patched = NO;
    for (NSUInteger i = 0; i < n && !patched; i++) {
        id o = objs[i];
        if (![o isKindOfClass:NSDictionary.class]) continue;
        id ks = [o objectForKey:@"NS.keys"], vs = [o objectForKey:@"NS.objects"];
        if (![ks isKindOfClass:NSArray.class] || ![vs isKindOfClass:NSArray.class] || [ks count] != [vs count]) continue;
        for (NSUInteger j = 0; j < [ks count]; j++) {
            id kuid = ks[j];
            if (!DPIsUIDObject(kuid)) continue;
            uint32_t ki = DPUIDValue(kuid); if (ki >= n) continue;
            id k = objs[ki];
            if (![k isKindOfClass:NSString.class] || ![k isEqualToString:@"enable_home_liquid_tabbar"]) continue;
            id vuid = vs[j]; if (!DPIsUIDObject(vuid)) continue;
            uint32_t vi = DPUIDValue(vuid); if (vi >= n) continue;
            id vobj = objs[vi]; if (![vobj isKindOfClass:NSDictionary.class]) continue;
            id vks = [vobj objectForKey:@"NS.keys"], vvs = [vobj objectForKey:@"NS.objects"];
            if (![vks isKindOfClass:NSArray.class] || ![vvs isKindOfClass:NSArray.class] || [vks count] != 1 || [vvs count] != 1) continue;
            if (!DPIsUIDObject(vks[0]) || DPUIDValue(vks[0]) >= n) continue;
            id vk = objs[DPUIDValue(vks[0])];
            if (![vk isKindOfClass:NSString.class] || ![vk isEqualToString:@"val"]) continue;
            id innerUid = vvs[0]; if (!DPIsUIDObject(innerUid)) continue;
            uint32_t cur = DPUIDValue(innerUid);
            [log appendFormat:@"命中条目：对象 #%lu，当前值引用 #%u\n", (unsigned long)i, cur];
            uint32_t target = want ? (uint32_t)trueIdx : (uint32_t)falseIdx;
            if (cur == target) { patched = YES; [log appendFormat:@"当前已经是 %@，无需改写\n", want ? @"true" : @"false"]; break; }
            if (cur == (uint32_t)trueIdx || cur == (uint32_t)falseIdx) {
                DPSetUIDValue(innerUid, target); patched = YES;
                [log appendFormat:@"已把引用 #%u 改写为 #%ld (%@)\n", cur, (long)target, want ? @"true" : @"false"]; break;
            }
        }
    }
    if (!patched) { [log appendString:@"未找到可改写的 enable_home_liquid_tabbar 条目\n"]; return nil; }
    NSData *out = [NSPropertyListSerialization dataWithPropertyList:root format:NSPropertyListBinaryFormat_v1_0 options:0 error:&err];
    if (!out.length) { [log appendFormat:@"重新序列化失败：%@\n", err.localizedDescription ?: @"unknown"]; return nil; }
    [log appendFormat:@"重新序列化成功：%lu bytes\n", (unsigned long)out.length];
    return out;
}

static NSArray<NSString *> *DPAllContainers(NSMutableString *log) {
    // 直接用后端带缓存的容器定位（直列容器或已授权 data 目录），不再重复跑 up-to-10s 的 inode 扫描。
    NSString *p = [ZBBackend.shared containerForBundle:kDPBundle log:log];
    return p.length ? @[p] : @[];
}

/// 找到第一个含 Halo 文件的容器并返回 (target, base)；base 为已授权的 public 目录。
static NSString *DPFindHalo(NSArray<NSString *> *containers, NSMutableString *log, NSString **outBase, int64_t *outTok) {
    for (NSString *c in containers) {
        NSString *b = [c stringByAppendingPathComponent:kDPBaseRel];
        NSString *f = [c stringByAppendingPathComponent:kDPBaseRel];
        f = [f stringByAppendingPathComponent:kDPFileRel];
        int64_t t = [ZBBackend.shared grantAccess:b];
        if (t < 0) { [log appendFormat:@"容器 %@：无法授权\n", c.lastPathComponent]; continue; }
        struct stat st;
        if (lstat(f.fileSystemRepresentation, &st) == 0 && st.st_size > 0) {
            if (outBase) *outBase = b;
            if (outTok) *outTok = t; else [ZBBackend.shared releaseAccess:t];
            return f;
        }
        [ZBBackend.shared releaseAccess:t];
        [log appendFormat:@"容器 %@：无 Halo 文件\n", c.lastPathComponent];
    }
    return nil;
}

/// 只读解析 Halo 配置里的 enable_home_liquid_tabbar（返回 @YES / @NO，无法解析返回 nil）。
static NSNumber *DPHaloEnabled(NSData *data) {
    if (!data.length) return nil;
    id root = [NSPropertyListSerialization propertyListWithData:data options:NSPropertyListMutableContainers format:NULL error:nil];
    if (![root isKindOfClass:NSDictionary.class]) return nil;
    NSArray *objs = [root objectForKey:@"$objects"];
    if (![objs isKindOfClass:NSArray.class]) return nil;
    NSUInteger n = objs.count;
    for (NSUInteger i = 0; i < n; i++) {
        id o = objs[i];
        if (![o isKindOfClass:NSDictionary.class]) continue;
        id ks = [o objectForKey:@"NS.keys"], vs = [o objectForKey:@"NS.objects"];
        if (![ks isKindOfClass:NSArray.class] || ![vs isKindOfClass:NSArray.class] || [ks count] != [vs count]) continue;
        for (NSUInteger j = 0; j < [ks count]; j++) {
            id kuid = ks[j];
            if (!DPIsUIDObject(kuid)) continue;
            uint32_t ki = DPUIDValue(kuid); if (ki >= n) continue;
            id k = objs[ki];
            if (![k isKindOfClass:NSString.class] || ![k isEqualToString:@"enable_home_liquid_tabbar"]) continue;
            id vuid = vs[j]; if (!DPIsUIDObject(vuid)) continue;
            uint32_t vi = DPUIDValue(vuid); if (vi >= n) continue;
            id vobj = objs[vi];
            if (![vobj isKindOfClass:NSDictionary.class]) continue;
            id vks = [vobj objectForKey:@"NS.keys"], vvs = [vobj objectForKey:@"NS.objects"];
            if (![vks isKindOfClass:NSArray.class] || ![vvs isKindOfClass:NSArray.class] || [vks count] != 1 || [vvs count] != 1) continue;
            if (!DPIsUIDObject(vks[0]) || DPUIDValue(vks[0]) >= n) continue;
            id vk = objs[DPUIDValue(vks[0])];
            if (![vk isKindOfClass:NSString.class] || ![vk isEqualToString:@"val"]) continue;
            id innerUid = vvs[0];
            if (!DPIsUIDObject(innerUid)) continue;
            uint32_t cur = DPUIDValue(innerUid); if (cur >= n) continue;
            id b = objs[cur];
            if (b && CFGetTypeID((__bridge CFTypeRef)b) == CFBooleanGetTypeID()) {
                return @([(NSNumber *)b boolValue]);
            }
            return nil;
        }
    }
    return nil;
}

@implementation ZBDPStore

+ (ZBResult *)inspectLog:(NSMutableString *)log {
    NSArray<NSString *> *containers = DPAllContainers(log);
    if (!containers.count) return ZBRes(NO, @"未找到大众点评数据容器，请确认已安装并启动过", log, nil);
    NSString *base = nil; int64_t tok = -1;
    NSString *target = DPFindHalo(containers, log, &base, &tok);
    if (!target.length) return ZBRes(NO, @"未找到 Halo 配置文件，请先打开大众点评一次并完全退出", log, nil);
    @try {
        NSData *orig = ZBReadData(target, nil);
        if (!orig.length) return ZBRes(NO, @"读取 Halo 配置文件失败", log, nil);
        NSNumber *val = DPHaloEnabled(orig);
        struct stat st;
        BOOL frozen = lstat(target.fileSystemRepresentation, &st) == 0 && ((st.st_flags & UF_IMMUTABLE) || !(st.st_mode & 0222));
        BOOL enabled = val ? val.boolValue : NO;
        [log appendFormat:@"文件：%@ (%lu bytes)\n", target, (unsigned long)orig.length];
        [log appendFormat:@"enable_home_liquid_tabbar=%@ 冻结=%@\n",
                          val ? (enabled ? @"true" : @"false") : @"未识别", frozen ? @"是" : @"否"];
        NSString *msg = val
            ? (enabled ? (frozen ? @"当前状态：已开启液态玻璃（已写入并冻结）" : @"当前状态：已开启液态玻璃")
                       : @"当前状态：未开启液态玻璃")
            : @"当前状态：未能识别 Halo 配置项";
        return ZBRes(YES, msg, log, @{@"enabled": @(enabled)});
    } @finally {
        if (tok >= 0) [ZBBackend.shared releaseAccess:tok];
    }
}

+ (ZBResult *)applyLog:(NSMutableString *)log {
    NSArray<NSString *> *containers = DPAllContainers(log);
    if (!containers.count) return ZBRes(NO, @"未能定位大众点评数据容器，请确认已安装并启动过", log, nil);
    NSString *base = nil; int64_t tok = -1;
    NSString *target = DPFindHalo(containers, log, &base, &tok);
    if (!target) return ZBRes(NO, @"未找到 Halo 配置文件，请先打开大众点评一次并完全退出", log, nil);
    [log appendFormat:@"目标文件：%@\n", target];
    ZBResult *res = nil;
    @try {
        struct stat st;
        BOOL wasFrozen = (lstat(target.fileSystemRepresentation, &st) == 0) && ((st.st_flags & UF_IMMUTABLE) || !(st.st_mode & 0222));
        if (wasFrozen) { ZBSetFrozen(target, NO); [log appendString:@"检测到文件已冻结，先解冻\n"]; }
        NSData *orig = ZBReadData(target, nil);
        [log appendFormat:@"读取原文件：%@ (%lu bytes)\n", orig.length ? @"成功" : @"失败", (unsigned long)orig.length];
        if (!orig.length) { res = ZBRes(NO, @"读取 Halo 配置文件失败", log, nil); return res; }
        NSString *bdir = ZBBackupDir(@"DP");
        NSString *bpath = [bdir stringByAppendingPathComponent:kDPBackupName];
        if (!ZBFileExists(bpath)) {
            ZBWriteData(bpath, orig, nil);
            NSDictionary *meta = @{@"target": target, @"base": base, @"backupDate": [NSDate date]};
            ZBWriteData([bdir stringByAppendingPathComponent:kDPBackupMeta],
                        [NSPropertyListSerialization dataWithPropertyList:meta format:NSPropertyListBinaryFormat_v1_0 options:0 error:nil], nil);
            [log appendString:@"已备份原始文件\n"];
        } else [log appendString:@"已存在原始备份\n"];
        NSData *patched = DPPatchHaloTo(orig, YES, log);
        if (!patched.length) { res = ZBRes(NO, @"Halo 配置结构不匹配，未修改", log, nil); return res; }
        NSError *werr = nil;
        if (!ZBWritePreserve(target, patched, &werr)) { ZBWritePreserve(target, orig, nil); res = ZBRes(NO, @"写入失败，已恢复原文件", log, nil); return res; }
        NSData *after = ZBReadData(target, nil);
        BOOL same = [after isEqualToData:patched];
        [log appendFormat:@"回读验证：%@ (%lu bytes) 内容比对：%@\n", after.length ? @"成功" : @"失败", (unsigned long)after.length, same ? @"一致 ✅" : @"不一致 ❌"];
        if (!same) { ZBWritePreserve(target, orig, nil); res = ZBRes(NO, @"回读校验失败，已恢复原文件", log, nil); return res; }
        ZBSetFrozen(target, YES);
        lstat(target.fileSystemRepresentation, &st);
        [log appendFormat:@"冻结：mode=%o flags=%u\n", (unsigned)(st.st_mode & 0777), (unsigned)st.st_flags];
        [log appendFormat:@"完成时间：%@\n", [NSDate date]];
        res = ZBRes(YES, @"已应用 Halo 玻璃补丁并冻结，请重新打开大众点评", log, nil);
        return res;
    } @finally {
        if (tok >= 0) [ZBBackend.shared releaseAccess:tok];
    }
}

+ (ZBResult *)restoreLog:(NSMutableString *)log {
    ZBMigrateLegacyBackups();
    NSString *bdir = ZBBackupDir(@"DP");
    NSString *bpath = [bdir stringByAppendingPathComponent:kDPBackupName];
    NSData *backup = ZBReadData(bpath, nil);
    NSData *md = ZBReadData([bdir stringByAppendingPathComponent:kDPBackupMeta], nil);
    NSDictionary *meta = md.length ? [NSPropertyListSerialization propertyListWithData:md options:0 format:NULL error:nil] : nil;
    NSArray<NSString *> *containers = DPAllContainers(log);
    if (!containers.count) return ZBRes(NO, @"未能定位大众点评数据容器", log, nil);
    NSString *base = nil; int64_t tok = -1;
    NSString *target = nil;
    // 优先使用当前容器中的 Halo 文件，其次备份记录的路径
    target = DPFindHalo(containers, log, &base, &tok);
    if (!target.length && [meta[@"target"] isKindOfClass:NSString.class]) {
        target = meta[@"target"];
        tok = [ZBBackend.shared grantAccess:target.stringByDeletingLastPathComponent];
        if (tok < 0) target = nil;
    }
    if (!target.length) return ZBRes(NO, @"未找到 Halo 配置文件", log, nil);
    [log appendFormat:@"目标文件：%@\n", target];
    ZBDebugLog(@"dp restore begin target=%@ backupBytes=%lu", target, (unsigned long)backup.length);
    @try {
        BOOL wasFrozen = ZBIsFrozen(target);
        if (wasFrozen) {
            BOOL unfrozen = ZBSetFrozen(target, NO);
            [log appendFormat:@"检测到文件已冻结，解冻：%@\n", unfrozen ? @"成功" : @"失败"];
        }
        if (backup.length) {
            NSError *werr = nil;
            if (!ZBWritePreserve(target, backup, &werr)) {
                ZBDebugLog(@"dp restore write backup FAILED target=%@ err=%@", target, werr.localizedDescription ?: @"?");
                return ZBRes(NO, [NSString stringWithFormat:@"还原备份失败：%@", werr.localizedDescription ?: @"写入被拒绝"], log, nil);
            }
            NSData *chk = ZBReadData(target, nil);
            BOOL ok = [chk isEqualToData:backup];
            [log appendFormat:@"还原备份：%@ (%lu bytes)\n", ok ? @"成功" : @"校验失败", (unsigned long)backup.length];
            ZBDebugLog(@"dp restore backup same=%d", ok);
            return ZBRes(ok, ok ? @"已解冻并还原大众点评原始配置" : @"还原后回读不一致", log, nil);
        }
        // 没有备份：直接把当前 Halo 里的开关写回 false
        NSData *orig = ZBReadData(target, nil);
        if (!orig.length) return ZBRes(NO, @"没有备份，且无法读取当前 Halo 配置", log, nil);
        [log appendString:@"未找到原始备份，改为把 enable_home_liquid_tabbar 写成 false\n"];
        NSData *off = DPPatchHaloTo(orig, NO, log);
        if (!off.length) return ZBRes(NO, @"生成关闭配置失败", log, nil);
        if (!ZBWritePreserve(target, off, nil)) {
            ZBDebugLog(@"dp disable write FAILED target=%@", target);
            return ZBRes(NO, @"写入关闭配置失败", log, nil);
        }
        NSData *chk = ZBReadData(target, nil);
        NSNumber *val = DPHaloEnabled(chk);
        BOOL ok = val && !val.boolValue;
        ZBDebugLog(@"dp disable fallback ok=%d", ok);
        return ZBRes(ok, ok ? @"已关闭大众点评液态玻璃" : @"关闭后回读校验失败", log, nil);
    } @finally {
        if (tok >= 0) [ZBBackend.shared releaseAccess:tok];
    }
}
@end
