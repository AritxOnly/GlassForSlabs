//
//  ZBQQStore.m
//  直板也要玻璃 —— QQ 液态玻璃（基于 QQ 9.3.95 的逆向结论）
//
//  新机制（9.3.95）：
//    Library/Preferences/com.tencent.mqq.plist
//    键：qq_liquid_glass_enabled_<uin>（NSUserDefaults 布尔值）
//    读取路径：-[QQTabBarController isLiquidGlassEnabled] / setLiquidGlassEnabled:
//    生效条件：iOS >= 27、非 SE 机型、当前账号 uin 非空、支持的主题。
//
//  旧机制（9.3.90 / 玻璃助手 1.5.6，仅作兼容保留）：
//    Documents/mmkv/<uin>_mmkv.UnitedConfig.storage + .crc
//    键：qq_liquid_glass_enabled_key_switch（1 字节 0/1）
//
//  本工具以偏好键为主开关，同时把旧版 MMKV 键双写（存在对应存储文件时）；
//  首次修改前按账号备份，还原时一并恢复。
//

#import "ZBStores.h"
#import "ZBBackend.h"
#import <zlib.h>
#import <sys/stat.h>

static NSString *const kQQBundle = @"com.tencent.mqq";
static NSString *const kQQKeySwitch = @"qq_liquid_glass_enabled_key_switch";
static NSString *const kQQKeyPrefix = @"qq_liquid_glass_enabled_";

#pragma mark - MMKV v5-7 (QQ UnitedConfig，旧版兼容)

static void QQPuts(NSMutableData *d, uint64_t v) {
    do {
        uint8_t b = (uint8_t)(v & 0x7f);
        v >>= 7;
        if (v) b |= 0x80;
        [d appendBytes:&b length:1];
    } while (v);
}

static BOOL QQVarint(const uint8_t *p, NSUInteger len, NSUInteger *off, uint64_t *out) {
    uint64_t v = 0; int shift = 0;
    while (*off < len && shift <= 63) {
        uint8_t b = p[(*off)++];
        if (shift == 63 && (b & 1)) return NO;
        v |= (uint64_t)(b & 0x7f) << shift;
        if (!(b & 0x80)) { *out = v; return YES; }
        shift += 7;
    }
    return NO;
}

/// 解析 QQ MMKV 存储。返回 YES 时 entries 为 key -> NSData 值。
static BOOL QQKVDecode(NSData *data, NSData *meta, NSMutableDictionary<NSString *, NSData *> **entries, NSString **errText) {
    NSString *err = nil;
    NSMutableDictionary *dict = [NSMutableDictionary dictionary];
    if (data.length < 8 || data.length > 0x4000000) err = @"配置文件大小或元数据结构不支持";
    if (!err && (meta.length < 0x70 || meta.length > 0x10000)) err = @"配置文件大小或元数据结构不支持";
    const uint8_t *m = meta.bytes;
    const uint8_t *d = data.bytes;
    uint32_t ver = 0, eff = 0, crc = 0;
    if (!err) {
        memcpy(&ver, m + 4, 4); memcpy(&eff, m + 0x1c, 4); memcpy(&crc, m, 4);
        if (!((ver >= 5 && ver <= 7) || ver == 4)) err = @"配置文件版本或有效长度不支持";
    }
    if (!err) {
        if (eff == 0 || data.length - 4 < eff) err = @"配置文件版本或有效长度不支持";
    }
    if (!err) {
        for (int i = 0x0c; i < 0x1c; i++) if (m[i] != 0) { err = @"当前配置使用加密格式，未进行修改"; break; }
    }
    if (!err && ver >= 5 && (m[0x68] & 1)) err = @"当前配置启用了键过期格式，未进行修改";
    if (!err) {
        uint32_t c = (uint32_t)crc32(0L, d + 4, eff);
        if (c != crc) err = @"配置与 CRC 文件不匹配，请完全退出 QQ 后重试";
    }
    if (!err) {
        const uint8_t *p = d + 4; NSUInteger len = eff; NSUInteger off = 0; uint64_t tmp = 0;
        if (!QQVarint(p, len, &off, &tmp)) err = @"无法解析配置容器头";
        // QQ 的 MMKV v4 负载从头部 varint 之后一直排到有效长度末尾（没有额外的 tail）。
        while (!err && off < len) {
            uint64_t klen = 0, vlen = 0;
            if (!QQVarint(p, len, &off, &klen) || klen == 0 || klen > 0x1000 || off + klen > len) { err = @"配置键长度越界"; break; }
            NSString *key = [[NSString alloc] initWithBytes:p + off length:(NSUInteger)klen encoding:NSUTF8StringEncoding];
            off += (NSUInteger)klen;
            if (!key.length) { err = @"配置键长度越界"; break; }
            if (!QQVarint(p, len, &off, &vlen) || vlen > 0xffffff || off + vlen > len) { err = @"配置值结构无法完整解析"; break; }
            if (vlen > 0) dict[key] = [NSData dataWithBytes:p + off length:(NSUInteger)vlen];
            else [dict removeObjectForKey:key];
            off += (NSUInteger)vlen;
        }
        if (!err && off != len) err = @"配置值结构无法完整解析";
    }
    if (err) { if (errText) *errText = err; return NO; }
    if (entries) *entries = dict;
    return YES;
}

/// 按 QQ 的 MMKV v4 布局追加/覆盖一个键值（与玻璃助手一致：在有效负载末尾追加，
/// 增长文件按 16 KB 对齐，更新 data[0] 与 meta[0] / meta[0x1c]）。
static BOOL QQKVSetEntry(NSData *oldData, NSData *oldMeta, NSString *key, NSData *value,
                         NSData **outData, NSData **outMeta, BOOL *outChanged, NSString **errText) {
    NSMutableDictionary *entries = nil;
    NSString *err = nil;
    if (!QQKVDecode(oldData, oldMeta, &entries, &err)) { if (errText) *errText = err; return NO; }
    NSData *existing = entries[key];
    if ((existing == nil && value == nil) || (existing && value && [existing isEqualToData:value])) {
        if (outData) *outData = oldData;
        if (outMeta) *outMeta = oldMeta;
        if (outChanged) *outChanged = NO;
        return YES;
    }
    const uint8_t *od = oldData.bytes, *om = oldMeta.bytes;
    uint32_t prefix = 0, metaSize = 0;
    memcpy(&prefix, od, 4);
    memcpy(&metaSize, om + 0x1c, 4);
    if (prefix != metaSize || metaSize > oldData.length - 4) {
        if (errText) *errText = @"QQ MMKV 长度字段不一致，未进行修改";
        return NO;
    }
    NSData *kb = [key dataUsingEncoding:NSUTF8StringEncoding];
    if (!kb.length || kb.length > 0x1000) { if (errText) *errText = @"无效的配置键"; return NO; }
    NSMutableData *entry = [NSMutableData data];
    QQPuts(entry, kb.length);
    [entry appendData:kb];
    QQPuts(entry, value.length);
    if (value.length) [entry appendData:value];

    uint64_t newSize64 = (uint64_t)metaSize + entry.length;
    if (newSize64 > 0x3FFFFFD) { if (errText) *errText = @"配置文件增长超过限制"; return NO; }
    uint32_t newSize = (uint32_t)newSize64;
    NSMutableData *newData = [oldData mutableCopy];
    NSUInteger needed = (NSUInteger)newSize + 4;
    if (newData.length < needed) {
        NSUInteger grown = (needed + 0x4003) & ~(NSUInteger)0x3fff;
        [newData setLength:grown];
    }
    [newData replaceBytesInRange:NSMakeRange((NSUInteger)metaSize + 4, entry.length)
                        withBytes:entry.bytes length:entry.length];
    memcpy((uint8_t *)newData.mutableBytes, &newSize, 4);
    uint32_t crc = (uint32_t)crc32(0L, (const Bytef *)newData.bytes + 4, (uInt)newSize);
    NSMutableData *newMeta = [oldMeta mutableCopy];
    uint8_t *nm = newMeta.mutableBytes;
    memcpy(nm, &crc, 4);
    memcpy(nm + 0x1c, &newSize, 4);

    NSMutableDictionary *check = nil;
    NSString *verr = nil;
    if (!QQKVDecode(newData, newMeta, &check, &verr)) {
        if (errText) *errText = [@"写入前回读比较失败：" stringByAppendingString:verr ?: @"?"];
        return NO;
    }
    NSData *got = check[key];
    if (value.length ? ![value isEqualToData:got] : (got != nil)) {
        if (errText) *errText = @"写入前回读比较失败，未修改文件";
        return NO;
    }
    if (outData) *outData = newData;
    if (outMeta) *outMeta = newMeta;
    if (outChanged) *outChanged = YES;
    return YES;
}

#pragma mark - QQ container helpers

static NSString *QQContainer(NSMutableString *log) {
    return [ZBBackend.shared containerForBundle:kQQBundle log:log];
}

static NSString *QQPrefsPath(NSString *container) {
    return [container stringByAppendingPathComponent:@"Library/Preferences/com.tencent.mqq.plist"];
}

static BOOL QQValidAccountName(NSString *s) {
    if (s.length < 5 || s.length > 15) return NO;
    return [s rangeOfCharacterFromSet:[NSCharacterSet decimalDigitCharacterSet].invertedSet].location == NSNotFound;
}

/// 偏好里已有 qq_liquid_glass_enabled_<uin> 的账号。
static NSArray<NSString *> *QQPrefAccounts(NSDictionary *prefs) {
    NSMutableArray *out = [NSMutableArray array];
    for (NSString *k in prefs) {
        if (![k hasPrefix:kQQKeyPrefix]) continue;
        NSString *suf = [k substringFromIndex:kQQKeyPrefix.length];
        if (QQValidAccountName(suf) && ![out containsObject:suf]) [out addObject:suf];
    }
    return out;
}

static NSDictionary<NSString *, NSURL *> *QQStorageMap(NSString *container) {
    NSString *dir = [container stringByAppendingPathComponent:@"Documents/mmkv"];
    [ZBBackend.shared grantAccess:dir];
    NSMutableDictionary<NSString *, NSURL *> *map = [NSMutableDictionary dictionary];
    NSArray *names = [[NSFileManager defaultManager] contentsOfDirectoryAtPath:dir error:nil];
    for (NSString *n in names) {
        if (![n hasSuffix:@"_mmkv.UnitedConfig.storage"]) continue;
        NSString *acct = [n stringByReplacingOccurrencesOfString:@"_mmkv.UnitedConfig.storage" withString:@""];
        if (!QQValidAccountName(acct) || map[acct]) continue;
        map[acct] = [NSURL fileURLWithPath:[dir stringByAppendingPathComponent:n]];
    }
    return map;
}

static NSMutableDictionary *QQLoadMutablePlist(NSData *data, NSPropertyListFormat *fmt) {
    *fmt = NSPropertyListBinaryFormat_v1_0;
    if (!data.length) return [NSMutableDictionary dictionary];
    id obj = [NSPropertyListSerialization propertyListWithData:data
                                                       options:NSPropertyListMutableContainersAndLeaves
                                                        format:fmt error:nil];
    return [obj isKindOfClass:NSDictionary.class] ? [obj mutableCopy] : [NSMutableDictionary dictionary];
}

#pragma mark - Implementation

@implementation ZBQQStore

+ (ZBResult *)inspectWithLog:(NSMutableString *)log {
    NSString *container = QQContainer(log);
    if (!container.length) return ZBRes(NO, @"未找到 QQ 数据目录，请确认已安装并启动过 QQ", log, nil);
    [log appendFormat:@"QQ 容器：%@\n", container];
    int64_t tok = [ZBBackend.shared grantAccess:container];
    if (tok < 0) return ZBRes(NO, @"无法访问 QQ 数据目录", log, nil);
    NSString *prefsPath = QQPrefsPath(container);
    [ZBBackend.shared grantAccess:prefsPath];

    NSData *pd = ZBReadData(prefsPath, nil);
    NSDictionary *prefs = pd.length ? [NSPropertyListSerialization propertyListWithData:pd options:NSPropertyListImmutable format:NULL error:nil] : nil;
    if (![prefs isKindOfClass:NSDictionary.class]) prefs = @{};

    NSMutableArray<NSString *> *accounts = [NSMutableArray array];
    for (NSString *u in QQPrefAccounts(prefs)) if (![accounts containsObject:u]) [accounts addObject:u];
    NSDictionary<NSString *, NSURL *> *storageMap = QQStorageMap(container);
    for (NSString *u in storageMap) if (![accounts containsObject:u]) [accounts addObject:u];
    [accounts sortUsingSelector:@selector(compare:)];

    NSInteger major = NSProcessInfo.processInfo.operatingSystemVersion.majorVersion;
    [log appendFormat:@"系统版本：%@（QQ 9.3.95 需 iOS 27 及以上，当前%@）\n",
                     NSProcessInfo.processInfo.operatingSystemVersionString,
                     major >= 27 ? @"满足" : @"不满足"];
    if (!storageMap.count)
        [log appendFormat:@"未找到旧版 MMKV 存储（仅按 9.3.95 的偏好键判断）\n"];

    NSMutableArray *accountsInfo = [NSMutableArray array];
    BOOL anyOn = NO;
    for (NSString *uin in accounts) {
        NSString *pk = [kQQKeyPrefix stringByAppendingString:uin];
        id pv = prefs[pk];
        BOOL prefPresent = (pv != nil);
        BOOL prefOn = prefPresent ? [pv boolValue] : NO;

        BOOL mmkvPresent = NO, mmkvOn = NO;
        NSString *mmkvNote = @"无存储文件";
        NSURL *storage = storageMap[uin];
        if (storage) {
            NSData *d = ZBReadData(storage.path, nil);
            NSData *m = ZBReadData([storage.path stringByAppendingString:@".crc"], nil);
            NSMutableDictionary *entries = nil; NSString *err = nil;
            if (d.length && m.length && QQKVDecode(d, m, &entries, &err)) {
                NSData *v = entries[kQQKeySwitch];
                if (v.length == 1) {
                    mmkvPresent = YES;
                    mmkvOn = ((const uint8_t *)v.bytes)[0] != 0;
                    mmkvNote = nil;
                } else {
                    mmkvNote = v ? @"值长度异常" : @"未写入";
                }
            } else {
                mmkvNote = err ?: @"文件缺失";
            }
        }
        // 9.3.95 以偏好键为准；偏好键未设置时回退看旧版 MMKV（兼容旧版 QQ）
        BOOL effective = prefPresent ? prefOn : mmkvOn;
        if (effective) anyOn = YES;
        [log appendFormat:@"账号 %@：偏好开关=%@%@，旧版 MMKV 开关=%@%@\n", uin,
            prefOn ? @"开" : @"关", prefPresent ? @"" : @"（未设置）",
            mmkvOn ? @"开" : @"关", mmkvNote ? [NSString stringWithFormat:@"（%@）", mmkvNote] : @""];
        [accountsInfo addObject:@{@"account": uin,
                                  @"enabled": @(effective),
                                  @"pref": @(prefOn),
                                  @"prefPresent": @(prefPresent),
                                  @"mmkv": @(mmkvOn),
                                  @"mmkvPresent": @(mmkvPresent)}];
    }
    [ZBBackend.shared releaseAccess:tok];
    NSString *msg = accounts.count ? (anyOn ? @"QQ 液态玻璃已开启" : @"QQ 液态玻璃未开启")
                                   : @"未找到 QQ 账号配置（请先登录并完全退出 QQ 后重试）";
    return ZBRes(YES, msg, log, @{@"accounts": accountsInfo, @"enabled": @(anyOn)});
}

+ (ZBResult *)setEnabled:(BOOL)enabled log:(NSMutableString *)log {
    NSString *container = QQContainer(log);
    if (!container.length) return ZBRes(NO, @"未找到 QQ 数据目录，请确认已安装并启动过 QQ", log, nil);
    int64_t tok = [ZBBackend.shared grantAccess:container];
    if (tok < 0) return ZBRes(NO, @"无法访问 QQ 数据目录", log, nil);
    NSString *prefsPath = QQPrefsPath(container);
    [ZBBackend.shared grantAccess:prefsPath];

    NSData *pd = ZBReadData(prefsPath, nil);
    NSPropertyListFormat fmt = NSPropertyListBinaryFormat_v1_0;
    NSMutableDictionary *newPrefs = QQLoadMutablePlist(pd, &fmt);
    NSDictionary<NSString *, NSURL *> *storageMap = QQStorageMap(container);

    NSMutableArray<NSString *> *accounts = [NSMutableArray array];
    for (NSString *u in QQPrefAccounts(newPrefs)) if (![accounts containsObject:u]) [accounts addObject:u];
    for (NSString *u in storageMap) if (![accounts containsObject:u]) [accounts addObject:u];
    [accounts sortUsingSelector:@selector(compare:)];

    if (!accounts.count) {
        [ZBBackend.shared releaseAccess:tok];
        return ZBRes(NO, @"未找到 QQ 账号配置（请先登录并完全退出 QQ 后重试）", log, nil);
    }

    NSProcessInfo *pi = NSProcessInfo.processInfo;
    if (pi.operatingSystemVersion.majorVersion < 27)
        [log appendFormat:@"提示：QQ 9.3.95 需 iOS 27 及以上才会启用液态玻璃（当前 %@），仍按要求写入\n", pi.operatingSystemVersionString];

    NSString *backup = ZBBackupDir(@"QQ");
    NSMutableArray<NSString *> *affected = [NSMutableArray array];
    NSUInteger prefChanged = 0, mmkvChanged = 0, failed = 0;

    for (NSString *uin in accounts) {
        NSString *pk = [kQQKeyPrefix stringByAppendingString:uin];
        id oldPref = newPrefs[pk];
        NSURL *storage = storageMap[uin];

        NSData *d = nil, *m = nil;
        NSMutableDictionary *entries = nil;
        NSString *decodeErr = nil;
        if (storage) {
            d = ZBReadData(storage.path, nil);
            m = ZBReadData([storage.path stringByAppendingString:@".crc"], nil);
            if (!d.length || !m.length || !QQKVDecode(d, m, &entries, &decodeErr)) {
                entries = nil;
                if (!decodeErr) decodeErr = @"文件缺失";
            }
        }
        NSData *oldMMKV = entries[kQQKeySwitch];
        if (oldMMKV.length != 1) oldMMKV = nil;

        // 目标偏好值
        id targetPref = nil; BOOL removePref = NO;
        if (enabled) {
            targetPref = @YES;
        } else {
            NSString *origPath = [[backup stringByAppendingPathComponent:uin] stringByAppendingPathComponent:@"OriginalSettings.plist"];
            NSData *od = ZBReadData(origPath, nil);
            NSDictionary *orig = od.length ? [NSPropertyListSerialization propertyListWithData:od options:0 format:NULL error:nil] : nil;
            if ([orig isKindOfClass:NSDictionary.class] && [orig[@"prefPresent"] boolValue] && orig[@"prefValue"]) {
                targetPref = orig[@"prefValue"];
            } else {
                removePref = YES;
            }
        }
        BOOL prefNeedsChange = removePref ? (oldPref != nil) : !(oldPref && [oldPref isEqual:targetPref]);
        uint8_t val = enabled ? 1 : 0;
        BOOL mmkvNeedsChange = (oldMMKV.length == 1) && (((const uint8_t *)oldMMKV.bytes)[0] != val);

        // 首次修改前建立备份（MMKV 原始文件 + 偏好原值）
        NSString *bdir = [backup stringByAppendingPathComponent:uin];
        NSString *origPath = [bdir stringByAppendingPathComponent:@"OriginalSettings.plist"];
        BOOL haveBackup = ZBFileExists(origPath);
        if (!haveBackup && (prefNeedsChange || mmkvNeedsChange)) {
            [[NSFileManager defaultManager] createDirectoryAtPath:bdir withIntermediateDirectories:YES attributes:nil error:nil];
            if (d.length && m.length) {
                ZBWriteData([bdir stringByAppendingPathComponent:@"UnitedConfig.storage.orig"], d, nil);
                ZBWriteData([bdir stringByAppendingPathComponent:@"UnitedConfig.storage.orig.crc"], m, nil);
            }
            NSMutableDictionary *orig = [NSMutableDictionary dictionary];
            orig[@"account"] = uin;
            orig[@"container"] = container;
            if (oldPref) { orig[@"prefPresent"] = @YES; orig[@"prefValue"] = oldPref; } else orig[@"prefPresent"] = @NO;
            if (oldMMKV.length == 1) { orig[@"mmkvPresent"] = @YES; orig[@"mmkvValue"] = oldMMKV; } else orig[@"mmkvPresent"] = @NO;
            NSData *odb = [NSPropertyListSerialization dataWithPropertyList:orig format:NSPropertyListBinaryFormat_v1_0 options:0 error:nil];
            if (odb.length) ZBWriteData(origPath, odb, nil);
        }

        // 1) 9.3.95 主开关：偏好键
        if (prefNeedsChange) {
            if (removePref) {
                [newPrefs removeObjectForKey:pk];
                [log appendFormat:@"账号 %@：偏好 %@ 已移除\n", uin, pk];
            } else {
                newPrefs[pk] = targetPref;
                [log appendFormat:@"账号 %@：偏好 %@ → %@\n", uin, pk, [targetPref boolValue] ? @"开" : @"关"];
            }
            [affected addObject:uin];
            prefChanged++;
        } else {
            [log appendFormat:@"账号 %@：偏好已是目标状态\n", uin];
        }

        // 2) 旧版 MMKV 兼容键（失败不影响偏好主路径）
        if (!storage) {
            [log appendFormat:@"账号 %@：无旧版 MMKV 存储，跳过兼容写入\n", uin];
        } else if (!entries) {
            [log appendFormat:@"账号 %@：旧版 MMKV 读取失败（%@），跳过兼容写入\n", uin, decodeErr ?: @"未知错误"];
        } else if (oldMMKV.length != 1) {
            [log appendFormat:@"账号 %@：旧版 MMKV 无开关键，跳过兼容写入\n", uin];
        } else if (!mmkvNeedsChange) {
            [log appendFormat:@"账号 %@：旧版 MMKV 已是目标状态\n", uin];
        } else {
            NSData *targetVal = [NSData dataWithBytes:&val length:1];
            NSData *nd = nil, *nm = nil; NSString *e2 = nil; BOOL did = NO;
            if (!QQKVSetEntry(d, m, kQQKeySwitch, targetVal, &nd, &nm, &did, &e2)) {
                [log appendFormat:@"账号 %@：旧版 MMKV 编码失败（%@），跳过\n", uin, e2 ?: @"?"];
                failed++;
            } else if (did) {
                BOOL wok = ZBWritePreserve(storage.path, nd, nil) &&
                           ZBWritePreserve([storage.path stringByAppendingString:@".crc"], nm, nil);
                NSMutableDictionary *chk = nil; NSString *e3 = nil;
                if (wok) {
                    NSData *rd = ZBReadData(storage.path, nil);
                    NSData *rm = ZBReadData([storage.path stringByAppendingString:@".crc"], nil);
                    if (!rd.length || !rm.length || !QQKVDecode(rd, rm, &chk, &e3) ||
                        ![(NSData *)chk[kQQKeySwitch] isEqualToData:targetVal]) wok = NO;
                }
                if (!wok) {
                    [log appendFormat:@"账号 %@：旧版 MMKV 写入校验失败（%@），已回滚\n", uin, e3 ?: @"回读不一致"];
                    ZBWritePreserve(storage.path, d, nil);
                    ZBWritePreserve([storage.path stringByAppendingString:@".crc"], m, nil);
                    failed++;
                } else {
                    [log appendFormat:@"账号 %@：已同步旧版 MMKV 开关\n", uin];
                    mmkvChanged++;
                }
            }
        }
    }

    // 写回 QQ 偏好
    BOOL prefsOK = YES;
    if (prefChanged) {
        NSData *np = [NSPropertyListSerialization dataWithPropertyList:newPrefs format:fmt options:0 error:nil];
        if (!np.length || !ZBWritePreserve(prefsPath, np, nil)) {
            prefsOK = NO;
            failed += prefChanged;
            [log appendString:@"QQ 偏好写入失败\n"];
        } else {
            NSDictionary *chk = [NSPropertyListSerialization propertyListWithData:ZBReadData(prefsPath, nil) options:0 format:NULL error:nil];
            NSMutableArray<NSString *> *bad = [NSMutableArray array];
            for (NSString *u in affected) {
                NSString *pk = [kQQKeyPrefix stringByAppendingString:u];
                id want = newPrefs[pk];
                id got = [chk isKindOfClass:NSDictionary.class] ? chk[pk] : nil;
                BOOL ok = want ? (got && [got isEqual:want]) : (got == nil);
                if (!ok) [bad addObject:u];
            }
            if (bad.count) {
                prefsOK = NO;
                failed += bad.count;
                [log appendFormat:@"QQ 偏好回读校验失败：%@\n", [bad componentsJoinedByString:@", "]];
                if (pd.length) ZBWritePreserve(prefsPath, pd, nil);
                else [[NSFileManager defaultManager] removeItemAtPath:prefsPath error:nil];
            } else {
                [log appendFormat:@"QQ 偏好已更新并回读成功（%lu 个账号）\n", (unsigned long)prefChanged];
            }
        }
    }
    [ZBBackend.shared releaseAccess:tok];

    if (!prefsOK) return ZBRes(NO, @"QQ 偏好写入失败，请查看日志", log, @{@"enabled": @(enabled), @"changed": @(prefChanged + mmkvChanged), @"failed": @(failed)});
    NSUInteger totalChanged = prefChanged + mmkvChanged;
    NSString *msg;
    if (totalChanged == 0) {
        msg = enabled ? @"QQ 液态玻璃已是开启状态，请重新启动 QQ" : @"QQ 液态玻璃已是关闭状态";
    } else {
        msg = enabled ? @"已开启，请重新启动 QQ（QQ 9.3.95 需 iOS 27 及以上）" : @"已关闭，请重新启动 QQ";
    }
    return ZBRes(YES, msg, log, @{@"enabled": @(enabled), @"changed": @(totalChanged), @"failed": @(failed)});
}

+ (ZBResult *)restoreLog:(NSMutableString *)log {
    NSString *container = QQContainer(log);
    if (!container.length) return ZBRes(NO, @"未找到 QQ 数据目录", log, nil);
    int64_t tok = [ZBBackend.shared grantAccess:container];
    if (tok < 0) return ZBRes(NO, @"无法访问 QQ 数据目录", log, nil);
    NSString *prefsPath = QQPrefsPath(container);
    [ZBBackend.shared grantAccess:prefsPath];

    NSData *pd = ZBReadData(prefsPath, nil);
    NSPropertyListFormat fmt = NSPropertyListBinaryFormat_v1_0;
    NSMutableDictionary *newPrefs = QQLoadMutablePlist(pd, &fmt);
    NSDictionary<NSString *, NSURL *> *storageMap = QQStorageMap(container);
    NSString *backup = ZBBackupDir(@"QQ");
    NSArray<NSString *> *dirs = [[NSFileManager defaultManager] contentsOfDirectoryAtPath:backup error:nil] ?: @[];

    NSUInteger restored = 0, failed = 0;
    BOOL prefTouched = NO, prefsOK = YES;
    for (NSString *acct in dirs) {
        if (!QQValidAccountName(acct)) continue;
        NSString *bdir = [backup stringByAppendingPathComponent:acct];
        NSData *op = ZBReadData([bdir stringByAppendingPathComponent:@"OriginalSettings.plist"], nil);
        NSDictionary *orig = op.length ? [NSPropertyListSerialization propertyListWithData:op options:0 format:NULL error:nil] : nil;
        if (![orig isKindOfClass:NSDictionary.class]) continue;
        if (orig[@"container"] && ![orig[@"container"] isEqual:container]) {
            [log appendFormat:@"跳过 %@：备份属于另一安装\n", acct];
            continue;
        }
        // 偏好键还原
        NSString *pk = [kQQKeyPrefix stringByAppendingString:acct];
        id want = ([orig[@"prefPresent"] boolValue] && orig[@"prefValue"]) ? orig[@"prefValue"] : nil;
        id cur = newPrefs[pk];
        if (want) {
            if (![cur isEqual:want]) { newPrefs[pk] = want; prefTouched = YES; }
        } else if (cur) {
            [newPrefs removeObjectForKey:pk];
            prefTouched = YES;
        }
        // 旧版 MMKV 还原
        NSData *od = ZBReadData([bdir stringByAppendingPathComponent:@"UnitedConfig.storage.orig"], nil);
        NSData *om = ZBReadData([bdir stringByAppendingPathComponent:@"UnitedConfig.storage.orig.crc"], nil);
        BOOL mmkvRestored = NO;
        if (od.length && om.length) {
            NSURL *target = storageMap[acct];
            if (!target) {
                [log appendFormat:@"账号 %@：找不到对应旧版 MMKV 文件，跳过 MMKV 还原\n", acct];
            } else if (ZBWritePreserve(target.path, od, nil) &&
                       ZBWritePreserve([target.path stringByAppendingString:@".crc"], om, nil)) {
                mmkvRestored = YES;
            } else {
                failed++;
                [log appendFormat:@"账号 %@：旧版 MMKV 还原失败\n", acct];
            }
        }
        [log appendFormat:@"账号 %@：已还原偏好%@\n", acct, mmkvRestored ? @"与旧版 MMKV" : @""];
        restored++;
    }
    if (prefTouched) {
        NSData *np = [NSPropertyListSerialization dataWithPropertyList:newPrefs format:fmt options:0 error:nil];
        if (!np.length || !ZBWritePreserve(prefsPath, np, nil)) {
            prefsOK = NO; failed++;
            [log appendString:@"QQ 偏好写入失败\n"];
        } else {
            NSDictionary *chk = [NSPropertyListSerialization propertyListWithData:ZBReadData(prefsPath, nil) options:0 format:NULL error:nil];
            if (![chk isKindOfClass:NSDictionary.class]) {
                prefsOK = NO; failed++;
                [log appendString:@"QQ 偏好回读失败\n"];
            } else {
                [log appendString:@"QQ 偏好已恢复并回读成功\n"];
            }
        }
    }
    [ZBBackend.shared releaseAccess:tok];
    if (!restored) return ZBRes(NO, @"这个 QQ 还没有可恢复的原始设置", log, nil);
    if (!prefsOK) return ZBRes(NO, @"QQ 偏好还原失败，请查看日志", log, @{@"restored": @(restored), @"failed": @(failed)});
    return ZBRes(YES, @"已恢复这个账号的原始设置", log, @{@"restored": @(restored), @"failed": @(failed)});
}

@end
