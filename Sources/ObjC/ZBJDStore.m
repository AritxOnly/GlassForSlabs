//
//  ZBJDStore.m
//  直板也要玻璃 —— 京东液态玻璃（com.360buy.jdmobile）
//
//  京东的底栏样式由三处配置共同决定（与玻璃助手 1.5.6 行为一致）：
//    Library/Caches/JDUCTheme/JDThemeAssistant_currentCustomThemeInfo.plist
//      result.navType / navStyle / nextNavType / nextNavStyle（NSNumber）
//    Library/Caches/JDMobileConfig/JDMobileConfigFile.plist
//      GlassEffectAdapter.Switch.enable（NSString "1"/"0"）
//      JDTabBar.AINavStartVersion.value（启动版本号，开启时等于当前 App 版本）
//    Library/Preferences/com.360buy.jdmobile.plist（NSUserDefaults 键）
//      JDTabBar_theme_nextNavType = { nextNavType, nextNavStyle }（NSNumber）
//  当前版本号从偏好 plist 的若干候选键中读取（只接受数字与点组成的 2~4 段版本串）。
//
//  京东判定（isGlassNavEnable）：
//    router navType == 1（verType != 0） && 灰度开关 boolValue && device.tier != 2
//  主题 nextNavType 仅在 AINavStartVersion < 客户端版本时保留，否则被覆盖为 @YES；
//  因此开启写当前版本（compare == 0 → 强制 @YES），关闭写 "0.0.0"（compare == -1 → 保留 @0）。
//
//  开启：写三处配置后把灰度文件及其所在目录标为不可改（UF_IMMUTABLE）。
//  关闭：写入关闭值（@0 / "0" / "0.0.0"），不等同于还原。
//  还原：只还原目标字段（原本不存在的字段会被移除），保留其它配置变化。
//  备份：Documents/Backups/JD/OriginalSettings-<md5(identity)>.plist
//

#import "ZBStores.h"
#import "ZBBackend.h"
#import <sys/stat.h>

static NSString *const kJDBundle = @"com.360buy.jdmobile";
static NSString *const kJDThemeRel = @"Library/Caches/JDUCTheme/JDThemeAssistant_currentCustomThemeInfo.plist";
static NSString *const kJDConfigRel = @"Library/Caches/JDMobileConfig/JDMobileConfigFile.plist";
static NSString *const kJDPrefsRel = @"Library/Preferences/com.360buy.jdmobile.plist";
static NSString *const kJDPrefsNavKey = @"JDTabBar_theme_nextNavType";

static NSArray<NSString *> *JDVersionKeys(void) {
    return @[@"com.jd.kll.appVersion", @"JDFireHistoryVersionKey",
             @"JMAclientVersion_JMA", @"reactlastappversion"];
}

static NSArray<NSString *> *JDThemeNavKeys(void) {
    return @[@"navType", @"navStyle", @"nextNavType", @"nextNavStyle"];
}

static NSString *JDIdentity(NSString *container) {
    if ([container hasPrefix:@"/private/var/"]) return [container substringFromIndex:8];
    return container;
}

static id JDReadPlist(NSString *path, NSPropertyListFormat *fmtOut, NSError **err) {
    NSData *d = ZBReadData(path, err);
    if (!d) return nil;
    NSPropertyListFormat fmt = NSPropertyListBinaryFormat_v1_0;
    id obj = [NSPropertyListSerialization propertyListWithData:d options:0 format:&fmt error:err];
    if (fmtOut) *fmtOut = fmt;
    return obj;
}

static NSData *JDEncodePlist(id obj, NSPropertyListFormat fmt, NSError **err) {
    NSPropertyListFormat out = (fmt == NSPropertyListOpenStepFormat) ? NSPropertyListBinaryFormat_v1_0 : fmt;
    NSData *d = [NSPropertyListSerialization dataWithPropertyList:obj format:out options:0 error:err];
    if (!d) d = [NSPropertyListSerialization dataWithPropertyList:obj format:NSPropertyListBinaryFormat_v1_0 options:0 error:err];
    return d;
}

static void JDGrantPaths(NSString *container) {
    ZBBackend *be = ZBBackend.shared;
    [be grantAccess:[container stringByAppendingPathComponent:@"Library/Caches/JDUCTheme"]];
    [be grantAccess:[container stringByAppendingPathComponent:@"Library/Caches/JDMobileConfig"]];
    [be grantAccess:[container stringByAppendingPathComponent:@"Library/Preferences"]];
    [be grantAccess:[container stringByAppendingPathComponent:kJDThemeRel]];
    [be grantAccess:[container stringByAppendingPathComponent:kJDConfigRel]];
    [be grantAccess:[container stringByAppendingPathComponent:kJDPrefsRel]];
}

static NSString *JDVersion(NSString *container) {
    NSString *prefsPath = [container stringByAppendingPathComponent:kJDPrefsRel];
    NSDictionary *prefs = [NSDictionary dictionaryWithContentsOfFile:prefsPath];
    if (![prefs isKindOfClass:NSDictionary.class]) return nil;
    NSCharacterSet *digits = [NSCharacterSet characterSetWithCharactersInString:@"0123456789"];
    for (NSString *key in JDVersionKeys()) {
        id v = prefs[key];
        if (![v isKindOfClass:NSString.class]) continue;
        NSString *s = [(NSString *)v stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        if (s.length == 0 || s.length > 0x40) continue;
        NSArray<NSString *> *parts = [s componentsSeparatedByString:@"."];
        if (parts.count < 2 || parts.count > 4) continue;
        BOOL ok = YES;
        for (NSString *p in parts) {
            if (p.length == 0 || [p rangeOfCharacterFromSet:[digits invertedSet]].location != NSNotFound) { ok = NO; break; }
        }
        if (ok) return s;
    }
    return nil;
}

static NSString *JDBaselinePath(NSString *container) {
    NSString *identity = JDIdentity(container);
    NSData *idData = [identity dataUsingEncoding:NSUTF8StringEncoding];
    NSString *md5 = ZBMD5Hex(idData ?: [NSData data]);
    NSString *name = [NSString stringWithFormat:@"OriginalSettings-%@.plist", md5];
    return [ZBBackupDir(@"JD") stringByAppendingPathComponent:name];
}

/// 可写入 plist 的值做深拷贝（保留字典/数组/数值类型，避免直接引用被后续修改）
static id JDCopyField(id obj) {
    if (!obj) return nil;
    if ([NSPropertyListSerialization propertyList:obj isValidForFormat:NSPropertyListBinaryFormat_v1_0]) {
        NSData *d = [NSPropertyListSerialization dataWithPropertyList:obj format:NSPropertyListBinaryFormat_v1_0 options:0 error:nil];
        if (d) {
            id copy = [NSPropertyListSerialization propertyListWithData:d options:NSPropertyListImmutable format:NULL error:nil];
            if (copy) return copy;
        }
    }
    return obj;
}

/// 按路径取嵌套字典字段（对应玻璃助手的 _JDGet）
static id JDGetPath(NSDictionary *root, NSArray<NSString *> *path) {
    id cur = root;
    for (NSString *k in path) {
        if (![cur isKindOfClass:NSDictionary.class]) return nil;
        cur = ((NSDictionary *)cur)[k];
        if (!cur) return nil;
    }
    return cur;
}

/// 按路径写嵌套字典字段（对应玻璃助手的 _JDSet，缺失的字典会自动创建）
static void JDSetPath(NSMutableDictionary *root, NSArray<NSString *> *path, id value) {
    if (!path.count) return;
    NSMutableDictionary *cur = root;
    for (NSUInteger i = 0; i + 1 < path.count; i++) {
        NSString *k = path[i];
        id child = cur[k];
        NSMutableDictionary *next = nil;
        if ([child isKindOfClass:NSMutableDictionary.class]) {
            next = child;
        } else if ([child isKindOfClass:NSDictionary.class]) {
            next = [child mutableCopy];
            cur[k] = next;
        } else {
            next = [NSMutableDictionary dictionary];
            cur[k] = next;
        }
        cur = next;
    }
    cur[path.lastObject] = value;
}

static BOOL JDRemovePathInDict(NSMutableDictionary *dict, NSArray<NSString *> *path, NSUInteger idx) {
    NSString *key = path[idx];
    if (idx == path.count - 1) {
        if (!dict[key]) return NO;
        [dict removeObjectForKey:key];
        return YES;
    }
    id child = dict[key];
    NSMutableDictionary *cur = nil;
    if ([child isKindOfClass:NSMutableDictionary.class]) {
        cur = child;
    } else if ([child isKindOfClass:NSDictionary.class]) {
        cur = [child mutableCopy];
        dict[key] = cur;
    } else {
        return NO;
    }
    BOOL removed = JDRemovePathInDict(cur, path, idx + 1);
    if (removed && [cur count] == 0) [dict removeObjectForKey:key];
    return removed;
}

/// 按路径删除嵌套字段，并自底向上清理变空的父字典（对应玻璃助手的空容器清理）
static void JDRemovePath(NSMutableDictionary *root, NSArray<NSString *> *path) {
    if (!path.count) return;
    JDRemovePathInDict(root, path, 0);
}

/// 目标字段快照：主题 4 项 + 灰度 2 项 + 偏好导航字典
static NSDictionary *JDSnapshotFields(NSDictionary *theme, NSDictionary *config, NSDictionary *prefs) {
    NSMutableDictionary *themeFields = [NSMutableDictionary dictionary];
    for (NSString *k in JDThemeNavKeys()) {
        id v = JDGetPath(theme, @[@"result", k]);
        if (v) themeFields[k] = JDCopyField(v);
    }
    NSMutableDictionary *cfgFields = [NSMutableDictionary dictionary];
    id sw = JDGetPath(config, @[@"GlassEffectAdapter", @"Switch", @"enable"]);
    if (sw) cfgFields[@"switchEnable"] = JDCopyField(sw);
    id sv = JDGetPath(config, @[@"JDTabBar", @"AINavStartVersion", @"value"]);
    if (sv) cfgFields[@"startVersion"] = JDCopyField(sv);
    NSMutableDictionary *prefsFields = [NSMutableDictionary dictionary];
    id nav = prefs[kJDPrefsNavKey];
    if (nav) prefsFields[kJDPrefsNavKey] = JDCopyField(nav);
    return @{
        @"theme": themeFields,
        @"config": cfgFields,
        @"prefs": prefsFields,
    };
}

/// 写入开启/关闭值（与玻璃助手 1.5.6 完全一致）
static void JDApplyTargets(NSMutableDictionary *theme, NSMutableDictionary *config,
                           NSMutableDictionary *prefs, BOOL enabled, NSString *version) {
    id nav = enabled ? @1 : @0;
    id style = @0;
    JDSetPath(theme, @[@"result", @"navType"], nav);
    JDSetPath(theme, @[@"result", @"navStyle"], style);
    JDSetPath(theme, @[@"result", @"nextNavType"], nav);
    JDSetPath(theme, @[@"result", @"nextNavStyle"], style);

    JDSetPath(config, @[@"GlassEffectAdapter", @"Switch", @"enable"], enabled ? @"1" : @"0");
    JDSetPath(config, @[@"JDTabBar", @"AINavStartVersion", @"value"],
              enabled ? (version ?: @"0.0.0") : @"0.0.0");

    JDSetPath(prefs, @[kJDPrefsNavKey, @"nextNavType"], nav);
    JDSetPath(prefs, @[kJDPrefsNavKey, @"nextNavStyle"], style);
}

/// 只还原目标字段：原本存在的写回原值，原本不存在的移除（对应玻璃助手的 restore）
static BOOL JDRestoreFields(NSMutableDictionary *theme, NSMutableDictionary *config,
                            NSMutableDictionary *prefs, NSDictionary *fields, NSDictionary *backup) {
    NSDictionary *themeFields = [fields[@"theme"] isKindOfClass:NSDictionary.class] ? fields[@"theme"] : nil;
    NSDictionary *cfgFields = [fields[@"config"] isKindOfClass:NSDictionary.class] ? fields[@"config"] : nil;
    if (!themeFields || !cfgFields) return NO;

    for (NSString *k in JDThemeNavKeys()) {
        NSArray<NSString *> *path = @[@"result", k];
        id v = themeFields[k];
        if (v != nil) JDSetPath(theme, path, v);
        else JDRemovePath(theme, path);
    }

    id sw = cfgFields[@"switchEnable"];
    if (sw != nil) JDSetPath(config, @[@"GlassEffectAdapter", @"Switch", @"enable"], sw);
    else JDRemovePath(config, @[@"GlassEffectAdapter", @"Switch", @"enable"]);
    id sv = cfgFields[@"startVersion"];
    if (sv != nil) JDSetPath(config, @[@"JDTabBar", @"AINavStartVersion", @"value"], sv);
    else JDRemovePath(config, @[@"JDTabBar", @"AINavStartVersion", @"value"]);

    // 清理旧版实现曾写到灰度文件顶层的两个键（仅当它们原本不存在时）
    NSDictionary *legacyTop = [cfgFields[@"top"] isKindOfClass:NSDictionary.class] ? cfgFields[@"top"] : @{};
    for (NSString *k in @[@"JDTabBar_theme_nextNavType", @"JDTabBar_theme_nextNavStyle"]) {
        if (!legacyTop[k] && config[k]) [config removeObjectForKey:k];
    }

    // 偏好导航：新备份在 fields.prefs，旧备份回退到 files[2] 的原始偏好 plist
    NSDictionary *prefsFields = [fields[@"prefs"] isKindOfClass:NSDictionary.class] ? fields[@"prefs"] : nil;
    id origNav = nil;
    BOOL havePrefsSnapshot = NO;
    if (prefsFields) {
        havePrefsSnapshot = YES;
        origNav = prefsFields[kJDPrefsNavKey];
    } else {
        NSArray *files = [backup[@"files"] isKindOfClass:NSArray.class] ? backup[@"files"] : nil;
        if (files.count >= 3 && [files[2] isKindOfClass:NSData.class] && [(NSData *)files[2] length] > 0) {
            id plist = [NSPropertyListSerialization propertyListWithData:files[2] options:0 format:NULL error:nil];
            if ([plist isKindOfClass:NSDictionary.class]) {
                havePrefsSnapshot = YES;
                origNav = ((NSDictionary *)plist)[kJDPrefsNavKey];
            }
        }
    }
    if (havePrefsSnapshot) {
        if ([origNav isKindOfClass:NSDictionary.class]) {
            NSDictionary *orig = origNav;
            for (NSString *sub in @[@"nextNavType", @"nextNavStyle"]) {
                NSArray<NSString *> *path = @[kJDPrefsNavKey, sub];
                id v = orig[sub];
                if (v != nil) JDSetPath(prefs, path, v);
                else JDRemovePath(prefs, path);
            }
        } else if (origNav != nil) {
            prefs[kJDPrefsNavKey] = origNav;
        } else {
            JDRemovePath(prefs, @[kJDPrefsNavKey, @"nextNavType"]);
            JDRemovePath(prefs, @[kJDPrefsNavKey, @"nextNavStyle"]);
        }
    }
    return YES;
}

/// 仅切换 UF_IMMUTABLE（不 chmod），与玻璃助手 _JDSetImmutable 一致
static BOOL JDSetImmutable(NSString *path, BOOL immutable) {
    struct stat st;
    if (lstat(path.fileSystemRepresentation, &st) != 0) return NO;
    u_int32_t flags = (u_int32_t)st.st_flags;
    u_int32_t want = immutable ? (flags | UF_IMMUTABLE) : (flags & ~UF_IMMUTABLE);
    if (want == flags) return YES;
    return chflags(path.fileSystemRepresentation, want) == 0;
}

static BOOL JDIsImmutable(NSString *path) {
    struct stat st;
    if (lstat(path.fileSystemRepresentation, &st) != 0) return NO;
    return (st.st_flags & UF_IMMUTABLE) != 0;
}

/// 解锁：先解所在目录、再解文件（对应玻璃助手 _JDUnlockConfig）；
/// 同时修复旧版本 ZBSetFrozen 可能把目录 chmod 成 0444/0644 的遗留权限。
static BOOL JDUnlockConfig(NSString *filePath) {
    NSString *dir = [filePath stringByDeletingLastPathComponent];
    BOOL ok = JDSetImmutable(dir, NO);
    struct stat st;
    if (lstat(dir.fileSystemRepresentation, &st) == 0 && S_ISDIR(st.st_mode)) {
        mode_t mode = st.st_mode & 0777;
        if ((mode & 0700) != 0700) chmod(dir.fileSystemRepresentation, mode | 0700);
    }
    if (ok) ok = JDSetImmutable(filePath, NO);
    return ok;
}

static void JDRollbackFiles(NSString *themePath, NSData *oldTheme, NSString *configPath, NSData *oldConfig,
                            NSString *prefsPath, NSData *oldPrefs) {
    if (oldTheme) ZBWritePreserve(themePath, oldTheme, nil);
    if (oldConfig) ZBWritePreserve(configPath, oldConfig, nil);
    if (oldPrefs) ZBWritePreserve(prefsPath, oldPrefs, nil);
    else [[NSFileManager defaultManager] removeItemAtPath:prefsPath error:nil];
}

/// 写三份文件并回读校验，失败时回滚
static BOOL JDCommitFiles(NSString *themePath, NSData *newTheme, NSData *oldTheme,
                          NSString *configPath, NSData *newConfig, NSData *oldConfig,
                          NSString *prefsPath, NSData *newPrefs, NSData *oldPrefs,
                          NSError **errOut) {
    BOOL ok = ZBWritePreserve(themePath, newTheme, errOut)
           && ZBWritePreserve(configPath, newConfig, errOut)
           && ZBWritePreserve(prefsPath, newPrefs, errOut);
    BOOL verify = ok && [ZBReadData(themePath, nil) isEqualToData:newTheme]
                     && [ZBReadData(configPath, nil) isEqualToData:newConfig]
                     && [ZBReadData(prefsPath, nil) isEqualToData:newPrefs];
    if (!verify) JDRollbackFiles(themePath, oldTheme, configPath, oldConfig, prefsPath, oldPrefs);
    return verify;
}

@implementation ZBJDStore

+ (BOOL)validTheme:(NSDictionary *)theme config:(NSDictionary *)config {
    if (![theme isKindOfClass:NSDictionary.class] || ![config isKindOfClass:NSDictionary.class]) return NO;
    if (![theme[@"result"] isKindOfClass:NSDictionary.class]) return NO;
    if (![config[@"JDTabBar"] isKindOfClass:NSDictionary.class]) return NO;
    return YES;
}

+ (ZBResult *)inspectWithLog:(NSMutableString *)log {
    [log appendFormat:@"正在定位京东主题配置…\n"];
    ZBBackend *be = [ZBBackend shared];
    NSString *container = [be containerForBundle:kJDBundle log:log];
    if (!container) {
        return ZBRes(NO, @"未找到京东，请先安装并打开首页一次，再刷新。", log, @{@"container": @""});
    }
    JDGrantPaths(container);
    [log appendFormat:@"京东容器：%@\n", container];
    NSError *err = nil;
    NSPropertyListFormat fmt1 = 0, fmt2 = 0, fmt3 = 0;
    NSString *themePath = [container stringByAppendingPathComponent:kJDThemeRel];
    NSString *configPath = [container stringByAppendingPathComponent:kJDConfigRel];
    NSString *prefsPath = [container stringByAppendingPathComponent:kJDPrefsRel];
    id theme = JDReadPlist(themePath, &fmt1, &err);
    if (!theme) {
        [log appendFormat:@"主题文件读取失败：%@\n", ZBErrText(err)];
        return ZBRes(NO, @"京东配置无法读取，请先打开京东首页一次，再完全退出后刷新", log, @{@"container": container});
    }
    err = nil;
    id config = JDReadPlist(configPath, &fmt2, &err);
    if (!config) {
        [log appendFormat:@"灰度文件读取失败：%@\n", ZBErrText(err)];
        return ZBRes(NO, @"京东配置无法读取，请先打开京东首页一次，再完全退出后刷新", log, @{@"container": container});
    }
    if (![self validTheme:theme config:config]) {
        return ZBRes(NO, @"京东主题或灰度结构不兼容，未进行修改", log, @{@"container": container});
    }
    id prefsObj = JDReadPlist(prefsPath, &fmt3, NULL);
    NSDictionary *prefs = [prefsObj isKindOfClass:NSDictionary.class] ? prefsObj : @{};

    NSDictionary *adapter = config[@"GlassEffectAdapter"];
    NSDictionary *sw = [adapter isKindOfClass:NSDictionary.class] ? adapter[@"Switch"] : nil;
    id enableVal = [sw isKindOfClass:NSDictionary.class] ? sw[@"enable"] : nil;
    BOOL glassGate = [enableVal isKindOfClass:NSString.class] && [(NSString *)enableVal isEqualToString:@"1"];
    NSDictionary *tab = config[@"JDTabBar"];
    NSDictionary *ainav = [tab isKindOfClass:NSDictionary.class] ? tab[@"AINavStartVersion"] : nil;
    id startVal = [ainav isKindOfClass:NSDictionary.class] ? ainav[@"value"] : nil;
    NSString *version = JDVersion(container);
    BOOL startupOverride = version && [startVal isKindOfClass:NSString.class] && [(NSString *)startVal isEqualToString:version];
    BOOL enabled = glassGate && startupOverride;
    id prefsNav = prefs[kJDPrefsNavKey];
    NSString *baseline = JDBaselinePath(container);
    BOOL canRestore = ZBFileExists(baseline);
    BOOL themeFrozen = JDIsImmutable(themePath) || ZBIsFrozen(themePath);
    BOOL configFrozen = JDIsImmutable(configPath) || ZBIsFrozen(configPath);
    BOOL configDirFrozen = JDIsImmutable([configPath stringByDeletingLastPathComponent]) || ZBIsFrozen([configPath stringByDeletingLastPathComponent]);

    [log appendFormat:@"主题 result：%@\n", theme[@"result"]];
    [log appendFormat:@"灰度开关：%@，启动版本：%@（当前 %@）\n",
        enableVal ?: @"无", startVal ?: @"无", version ?: @"未读取到版本号"];
    [log appendFormat:@"偏好导航：%@\n", prefsNav ?: @"无"];
    [log appendFormat:@"主题冻结=%d 灰度冻结=%d 灰度目录冻结=%d 原始备份=%d\n",
        themeFrozen, configFrozen, configDirFrozen, canRestore];

    NSString *msg;
    if (version == nil) msg = @"无法从京东数据目录读取有效版本号，请先打开京东一次并完全退出后重试";
    else if (enabled) msg = @"已锁定京东灰度文件，请重新打开京东";
    else msg = @"京东液态玻璃当前已关闭";

    ZBResult *r = ZBRes(version != nil, msg, log, @{
        @"container": container,
        @"version": version ?: @"",
        @"versionReadable": @(version != nil),
        @"enabled": @(enabled),
        @"glassGate": @(glassGate),
        @"startupOverride": @(startupOverride),
        @"canRestore": @(canRestore),
        @"configFrozen": @(configFrozen),
        @"configDirFrozen": @(configDirFrozen),
        @"themeFrozen": @(themeFrozen),
    });
    return r;
}

+ (ZBResult *)setEnabled:(BOOL)enabled log:(NSMutableString *)log {
    [log appendFormat:@"%@…\n", enabled ? @"正在更新京东液态玻璃" : @"正在关闭京东液态玻璃"];
    ZBBackend *be = [ZBBackend shared];
    NSString *container = [be containerForBundle:kJDBundle log:log];
    if (!container) return ZBRes(NO, @"未找到京东，请先安装并打开首页一次，再刷新。", log, @{});
    JDGrantPaths(container);
    // 先解除锁定（同玻璃助手：解锁目录与灰度文件，并修复旧版目录权限），便于读取与写入
    JDUnlockConfig([container stringByAppendingPathComponent:kJDConfigRel]);
    NSError *err = nil;
    NSPropertyListFormat tfmt = 0, cfmt = 0, pfmt = 0;
    NSString *themePath = [container stringByAppendingPathComponent:kJDThemeRel];
    NSString *configPath = [container stringByAppendingPathComponent:kJDConfigRel];
    NSString *configDir = [configPath stringByDeletingLastPathComponent];
    NSString *prefsPath = [container stringByAppendingPathComponent:kJDPrefsRel];
    id themeObj = JDReadPlist(themePath, &tfmt, &err);
    if (!themeObj) return ZBRes(NO, @"京东配置无法读取，请先打开京东首页一次，再完全退出后刷新", log, @{});
    err = nil;
    id configObj = JDReadPlist(configPath, &cfmt, &err);
    if (!configObj) return ZBRes(NO, @"京东配置无法读取，请先打开京东首页一次，再完全退出后刷新", log, @{});
    if (![self validTheme:themeObj config:configObj]) {
        return ZBRes(NO, @"京东主题或灰度结构不兼容", log, @{});
    }
    err = nil;
    id prefsObj = JDReadPlist(prefsPath, &pfmt, &err);
    if (!prefsObj && ZBFileExists(prefsPath)) {
        [log appendFormat:@"偏好文件读取失败：%@\n", ZBErrText(err)];
        return ZBRes(NO, @"京东偏好配置无法读取，请先打开京东首页一次，再完全退出后刷新", log, @{});
    }
    if (prefsObj && ![prefsObj isKindOfClass:NSDictionary.class]) {
        return ZBRes(NO, @"京东偏好配置结构不兼容，未进行修改", log, @{});
    }
    NSDictionary *prefsDict = prefsObj ?: @{};

    NSString *baseline = JDBaselinePath(container);
    NSDictionary *baselineDict = nil;
    if (ZBFileExists(baseline)) {
        baselineDict = [NSDictionary dictionaryWithContentsOfFile:baseline];
        if (![baselineDict isKindOfClass:NSDictionary.class]) {
            return ZBRes(NO, @"京东原始备份格式无效", log, @{});
        }
        NSString *bIdentity = baselineDict[@"container"];
        if (![bIdentity isKindOfClass:NSString.class] || ![bIdentity isEqualToString:JDIdentity(container)]) {
            return ZBRes(NO, @"京东原始备份无法解析", log, @{});
        }
    }

    NSString *version = JDVersion(container);
    if (enabled && version == nil) {
        return ZBRes(NO, @"无法从京东数据目录读取有效版本号，请先打开京东一次并完全退出后重试", log, @{});
    }

    if (!baselineDict) {
        // 首次操作：保存三份原文件（主题、灰度、偏好）以及目标字段快照
        NSData *themeRaw = ZBReadData(themePath, nil);
        NSData *configRaw = ZBReadData(configPath, nil);
        NSData *prefsRaw = ZBReadData(prefsPath, nil) ?: [NSData data];
        if (!themeRaw || !configRaw) {
            return ZBRes(NO, @"无法保存京东原始设置，已停止修改", log, @{});
        }
        baselineDict = @{
            @"container": JDIdentity(container),
            @"created": ZBTimestamp(),
            @"files": @[themeRaw, configRaw, prefsRaw],
            @"fields": JDSnapshotFields(themeObj, configObj, prefsDict),
        };
        BOOL saved = [baselineDict writeToFile:baseline atomically:YES];
        [log appendFormat:@"保存原始设置：%@（%@）\n", saved ? @"成功" : @"失败", baseline];
        if (!saved) return ZBRes(NO, @"无法保存京东原始设置，已停止修改", log, @{});
    }

    NSMutableDictionary *theme = [themeObj mutableCopy];
    NSMutableDictionary *config = [configObj mutableCopy];
    NSMutableDictionary *prefs = [prefsDict mutableCopy];

    // 权限遗留清理：旧版曾对主题文件 chmod 0444
    ZBSetFrozen(themePath, NO);

    JDApplyTargets(theme, config, prefs, enabled, version);
    if (enabled) {
        [log appendFormat:@"写入主题导航（navType=1, navStyle=0, nextNavType=1, nextNavStyle=0）、灰度开关 1、启动版本 %@\n", version];
    } else {
        [log appendFormat:@"写入关闭值（result 四项为 0、灰度开关 0、启动版本 0.0.0）\n"];
    }

    NSError *encErr = nil;
    NSData *newTheme = JDEncodePlist(theme, tfmt, &encErr);
    if (!newTheme) return ZBRes(NO, @"京东配置无法编码，未进行修改", log, @{});
    encErr = nil;
    NSData *newConfig = JDEncodePlist(config, cfmt, &encErr);
    if (!newConfig) return ZBRes(NO, @"京东配置无法编码，未进行修改", log, @{});
    encErr = nil;
    NSData *newPrefs = JDEncodePlist(prefs, pfmt, &encErr);
    if (!newPrefs) return ZBRes(NO, @"京东偏好配置无法编码，未进行修改", log, @{});

    NSData *oldTheme = ZBReadData(themePath, nil);
    NSData *oldConfig = ZBReadData(configPath, nil);
    NSData *oldPrefs = ZBReadData(prefsPath, nil);
    BOOL verify = JDCommitFiles(themePath, newTheme, oldTheme,
                                configPath, newConfig, oldConfig,
                                prefsPath, newPrefs, oldPrefs, &encErr);
    if (!verify) {
        [log appendFormat:@"写入失败：%@\n", ZBErrText(encErr)];
        return ZBRes(NO, @"京东写入失败，已回滚本次修改", log, @{});
    }

    if (enabled) {
        BOOL lock1 = JDSetImmutable(configPath, YES);
        BOOL lock2 = lock1 ? JDSetImmutable(configDir, YES) : NO;
        [log appendFormat:@"锁定灰度文件=%@ 目录=%@\n", lock1 ? @"成功" : @"失败", lock2 ? @"成功" : @"失败"];
        if (!lock1 || !lock2) {
            // 回滚
            JDUnlockConfig(configPath);
            JDRollbackFiles(themePath, oldTheme, configPath, oldConfig, prefsPath, oldPrefs);
            return ZBRes(NO, @"灰度文件无法锁定，已回滚本次修改", log, @{});
        }
        return ZBRes(YES, @"已锁定京东灰度文件，请重新打开京东", log, @{@"container": container, @"version": version ?: @""});
    }
    return ZBRes(YES, @"已关闭京东液态玻璃，请重新打开京东", log, @{@"container": container});
}

+ (ZBResult *)restoreLog:(NSMutableString *)log {
    [log appendString:@"正在恢复京东原始设置…\n"];
    ZBBackend *be = [ZBBackend shared];
    NSString *container = [be containerForBundle:kJDBundle log:log];
    if (!container) return ZBRes(NO, @"未找到京东，请先安装并打开首页一次，再刷新。", log, @{});
    JDGrantPaths(container);
    NSString *baseline = JDBaselinePath(container);
    if (!ZBFileExists(baseline)) return ZBRes(NO, @"尚未保存京东原始设置", log, @{});
    NSDictionary *b = [NSDictionary dictionaryWithContentsOfFile:baseline];
    if (![b isKindOfClass:NSDictionary.class]) return ZBRes(NO, @"京东原始备份已损坏，未进行修改", log, @{});
    NSString *bIdentity = b[@"container"];
    if (![bIdentity isKindOfClass:NSString.class] || ![bIdentity isEqualToString:JDIdentity(container)]) {
        return ZBRes(NO, @"京东原始备份无效", log, @{});
    }
    NSDictionary *fields = [b[@"fields"] isKindOfClass:NSDictionary.class] ? b[@"fields"] : nil;
    if (!fields) return ZBRes(NO, @"京东原始备份无法解析", log, @{});

    NSString *themePath = [container stringByAppendingPathComponent:kJDThemeRel];
    NSString *configPath = [container stringByAppendingPathComponent:kJDConfigRel];
    NSString *configDir = [configPath stringByDeletingLastPathComponent];
    NSString *prefsPath = [container stringByAppendingPathComponent:kJDPrefsRel];
    JDUnlockConfig(configPath);
    ZBSetFrozen(themePath, NO);

    NSError *err = nil;
    NSPropertyListFormat tfmt = 0, cfmt = 0, pfmt = 0;
    id themeObj = JDReadPlist(themePath, &tfmt, &err);
    if (!themeObj) return ZBRes(NO, @"京东配置无法读取，请先打开京东首页一次，再完全退出后刷新", log, @{});
    err = nil;
    id configObj = JDReadPlist(configPath, &cfmt, &err);
    if (!configObj) return ZBRes(NO, @"京东配置无法读取，请先打开京东首页一次，再完全退出后刷新", log, @{});
    if (![themeObj isKindOfClass:NSDictionary.class] || ![configObj isKindOfClass:NSDictionary.class]) {
        return ZBRes(NO, @"京东目标配置类型不兼容，未进行修改", log, @{});
    }
    err = nil;
    id prefsObj = JDReadPlist(prefsPath, &pfmt, &err);
    if (prefsObj && ![prefsObj isKindOfClass:NSDictionary.class]) {
        return ZBRes(NO, @"京东偏好配置结构不兼容，未进行修改", log, @{});
    }
    NSDictionary *prefsDict = prefsObj ?: @{};

    NSMutableDictionary *theme = [themeObj mutableCopy];
    NSMutableDictionary *config = [configObj mutableCopy];
    NSMutableDictionary *prefs = [prefsDict mutableCopy];
    if (!JDRestoreFields(theme, config, prefs, fields, b)) {
        return ZBRes(NO, @"京东原始备份无法解析", log, @{});
    }

    NSData *newTheme = JDEncodePlist(theme, tfmt, &err);
    if (!newTheme) return ZBRes(NO, @"京东配置无法编码，未进行修改", log, @{});
    NSData *newConfig = JDEncodePlist(config, cfmt, &err);
    if (!newConfig) return ZBRes(NO, @"京东配置无法编码，未进行修改", log, @{});
    NSData *newPrefs = JDEncodePlist(prefs, pfmt, &err);
    if (!newPrefs) return ZBRes(NO, @"京东偏好配置无法编码，未进行修改", log, @{});

    NSData *oldTheme = ZBReadData(themePath, nil);
    NSData *oldConfig = ZBReadData(configPath, nil);
    NSData *oldPrefs = ZBReadData(prefsPath, nil);
    BOOL ok = JDCommitFiles(themePath, newTheme, oldTheme,
                            configPath, newConfig, oldConfig,
                            prefsPath, newPrefs, oldPrefs, &err);
    [log appendFormat:@"还原目标字段：%@\n", ok ? @"成功" : @"失败"];
    if (!ok) {
        [log appendFormat:@"写入失败：%@\n", ZBErrText(err)];
        return ZBRes(NO, @"京东操作失败，已回滚本次修改", log, @{});
    }
    return ZBRes(YES, @"已恢复京东原始设置", log, @{@"container": container});
}

@end
