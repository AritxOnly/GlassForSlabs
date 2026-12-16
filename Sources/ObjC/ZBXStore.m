//
//  ZBXStore.m
//  直板也要玻璃 —— X（Twitter）液态玻璃
//
//  X 的灰度归档位于：
//    <容器>/Documents/com.twitter.TFSFeatureSwitches.config/app.featureswitches.4.<accountID>
//  这是一份 NSKeyedArchiver 二进制 plist（不是文件夹！）。直接改对象图会丢掉
//  其它字段，所以这里保留原归档结构，只在 $objects 末尾追加 overrideConfig 节点：
//    root.overrideConfig.values.ios_liquid_glass_redesign_enabled = true
//    root.overrideConfig.values.dummy_test1 = 156 字符校验值
//  关闭时把主开关写为 false 并去掉 dummy_test1。
//
//  12.52 读取链（XAppLibraries TFSFeatureSwitches）：
//    persistable.overrideConfig > deviceOverrideConfig > 缓存/config > 内嵌默认值
//  即归档 overrideConfig 仍是最高优先级的生效位置；只写主开关，不写其它子开关。
//  12.52 已删除 T1LiquidGlassRedesignPersistedGate 逻辑：启动与切换账号时由
//  T1LiquidGlassGateInstaller.installGateForAccount: 读取上面的 feature switch，
//  再调用 XAppearance.Appearance.setLiquidGlassRedesignGate（只存进程内静态门控）。
//  因此偏好门控只保留给 12.51 及更早版本兼容，对 12.52 写入无害但无效。
//

#import "ZBStores.h"
#import "ZBBackend.h"
#import <CoreFoundation/CoreFoundation.h>

extern CFTypeID _CFKeyedArchiverUIDGetTypeID(void);
extern CFTypeRef _CFKeyedArchiverUIDCreate(CFAllocatorRef allocator, uint32_t value);
extern uint32_t _CFKeyedArchiverUIDGetValue(CFTypeRef uid);

static NSString *const kXBundle = @"com.atebits.Tweetie2";
static NSString *const kXKeyMain = @"ios_liquid_glass_redesign_enabled";
static NSString *const kXKeyDummy = @"dummy_test1";
static NSString *const kXGateKey = @"T1LiquidGlassRedesignPersistedGate";
static NSString *const kXPrefRel = @"Library/Preferences/com.atebits.Tweetie2.plist";
static NSString *const kXConfigDirRel = @"Documents/com.twitter.TFSFeatureSwitches.config";
static NSString *const kXFilePrefix = @"app.featureswitches.4.";
static NSString *const kXSecondValue = @"7d25HIfXu6chhd2ELzGElKG8rCnpj0hp_if_you_are_reading_this_you_have_too_much_free_time_get_a_job_and_follow_mnmityushkin_on_x_%>[[|.%`>/}:<_;^]#@->&#>,){#($^#";

#pragma mark - Keyed archive UID helpers

static BOOL XIsUID(id o) {
    return o && CFGetTypeID((__bridge CFTypeRef)o) == _CFKeyedArchiverUIDGetTypeID();
}
static uint32_t XUIDValue(id o) { return _CFKeyedArchiverUIDGetValue((__bridge CFTypeRef)o); }
static id XUID(uint32_t v) {
    CFTypeRef ref = _CFKeyedArchiverUIDCreate(kCFAllocatorDefault, v);
    return (__bridge_transfer id)ref;
}

static NSMutableDictionary *XLoadArchive(NSData *data, NSString **errOut) {
    if (!data.length) { if (errOut) *errOut = @"归档为空"; return nil; }
    NSError *err = nil;
    NSPropertyListFormat fmt = 0;
    id plist = [NSPropertyListSerialization propertyListWithData:data
                                                        options:NSPropertyListMutableContainersAndLeaves
                                                         format:&fmt error:&err];
    if (![plist isKindOfClass:NSMutableDictionary.class]) {
        if (errOut) *errOut = [NSString stringWithFormat:@"归档无法解析（%@）", ZBErrText(err)];
        return nil;
    }
    NSDictionary *p = plist;
    if (![p[@"$objects"] isKindOfClass:NSMutableArray.class] || ![p[@"$top"] isKindOfClass:NSDictionary.class]) {
        if (errOut) *errOut = @"归档结构不符合 NSKeyedArchiver";
        return nil;
    }
    id rootRef = p[@"$top"][@"root"];
    if (!XIsUID(rootRef)) { if (errOut) *errOut = @"归档缺少 root"; return nil; }
    uint32_t rootIdx = XUIDValue(rootRef);
    NSMutableArray *objs = p[@"$objects"];
    if (rootIdx >= objs.count || ![objs[rootIdx] isKindOfClass:NSMutableDictionary.class]) {
        if (errOut) *errOut = @"归档根对象无效";
        return nil;
    }
    return plist;
}

static NSInteger XClassIndex(NSArray *objs, NSString *className) {
    for (NSInteger i = 0; i < (NSInteger)objs.count; i++) {
        id o = objs[i];
        if (![o isKindOfClass:NSDictionary.class]) continue;
        if ([o[@"$classname"] isEqual:className] && o[@"$classes"] != nil) return i;
    }
    return NSNotFound;
}

/// 读取 overrideConfig.values 里两个键的状态。
static void XReadStateFromPlist(NSDictionary *plist, BOOL *outMain, BOOL *outDummy, NSString **outAccount) {
    NSMutableArray *objs = plist[@"$objects"];
    uint32_t rootIdx = XUIDValue(plist[@"$top"][@"root"]);
    NSDictionary *rootObj = objs[rootIdx];
    id acct = nil;
    if (XIsUID(rootObj[@"accountID"])) {
        uint32_t ai = XUIDValue(rootObj[@"accountID"]);
        if (ai < objs.count && [objs[ai] isKindOfClass:NSString.class]) acct = objs[ai];
    }
    if (outAccount) *outAccount = acct;
    BOOL mainOn = NO, dummyOn = NO;
    if (XIsUID(rootObj[@"overrideConfig"])) {
        uint32_t ci = XUIDValue(rootObj[@"overrideConfig"]);
        if (ci < objs.count && [objs[ci] isKindOfClass:NSDictionary.class]) {
            NSDictionary *cfg = objs[ci];
            if (XIsUID(cfg[@"values"])) {
                uint32_t vi = XUIDValue(cfg[@"values"]);
                if (vi < objs.count && [objs[vi] isKindOfClass:NSDictionary.class]) {
                    NSDictionary *vd = objs[vi];
                    NSArray *keys = vd[@"NS.keys"], *vals = vd[@"NS.objects"];
                    if ([keys isKindOfClass:NSArray.class] && [vals isKindOfClass:NSArray.class] && keys.count == vals.count) {
                        for (NSUInteger i = 0; i < keys.count; i++) {
                            if (!XIsUID(keys[i]) || !XIsUID(vals[i])) continue;
                            uint32_t ki = XUIDValue(keys[i]), vOi = XUIDValue(vals[i]);
                            if (ki >= objs.count || vOi >= objs.count) continue;
                            id key = objs[ki];
                            id wrapper = objs[vOi];
                            if (![key isKindOfClass:NSString.class] || ![wrapper isKindOfClass:NSDictionary.class]) continue;
                            if (!XIsUID(wrapper[@"value"])) continue;
                            uint32_t innerIdx = XUIDValue(wrapper[@"value"]);
                            if (innerIdx >= objs.count) continue;
                            id inner = objs[innerIdx];
                            if ([(NSString *)key isEqualToString:kXKeyMain]) {
                                if ([inner isKindOfClass:NSNumber.class]) mainOn = [inner boolValue];
                                else if ([inner isKindOfClass:NSString.class]) mainOn = [inner boolValue];
                            } else if ([(NSString *)key isEqualToString:kXKeyDummy]) {
                                if ([inner isKindOfClass:NSString.class]) dummyOn = [inner isEqualToString:kXSecondValue];
                                else if ([inner isKindOfClass:NSData.class]) {
                                    NSData *expect = [kXSecondValue dataUsingEncoding:NSUTF8StringEncoding];
                                    dummyOn = [inner isEqualToData:expect];
                                }
                            }
                        }
                    }
                }
            }
        }
    }
    if (outMain) *outMain = mainOn;
    if (outDummy) *outDummy = dummyOn;
}

/// 保留原归档结构，追加新的 overrideConfig 节点。
static NSData *XPatchArchive(NSData *original, BOOL enabled, NSString **accountOut, NSString **errOut) {
    NSString *err = nil;
    NSMutableDictionary *plist = XLoadArchive(original, &err);
    if (!plist) { if (errOut) *errOut = err; return nil; }
    NSMutableArray *objs = plist[@"$objects"];
    uint32_t rootIdx = XUIDValue(plist[@"$top"][@"root"]);
    if (rootIdx >= objs.count) { if (errOut) *errOut = @"归档 root 越界"; return nil; }
    NSMutableDictionary *rootObj = objs[rootIdx];

    NSString *acct = nil;
    if (XIsUID(rootObj[@"accountID"])) {
        uint32_t ai = XUIDValue(rootObj[@"accountID"]);
        if (ai < objs.count && [objs[ai] isKindOfClass:NSString.class]) acct = objs[ai];
    }
    if (accountOut) *accountOut = acct;

    NSInteger configClassIdx = XClassIndex(objs, @"TFSFeatureSwitchesConfig");
    NSInteger dictClassIdx = XClassIndex(objs, @"NSDictionary");
    NSInteger valueClassIdx = XClassIndex(objs, @"TFSFeatureSwitchesValue");
    if (configClassIdx == NSNotFound || dictClassIdx == NSNotFound || valueClassIdx == NSNotFound) {
        if (errOut) *errOut = @"归档缺少必需的类描述";
        return nil;
    }

    // 收集现有 overrideConfig 的键值（保留其它灰度项）
    NSMutableArray<NSString *> *keepKeys = [NSMutableArray array];
    NSMutableArray<NSNumber *> *keepValObjs = [NSMutableArray array];
    if (XIsUID(rootObj[@"overrideConfig"])) {
        uint32_t ci = XUIDValue(rootObj[@"overrideConfig"]);
        if (ci < objs.count && [objs[ci] isKindOfClass:NSDictionary.class]) {
            NSDictionary *cfg = objs[ci];
            if (XIsUID(cfg[@"values"])) {
                uint32_t vi = XUIDValue(cfg[@"values"]);
                if (vi < objs.count && [objs[vi] isKindOfClass:NSDictionary.class]) {
                    NSDictionary *vd = objs[vi];
                    NSArray *keys = vd[@"NS.keys"], *vals = vd[@"NS.objects"];
                    if ([keys isKindOfClass:NSArray.class] && [vals isKindOfClass:NSArray.class] && keys.count == vals.count) {
                        for (NSUInteger i = 0; i < keys.count; i++) {
                            if (!XIsUID(keys[i]) || !XIsUID(vals[i])) continue;
                            uint32_t ki = XUIDValue(keys[i]);
                            if (ki >= objs.count || ![objs[ki] isKindOfClass:NSString.class]) continue;
                            NSString *key = objs[ki];
                            if ([key isEqualToString:kXKeyMain] || [key isEqualToString:kXKeyDummy]) continue;
                            [keepKeys addObject:key];
                            [keepValObjs addObject:@(XUIDValue(vals[i]))];
                        }
                    }
                }
            }
        }
    }

    // 追加新值对象
    NSUInteger mainKeyIdx = objs.count;
    [objs addObject:[kXKeyMain mutableCopy]];
    NSUInteger mainInnerIdx = objs.count;
    [objs addObject:@(enabled)];
    NSUInteger mainWrapperIdx = objs.count;
    [objs addObject:[@{@"value": XUID((uint32_t)mainInnerIdx), @"$class": XUID((uint32_t)valueClassIdx)} mutableCopy]];

    [keepKeys addObject:kXKeyMain];
    [keepValObjs addObject:@(mainWrapperIdx)];

    if (enabled) {
        NSUInteger dummyKeyIdx = objs.count;
        [objs addObject:[kXKeyDummy mutableCopy]];
        NSUInteger dummyInnerIdx = objs.count;
        [objs addObject:[kXSecondValue mutableCopy]];
        NSUInteger dummyWrapperIdx = objs.count;
        [objs addObject:[@{@"value": XUID((uint32_t)dummyInnerIdx), @"$class": XUID((uint32_t)valueClassIdx)} mutableCopy]];
        [keepKeys addObject:kXKeyDummy];
        [keepValObjs addObject:@(dummyWrapperIdx)];
    }

    // key 字符串对象索引（现有 key 复用原对象）
    NSMutableArray *keyUIDs = [NSMutableArray arrayWithCapacity:keepKeys.count];
    NSMutableArray *valUIDs = [NSMutableArray arrayWithCapacity:keepValObjs.count];
    // 重新定位已有 key 的对象索引
    NSMutableDictionary<NSString *, NSNumber *> *existingKeyIdx = [NSMutableDictionary dictionary];
    for (NSUInteger i = 0; i < objs.count; i++) {
        id o = objs[i];
        if ([o isKindOfClass:NSString.class]) existingKeyIdx[o] = @(i);
    }
    for (NSUInteger i = 0; i < keepKeys.count; i++) {
        NSString *k = keepKeys[i];
        NSNumber *kidx = existingKeyIdx[k];
        if (!kidx) { kidx = @(objs.count); [objs addObject:[k mutableCopy]]; existingKeyIdx[k] = kidx; }
        [keyUIDs addObject:XUID(kidx.unsignedIntValue)];
        [valUIDs addObject:XUID([(NSNumber *)keepValObjs[i] unsignedIntValue])];
    }

    NSUInteger valuesDictIdx = objs.count;
    [objs addObject:[@{
        @"NS.keys": keyUIDs,
        @"NS.objects": valUIDs,
        @"$class": XUID((uint32_t)dictClassIdx),
    } mutableCopy]];

    NSUInteger overrideCfgIdx = objs.count;
    [objs addObject:[@{
        @"values": XUID((uint32_t)valuesDictIdx),
        @"$class": XUID((uint32_t)configClassIdx),
    } mutableCopy]];
    rootObj[@"overrideConfig"] = XUID((uint32_t)overrideCfgIdx);

    NSData *out = [NSPropertyListSerialization dataWithPropertyList:plist format:NSPropertyListBinaryFormat_v1_0 options:0 error:nil];
    if (!out) { if (errOut) *errOut = @"归档重新编码失败"; return nil; }
    return out;
}

#pragma mark - Access helpers

static NSArray<NSString *> *XConfigFiles(NSString *container) {
    NSString *dir = [container stringByAppendingPathComponent:kXConfigDirRel];
    [ZBBackend.shared grantAccess:dir];
    NSMutableArray *out = [NSMutableArray array];
    NSArray<NSString *> *names = [NSFileManager.defaultManager contentsOfDirectoryAtPath:dir error:nil];
    for (NSString *n in names) {
        if (![n hasPrefix:kXFilePrefix]) continue;
        NSString *p = [dir stringByAppendingPathComponent:n];
        BOOL isDir = NO;
        if ([NSFileManager.defaultManager fileExistsAtPath:p isDirectory:&isDir] && !isDir) [out addObject:p];
    }
    return [out sortedArrayUsingSelector:@selector(compare:)];
}

static NSString *XAccountFromPath(NSString *path) {
    NSString *name = path.lastPathComponent;
    if ([name hasPrefix:kXFilePrefix]) return [name substringFromIndex:kXFilePrefix.length];
    return name;
}

static NSString *XGatePath(NSString *container) { return [container stringByAppendingPathComponent:kXPrefRel]; }

static NSDictionary *XReadGate(NSString *container, BOOL *present, id *value) {
    NSString *path = XGatePath(container);
    [ZBBackend.shared grantAccess:path];
    NSData *d = ZBReadData(path, nil);
    NSDictionary *prefs = d.length ? [NSPropertyListSerialization propertyListWithData:d options:0 format:NULL error:nil] : nil;
    if (![prefs isKindOfClass:NSDictionary.class]) { if (present) *present = NO; return nil; }
    id v = prefs[kXGateKey];
    if (present) *present = (v != nil);
    if (value) *value = v;
    return prefs;
}

static BOOL XWriteGate(NSString *container, BOOL enabled, BOOL restoreRemove, id restoreValue) {
    NSString *path = XGatePath(container);
    [ZBBackend.shared grantAccess:path];
    NSData *d = ZBReadData(path, nil);
    NSPropertyListFormat fmt = NSPropertyListBinaryFormat_v1_0;
    NSDictionary *prefs = d.length ? [NSPropertyListSerialization propertyListWithData:d options:NSPropertyListMutableContainersAndLeaves format:&fmt error:nil] : nil;
    NSMutableDictionary *np = prefs ? [prefs mutableCopy] : [NSMutableDictionary dictionary];
    if (restoreRemove) {
        [np removeObjectForKey:kXGateKey];
    } else if (restoreValue) {
        np[kXGateKey] = restoreValue;
    } else {
        np[kXGateKey] = @(enabled);
    }
    NSData *out = [NSPropertyListSerialization dataWithPropertyList:np format:fmt options:0 error:nil];
    if (!out.length) return NO;
    return ZBWritePreserve(path, out, nil);
}

@implementation ZBXStore

+ (ZBResult *)inspectWithLog:(NSMutableString *)log {
    [log appendString:@"正在定位 X 账号配置…\n"];
    NSString *container = [ZBBackend.shared containerForBundle:kXBundle log:log];
    if (!container.length) return ZBRes(NO, @"未找到 X 数据目录，请确认已安装并启动过", log, nil);
    NSArray<NSString *> *files = XConfigFiles(container);
    if (!files.count) return ZBRes(NO, @"未找到 X 账号灰度缓存，请先登录 X 并进入首页后完全退出", log, @{@"container": container});
    NSMutableArray *accounts = [NSMutableArray array];
    BOOL anyOn = NO;
    for (NSString *path in files) {
        NSData *d = ZBReadData(path, nil);
        NSString *err = nil;
        NSMutableDictionary *plist = XLoadArchive(d, &err);
        if (!plist) { [log appendFormat:@"%@：%@\n", path.lastPathComponent, err]; continue; }
        BOOL mainOn = NO, dummyOn = NO; NSString *acct = nil;
        XReadStateFromPlist(plist, &mainOn, &dummyOn, &acct);
        if (!acct.length) acct = XAccountFromPath(path);
        BOOL on = mainOn && dummyOn;
        if (on) anyOn = YES;
        [log appendFormat:@"账号 %@：主开关=%@，校验值=%@，生效=%@\n", acct, mainOn ? @"开" : @"关", dummyOn ? @"匹配" : @"不匹配", on ? @"是" : @"否"];
        [accounts addObject:@{@"account": acct, @"path": path, @"enabled": @(on), @"main": @(mainOn), @"dummy": @(dummyOn)}];
    }
    BOOL gatePresent = NO; id gateVal = nil;
    XReadGate(container, &gatePresent, &gateVal);
    [log appendFormat:@"旧版偏好门控 %@ = %@（12.52 不再读取，仅兼容旧版）\n", kXGateKey, gatePresent ? (gateVal ?: @"nil") : @"(不存在)"];
    return ZBRes(accounts.count > 0, accounts.count ? (anyOn ? @"X 液态玻璃已开启" : @"X 液态玻璃未开启") : @"未找到 X 账号灰度缓存", log,
                 @{@"container": container, @"accounts": accounts, @"enabled": @(anyOn)});
}

+ (ZBResult *)setEnabled:(BOOL)enabled log:(NSMutableString *)log {
    [log appendFormat:@"%@…\n", enabled ? @"正在开启 X 液态玻璃" : @"正在关闭 X 液态玻璃"];
    NSString *container = [ZBBackend.shared containerForBundle:kXBundle log:log];
    if (!container.length) return ZBRes(NO, @"未找到 X 数据目录，请确认已安装并启动过", log, nil);
    NSArray<NSString *> *files = XConfigFiles(container);
    if (!files.count) return ZBRes(NO, @"未找到 X 账号灰度目录，请先登录 X 并完全退出后重试", log, nil);
    NSString *backupRoot = ZBBackupDir(@"X");
    NSUInteger changed = 0, failed = 0;
    for (NSString *path in files) {
        NSData *orig = ZBReadData(path, nil);
        if (!orig.length) { [log appendFormat:@"%@：读取失败\n", path.lastPathComponent]; failed++; continue; }
        NSString *acct = nil, *err = nil;
        // 先看是否已是目标状态
        NSMutableDictionary *origPlist = XLoadArchive(orig, &err);
        if (!origPlist) { [log appendFormat:@"%@：%@\n", path.lastPathComponent, err]; failed++; continue; }
        BOOL m0 = NO, d0 = NO;
        XReadStateFromPlist(origPlist, &m0, &d0, &acct);
        if (!acct.length) acct = XAccountFromPath(path);
        if (!acct.length) { [log appendString:@"账号标识无效\n"]; failed++; continue; }
        BOOL target = enabled ? YES : NO;
        if ((enabled && m0 && d0) || (!enabled && !m0)) {
            [log appendFormat:@"账号 %@：已是目标状态\n", acct];
        } else {
            NSString *patchAccount = nil;
            NSData *patched = XPatchArchive(orig, enabled, &patchAccount, &err);
            if (!patched.length) { [log appendFormat:@"账号 %@：归档编码失败（%@）\n", acct, err ?: @"?"]; failed++; continue; }
            // 写前保存归档和门控快照
            NSString *bdir = [backupRoot stringByAppendingPathComponent:acct];
            [NSFileManager.defaultManager createDirectoryAtPath:bdir withIntermediateDirectories:YES attributes:nil error:nil];
            NSString *op = [bdir stringByAppendingPathComponent:@"OriginalFiles.plist"];
            if (!ZBFileExists(op)) {
                BOOL gp = NO; id gv = nil;
                XReadGate(container, &gp, &gv);
                NSMutableDictionary *meta = [NSMutableDictionary dictionary];
                meta[@"account"] = acct;
                meta[@"container"] = container;
                meta[@"archive"] = orig;
                meta[@"archiveRel"] = [path substringFromIndex:container.length + (path.length > container.length ? 1 : 0)];
                meta[@"gatePresent"] = @(gp);
                if (gv) meta[@"gateValue"] = gv;
                ZBWriteData(op, [NSPropertyListSerialization dataWithPropertyList:meta format:NSPropertyListBinaryFormat_v1_0 options:0 error:nil], nil);
            }
            if (!ZBWritePreserve(path, patched, nil)) { [log appendFormat:@"账号 %@：写入失败\n", acct]; failed++; continue; }
            NSMutableDictionary *chk = XLoadArchive(ZBReadData(path, nil), nil);
            BOOL m1 = NO, d1 = NO;
            if (chk) XReadStateFromPlist(chk, &m1, &d1, nil);
            BOOL ok = enabled ? (m1 && d1) : !m1;
            if (!ok) {
                [log appendFormat:@"账号 %@：回读校验失败，恢复原归档\n", acct];
                ZBWritePreserve(path, orig, nil);
                failed++; continue;
            }
            [log appendFormat:@"账号 %@：已写入 overrideConfig（主开关=%@，校验值=%@）\n", acct, enabled ? @"开" : @"关", enabled ? @"写入" : @"移除"];
            changed++;
        }
    }
    if (changed) {
        BOOL gp = NO; id gv = nil;
        XReadGate(container, &gp, &gv);
        BOOL gateOn = [gv isKindOfClass:NSNumber.class] ? [gv boolValue] : NO;
        if (gateOn != enabled) {
            if (XWriteGate(container, enabled, NO, nil)) [log appendFormat:@"旧版偏好门控（≤12.51 兼容）已%@\n", enabled ? @"置为开启" : @"置为关闭"];
            else [log appendString:@"旧版偏好门控写入失败（不影响归档）\n"];
        }
    }
    if (!changed && failed == 0) return ZBRes(YES, enabled ? @"X 液态玻璃已是开启状态，请重新启动 X" : @"X 液态玻璃已是关闭状态", log, @{});
    if (!changed) return ZBRes(NO, @"X 配置写入失败，详情见日志", log, nil);
    return ZBRes(YES, enabled ? @"已开启 X 液态玻璃，请重新启动 X" : @"已关闭 X 液态玻璃，请重新启动 X", log,
                 @{@"changed": @(changed), @"failed": @(failed)});
}

+ (ZBResult *)restoreLog:(NSMutableString *)log {
    [log appendString:@"正在恢复 X 原始设置…\n"];
    NSString *container = [ZBBackend.shared containerForBundle:kXBundle log:log];
    if (!container.length) return ZBRes(NO, @"未找到 X 数据目录", log, nil);
    NSString *backupRoot = ZBBackupDir(@"X");
    NSArray<NSString *> *dirs = [[NSFileManager defaultManager] contentsOfDirectoryAtPath:backupRoot error:nil];
    NSUInteger restored = 0, failed = 0;
    BOOL handledGate = NO;
    for (NSString *acct in dirs) {
        NSString *op = [[backupRoot stringByAppendingPathComponent:acct] stringByAppendingPathComponent:@"OriginalFiles.plist"];
        NSData *md = ZBReadData(op, nil);
        NSDictionary *meta = md.length ? [NSPropertyListSerialization propertyListWithData:md options:0 format:NULL error:nil] : nil;
        if (![meta isKindOfClass:NSDictionary.class]) continue;
        if (![meta[@"container"] isEqual:container]) { [log appendFormat:@"跳过 %@：备份属于另一安装\n", acct]; continue; }
        NSData *orig = meta[@"archive"];
        NSString *rel = meta[@"archiveRel"];
        if (![orig isKindOfClass:NSData.class] || ![rel isKindOfClass:NSString.class]) { failed++; continue; }
        NSString *path = [container stringByAppendingPathComponent:rel];
        if (!ZBWritePreserve(path, orig, nil)) { [log appendFormat:@"账号 %@：恢复失败\n", acct]; failed++; continue; }
        NSMutableDictionary *chk = XLoadArchive(ZBReadData(path, nil), nil);
        BOOL m = NO, d = NO;
        if (chk) XReadStateFromPlist(chk, &m, &d, nil);
        BOOL ok = !(m && d);
        [log appendFormat:@"账号 %@：%@\n", acct, ok ? @"已恢复原始归档" : @"回读异常"];
        if (ok) restored++; else failed++;
        if (!handledGate) {
            handledGate = YES;
            BOOL gp = [meta[@"gatePresent"] boolValue];
            id gv = meta[@"gateValue"];
            if (gp && gv) XWriteGate(container, NO, NO, gv);
            else XWriteGate(container, NO, YES, nil);
        }
    }
    if (!restored) return ZBRes(NO, @"还没有可恢复的 X 原始设置", log, nil);
    return ZBRes(YES, @"已恢复 X 原始设置，请重新启动 X", log, @{@"restored": @(restored), @"failed": @(failed)});
}

@end
