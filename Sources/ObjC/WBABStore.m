// SPDX-License-Identifier: GPL-3.0-only
//
//  WBABStore.m
//  微博 AB 实验配置（WBAB2 / Alchemy）读写引擎。
//

#import "WBABStore.h"
#import "WBSandbox.h"

#include <sys/stat.h>
#include <unistd.h>

static NSString *const kABDictKey = @"WBAB2ServerABDictionaryConfiguration";
static NSString *const kManualDictKey = @"1612010_WBAB2DataManual";
static NSString *const kRescueDictKey = @"1612010_WBAB2DataRescue";
static NSString *const kPushDictKey = @"WBAB2PushPlistFileName";
static NSString *const kValidVersionKey = @"WBAB2ServerValidVersionConfiguration";
static NSString *const kGlobalFileName = @"WBAB2GlobalConfiguration.plist";
static NSString *const kLatestAccountKey = @"WBLatestAccountUserID";
static NSString *const kAlchemyPrefix = @"com.mobileconfig.alchemy.session-user-";

static NSString *const kTabEnableKey = @"p_current_liquidGlass_tab_enable";
static NSString *const kTabDisableKey = @"feature_use_liquidGlass_tab_disable";
static NSString *const kLegacySearchKey = @"p_feed_detail_dyna_bottom_bar_glass_search_enable";
static NSString *const kLegacyHeightKey = @"p_enable_feed_detail_glass_height";

/// 微博 16.12.1（WBAB2 SDK）真正生效的核心键。
/// SDK 启动时从 WBAB2GlobalConfiguration suite 读入 server(298)/manual(268) 等字典，
/// 合并成 combinedDictionary；主开关以 policy:2（app）读取，appDictionary 为空时回退到合并表，
/// 所以 server 字典与 manual 字典各写一份即可（manual 优先级最高）。
static NSArray<NSString *> *WBCoreKeys(void) {
    static NSArray<NSString *> *keys;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        keys = @[kTabEnableKey, kTabDisableKey];
    });
    return keys;
}

static BOOL WBStringIsTrue(NSString *v) {
    return [v isKindOfClass:NSString.class] && v.length > 0 && v.boolValue;
}

static NSString *WBStringFromValue(id v) {
    if ([v isKindOfClass:NSString.class]) return v;
    if ([v isKindOfClass:NSNumber.class]) return [(NSNumber *)v boolValue] ? @"true" : @"false";
    return nil;
}

static BOOL WBValueIsTrue(id v) {
    if ([v isKindOfClass:NSString.class]) return WBStringIsTrue(v);
    if ([v isKindOfClass:NSNumber.class]) return [(NSNumber *)v boolValue];
    return NO;
}

static NSDictionary *WBDictFromRoot(NSDictionary *root, NSString *key) {
    id v = root[key];
    return [v isKindOfClass:NSDictionary.class] ? v : @{};
}

static void WBFillFile(WBABFile *f, NSDictionary *root) {
    f.dict = WBDictFromRoot(root, kABDictKey);
    f.pushDict = WBDictFromRoot(root, kPushDictKey);
    f.rescueDict = WBDictFromRoot(root, kRescueDictKey);
    f.manualDict = WBDictFromRoot(root, kManualDictKey);
    f.validVersionDict = WBDictFromRoot(root, kValidVersionKey);
}

#pragma mark - 通用 plist 读写

static NSMutableDictionary *WBReadPlist(NSString *path) {
    NSData *data = [NSData dataWithContentsOfFile:path options:0 error:nil];
    if (!data.length) return nil;
    id plist = [NSPropertyListSerialization propertyListWithData:data
                                                         options:NSPropertyListMutableContainersAndLeaves
                                                          format:NULL
                                                           error:nil];
    return [plist isKindOfClass:NSMutableDictionary.class] ? plist : nil;
}

static BOOL WBWritePlist(NSDictionary *plist, NSString *path, NSError **error) {
    NSData *data = [NSPropertyListSerialization dataWithPropertyList:plist
                                                              format:NSPropertyListBinaryFormat_v1_0
                                                             options:0
                                                               error:error];
    if (!data) return NO;
    // 先解锁再写；写完恢复 0600，避免写盘时被别的进程干扰。
    struct stat st;
    if (lstat(path.fileSystemRepresentation, &st) == 0 && (st.st_flags & UF_IMMUTABLE)) {
        chflags(path.fileSystemRepresentation, st.st_flags & ~UF_IMMUTABLE);
    }
    if (![data writeToFile:path atomically:YES]) {
        if (error) *error = [NSError errorWithDomain:@"WBDuoGlass" code:1
                                            userInfo:@{NSLocalizedDescriptionKey: @"写入失败"}];
        return NO;
    }
    chmod(path.fileSystemRepresentation, 0600);
    return YES;
}

/// 取（或创建）root[key] 这个可变字典。
static NSMutableDictionary *WBMutableSubDict(NSMutableDictionary *root, NSString *key) {
    id v = root[key];
    if ([v isKindOfClass:NSMutableDictionary.class]) return v;
    NSMutableDictionary *d = [NSMutableDictionary dictionary];
    root[key] = d;
    return d;
}

/// 与 WBABTest2Manager updateCombinedDictionary 一致：
/// server ← push ← rescue ← manual（后者覆盖前者，manual 优先级最高）。
static NSDictionary *WBMergedDict(WBABFile *f) {
    NSMutableDictionary *m = [NSMutableDictionary dictionary];
    [m addEntriesFromDictionary:f.dict ?: @{}];
    [m addEntriesFromDictionary:f.pushDict ?: @{}];
    [m addEntriesFromDictionary:f.rescueDict ?: @{}];
    [m addEntriesFromDictionary:f.manualDict ?: @{}];
    return m;
}

/// stringValueAppForKey: 里的版本字典失效判定：
/// _serverValidVersionDictionary[key] 非空且 > "GC1" 时，policy:2 读取结果直接判为 0。
static BOOL WBKeyInvalidatedByVersion(WBABFile *f, NSString *key) {
    NSString *v = WBStringFromValue(f.validVersionDict[key]);
    if (!v.length) return NO;
    return [@"GC1" compare:v] == NSOrderedAscending;
}

/// 一个文件里某个键最终生效的原始值（合并表 + 版本字典判定）；被失效或缺失返回 nil。
static id WBEffectiveValue(WBABFile *f, NSString *key) {
    if (WBKeyInvalidatedByVersion(f, key)) return nil;
    return WBMergedDict(f)[key];
}

#pragma mark - 结果

@implementation WBWriteResult
+ (instancetype)ok:(NSString *)message paths:(NSArray<NSString *> *)paths {
    WBWriteResult *r = [WBWriteResult new];
    r.ok = YES; r.message = message; r.changedPaths = paths;
    return r;
}
+ (instancetype)fail:(NSString *)message {
    WBWriteResult *r = [WBWriteResult new];
    r.ok = NO; r.message = message; r.changedPaths = @[];
    return r;
}
@end

@implementation WBABFile
- (NSString *)description {
    return [NSString stringWithFormat:@"%@ (%@)", self.name, self.uid];
}
@end

#pragma mark - 引擎

@implementation WBABStore

+ (NSArray<NSString *> *)accountsInPreferences:(NSString *)prefsDir {
    NSMutableOrderedSet<NSString *> *uids = [NSMutableOrderedSet orderedSet];
    NSArray<NSString *> *items = [NSFileManager.defaultManager contentsOfDirectoryAtPath:prefsDir error:nil];
    for (NSString *name in items) {
        if ([name hasSuffix:@"_WBAB2Configuration.plist"]) {
            NSString *uid = [name stringByReplacingOccurrencesOfString:@"_WBAB2Configuration.plist" withString:@""];
            if (uid.length) [uids addObject:uid];
        }
    }
    return uids.array;
}

+ (NSArray<WBABFile *> *)abFilesInPreferences:(NSString *)prefsDir {
    if (!prefsDir.length) return @[];
    NSMutableArray<WBABFile *> *files = [NSMutableArray array];
    NSString *global = [prefsDir stringByAppendingPathComponent:kGlobalFileName];
    if ([[NSFileManager defaultManager] fileExistsAtPath:global]) {
        NSDictionary *root = WBReadPlist(global);
        WBABFile *f = [WBABFile new];
        f.path = global; f.name = global.lastPathComponent; f.uid = @"Global";
        WBFillFile(f, root);
        [files addObject:f];
    }
    for (NSString *uid in [self accountsInPreferences:prefsDir]) {
        NSString *path = [prefsDir stringByAppendingPathComponent:
                          [NSString stringWithFormat:@"%@_WBAB2Configuration.plist", uid]];
        NSDictionary *root = WBReadPlist(path);
        if (!root) continue;
        WBABFile *f = [WBABFile new];
        f.path = path; f.name = path.lastPathComponent; f.uid = uid;
        WBFillFile(f, root);
        [files addObject:f];
    }
    for (WBABFile *f in files) {
        NSDictionary *merged = WBMergedDict(f);
        id enable = WBEffectiveValue(f, kTabEnableKey);
        id disable = WBEffectiveValue(f, kTabDisableKey);
        id gs = merged[kLegacySearchKey];
        id gh = merged[kLegacyHeightKey];
        f.liquidGlassOn = WBValueIsTrue(enable) && !WBValueIsTrue(disable);
        f.glassDisableFlagOn = WBValueIsTrue(disable);
        f.glassSearchOn = WBValueIsTrue(gs);
        f.glassHeightOn = WBValueIsTrue(gh);
    }
    return files;
}

+ (NSString *)stringValueForKey:(NSString *)key inDict:(NSDictionary *)dict {
    return WBStringFromValue(dict[key]);
}

+ (NSString *)latestAccountUIDInPreferences:(NSString *)prefsDir {
    if (!prefsDir.length) return nil;
    NSDictionary *main = WBReadPlist([prefsDir stringByAppendingPathComponent:@"com.sina.weibo.plist"]);
    id uid = main[kLatestAccountKey];
    if ([uid isKindOfClass:NSString.class] && [(NSString *)uid length]) return uid;
    if ([uid isKindOfClass:NSNumber.class]) return [(NSNumber *)uid stringValue];
    return nil;
}

+ (NSString *)activeConfigurationNameInPreferences:(NSString *)prefsDir {
    // 与 updateMemoryABDictionaryWhenInitialize 一致：有 WBLatestAccountUserID 时只用账号 suite，
    // 此时 WBAB2GlobalConfiguration.plist 完全不参与读取。
    NSString *uid = [self latestAccountUIDInPreferences:prefsDir];
    if (uid.length) return [NSString stringWithFormat:@"%@_WBAB2Configuration.plist", uid];
    return kGlobalFileName;
}

+ (NSDictionary<NSString *, NSString *> *)valuesForKey:(NSString *)key inPreferences:(NSString *)prefsDir {
    NSMutableDictionary *out = [NSMutableDictionary dictionary];
    for (WBABFile *f in [self abFilesInPreferences:prefsDir]) {
        if (WBKeyInvalidatedByVersion(f, key)) {
            out[f.uid] = @"(被版本字典失效)";
            continue;
        }
        NSString *v = [self stringValueForKey:key inDict:WBMergedDict(f)];
        out[f.uid] = v ?: @"(缺失)";
    }
    return out;
}

+ (BOOL)isKeyEffectivelyOn:(NSString *)key inPreferences:(NSString *)prefsDir {
    if (!prefsDir.length) return NO;
    NSString *activeName = [self activeConfigurationNameInPreferences:prefsDir];
    for (WBABFile *f in [self abFilesInPreferences:prefsDir]) {
        if ([f.name isEqualToString:activeName]) {
            return WBValueIsTrue(WBEffectiveValue(f, key));
        }
    }
    return NO;
}

+ (BOOL)isKeyOn:(NSString *)key inPreferences:(NSString *)prefsDir {
    return [self isKeyEffectivelyOn:key inPreferences:prefsDir];
}

#pragma mark - 快照

static NSString *WBSnapshotKey(NSString *prefsDir, NSString *key) {
    return [NSString stringWithFormat:@"wblab.orig.%@|%@", prefsDir, key];
}

+ (BOOL)hasSnapshotForKey:(NSString *)key inPreferences:(NSString *)prefsDir {
    return [NSUserDefaults.standardUserDefaults dataForKey:WBSnapshotKey(prefsDir, key)] != nil;
}

+ (void)ensureSnapshotForKeys:(NSArray<NSString *> *)keys inPreferences:(NSString *)prefsDir {
    for (NSString *key in keys) {
        if (!key.length || [self hasSnapshotForKey:key inPreferences:prefsDir]) continue;
        NSDictionary *snap = [self captureSnapshotForKey:key inPreferences:prefsDir];
        [self saveSnapshot:snap forKey:key inPreferences:prefsDir];
    }
}

+ (NSDictionary *)captureKeyStateInDict:(NSDictionary *)dict key:(NSString *)key {
    BOOL existed = (dict[key] != nil);
    return @{@"existed": @(existed), @"value": existed ? dict[key] : [NSNull null]};
}

/// 需要写入的文件名：Global + 所有已存在的账号文件 + 当前登录账号文件（即使尚未创建）。
+ (NSArray<NSString *> *)namesToWriteInPreferences:(NSString *)prefsDir {
    NSMutableOrderedSet<NSString *> *names = [NSMutableOrderedSet orderedSet];
    [names addObject:kGlobalFileName];
    for (WBABFile *f in [self abFilesInPreferences:prefsDir]) [names addObject:f.name];
    NSString *uid = [self latestAccountUIDInPreferences:prefsDir];
    if (uid.length) [names addObject:[NSString stringWithFormat:@"%@_WBAB2Configuration.plist", uid]];
    return names.array;
}

/// 记录各类位置在写之前的原始状态（每个文件的 server / manual / 版本字典 / alchemy）。
+ (NSDictionary *)captureSnapshotForKey:(NSString *)key inPreferences:(NSString *)prefsDir {
    NSMutableDictionary *snap = [NSMutableDictionary dictionary];
    snap[@"format"] = @2;
    NSMutableDictionary *files = [NSMutableDictionary dictionary];
    for (NSString *name in [self namesToWriteInPreferences:prefsDir]) {
        NSString *path = [prefsDir stringByAppendingPathComponent:name];
        NSDictionary *root = WBReadPlist(path);
        NSMutableDictionary *state = [NSMutableDictionary dictionary];
        state[@"fileExisted"] = @(root != nil);
        state[@"serverDictExisted"] = @(root[kABDictKey] != nil);
        state[@"manualDictExisted"] = @(root[kManualDictKey] != nil);
        state[@"validDictExisted"] = @(root[kValidVersionKey] != nil);
        state[@"server"] = [self captureKeyStateInDict:WBDictFromRoot(root, kABDictKey) key:key];
        state[@"manual"] = [self captureKeyStateInDict:WBDictFromRoot(root, kManualDictKey) key:key];
        state[@"validVersion"] = [self captureKeyStateInDict:WBDictFromRoot(root, kValidVersionKey) key:key];
        files[name] = state;
    }
    snap[@"filesV2"] = files;

    NSMutableDictionary *alchemy = [NSMutableDictionary dictionary];
    NSString *mainPath = [prefsDir stringByAppendingPathComponent:@"com.sina.weibo.plist"];
    NSMutableDictionary *main = WBReadPlist(mainPath);
    for (NSString *k in main) {
        if (![k hasPrefix:kAlchemyPrefix]) continue;
        NSString *uid = [k substringFromIndex:kAlchemyPrefix.length];
        for (NSDictionary *item in main[k][@"datas"]) {
            if ([item[@"name"] isEqualToString:key]) {
                alchemy[uid] = @{@"existed": @YES, @"value": item[@"values"] ?: [NSNull null]};
                break;
            }
        }
    }
    snap[@"alchemy"] = alchemy;
    return snap;
}

+ (void)saveSnapshot:(NSDictionary *)snap forKey:(NSString *)key inPreferences:(NSString *)prefsDir {
    NSData *data = [NSJSONSerialization dataWithJSONObject:snap options:0 error:nil];
    if (data) [NSUserDefaults.standardUserDefaults setObject:data forKey:WBSnapshotKey(prefsDir, key)];
}

+ (void)clearSnapshotForKey:(NSString *)key inPreferences:(NSString *)prefsDir {
    [NSUserDefaults.standardUserDefaults removeObjectForKey:WBSnapshotKey(prefsDir, key)];
}

#pragma mark - 写入

+ (WBWriteResult *)setKey:(NSString *)key on:(BOOL)on inPreferences:(NSString *)prefsDir {
    return [self setKey:key stringValue:(on ? @"true" : @"false") inPreferences:prefsDir];
}

+ (WBWriteResult *)setKey:(NSString *)key stringValue:(NSString *)value inPreferences:(NSString *)prefsDir {
    if (!prefsDir.length) return [WBWriteResult fail:@"没有定位到微博偏好目录"];
    if (!key.length || !value.length) return [WBWriteResult fail:@"键或值为空"];
    if (![self hasSnapshotForKey:key inPreferences:prefsDir]) {
        NSDictionary *snap = [self captureSnapshotForKey:key inPreferences:prefsDir];
        [self saveSnapshot:snap forKey:key inPreferences:prefsDir];
    }
    BOOL core = [WBCoreKeys() containsObject:key];

    NSMutableArray<NSString *> *changed = [NSMutableArray array];
    NSError *error = nil;

    NSString *activeName = [self activeConfigurationNameInPreferences:prefsDir];
    NSArray<NSString *> *names = [self namesToWriteInPreferences:prefsDir];

    for (NSString *name in names) {
        NSString *path = [prefsDir stringByAppendingPathComponent:name];
        BOOL isGlobal = [name isEqualToString:kGlobalFileName];
        BOOL isActive = [name isEqualToString:activeName];
        NSMutableDictionary *root = WBReadPlist(path);
        if (!root) {
            // Global 或当前登录账号文件缺失且是核心键：新建一份；其余情况不主动造文件。
            if (!(core && (isGlobal || isActive))) continue;
            root = [NSMutableDictionary dictionary];
        }
        BOOL touched = NO;

        // 核心键总是写；旧版兼容键只在任一实验字典已有该键时更新，避免无谓改动。
        NSDictionary *server = WBDictFromRoot(root, kABDictKey);
        NSDictionary *push = WBDictFromRoot(root, kPushDictKey);
        NSDictionary *rescue = WBDictFromRoot(root, kRescueDictKey);
        NSDictionary *manual = WBDictFromRoot(root, kManualDictKey);
        BOOL keyPresent = (server[key] != nil || push[key] != nil ||
                           rescue[key] != nil || manual[key] != nil);
        if (core || keyPresent) {
            // 每个配置文件都同时写 server 与 manual：
            // 16.12.1 登录后只读账号文件，且 manual 在合并表里优先级最高。
            NSMutableDictionary *sd = WBMutableSubDict(root, kABDictKey);
            sd[key] = value;
            NSMutableDictionary *md = WBMutableSubDict(root, kManualDictKey);
            md[key] = value;
            touched = YES;
        }

        // 版本字典里若留着该键，值 > "GC1" 时会让 policy:2 直接判无效；任何被读取的文件都要摘掉。
        id vv = root[kValidVersionKey];
        if ([vv isKindOfClass:NSMutableDictionary.class] && vv[key] != nil) {
            [vv removeObjectForKey:key];
            touched = YES;
        }

        if (!touched) continue;
        if (!WBWritePlist(root, path, &error)) {
            return [WBWriteResult fail:[NSString stringWithFormat:@"%@ 写入失败：%@",
                                       name, error.localizedDescription ?: @"未知错误"]];
        }
        [changed addObject:name];
    }

    // Alchemy（旧 WBAB v1 路径）：只更新已经存在的实验条目，不主动新增。
    NSString *mainPath = [prefsDir stringByAppendingPathComponent:@"com.sina.weibo.plist"];
    NSMutableDictionary *main = WBReadPlist(mainPath);
    if (main) {
        BOOL onLike = WBStringIsTrue(value);
        BOOL touched = NO;
        for (NSString *k in main) {
            if (![k hasPrefix:kAlchemyPrefix]) continue;
            NSMutableDictionary *session = main[k];
            if (![session isKindOfClass:NSMutableDictionary.class]) continue;
            NSMutableArray *datas = session[@"datas"];
            if (![datas isKindOfClass:NSMutableArray.class]) continue;
            for (NSMutableDictionary *item in datas) {
                if (![item isKindOfClass:NSMutableDictionary.class]) continue;
                if (![item[@"name"] isEqualToString:key]) continue;
                // 保留原有类型：字符串仍写 "true"/"false"，数字写 0/1。
                if ([item[@"values"] isKindOfClass:NSString.class]) {
                    item[@"values"] = onLike ? @"true" : @"false";
                } else {
                    item[@"values"] = @(onLike);
                }
                touched = YES;
            }
        }
        if (touched && WBWritePlist(main, mainPath, &error)) {
            [changed addObject:@"com.sina.weibo.plist (Alchemy)"];
        } else if (touched) {
            return [WBWriteResult fail:[NSString stringWithFormat:@"Alchemy 写入失败：%@", error.localizedDescription ?: @"未知错误"]];
        }
    }

    if (!changed.count) {
        return [WBWriteResult fail:[NSString stringWithFormat:@"没有可写入的位置（%@）", key]];
    }
    return [WBWriteResult ok:[NSString stringWithFormat:@"%@ = %@，已写 %lu 个文件",
                             key, value, (unsigned long)changed.count]
                       paths:changed];
}

+ (BOOL)restoreState:(NSDictionary *)state intoDict:(NSMutableDictionary *)dict key:(NSString *)key {
    if ([state[@"existed"] boolValue]) {
        dict[key] = state[@"value"];
    } else {
        [dict removeObjectForKey:key];
    }
    return YES;
}

+ (void)restoreSubDictKey:(NSString *)dictKey state:(NSDictionary *)state dictExisted:(BOOL)dictExisted inRoot:(NSMutableDictionary *)root key:(NSString *)key {
    BOOL existed = [state[@"existed"] boolValue];
    id cur = root[dictKey];
    NSMutableDictionary *dict = [cur isKindOfClass:NSMutableDictionary.class] ? cur : nil;
    if (existed) {
        if (!dict) { dict = [NSMutableDictionary dictionary]; root[dictKey] = dict; }
        id v = state[@"value"];
        if (v && v != [NSNull null]) dict[key] = v; else [dict removeObjectForKey:key];
    } else if (dict) {
        [dict removeObjectForKey:key];
    }
    if (!dictExisted) {
        id d = root[dictKey];
        if ([d isKindOfClass:NSDictionary.class] && [d count] == 0) [root removeObjectForKey:dictKey];
    }
}

+ (WBWriteResult *)restoreKey:(NSString *)key inPreferences:(NSString *)prefsDir {
    NSData *data = [NSUserDefaults.standardUserDefaults dataForKey:WBSnapshotKey(prefsDir, key)];
    if (!data) return [WBWriteResult fail:@"没有该键的原始快照（可能从未在本机修改过）"];
    NSDictionary *snap = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    if (![snap isKindOfClass:NSDictionary.class]) return [WBWriteResult fail:@"快照损坏"];

    NSMutableArray<NSString *> *changed = [NSMutableArray array];
    NSError *error = nil;
    NSDictionary *filesV2 = [snap[@"filesV2"] isKindOfClass:NSDictionary.class] ? snap[@"filesV2"] : nil;

    if (filesV2) {
        for (NSString *name in filesV2) {
            NSDictionary *state = filesV2[name];
            if (![state isKindOfClass:NSDictionary.class]) continue;
            NSString *path = [prefsDir stringByAppendingPathComponent:name];
            BOOL fileExisted = [state[@"fileExisted"] boolValue];
            NSMutableDictionary *root = WBReadPlist(path);
            if (!root) root = [NSMutableDictionary dictionary];

            [self restoreSubDictKey:kABDictKey state:state[@"server"]
                       dictExisted:[state[@"serverDictExisted"] boolValue] inRoot:root key:key];
            [self restoreSubDictKey:kManualDictKey state:state[@"manual"]
                       dictExisted:[state[@"manualDictExisted"] boolValue] inRoot:root key:key];
            [self restoreSubDictKey:kValidVersionKey state:state[@"validVersion"]
                       dictExisted:[state[@"validDictExisted"] boolValue] inRoot:root key:key];

            if (!fileExisted && root.count == 0) {
                // 写入时新建的账号文件，还原后是空壳：删除。
                if ([[NSFileManager defaultManager] fileExistsAtPath:path]) {
                    struct stat st;
                    if (lstat(path.fileSystemRepresentation, &st) == 0 && (st.st_flags & UF_IMMUTABLE)) {
                        chflags(path.fileSystemRepresentation, st.st_flags & ~UF_IMMUTABLE);
                    }
                    [[NSFileManager defaultManager] removeItemAtPath:path error:nil];
                    [changed addObject:[name stringByAppendingString:@" (已移除)"]];
                }
                continue;
            }
            if (!WBWritePlist(root, path, &error)) return [WBWriteResult fail:error.localizedDescription ?: @"写入失败"];
            [changed addObject:name];
        }
    } else {
        // 旧版快照（v1）：只记录了 Global 的 server/manual/版本字典与账号的 server 字典。
        NSDictionary *files = snap[@"files"] ?: @{};
        BOOL globalExisted = snap[@"globalExisted"] ? [snap[@"globalExisted"] boolValue] : YES;
        NSMutableOrderedSet<NSString *> *names = [NSMutableOrderedSet orderedSet];
        [names addObject:kGlobalFileName];
        for (NSString *n in files) [names addObject:n];

        for (NSString *name in names) {
            NSDictionary *state = files[name];
            BOOL isGlobal = [name isEqualToString:kGlobalFileName];
            if (!state && !isGlobal) continue;
            NSString *path = [prefsDir stringByAppendingPathComponent:name];
            NSMutableDictionary *root = WBReadPlist(path);
            if (!root) {
                if (![state[@"existed"] boolValue] && !isGlobal) continue;
                root = [NSMutableDictionary dictionary];
            }
            BOOL touched = NO;
            if (state) {
                NSMutableDictionary *dict = WBMutableSubDict(root, kABDictKey);
                if ([state[@"existed"] boolValue] && state[@"value"] == nil) {
                    [dict removeObjectForKey:key];
                } else {
                    [self restoreState:state intoDict:dict key:key];
                }
                touched = YES;
            }
            if (isGlobal) {
                NSDictionary *manualState = snap[@"manual"];
                if ([manualState isKindOfClass:NSDictionary.class]) {
                    if ([manualState[@"existed"] boolValue]) {
                        NSMutableDictionary *manual = WBMutableSubDict(root, kManualDictKey);
                        [self restoreState:manualState intoDict:manual key:key];
                    } else if (root[kManualDictKey] != nil) {
                        [root[kManualDictKey] removeObjectForKey:key];
                    }
                    touched = YES;
                }
                NSDictionary *validState = snap[@"validVersion"];
                if ([validState isKindOfClass:NSDictionary.class]) {
                    if ([validState[@"existed"] boolValue]) {
                        NSMutableDictionary *valid = WBMutableSubDict(root, kValidVersionKey);
                        [self restoreState:validState intoDict:valid key:key];
                    } else if (root[kValidVersionKey] != nil) {
                        [root[kValidVersionKey] removeObjectForKey:key];
                    }
                    touched = YES;
                }
                if (!globalExisted && root.count == 0 && [[NSFileManager defaultManager] fileExistsAtPath:path]) {
                    struct stat st;
                    if (lstat(path.fileSystemRepresentation, &st) == 0 && (st.st_flags & UF_IMMUTABLE)) {
                        chflags(path.fileSystemRepresentation, st.st_flags & ~UF_IMMUTABLE);
                    }
                    [[NSFileManager defaultManager] removeItemAtPath:path error:nil];
                    [changed addObject:[name stringByAppendingString:@" (已移除)"]];
                    touched = NO;
                }
            }
            if (!touched) continue;
            if (!WBWritePlist(root, path, &error)) return [WBWriteResult fail:error.localizedDescription ?: @"写入失败"];
            [changed addObject:name];
        }
    }

    NSDictionary *alchemy = snap[@"alchemy"] ?: @{};
    NSString *mainPath = [prefsDir stringByAppendingPathComponent:@"com.sina.weibo.plist"];
    NSMutableDictionary *main = WBReadPlist(mainPath);
    if (main) {
        BOOL touched = NO;
        for (NSString *k in main) {
            if (![k hasPrefix:kAlchemyPrefix]) continue;
            NSString *uid = [k substringFromIndex:kAlchemyPrefix.length];
            NSDictionary *state = alchemy[uid];
            if (!state) continue;
            NSMutableDictionary *session = main[k];
            NSMutableArray *datas = session[@"datas"];
            if (![datas isKindOfClass:NSMutableArray.class]) continue;
            if ([state[@"existed"] boolValue]) {
                for (NSMutableDictionary *item in datas) {
                    if ([item[@"name"] isEqualToString:key]) { item[@"values"] = state[@"value"]; touched = YES; }
                }
            } else {
                NSUInteger before = datas.count;
                [datas filterUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(NSDictionary *item, id __unused bindings) {
                    return ![item[@"name"] isEqualToString:key];
                }]];
                if (datas.count != before) touched = YES;
            }
        }
        if (touched && WBWritePlist(main, mainPath, &error)) {
            [changed addObject:@"com.sina.weibo.plist (Alchemy)"];
        }
    }

    [self clearSnapshotForKey:key inPreferences:prefsDir];
    return [WBWriteResult ok:[NSString stringWithFormat:@"%@ 已还原（%lu 个文件）",
                             key, (unsigned long)changed.count] paths:changed];
}

+ (BOOL)isLocked:(NSString *)prefsDir {
    return WBPrefsLocked(prefsDir);
}

+ (BOOL)weiboRunning {
    return WBProcessIsRunning(@"Weibo");
}

#pragma mark - 诊断

+ (NSString *)diagnosticsInPreferences:(NSString *)prefsDir {
    NSMutableString *out = [NSMutableString string];
    [out appendFormat:@"目录：%@\n", prefsDir ?: @"未定位"];
    if (!prefsDir.length) return out;

    NSArray<NSString *> *items = [NSFileManager.defaultManager contentsOfDirectoryAtPath:prefsDir error:nil];
    [out appendFormat:@"文件数：%lu\n", (unsigned long)items.count];
    [out appendFormat:@"账号：%@\n", [[self accountsInPreferences:prefsDir] componentsJoinedByString:@", "] ?: @"无"];

    [out appendString:@"\n── AB 文件（WBAB2）──\n"];
    for (WBABFile *f in [self abFilesInPreferences:prefsDir]) {
        NSDictionary *attrs = [[NSFileManager defaultManager] attributesOfItemAtPath:f.path error:nil];
        [out appendFormat:@"%@\n  大小 %@，server 键 %lu 个，manual 键 %lu 个\n", f.name,
         attrs[NSFileSize] ? [NSString stringWithFormat:@"%.1f KB", [attrs[NSFileSize] doubleValue] / 1024.0] : @"?",
         (unsigned long)f.dict.count, (unsigned long)f.manualDict.count];
        [out appendFormat:@"  液态玻璃底栏 %@ · 禁用开关 %@ · 旧版玻璃搜索 %@ · 旧版玻璃高度 %@\n",
         f.liquidGlassOn ? @"开" : @"关/缺失",
         f.glassDisableFlagOn ? @"开(会禁用玻璃)" : @"关/缺失",
         f.glassSearchOn ? @"开" : @"关/缺失", f.glassHeightOn ? @"开" : @"关/缺失"];
    }
    id lg = [self valuesForKey:kTabEnableKey inPreferences:prefsDir];
    [out appendFormat:@"\np_current_liquidGlass_tab_enable：%@\n", lg];
    id fd = [self valuesForKey:kTabDisableKey inPreferences:prefsDir];
    [out appendFormat:@"feature_use_liquidGlass_tab_disable：%@\n", fd];
    [out appendFormat:@"缓存锁定：%@\n", [self isLocked:prefsDir] ? @"已锁" : @"未锁"];
    [out appendFormat:@"微博进程：%@\n", [self weiboRunning] ? @"运行中" : @"未运行"];
    return out;
}

#pragma mark - 备份

+ (NSString *)backupRoot {
    NSString *docs = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject;
    return [docs stringByAppendingPathComponent:@"Backups/WBDuoGlass"];
}

+ (NSString *_Nullable)backupPreferences:(NSString *)prefsDir error:(NSError **)error {
    if (!prefsDir.length) {
        if (error) *error = [NSError errorWithDomain:@"WBDuoGlass" code:10
                                            userInfo:@{NSLocalizedDescriptionKey: @"没有定位到微博偏好目录"}];
        return nil;
    }
    NSDateFormatter *fmt = [NSDateFormatter new];
    fmt.dateFormat = @"yyyyMMdd-HHmmss";
    NSString *name = [fmt stringFromDate:[NSDate date]];
    NSString *dir = [[self backupRoot] stringByAppendingPathComponent:name];
    NSFileManager *fm = NSFileManager.defaultManager;
    NSError *err = nil;
    if (![fm createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:&err]) {
        if (error) *error = err ?: [NSError errorWithDomain:@"WBDuoGlass" code:11
                                                    userInfo:@{NSLocalizedDescriptionKey: @"创建备份目录失败"}];
        return nil;
    }

    NSMutableDictionary *manifest = [NSMutableDictionary dictionary];
    manifest[@"prefs"] = prefsDir;
    manifest[@"date"] = name;
    NSMutableArray *copied = [NSMutableArray array];
    NSArray<WBABFile *> *files = [self abFilesInPreferences:prefsDir];
    for (WBABFile *f in files) {
        NSData *data = [NSData dataWithContentsOfFile:f.path options:0 error:nil];
        if (!data) continue;
        NSString *dst = [dir stringByAppendingPathComponent:f.name];
        if ([data writeToFile:dst atomically:YES]) [copied addObject:f.name];
    }
    NSString *mainPath = [prefsDir stringByAppendingPathComponent:@"com.sina.weibo.plist"];
    NSData *mainData = [NSData dataWithContentsOfFile:mainPath options:0 error:nil];
    if (mainData && [mainData writeToFile:[dir stringByAppendingPathComponent:@"com.sina.weibo.plist"] atomically:YES]) {
        [copied addObject:@"com.sina.weibo.plist"];
    }
    manifest[@"files"] = copied;
    NSData *mData = [NSJSONSerialization dataWithJSONObject:manifest options:NSJSONWritingPrettyPrinted error:nil];
    [mData writeToFile:[dir stringByAppendingPathComponent:@"manifest.json"] atomically:YES];

    // 只保留最近 10 份。
    NSArray<NSString *> *dirs = [fm contentsOfDirectoryAtPath:[self backupRoot] error:nil];
    NSMutableArray *sorted = [dirs sortedArrayUsingSelector:@selector(compare:)].mutableCopy;
    while (sorted.count > 10) {
        [fm removeItemAtPath:[[self backupRoot] stringByAppendingPathComponent:sorted.firstObject] error:nil];
        [sorted removeObjectAtIndex:0];
    }
    return name;
}

+ (NSArray<NSDictionary *> *)listBackups {
    NSString *root = [self backupRoot];
    NSArray<NSString *> *dirs = [NSFileManager.defaultManager contentsOfDirectoryAtPath:root error:nil];
    NSMutableArray<NSDictionary *> *out = [NSMutableArray array];
    for (NSString *name in [dirs sortedArrayUsingSelector:@selector(compare:)].reverseObjectEnumerator) {
        // 中文文件名或临时文件跳过
        NSString *path = [root stringByAppendingPathComponent:name];
        NSNumber *size = [[NSFileManager defaultManager] attributesOfItemAtPath:path error:nil][NSFileSize];
        [out addObject:@{@"name": name, @"path": path, @"size": size ?: @0}];
    }
    return out;
}

+ (BOOL)restoreBackupNamed:(NSString *)name toPreferences:(NSString *)prefsDir error:(NSError **)error {
    NSString *src = [[self backupRoot] stringByAppendingPathComponent:name];
    NSFileManager *fm = NSFileManager.defaultManager;
    if (![fm fileExistsAtPath:src]) { if (error) *error = [NSError errorWithDomain:@"WBDuoGlass" code:12 userInfo:@{NSLocalizedDescriptionKey: @"备份不存在"}]; return NO; }
    // 先解锁目标文件
    WBSetPrefsLocked(prefsDir, NO);
    NSArray<NSString *> *files = [fm contentsOfDirectoryAtPath:src error:nil];
    NSMutableArray<NSString *> *copy = [NSMutableArray array];
    for (NSString *file in files) {
        if (![file hasSuffix:@".plist"]) continue;
        NSString *dst = [prefsDir stringByAppendingPathComponent:file];
        if ([fm fileExistsAtPath:dst]) [fm removeItemAtPath:dst error:nil];
        NSError *copyErr = nil;
        if (![fm copyItemAtPath:[src stringByAppendingPathComponent:file] toPath:dst error:&copyErr]) {
            if (error) *error = copyErr ?: [NSError errorWithDomain:@"WBDuoGlass" code:13
                                                            userInfo:@{NSLocalizedDescriptionKey: @"复制备份失败"}];
            return NO;
        }
        chmod(dst.fileSystemRepresentation, 0600);
        [copy addObject:file];
    }
    return copy.count > 0;
}

@end
