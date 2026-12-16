//
//  ZBWeiboStore.m
//  直板也要玻璃 —— 微博液态玻璃
//  复用 WBDuoGlass（QQ1828848182，GPL-3.0-only）的 WBABStore 实现，
//  并按微博 16.12.1（WBAB2 SDK）二进制实际逻辑更新：
//    - 登录后只读 <uid>_WBAB2Configuration.plist（来自 WBLatestAccountUserID），
//      未登录才读 WBAB2GlobalConfiguration.plist；
//    - manual 字典 1612010_WBAB2DataManual 优先级最高；
//    - WBAB2ServerValidVersionConfiguration[key] > "GC1" 会让 policy:2 读取失效。
//

#import "ZBStores.h"
#import "ZBBackend.h"
#import "WBSandbox.h"
#import "WBABStore.h"

static NSString *const kWBKeyTabEnable = @"p_current_liquidGlass_tab_enable";
static NSString *const kWBKeyTabDisable = @"feature_use_liquidGlass_tab_disable";
static NSString *const kWBKeyLegacySearch = @"p_feed_detail_dyna_bottom_bar_glass_search_enable";
static NSString *const kWBKeyLegacyHeight = @"p_enable_feed_detail_glass_height";

/// 16.12.1 生效的核心键（主开关 + 取反的禁用开关）+ 旧版兼容键。
static NSArray<NSString *> *WBKeys(void) {
    return @[kWBKeyTabEnable,
             kWBKeyTabDisable,
             kWBKeyLegacySearch,
             kWBKeyLegacyHeight];
}

static BOOL WBIsCoreKey(NSString *key) {
    return [key isEqualToString:kWBKeyTabEnable] || [key isEqualToString:kWBKeyTabDisable];
}

/// 每个键在「开启/关闭」时应该写入的字符串值。
/// 注意 feature_use_liquidGlass_tab_disable 是取反逻辑：false 才允许玻璃。
static NSString *WBValueFor(NSString *key, BOOL enabled) {
    if ([key isEqualToString:kWBKeyTabDisable]) return enabled ? @"false" : @"true";
    return enabled ? @"true" : @"false";
}

/// 生效配置里主开关开、且禁用开关没开，才算真正开启。
static BOOL WBEffectiveOn(NSString *prefs) {
    BOOL enable = [WBABStore isKeyEffectivelyOn:kWBKeyTabEnable inPreferences:prefs];
    BOOL disable = [WBABStore isKeyEffectivelyOn:kWBKeyTabDisable inPreferences:prefs];
    return enable && !disable;
}

@implementation ZBWeiboStore

+ (ZBResult *)inspectWithLog:(NSMutableString *)log {
    NSString *diag = nil;
    NSArray<NSString *> *dirs = WBPreferencesDirectories(&diag);
    if (diag.length) [log appendString:diag];
    if (!dirs.count) return ZBRes(NO, @"未找到微博偏好目录（请确认已安装微博并启动过）", log, nil);
    NSMutableArray *items = [NSMutableArray array];
    BOOL anyOn = NO;
    for (NSString *prefs in dirs) {
        NSArray<WBABFile *> *files = [WBABStore abFilesInPreferences:prefs];
        BOOL locked = [WBABStore isLocked:prefs];
        NSString *uid = [WBABStore latestAccountUIDInPreferences:prefs];
        NSString *activeName = [WBABStore activeConfigurationNameInPreferences:prefs];
        BOOL on = WBEffectiveOn(prefs);
        if (on) anyOn = YES;
        [log appendFormat:@"偏好目录：%@（%lu 个 AB 文件，%@）\n", prefs, (unsigned long)files.count, locked ? @"已锁定" : @"未锁定"];
        [log appendFormat:@"当前账号：%@ · 生效配置：%@\n", uid ?: @"未登录", activeName];
        for (NSString *k in WBKeys()) {
            NSDictionary<NSString *, NSString *> *vals = [WBABStore valuesForKey:k inPreferences:prefs];
            [log appendFormat:@"  %@ = %@\n", k, vals.count ? vals : @{@"(无)": @"(无)"}];
        }
        [log appendFormat:@"  ⇒ 生效判定：%@（生效配置主开关%@，禁用开关%@）\n",
         on ? @"已开启" : @"未开启",
         [WBABStore isKeyEffectivelyOn:kWBKeyTabEnable inPreferences:prefs] ? @"开" : @"关",
         [WBABStore isKeyEffectivelyOn:kWBKeyTabDisable inPreferences:prefs] ? @"开(禁用)" : @"关"];
        [items addObject:@{@"prefs": prefs, @"enabled": @(on), @"locked": @(locked),
                           @"files": @(files.count), @"active": activeName ?: @""}];
    }
    return ZBRes(YES, anyOn ? @"微博液态玻璃已开启" : @"微博液态玻璃未开启", log,
                 @{@"dirs": items, @"enabled": @(anyOn)});
}

+ (ZBResult *)setEnabled:(BOOL)enabled log:(NSMutableString *)log {
    if ([WBABStore weiboRunning]) {
        [log appendString:@"微博正在运行，请先彻底退出微博。\n"];
        return ZBRes(NO, @"请先彻底退出微博再操作", log, nil);
    }
    NSString *diag = nil;
    NSArray<NSString *> *dirs = WBPreferencesDirectories(&diag);
    if (diag.length) [log appendString:diag];
    if (!dirs.count) return ZBRes(NO, @"未找到微博偏好目录", log, nil);
    BOOL anyWrite = NO, coreOk = YES, nowOn = NO;
    for (NSString *prefs in dirs) {
        // 所有键都在第一次写入前拍快照，保证还原后不残留空文件或半改状态。
        [WBABStore ensureSnapshotForKeys:WBKeys() inPreferences:prefs];
        for (NSString *k in WBKeys()) {
            NSString *v = WBValueFor(k, enabled);
            WBWriteResult *r = [WBABStore setKey:k stringValue:v inPreferences:prefs];
            if (r.message.length) [log appendFormat:@"%@\n", r.message];
            if (r.ok) anyWrite = YES;
            else if (WBIsCoreKey(k)) coreOk = NO;
        }
        BOOL effective = WBEffectiveOn(prefs);
        nowOn = effective;
        NSString *activeName = [WBABStore activeConfigurationNameInPreferences:prefs];
        [log appendFormat:@"写入后判定：%@（生效配置 %@）\n", effective ? @"已开启" : @"未开启", activeName];
        if (enabled) {
            if (effective) {
                // 开启后锁定 AB 缓存，防止微博启动时用服务端配置覆盖。
                WBSetPrefsLocked(prefs, YES);
            } else {
                coreOk = NO;
            }
        } else {
            WBSetPrefsLocked(prefs, NO);
            if (effective) coreOk = NO;
        }
    }
    if (!anyWrite) {
        return ZBRes(NO, @"未找到微博实验配置，请先打开微博首页一次，再完全退出后刷新", log, nil);
    }
    if (!coreOk) {
        return ZBRes(NO, enabled ? @"微博液态玻璃写入后未生效，请检查配置文件权限" : @"微博液态玻璃关闭后仍为开启状态",
                    log, @{@"ok": @NO, @"enabled": @(nowOn)});
    }
    return ZBRes(YES, enabled ? @"微博液态玻璃已写入，请重新打开微博" : @"微博液态玻璃已关闭，请重新打开微博",
                 log, @{@"ok": @YES, @"enabled": @(enabled ? nowOn : NO)});
}

+ (ZBResult *)restoreLog:(NSMutableString *)log {
    if ([WBABStore weiboRunning]) {
        [log appendString:@"微博正在运行，请先彻底退出微博。\n"];
        return ZBRes(NO, @"请先彻底退出微博再操作", log, nil);
    }
    NSString *diag = nil;
    NSArray<NSString *> *dirs = WBPreferencesDirectories(&diag);
    if (diag.length) [log appendString:diag];
    BOOL any = NO;
    for (NSString *prefs in dirs) {
        for (NSString *k in WBKeys()) {
            if (![WBABStore hasSnapshotForKey:k inPreferences:prefs]) continue;
            WBWriteResult *r = [WBABStore restoreKey:k inPreferences:prefs];
            if (r.message.length) [log appendFormat:@"%@\n", r.message];
            if (r.ok) any = YES;
        }
        WBSetPrefsLocked(prefs, NO);
        NSString *activeName = [WBABStore activeConfigurationNameInPreferences:prefs];
        [log appendFormat:@"还原后判定：%@（生效配置 %@）\n", WBEffectiveOn(prefs) ? @"仍开启" : @"已关闭", activeName];
    }
    if (!any) return ZBRes(NO, @"没有找到微博原始设置快照", log, nil);
    return ZBRes(YES, @"已恢复微博原始设置，请重新打开微博", log, @{@"enabled": @NO});
}

@end
