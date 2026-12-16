//
//  ZBWeChatStore.m
//  直板也要玻璃 —— 微信液态玻璃
//  整合 WCLab（huami1314，GPL-3.0-only）的微信实验缓存引擎：
//    WCLabExptEngine + ExptStore，写入 clicfg_ios26_redesign_enabled（液态玻璃界面）。
//  写入前保存原始状态快照；开启后锁定缓存文件防微信回写，关闭时解锁并还原。
//

#import "ZBStores.h"
#import "ZBBackend.h"
#import "WCSandbox.h"
#import "ExptStore.h"
#import "WCLabExptEngine.h"
#include <stdlib.h>

static NSString *const kWCKeyMain = @"clicfg_ios26_redesign_enabled";

@implementation ZBWeChatStore

+ (NSString *)tagForDir:(NSString *)dir {
    NSString *h = ZBMD5Hex([dir dataUsingEncoding:NSUTF8StringEncoding]);
    return [h substringToIndex:12];
}

+ (BOOL)valueIsOn:(NSString *)value {
    if (!value.length) return NO;
    NSString *lower = value.lowercaseString;
    return ![value isEqualToString:@"0"] && ![lower isEqualToString:@"false"];
}

+ (WCLabKeyState *)stateInDir:(NSString *)dir {
    return [WCLabExptEngine stateForKey:kWCKeyMain inDirectory:dir];
}

+ (ZBResult *)inspectWithLog:(NSMutableString *)log {
    ZBMigrateLegacyBackups();
    NSString *diag = nil;
    NSArray<NSString *> *dirs = WCExptDirectories(&diag);
    if (diag.length) [log appendString:diag];
    if (!dirs.count) return ZBRes(NO, @"未找到微信实验缓存（请确认已安装微信并登录过）", log, nil);
    BOOL anyOn = NO;
    NSMutableArray *accounts = [NSMutableArray array];
    for (NSString *dir in dirs) {
        WCLabKeyState *s = [self stateInDir:dir];
        BOOL locked = WCCacheFilesLocked(dir);
        BOOL on = s.exists && [self valueIsOn:s.value];
        if (on) anyOn = YES;
        [log appendFormat:@"目录 %@：%@（值=%@，exptId=%@，锁定=%@）\n",
         dir.lastPathComponent, on ? @"已开启" : @"未开启",
         s.value.length ? s.value : @"无", s.exptId.length ? s.exptId : @"-", locked ? @"是" : @"否"];
        [accounts addObject:@{@"dir": dir, @"id": [self tagForDir:dir], @"enabled": @(on),
                              @"value": s.value ?: @"", @"locked": @(locked)}];
    }
    NSString *msg = anyOn ? @"微信液态玻璃已开启" : @"微信液态玻璃未开启";
    return ZBRes(YES, msg, log, @{@"accounts": accounts, @"enabled": @(anyOn)});
}

+ (void)saveSnapshotInDir:(NSString *)dir toPath:(NSString *)statePath log:(NSMutableString *)log {
    WCLabKeyState *s = [self stateInDir:dir];
    NSMutableDictionary *d = [NSMutableDictionary dictionary];
    d[@"exists"] = @(s.exists);
    if (s.exptId.length) d[@"exptId"] = s.exptId;
    if (s.itemBytes.length) d[@"itemBytes"] = s.itemBytes;
    if (s.value.length) d[@"value"] = s.value;
    NSDictionary *st = @{ kWCKeyMain: d, @"dir": dir };
    NSData *plist = [NSPropertyListSerialization dataWithPropertyList:st format:NSPropertyListBinaryFormat_v1_0 options:0 error:nil];
    if (plist.length && ZBWriteData(statePath, plist, nil)) {
        [log appendFormat:@"已保存原始状态快照：%@（原值=%@）\n", statePath.lastPathComponent, s.value ?: @"不存在"];
    } else {
        [log appendFormat:@"保存原始状态快照失败：%@\n", statePath.lastPathComponent];
    }
}

/// 解锁并还原到快照状态；没有快照时把开关写为 0。成功返回 YES，缓存保持解锁。
+ (BOOL)restoreDir:(NSString *)dir snapshotPath:(NSString *)statePath log:(NSMutableString *)log {
    WCSetCacheFilesLocked(dir, NO);
    NSData *sd = ZBReadData(statePath, nil);
    NSDictionary *st = sd.length ? [NSPropertyListSerialization propertyListWithData:sd options:0 format:NULL error:nil] : nil;
    NSDictionary *d = [st isKindOfClass:NSDictionary.class] ? st[kWCKeyMain] : nil;
    BOOL ok = NO;
    if ([d isKindOfClass:NSDictionary.class]) {
        BOOL existed = [d[@"exists"] boolValue];
        NSString *exptId = [d[@"exptId"] isKindOfClass:NSString.class] ? d[@"exptId"] : nil;
        NSData *itemBytes = [d[@"itemBytes"] isKindOfClass:NSData.class] ? d[@"itemBytes"] : nil;
        if (itemBytes.length == 0) itemBytes = nil;
        if (existed && itemBytes.length && exptId.length) {
            WCLabWriteResult *r = [WCLabExptEngine restoreKey:kWCKeyMain exptId:exptId itemBytes:itemBytes inDirectory:dir];
            if (r.log.length) [log appendString:r.log];
            ok = r.ok;
        } else if (!existed) {
            WCLabWriteResult *r = [WCLabExptEngine restoreKey:kWCKeyMain exptId:nil itemBytes:nil inDirectory:dir];
            if (r.log.length) [log appendString:r.log];
            ok = r.ok;
        } else {
            WCLabWriteResult *r = [WCLabExptEngine writeKey:kWCKeyMain value:@"0" inDirectory:dir];
            if (r.log.length) [log appendString:r.log];
            ok = r.ok;
        }
        if (ok) [NSFileManager.defaultManager removeItemAtPath:statePath error:nil];
    } else {
        WCLabKeyState *cur = [self stateInDir:dir];
        if (!cur.exists) {
            ok = YES;
        } else {
            unsigned long long eid = strtoull(cur.exptId.UTF8String ?: "", NULL, 10);
            WCLabWriteResult *r;
            if (eid >= (unsigned long long)WCLabSyntheticExptIdBase) {
                r = [WCLabExptEngine restoreKey:kWCKeyMain exptId:nil itemBytes:nil inDirectory:dir];
            } else {
                r = [WCLabExptEngine writeKey:kWCKeyMain value:@"0" inDirectory:dir];
            }
            if (r.log.length) [log appendString:r.log];
            ok = r.ok;
        }
    }
    // 关闭后保持解锁，让微信恢复正常同步。
    if (ok) WCSetCacheFilesLocked(dir, NO);
    return ok;
}

+ (ZBResult *)setEnabled:(BOOL)enabled log:(NSMutableString *)log {
    ZBMigrateLegacyBackups();
    NSString *diag = nil;
    NSArray<NSString *> *dirs = WCExptDirectories(&diag);
    if (diag.length) [log appendString:diag];
    if (!dirs.count) return ZBRes(NO, @"未找到微信实验缓存（请确认已安装微信并登录过）", log, nil);
    BOOL running = WCProcessIsRunning(@"WeChat");
    NSString *backupRoot = ZBBackupDir(@"WeChat");
    NSUInteger okCount = 0, failCount = 0;
    for (NSString *dir in dirs) {
        NSString *tag = [self tagForDir:dir];
        NSString *bdir = [backupRoot stringByAppendingPathComponent:tag];
        [[NSFileManager defaultManager] createDirectoryAtPath:bdir withIntermediateDirectories:YES attributes:nil error:nil];
        NSString *statePath = [bdir stringByAppendingPathComponent:@"state.plist"];
        if (enabled) {
            if (!ZBFileExists(statePath)) [self saveSnapshotInDir:dir toPath:statePath log:log];
            WCSetCacheFilesLocked(dir, NO);
            WCLabWriteResult *r = [WCLabExptEngine writeKey:kWCKeyMain value:@"1" inDirectory:dir];
            if (r.log.length) [log appendString:r.log];
            if (r.ok) {
                okCount++;
                // 写入后锁定，避免微信启动/同步时把实验表写回覆盖。
                WCSetCacheFilesLocked(dir, YES);
                [log appendFormat:@"已开启并锁定 %@（%lu 个缓存文件）\n", tag, (unsigned long)2];
            } else {
                failCount++;
                WCSetCacheFilesLocked(dir, YES);
                [log appendFormat:@"写入失败 %@：%@\n", tag, r.log ?: @"未知错误"];
            }
        } else {
            if ([self restoreDir:dir snapshotPath:statePath log:log]) {
                okCount++;
                [log appendFormat:@"已关闭并解锁 %@\n", tag];
            } else {
                failCount++;
                [log appendFormat:@"关闭失败 %@\n", tag];
            }
        }
    }
    if (okCount == 0) return ZBRes(NO, @"微信配置写入失败，详情见日志", log, @{@"ok": @0, @"failed": @(failCount), @"enabled": @(enabled)});
    NSString *msg = enabled ? @"微信液态玻璃已写入，请彻底退出微信后重新打开" : @"微信液态玻璃已关闭，请彻底退出微信后重新打开";
    if (enabled && running) msg = [msg stringByAppendingString:@"（检测到微信正在运行，建议先完全退出）"];
    return ZBRes(YES, msg, log, @{@"ok": @(okCount), @"failed": @(failCount), @"enabled": @(enabled)});
}

+ (ZBResult *)restoreLog:(NSMutableString *)log {
    ZBMigrateLegacyBackups();
    NSString *diag = nil;
    NSArray<NSString *> *dirs = WCExptDirectories(&diag);
    if (diag.length) [log appendString:diag];
    if (!dirs.count) return ZBRes(NO, @"未找到微信实验缓存（请确认已安装微信并登录过）", log, nil);
    NSString *backupRoot = ZBBackupDir(@"WeChat");
    NSUInteger okCount = 0, failCount = 0, skipCount = 0;
    for (NSString *dir in dirs) {
        NSString *tag = [self tagForDir:dir];
        NSString *statePath = [[backupRoot stringByAppendingPathComponent:tag] stringByAppendingPathComponent:@"state.plist"];
        if (!ZBFileExists(statePath)) { skipCount++; [log appendFormat:@"目录 %@：没有原始状态快照\n", tag]; continue; }
        if ([self restoreDir:dir snapshotPath:statePath log:log]) {
            okCount++;
            [log appendFormat:@"已还原并解锁 %@\n", tag];
        } else {
            failCount++;
            [log appendFormat:@"还原失败 %@\n", tag];
        }
    }
    if (okCount == 0) return ZBRes(NO, @"没有可用的微信原始备份", log, @{@"enabled": @YES});
    return ZBRes(YES, @"微信液态玻璃已还原，请彻底退出微信后重新打开", log,
                 @{@"ok": @(okCount), @"failed": @(failCount), @"skipped": @(skipCount), @"enabled": @NO});
}

@end
