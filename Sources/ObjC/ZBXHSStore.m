//
//  ZBXHSStore.m
//  直板也要玻璃 —— 小红书液态玻璃（com.xingin.discover）
//
//  按公开配置资料（RedGlassSwitch 的 activation-profile / phone-profile 与
//  MMKV v3 存储格式）重写：
//    Documents/XYStorageCoreRoot/Infra/storage.infra.configCenter/Files/
//        storage.infra.configCenter.representation      （JSON 配置）
//    Documents/XYStorageCoreRoot/Infra/storage.infra.configCenter/KVPairs/
//        specialCharacter/c79ecfc23ec6bfdefa17a0faa8d3e7aa       （MMKV v3 数据）
//        specialCharacter/c79ecfc23ec6bfdefa17a0faa8d3e7aa.crc   （MMKV 元数据）
//
//  9.59.1（9591806）二进制复核：
//    +[XYLiquidGlass enabled] = iOS≥26.0 && 配置 ios_liquid_glass_enable（默认 true）
//                               && +[XYDevice isFoldable]
//    -[XYTabbarController useLiquidGlass] = iOS≥27.1 && isFoldable
//                               && +[DeviceUtility useLiquidGlass]（内部就是 isFoldable）
//    +[XYDevice isFoldable] 先用 machineModelName 对硬编码数组 ["iPhone Duo"] 做前缀匹配，
//    不中再读 defaultPermanent 的数组键 ios_device_foldable_arr（逐项 NSString 非空且
//    machineModelName hasPrefix: 该项）；ios_device_foldable_use_once 默认 true，为 true 时
//    结果在进程内 dispatch_once 缓存。所以必须写入能在启动时命中的前缀（整串机型名即可），
//    且要在小红书完全退出时写入。
//
//  模式：
//    0 全局版（activation-profile）—— 打开全部已识别的玻璃开关；
//    1 直板优化版（phone-profile）—— 保留首页/底栏/消息/我的/直播玻璃，
//       关闭笔记/搜索/视频等 Duo 布局开关。
//  representation JSON 与 MMKV 同时写入并保持一致（按 RedGlass 1.1.4 的写入逻辑复核）：
//    布尔键 → JSON true/false 与 MMKV 1 字节 0/1；
//    机型键 → JSON 的原生字符串数组（不是 base64 字符串）与 MMKV 的 NSKeyedArchiver 归档数据；
//    缓存键 → 布尔 true（确保折叠判定只执行一次）。
//  机型数组保留已有合法条目并追加当前机型名，总数不超过 64 项。
//

#import "ZBStores.h"
#import "ZBBackend.h"
#import <zlib.h>
#import <sys/sysctl.h>

static NSString *const kXHSBundle = @"com.xingin.discover";
static NSString *const kXHSRepRel = @"Documents/XYStorageCoreRoot/Infra/storage.infra.configCenter/Files/storage.infra.configCenter.representation";
static NSString *const kXHSMMKVRel = @"Documents/XYStorageCoreRoot/Infra/storage.infra.configCenter/KVPairs/specialCharacter/c79ecfc23ec6bfdefa17a0faa8d3e7aa";

#pragma mark - 小工具

static uint32_t ZBReadU32(const uint8_t *p) {
    uint32_t v = 0; memcpy(&v, p, 4); return v;
}
static void ZBWriteU32(NSMutableData *d, NSUInteger off, uint32_t v) {
    [d replaceBytesInRange:NSMakeRange(off, 4) withBytes:&v length:4];
}

static void RGVarintPut(NSMutableData *d, uint32_t v) {
    do {
        uint8_t b = (uint8_t)(v & 0x7f);
        v >>= 7;
        if (v) b |= 0x80;
        [d appendBytes:&b length:1];
    } while (v);
}

/// 读取一个 LEB128 varint（最多 5 字节，第 5 字节仅低 4 位有效）。
static BOOL RGVarintGet(const uint8_t *p, NSUInteger len, NSUInteger *off, uint32_t *out) {
    uint32_t v = 0;
    for (int i = 0; i < 5; i++) {
        if (*off >= len) return NO;
        uint8_t b = p[(*off)++];
        if (i == 4 && (b & 0xf0)) return NO;
        v |= (uint32_t)(b & 0x7f) << (7 * i);
        if (!(b & 0x80)) { if (out) *out = v; return YES; }
    }
    return NO;
}

static NSString *XHSDeviceIdentifier(void) {
    char buf[128] = {0}; size_t n = sizeof(buf);
    if (sysctlbyname("hw.model", buf, &n, NULL, 0) != 0) return @"iPhone";
    return [NSString stringWithUTF8String:buf] ?: @"iPhone";
}

#pragma mark - MMKV v3（小红书）

/// 解码 MMKV v3。返回 YES 时 dict 为 key -> NSData 值。
static BOOL RGMMKVDecode(NSData *data, NSData *meta, NSMutableDictionary<NSString *, NSData *> **dictOut, NSString **errOut) {
    NSString *err = nil;
    if (![data isKindOfClass:NSData.class] || data.length < 8 || data.length > 0x2000000) err = @"MMKV 数据大小不受支持";
    if (!err && (![meta isKindOfClass:NSData.class] || meta.length < 0x70 || meta.length > 0x10000)) err = @"MMKV 元数据大小不受支持";
    const uint8_t *d = data.bytes, *m = meta.bytes;
    uint32_t ver = 0, eff = 0, crc = 0;
    if (!err) {
        ver = ZBReadU32(m + 4);
        eff = ZBReadU32(d + 0);
        crc = ZBReadU32(m + 0);
        if (ver != 3) err = @"MMKV 版本不受支持";
        else if (eff == 0 || data.length - 4 < eff) err = @"MMKV 有效长度不受支持";
        else if (ZBReadU32(m + 0x1c) != eff) err = @"MMKV 有效长度与元数据不一致";
        else {
            for (int i = 0x0c; i < 0x1c; i++) if (m[i] != 0) { err = @"MMKV 配置为加密格式，未进行修改"; break; }
        }
    }
    if (!err && (uint32_t)crc32(0L, d + 4, eff) != crc) err = @"MMKV 数据与校验文件不匹配";
    NSMutableDictionary *dict = [NSMutableDictionary dictionary];
    if (!err) {
        const uint8_t *p = d + 4; NSUInteger len = eff, off = 0;
        uint32_t hdr = 0;
        if (!RGVarintGet(p, len, &off, &hdr)) err = @"MMKV 头无法解析";
        NSUInteger guard = 0;
        while (!err && off < len) {
            uint32_t klen = 0, vlen = 0;
            if (++guard > 20000) { err = @"MMKV 条目数过多"; break; }
            if (!RGVarintGet(p, len, &off, &klen) || klen == 0 || klen > 0x1000 || off + klen > len) { err = @"MMKV 键长度无效"; break; }
            NSString *key = [[NSString alloc] initWithBytes:p + off length:klen encoding:NSUTF8StringEncoding];
            off += klen;
            if (!key.length) { err = @"MMKV 键不是有效 UTF-8"; break; }
            if (!RGVarintGet(p, len, &off, &vlen) || off + vlen > len) { err = @"MMKV 值长度无效"; break; }
            if (vlen > 0) dict[key] = [NSData dataWithBytes:p + off length:vlen];
            else [dict removeObjectForKey:key];
            off += vlen;
        }
        if (!err && off != len) err = @"MMKV 条目未完全解析";
    }
    if (err) { if (errOut) *errOut = err; return NO; }
    if (dictOut) *dictOut = dict;
    return YES;
}

/// 编码 MMKV v3：保留旧数据空间与元数据格式，更新 CRC / 序号 / 长度字段。
static BOOL RGMMKVEncode(NSDictionary<NSString *, NSData *> *dict, NSData *oldData, NSData *oldMeta,
                         NSData **outData, NSData **outMeta, NSString **errOut) {
    NSString *err = nil;
    NSMutableDictionary *check = nil;
    if (!RGMMKVDecode(oldData, oldMeta, &check, &err)) { if (errOut) *errOut = err; return NO; }
    const uint8_t *om = oldMeta.bytes;
    const uint8_t *od = oldData.bytes;
    uint32_t oldSeq = ZBReadU32(om + 8);
    if (oldSeq == 0xffffffff) { if (errOut) *errOut = @"MMKV 序列号溢出"; return NO; }

    NSMutableData *payload = [NSMutableData data];
    // 头部占位 varint（与解码器“跳过头 varint”对应）
    RGVarintPut(payload, 0xffffff);

    NSArray<NSString *> *keys = [dict.allKeys sortedArrayUsingSelector:@selector(compare:)];
    for (NSString *key in keys) {
        if (![key isKindOfClass:NSString.class] || key.length == 0) { if (errOut) *errOut = @"MMKV 键类型无效"; return NO; }
        NSData *ks = [key dataUsingEncoding:NSUTF8StringEncoding];
        NSData *val = dict[key];
        if (![val isKindOfClass:NSData.class]) { if (errOut) *errOut = @"MMKV 值类型无效"; return NO; }
        if (ks.length == 0 || ks.length > 0x1000) { if (errOut) *errOut = @"MMKV 键长度超出范围"; return NO; }
        if (val.length > 0xfffffff) { if (errOut) *errOut = @"MMKV 值长度超出范围"; return NO; }
        RGVarintPut(payload, (uint32_t)ks.length);
        [payload appendData:ks];
        RGVarintPut(payload, (uint32_t)val.length);
        if (val.length) [payload appendData:val];
    }
    if (payload.length + 4 > oldData.length) {
        if (errOut) *errOut = @"MMKV 配置增长超过原文件空间，未进行修改";
        return NO;
    }

    uint32_t newLen = (uint32_t)payload.length;
    NSMutableData *newData = [NSMutableData dataWithLength:oldData.length];
    memcpy((uint8_t *)newData.mutableBytes + 4, payload.bytes, payload.length);
    ZBWriteU32(newData, 0, newLen);
    uint32_t crc = (uint32_t)crc32(0L, payload.bytes, (uInt)payload.length);

    NSMutableData *newMeta = [oldMeta mutableCopy];
    uint32_t oldEff = ZBReadU32(od);
    if (ZBReadU32(om + 0x68) == oldEff) {
        ZBWriteU32(newMeta, 0x68, newLen);
        ZBWriteU32(newMeta, 0x6c, crc);
    }
    ZBWriteU32(newMeta, 0x00, crc);
    ZBWriteU32(newMeta, 0x08, oldSeq + 1);
    ZBWriteU32(newMeta, 0x1c, newLen);
    ZBWriteU32(newMeta, 0x20, newLen);
    ZBWriteU32(newMeta, 0x24, crc);

    NSMutableDictionary *verify = nil;
    if (!RGMMKVDecode(newData, newMeta, &verify, &err) || ![verify isEqualToDictionary:dict]) {
        if (errOut) *errOut = @"MMKV 写入前往返校验失败";
        return NO;
    }
    if (outData) *outData = newData;
    if (outMeta) *outMeta = newMeta;
    return YES;
}

static NSData *XHSArchiveObject(id obj, NSError **err) {
    NSData *d = nil;
    if (@available(iOS 11.0, *)) {
        d = [NSKeyedArchiver archivedDataWithRootObject:obj requiringSecureCoding:NO error:err];
    }
    return d;
}

#pragma mark - 实现

@implementation ZBXHSStore

+ (nullable NSDictionary *)profileForMode:(NSInteger)mode {
    NSString *name = (mode == 1) ? @"XHS-phone-profile" : @"XHS-activation-profile";
    NSString *path = [[NSBundle mainBundle] pathForResource:name ofType:@"json"];
    if (!path) return nil;
    NSData *d = [NSData dataWithContentsOfFile:path];
    id obj = d ? [NSJSONSerialization JSONObjectWithData:d options:0 error:nil] : nil;
    return [obj isKindOfClass:NSDictionary.class] ? obj : nil;
}

+ (ZBResult *)inspectWithLog:(NSMutableString *)log {
    [log appendString:@"正在定位小红书数据目录…\n"];
    ZBBackend *be = [ZBBackend shared];
    NSString *container = [be containerForBundle:kXHSBundle log:log];
    if (!container) return ZBRes(NO, @"未找到小红书，请先安装并打开一次，再刷新。", log, @{});
    [be grantAccess:[container stringByAppendingPathComponent:@"Documents/XYStorageCoreRoot/Infra/storage.infra.configCenter/Files"]];
    [be grantAccess:[container stringByAppendingPathComponent:@"Documents/XYStorageCoreRoot/Infra/storage.infra.configCenter/KVPairs/specialCharacter"]];
    NSString *repPath = [container stringByAppendingPathComponent:kXHSRepRel];
    NSString *mmkvPath = [container stringByAppendingPathComponent:kXHSMMKVRel];
    NSString *crcPath = [mmkvPath stringByAppendingString:@".crc"];
    [log appendFormat:@"配置 JSON：%@\n", ZBFileExists(repPath) ? @"存在" : @"缺失"];
    [log appendFormat:@"MMKV：%@ / 校验：%@\n", ZBFileExists(mmkvPath) ? @"存在" : @"缺失", ZBFileExists(crcPath) ? @"存在" : @"缺失"];
    NSDictionary *rep = nil;
    NSData *repData = ZBReadData(repPath, nil);
    if (repData) {
        id obj = [NSJSONSerialization JSONObjectWithData:repData options:0 error:nil];
        if ([obj isKindOfClass:NSDictionary.class]) rep = obj;
    }
    NSMutableDictionary *mmkv = nil;
    NSString *err = nil;
    NSData *md = ZBReadData(mmkvPath, nil), *cd = ZBReadData(crcPath, nil);
    BOOL decoded = md && cd && RGMMKVDecode(md, cd, &mmkv, &err);
    if (rep) [log appendFormat:@"JSON 条目：%lu\n", (unsigned long)rep.count];
    if (!rep) [log appendString:@"JSON 解析失败\n"];
    if (decoded) [log appendFormat:@"MMKV 条目：%lu\n", (unsigned long)mmkv.count];
    else [log appendFormat:@"MMKV 解析失败：%@\n", err ?: @"文件缺失"];
    BOOL hasBackup = ZBFileExists([ZBBackupDir(@"XHS") stringByAppendingPathComponent:@"state.plist"]);
    [log appendFormat:@"原始备份：%@\n", hasBackup ? @"存在" : @"无"];
    return ZBRes((rep != nil) && decoded, (rep && decoded) ? @"小红书配置可读" : @"小红书配置无法读取，请先打开小红书一次，再完全退出后重试",
                 log, @{
                     @"container": container,
                     @"jsonReadable": @(rep != nil),
                     @"mmkvReadable": @(decoded),
                     @"canRestore": @(hasBackup),
                 });
}

+ (ZBResult *)applyMode:(NSInteger)mode log:(NSMutableString *)log {
    [log appendFormat:@"正在写入小红书液态玻璃（%@）…\n", mode == 1 ? @"直板优化版" : @"全局版"];
    NSDictionary *profile = [self profileForMode:mode];
    if (!profile) return ZBRes(NO, @"小红书模式配置缺失，无法执行", log, @{});
    NSDictionary *booleans = [profile[@"booleans"] isKindOfClass:NSDictionary.class] ? profile[@"booleans"] : nil;
    NSString *modelKey = [profile[@"modelKey"] isKindOfClass:NSString.class] ? profile[@"modelKey"] : nil;
    NSString *cacheKey = [profile[@"cacheKey"] isKindOfClass:NSString.class] ? profile[@"cacheKey"] : nil;
    NSDictionary *modelNames = [profile[@"deviceModelNames"] isKindOfClass:NSDictionary.class] ? profile[@"deviceModelNames"] : nil;
    if (!booleans.count || !modelKey.length || !cacheKey.length) {
        return ZBRes(NO, @"小红书模式配置结构不符合已验证格式", log, @{});
    }

    ZBBackend *be = [ZBBackend shared];
    NSString *container = [be containerForBundle:kXHSBundle log:log];
    if (!container) return ZBRes(NO, @"未找到小红书，请先安装并打开一次，再刷新。", log, @{});
    [be grantAccess:[container stringByAppendingPathComponent:@"Documents/XYStorageCoreRoot/Infra/storage.infra.configCenter/Files"]];
    [be grantAccess:[container stringByAppendingPathComponent:@"Documents/XYStorageCoreRoot/Infra/storage.infra.configCenter/KVPairs/specialCharacter"]];

    NSString *repPath = [container stringByAppendingPathComponent:kXHSRepRel];
    NSString *mmkvPath = [container stringByAppendingPathComponent:kXHSMMKVRel];
    NSString *crcPath = [mmkvPath stringByAppendingString:@".crc"];
    NSData *repRaw = ZBReadData(repPath, nil);
    NSData *mmkvRaw = ZBReadData(mmkvPath, nil);
    NSData *crcRaw = ZBReadData(crcPath, nil);
    if (!repRaw || !mmkvRaw || !crcRaw) {
        return ZBRes(NO, @"小红书配置无法读取，请先打开小红书一次，再完全退出后重试", log, @{});
    }
    NSError *jsonErr = nil;
    id repObj = [NSJSONSerialization JSONObjectWithData:repRaw options:0 error:&jsonErr];
    if (![repObj isKindOfClass:NSDictionary.class]) {
        return ZBRes(NO, @"小红书配置 JSON 结构不符合已验证格式", log, @{});
    }
    NSMutableDictionary *rep = [(NSDictionary *)repObj mutableCopy];

    NSMutableDictionary<NSString *, NSData *> *mmkv = nil;
    NSString *err = nil;
    if (!RGMMKVDecode(mmkvRaw, crcRaw, &mmkv, &err)) {
        [log appendFormat:@"MMKV 解析失败：%@\n", err ?: @"未知"];
        return ZBRes(NO, err ?: @"小红书 MMKV 配置无法解析", log, @{});
    }

    // 当前机型名称（hw.model → 9.59.1 identifierTransform 表）
    NSString *ident = XHSDeviceIdentifier();
    NSString *modelName = [modelNames[ident] isKindOfClass:NSString.class] ? modelNames[ident] : nil;
    // 应用里 isFoldable 用 [XYDevice.machineModelName hasPrefix:数组项] 匹配。
    // 映射表里没有的机型退回按家族前缀（iPhone/iPad/iPod）匹配，同样能命中。
    NSString *foldPrefix = modelName;
    if (!foldPrefix.length) {
        for (NSString *family in @[@"iPhone", @"iPad", @"iPod"]) {
            if ([ident hasPrefix:family]) { foldPrefix = family; break; }
        }
        if (!foldPrefix.length) foldPrefix = @"iPhone";
        [log appendFormat:@"当前机型 %@ 不在映射表中，改用前缀 %@ 参与折叠判定\n", ident, foldPrefix];
    }
    [log appendFormat:@"机型 %@ → %@（折叠前缀 %@）\n", ident, modelName ?: @"未映射", foldPrefix];

    // 1) 布尔开关（含缓存键）
    NSMutableDictionary *allBools = [booleans mutableCopy];
    allBools[cacheKey] = @YES;
    NSUInteger trueCount = 0;
    for (NSString *key in allBools) {
        NSNumber *num = [allBools[key] isKindOfClass:NSNumber.class] ? allBools[key] : @YES;
        BOOL on = num.boolValue;
        if (on) trueCount++;
        rep[key] = @(on);
        uint8_t b = on ? 1 : 0;
        mmkv[key] = [NSData dataWithBytes:&b length:1];
    }

    // 2) 机型数组：representation JSON 写原生字符串数组，MMKV 写 NSKeyedArchiver 归档。
    //    保留已有 JSON 数组里的合法前缀（与 RedGlass 行为一致），再追加能在 machineModelName 上命中的当前机型。
    NSMutableArray<NSString *> *models = [NSMutableArray array];
    id existingModels = rep[modelKey];
    if ([existingModels isKindOfClass:NSArray.class]) {
        for (id item in (NSArray *)existingModels) {
            if (![item isKindOfClass:NSString.class]) continue;
            NSString *s = (NSString *)item;
            if (s.length == 0 || s.length >= 0x41) continue;
            if (![models containsObject:s]) [models addObject:s];
        }
    }
    if (![models containsObject:foldPrefix]) {
        while (models.count >= 64) [models removeLastObject];
        [models addObject:foldPrefix];
    }
    if (models.count > 64) [models removeObjectsInRange:NSMakeRange(64, models.count - 64)];
    NSError *archErr = nil;
    NSData *arch = XHSArchiveObject(models, &archErr);
    if (!arch) {
        [log appendFormat:@"机型列表归档失败：%@\n", ZBErrText(archErr)];
        return ZBRes(NO, @"机型列表无法编码，未进行修改", log, @{});
    }
    rep[modelKey] = [models copy];
    mmkv[modelKey] = arch;
    [log appendFormat:@"机型数组（%@）：%@\n", modelKey, [models componentsJoinedByString:@", "]];

    // 3) 校验 JSON 可编码与 MMKV 往返
    NSData *newRep = [NSJSONSerialization dataWithJSONObject:rep options:0 error:&jsonErr];
    if (!newRep) {
        [log appendFormat:@"JSON 编码失败：%@\n", ZBErrText(jsonErr)];
        return ZBRes(NO, @"小红书配置 JSON 无法编码，未进行修改", log, @{});
    }
    NSData *newMmkv = nil, *newCrc = nil;
    if (!RGMMKVEncode(mmkv, mmkvRaw, crcRaw, &newMmkv, &newCrc, &err)) {
        [log appendFormat:@"MMKV 编码失败：%@\n", err ?: @"未知"];
        return ZBRes(NO, err ?: @"小红书 MMKV 写入前往返校验失败", log, @{});
    }

    // 4) 首次备份原始三份文件
    NSString *statePath = [ZBBackupDir(@"XHS") stringByAppendingPathComponent:@"state.plist"];
    if (!ZBFileExists(statePath)) {
        NSDictionary *state = @{
            @"container": container,
            @"created": ZBTimestamp(),
            @"mode": @(mode),
            @"representation": repRaw,
            @"mmkv": mmkvRaw,
            @"crc": crcRaw,
        };
        NSData *sd = [NSPropertyListSerialization dataWithPropertyList:state format:NSPropertyListBinaryFormat_v1_0 options:0 error:nil];
        if (!sd || ![sd writeToFile:statePath atomically:YES]) {
            return ZBRes(NO, @"无法保存小红书原始设置，已停止修改", log, @{});
        }
        [log appendString:@"已保存原始 JSON / MMKV / 校验文件备份\n"];
    } else {
        [log appendString:@"沿用首次保存的原始备份\n"];
    }

    // 5) 写入 + 回读校验（失败回滚）
    NSString *repBackup = [[repPath stringByAppendingString:@".zbbak"] copy];
    BOOL ok1 = ZBWritePreserve(repPath, newRep, nil);
    BOOL ok2 = ok1 && ZBWritePreserve(mmkvPath, newMmkv, nil);
    BOOL ok3 = ok2 && ZBWritePreserve(crcPath, newCrc, nil);
    BOOL verify = ok3
        && [ZBReadData(repPath, nil) isEqualToData:newRep]
        && [ZBReadData(mmkvPath, nil) isEqualToData:newMmkv]
        && [ZBReadData(crcPath, nil) isEqualToData:newCrc];
    if (!verify) {
        ZBWritePreserve(repPath, repRaw, nil);
        ZBWritePreserve(mmkvPath, mmkvRaw, nil);
        ZBWritePreserve(crcPath, crcRaw, nil);
        (void)repBackup;
        return ZBRes(NO, @"小红书写入失败，已回滚本次修改", log, @{});
    }
    [log appendFormat:@"已写入 %lu 个布尔键（其中 %lu 个开启），机型数组 %@\n",
        (unsigned long)allBools.count, (unsigned long)trueCount, models];
    NSString *msg = mode == 1 ? @"已写入小红书直板优化配置，请完全退出小红书后重新打开" : @"已写入小红书全局配置，请完全退出小红书后重新打开";
    return ZBRes(YES, msg, log, @{
        @"container": container,
        @"mode": @(mode),
        @"trueCount": @(trueCount),
        @"model": modelName ?: ident,
    });
}

+ (ZBResult *)restoreLog:(NSMutableString *)log {
    [log appendString:@"正在恢复小红书原始配置…\n"];
    ZBBackend *be = [ZBBackend shared];
    NSString *container = [be containerForBundle:kXHSBundle log:log];
    if (!container) return ZBRes(NO, @"未找到小红书，请先安装并打开一次，再刷新。", log, @{});
    [be grantAccess:[container stringByAppendingPathComponent:@"Documents/XYStorageCoreRoot/Infra/storage.infra.configCenter/Files"]];
    [be grantAccess:[container stringByAppendingPathComponent:@"Documents/XYStorageCoreRoot/Infra/storage.infra.configCenter/KVPairs/specialCharacter"]];
    NSString *statePath = [ZBBackupDir(@"XHS") stringByAppendingPathComponent:@"state.plist"];
    NSDictionary *state = [NSDictionary dictionaryWithContentsOfFile:statePath];
    if (![state isKindOfClass:NSDictionary.class]) return ZBRes(NO, @"尚未保存小红书原始设置", log, @{});
    NSString *sc = state[@"container"];
    if (![sc isKindOfClass:NSString.class] || ![sc isEqualToString:container]) {
        return ZBRes(NO, @"原始备份属于另一次小红书安装，不能自动恢复", log, @{});
    }
    NSData *repRaw = state[@"representation"], *mmkvRaw = state[@"mmkv"], *crcRaw = state[@"crc"];
    if (![repRaw isKindOfClass:NSData.class] || ![mmkvRaw isKindOfClass:NSData.class] || ![crcRaw isKindOfClass:NSData.class]) {
        return ZBRes(NO, @"小红书原始备份格式无效", log, @{});
    }
    NSString *repPath = [container stringByAppendingPathComponent:kXHSRepRel];
    NSString *mmkvPath = [container stringByAppendingPathComponent:kXHSMMKVRel];
    NSString *crcPath = [mmkvPath stringByAppendingString:@".crc"];
    BOOL ok = ZBWritePreserve(repPath, repRaw, nil)
          && ZBWritePreserve(mmkvPath, mmkvRaw, nil)
          && ZBWritePreserve(crcPath, crcRaw, nil);
    BOOL verify = ok
        && [ZBReadData(repPath, nil) isEqualToData:repRaw]
        && [ZBReadData(mmkvPath, nil) isEqualToData:mmkvRaw]
        && [ZBReadData(crcPath, nil) isEqualToData:crcRaw];
    [log appendFormat:@"恢复三份文件：%@\n", verify ? @"成功" : @"失败"];
    if (!verify) return ZBRes(NO, @"小红书原始设置恢复失败", log, @{});
    return ZBRes(YES, @"已恢复小红书原始设置，请完全退出小红书后重新打开", log, @{@"container": container});
}

@end
