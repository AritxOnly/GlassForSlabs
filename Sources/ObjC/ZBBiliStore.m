//
//  ZBBiliStore.m
//  直板也要玻璃 —— B 站液态玻璃配置
//  逻辑移植自 Bilibili-GlassHelper（GPL-3.0-or-later）。
//  写入 Library/Preferences/dd_core_data.plist：
//    dd.adaptive_layout.enabled = "true"
//    adaptive_layout.ios_models 加入当前机型
//    prod_data.v / prod_version = 999999
//

#import "ZBStores.h"
#import "ZBBackend.h"
#import <sys/sysctl.h>
#import <sys/stat.h>

static NSString *const kBiliRelPlist = @"Library/Preferences/dd_core_data.plist";
static NSString *const kBiliBackupName = @"dd_core_data.glassbackup.plist";
static NSString *const kBiliEnabledKey = @"dd.adaptive_layout.enabled";
static NSString *const kBiliModelsKey = @"adaptive_layout.ios_models";
static NSString *const kBiliDefaultModel = @"iPhone19,4";
static const long long kBiliPinVersion = 999999;

static NSString *ZBDeviceMachine(void) {
    char buf[128] = {0}; size_t len = sizeof(buf);
    if (sysctlbyname("hw.machine", buf, &len, NULL, 0) != 0) return nil;
    return [NSString stringWithUTF8String:buf];
}

@implementation ZBBiliStore

+ (NSData *)patchPlist:(NSData *)src model:(NSString *)model log:(NSMutableString *)log {
    NSError *err = nil;
    id obj = [NSPropertyListSerialization propertyListWithData:src options:NSPropertyListMutableContainersAndLeaves format:NULL error:&err];
    if (![obj isKindOfClass:NSDictionary.class]) {
        [log appendFormat:@"解析 plist 失败：%@\n", err.localizedDescription ?: @"格式错误"]; return nil;
    }
    NSMutableDictionary *plist = [obj mutableCopy];
    NSString *prodString = plist[@"prod_data"];
    if (![prodString isKindOfClass:NSString.class]) { [log appendString:@"plist 中缺少 prod_data\n"]; return nil; }
    id jsonObj = [NSJSONSerialization JSONObjectWithData:[prodString dataUsingEncoding:NSUTF8StringEncoding] options:NSJSONReadingMutableContainers error:&err];
    if (![jsonObj isKindOfClass:NSDictionary.class]) { [log appendString:@"解析 prod_data JSON 失败\n"]; return nil; }
    NSMutableDictionary *json = [jsonObj mutableCopy];
    id listObj = json[@"list"];
    if (![listObj isKindOfClass:NSArray.class]) { [log appendString:@"prod_data 中缺少 list\n"]; return nil; }
    NSMutableArray *list = [listObj mutableCopy];
    NSInteger hitIndex = NSNotFound, modelsIndex = NSNotFound;
    for (NSInteger i = 0; i < (NSInteger)list.count; ++i) {
        id e = list[i];
        if (![e isKindOfClass:NSDictionary.class]) continue;
        if ([e[@"n"] isEqual:kBiliEnabledKey]) hitIndex = i;
        if ([e[@"n"] isEqual:kBiliModelsKey]) modelsIndex = i;
    }
    [log appendFormat:@"原配置版本：prod_version=%@, json.v=%@, 条目数=%lu\n", plist[@"prod_version"] ?: @"?", json[@"v"] ?: @"?", (unsigned long)list.count];
    if (hitIndex == NSNotFound) {
        [list addObject:@{@"n": kBiliEnabledKey, @"v": @"true", @"pv": @42469}];
        [log appendFormat:@"已新增 %@ = true\n", kBiliEnabledKey];
    } else {
        NSMutableDictionary *entry = [list[hitIndex] mutableCopy]; entry[@"v"] = @"true"; list[hitIndex] = entry;
        [log appendFormat:@"已设置 %@ = true\n", kBiliEnabledKey];
    }
    if (modelsIndex == NSNotFound) {
        [list addObject:@{@"n": kBiliModelsKey, @"v": [NSString stringWithFormat:@"[\"%@\",\"%@\"]", kBiliDefaultModel, model], @"pv": @42469}];
        [log appendFormat:@"未找到 %@，已新建并加入 %@\n", kBiliModelsKey, model];
        modelsIndex = (NSInteger)list.count - 1;
    }
    NSMutableDictionary *modelsEntry = [list[modelsIndex] mutableCopy];
    NSString *ms = modelsEntry[@"v"];
    id modelsObj = [ms isKindOfClass:NSString.class] ? [NSJSONSerialization JSONObjectWithData:[ms dataUsingEncoding:NSUTF8StringEncoding] options:NSJSONReadingMutableContainers error:&err] : nil;
    if (![modelsObj isKindOfClass:NSArray.class]) { [log appendFormat:@"解析 %@ 失败\n", kBiliModelsKey]; return nil; }
    NSMutableArray *models = [modelsObj mutableCopy];
    if (![models containsObject:model]) {
        [models addObject:model];
        NSData *outModels = [NSJSONSerialization dataWithJSONObject:models options:0 error:&err];
        if (!outModels) { [log appendString:@"序列化机型白名单失败\n"]; return nil; }
        modelsEntry[@"v"] = [[NSString alloc] initWithData:outModels encoding:NSUTF8StringEncoding];
        list[modelsIndex] = modelsEntry;
        [log appendFormat:@"已加入机型 %@（共 %lu 个）\n", model, (unsigned long)models.count];
    } else {
        [log appendFormat:@"机型 %@ 已在白名单中\n", model];
    }
    json[@"v"] = @(kBiliPinVersion);
    json[@"list"] = list;
    NSData *outJSON = [NSJSONSerialization dataWithJSONObject:json options:NSJSONWritingWithoutEscapingSlashes error:&err];
    if (!outJSON) { [log appendString:@"序列化 prod_data 失败\n"]; return nil; }
    plist[@"prod_data"] = [[NSString alloc] initWithData:outJSON encoding:NSUTF8StringEncoding];
    plist[@"prod_version"] = [NSString stringWithFormat:@"%lld", kBiliPinVersion];
    NSData *out = [NSPropertyListSerialization dataWithPropertyList:plist format:NSPropertyListBinaryFormat_v1_0 options:0 error:&err];
    if (!out) { [log appendString:@"生成 plist 失败\n"]; return nil; }
    return out;
}

+ (BOOL)verifyPlist:(NSData *)data model:(NSString *)model log:(NSMutableString *)log {
    id obj = [NSPropertyListSerialization propertyListWithData:data options:0 format:NULL error:nil];
    if (![obj isKindOfClass:NSDictionary.class]) return NO;
    NSDictionary *plist = obj;
    NSString *prod = plist[@"prod_data"];
    if (![prod isKindOfClass:NSString.class]) return NO;
    id jsonObj = [NSJSONSerialization JSONObjectWithData:[prod dataUsingEncoding:NSUTF8StringEncoding] options:0 error:nil];
    if (![jsonObj isKindOfClass:NSDictionary.class]) return NO;
    NSDictionary *json = jsonObj;
    NSArray *list = json[@"list"];
    if (![list isKindOfClass:NSArray.class]) return NO;
    BOOL enabled = NO, modelOk = NO;
    for (NSDictionary *e in list) {
        if (![e isKindOfClass:NSDictionary.class]) continue;
        if ([e[@"n"] isEqual:kBiliEnabledKey] && [e[@"v"] isEqual:@"true"]) enabled = YES;
        if ([e[@"n"] isEqual:kBiliModelsKey]) {
            id arr = [NSJSONSerialization JSONObjectWithData:[e[@"v"] dataUsingEncoding:NSUTF8StringEncoding] options:0 error:nil];
            if ([arr isKindOfClass:NSArray.class] && [arr containsObject:model]) modelOk = YES;
        }
    }
    BOOL versionOk = [json[@"v"] longLongValue] == kBiliPinVersion && [plist[@"prod_version"] isEqual:[NSString stringWithFormat:@"%lld", kBiliPinVersion]];
    [log appendFormat:@"回读校验：enabled=%s 机型=%s 版本号=%s\n", enabled ? "OK" : "FAIL", modelOk ? "OK" : "FAIL", versionOk ? "OK" : "FAIL"];
    return enabled && modelOk && versionOk;
}

+ (BOOL)dataHasEnabled:(NSData *)data enabled:(BOOL *)outEnabled model:(NSString *)model modelOk:(BOOL *)outModel {
    if (!data.length) return NO;
    id root = [NSPropertyListSerialization propertyListWithData:data options:0 format:NULL error:nil];
    if (![root isKindOfClass:NSDictionary.class]) return NO;
    NSString *prod = root[@"prod_data"];
    if (![prod isKindOfClass:NSString.class]) return NO;
    id jsonObj = [NSJSONSerialization JSONObjectWithData:[prod dataUsingEncoding:NSUTF8StringEncoding] options:0 error:nil];
    if (![jsonObj isKindOfClass:NSDictionary.class]) return NO;
    NSArray *list = jsonObj[@"list"];
    if (![list isKindOfClass:NSArray.class]) return NO;
    BOOL enabled = NO, modelOk = NO;
    for (id item in list) {
        if (![item isKindOfClass:NSDictionary.class]) continue;
        NSDictionary *e = item;
        NSString *name = [e[@"n"] isKindOfClass:NSString.class] ? e[@"n"] : nil;
        NSString *value = [e[@"v"] isKindOfClass:NSString.class] ? e[@"v"] : nil;
        if ([name isEqual:kBiliEnabledKey]) enabled = [value isEqual:@"true"];
        if ([name isEqual:kBiliModelsKey] && value && model.length) {
            id arr = [NSJSONSerialization JSONObjectWithData:[value dataUsingEncoding:NSUTF8StringEncoding] options:0 error:nil];
            if ([arr isKindOfClass:NSArray.class] && [arr containsObject:model]) modelOk = YES;
        }
    }
    if (outEnabled) *outEnabled = enabled;
    if (outModel) *outModel = modelOk;
    return YES;
}

/// 没有原始备份时，直接把 dd.adaptive_layout.enabled 写成 false（恢复旧版）。
+ (NSData *)disablePlist:(NSData *)src log:(NSMutableString *)log {
    NSError *err = nil;
    id obj = [NSPropertyListSerialization propertyListWithData:src options:NSPropertyListMutableContainersAndLeaves format:NULL error:&err];
    if (![obj isKindOfClass:NSDictionary.class]) { [log appendFormat:@"解析当前配置失败：%@\n", err.localizedDescription ?: @"格式错误"]; return nil; }
    NSMutableDictionary *plist = [obj mutableCopy];
    NSString *prodString = plist[@"prod_data"];
    if (![prodString isKindOfClass:NSString.class]) { [log appendString:@"当前配置缺少 prod_data\n"]; return nil; }
    id jsonObj = [NSJSONSerialization JSONObjectWithData:[prodString dataUsingEncoding:NSUTF8StringEncoding] options:NSJSONReadingMutableContainers error:&err];
    if (![jsonObj isKindOfClass:NSDictionary.class]) { [log appendString:@"解析当前 prod_data 失败\n"]; return nil; }
    NSMutableDictionary *json = [jsonObj mutableCopy];
    id listObj = json[@"list"];
    if (![listObj isKindOfClass:NSArray.class]) { [log appendString:@"当前 prod_data 缺少 list\n"]; return nil; }
    NSMutableArray *list = [listObj mutableCopy];
    BOOL found = NO;
    for (NSInteger i = 0; i < (NSInteger)list.count; ++i) {
        id e = list[i];
        if (![e isKindOfClass:NSDictionary.class]) continue;
        if (![e[@"n"] isEqual:kBiliEnabledKey]) continue;
        NSMutableDictionary *entry = [e mutableCopy];
        entry[@"v"] = @"false";
        list[i] = entry;
        found = YES;
        [log appendFormat:@"已设置 %@ = false\n", kBiliEnabledKey];
        break;
    }
    if (!found) {
        [list addObject:@{@"n": kBiliEnabledKey, @"v": @"false", @"pv": @42469}];
        [log appendFormat:@"原配置中没有 %@，已新增为 false\n", kBiliEnabledKey];
    }
    json[@"list"] = list;
    NSData *outJSON = [NSJSONSerialization dataWithJSONObject:json options:NSJSONWritingWithoutEscapingSlashes error:&err];
    if (!outJSON) { [log appendString:@"序列化关闭配置失败\n"]; return nil; }
    plist[@"prod_data"] = [[NSString alloc] initWithData:outJSON encoding:NSUTF8StringEncoding];
    NSData *out = [NSPropertyListSerialization dataWithPropertyList:plist format:NSPropertyListBinaryFormat_v1_0 options:0 error:&err];
    if (!out) { [log appendString:@"生成关闭 plist 失败\n"]; return nil; }
    return out;
}

+ (ZBResult *)inspectBundle:(NSString *)bundleID log:(NSMutableString *)log {
    NSString *model = ZBDeviceMachine();
    [log appendFormat:@"检查目标 App：%@\n设备机型：%@\n", bundleID, model ?: @"未知"];
    if (!model.length) return ZBRes(NO, @"无法读取设备机型", log, nil);
    NSString *container = [ZBBackend.shared containerForBundle:bundleID log:log];
    if (!container.length) return ZBRes(NO, @"未找到 B 站数据容器，请确认已安装对应版本并至少启动过一次", log, nil);
    [log appendFormat:@"容器：%@\n", container];
    NSString *prefsDir = [container stringByAppendingPathComponent:@"Library/Preferences"];
    NSString *plistPath = [prefsDir stringByAppendingPathComponent:@"dd_core_data.plist"];
    NSString *backupPath = [prefsDir stringByAppendingPathComponent:kBiliBackupName];
    int64_t tok = [ZBBackend.shared grantAccess:prefsDir];
    if (tok < 0) return ZBRes(NO, @"获取容器目录沙盒授权失败", log, nil);
    @try {
        NSData *data = ZBReadData(plistPath, nil);
        if (!data.length) return ZBRes(NO, @"未找到 dd_core_data.plist，请先打开 B 站一次并完全退出", log, nil);
        id root = [NSPropertyListSerialization propertyListWithData:data options:0 format:NULL error:nil];
        if (![root isKindOfClass:NSDictionary.class]) return ZBRes(NO, @"dd_core_data.plist 格式异常", log, nil);
        NSDictionary *plist = root;
        NSString *prod = plist[@"prod_data"];
        id jsonObj = [prod isKindOfClass:NSString.class]
            ? [NSJSONSerialization JSONObjectWithData:[prod dataUsingEncoding:NSUTF8StringEncoding] options:0 error:nil]
            : nil;
        if (![jsonObj isKindOfClass:NSDictionary.class]) return ZBRes(NO, @"prod_data 解析失败", log, nil);
        NSArray *list = jsonObj[@"list"];
        if (![list isKindOfClass:NSArray.class]) return ZBRes(NO, @"prod_data 缺少 list", log, nil);
        BOOL enabled = NO, modelOk = NO;
        for (id item in list) {
            if (![item isKindOfClass:NSDictionary.class]) continue;
            NSDictionary *e = item;
            NSString *name = [e[@"n"] isKindOfClass:NSString.class] ? e[@"n"] : nil;
            NSString *value = [e[@"v"] isKindOfClass:NSString.class] ? e[@"v"] : nil;
            if ([name isEqual:kBiliEnabledKey]) enabled = [value isEqual:@"true"];
            if ([name isEqual:kBiliModelsKey] && value) {
                id arr = [NSJSONSerialization JSONObjectWithData:[value dataUsingEncoding:NSUTF8StringEncoding] options:0 error:nil];
                if ([arr isKindOfClass:NSArray.class] && [arr containsObject:model]) modelOk = YES;
            }
        }
        BOOL hasBackup = ZBFileExists(backupPath);
        [log appendFormat:@"prod_version=%@ json.v=%@ 开关=%@ 机型=%@ 备份=%@\n",
                          plist[@"prod_version"] ?: @"?", jsonObj[@"v"] ?: @"?",
                          enabled ? @"true" : @"false", modelOk ? @"已加入" : @"未加入",
                          hasBackup ? @"有" : @"无"];
        BOOL state = enabled && modelOk;
        NSString *msg = state ? @"当前状态：已开启液态玻璃（B站配置已写入）" : @"当前状态：未开启液态玻璃";
        return ZBRes(YES, msg, log, @{@"enabled": @(state)});
    } @finally {
        [ZBBackend.shared releaseAccess:tok];
    }
}

+ (ZBResult *)performBundle:(NSString *)bundleID restore:(BOOL)restore log:(NSMutableString *)log {
    NSString *model = ZBDeviceMachine();
    [log appendFormat:@"目标 App：%@\n设备机型：%@\n", bundleID, model ?: @"未知"];
    if (!model.length) return ZBRes(NO, @"无法读取设备机型", log, nil);
    NSString *container = [ZBBackend.shared containerForBundle:bundleID log:log];
    if (!container.length) return ZBRes(NO, @"未能定位目标 App 数据容器，请确认已安装对应官方版本并至少启动过一次", log, nil);
    [log appendFormat:@"容器：%@\n", container];
    NSString *prefsDir = [container stringByAppendingPathComponent:@"Library/Preferences"];
    NSString *plistPath = [prefsDir stringByAppendingPathComponent:@"dd_core_data.plist"];
    NSString *backupPath = [prefsDir stringByAppendingPathComponent:kBiliBackupName];
    int64_t tok = [ZBBackend.shared grantAccess:prefsDir];
    if (tok < 0) return ZBRes(NO, @"获取容器目录沙盒授权失败", log, nil);
    ZBResult *res = nil;
    @try {
        if (restore) {
            ZBDebugLog(@"bili restore begin path=%@ backup=%@", plistPath, backupPath);
            if (ZBIsFrozen(plistPath)) {
                BOOL unfrozen = ZBSetFrozen(plistPath, NO);
                [log appendFormat:@"检测到配置被冻结，解冻：%@\n", unfrozen ? @"成功" : @"失败"];
            }
            NSData *backup = ZBReadData(backupPath, nil);
            if (backup.length) {
                if (!ZBWriteDataAtomic(plistPath, backup, nil)) {
                    ZBDebugLog(@"bili restore write backup FAILED path=%@", plistPath);
                    res = ZBRes(NO, @"还原写入失败", log, nil); return res;
                }
                NSData *chk = ZBReadData(plistPath, nil);
                BOOL same = [chk isEqualToData:backup];
                ZBDebugLog(@"bili restore backup same=%d bytes=%lu", same, (unsigned long)backup.length);
                [log appendFormat:@"已从备份还原 dd_core_data.plist（回读%@）。\n", same ? @"一致" : @"不一致"];
                res = same ? ZBRes(YES, @"已还原 B 站原始配置，请重新打开 B 站", log, nil)
                           : ZBRes(NO, @"还原后回读不一致", log, nil);
                return res;
            }
            // 没有备份（例如之前用玻璃助手开启、或旧版本未生成备份）：写入关闭值，保证能关掉。
            NSData *current = ZBReadData(plistPath, nil);
            if (!current.length) { res = ZBRes(NO, @"没有找到备份文件，且无法读取当前配置", log, nil); return res; }
            [log appendString:@"未找到原始备份，改为写入关闭值\n"];
            NSData *off = [self disablePlist:current log:log];
            if (!off.length) { res = ZBRes(NO, @"生成关闭配置失败", log, nil); return res; }
            if (!ZBWriteDataAtomic(plistPath, off, nil)) {
                ZBDebugLog(@"bili disable write FAILED path=%@", plistPath);
                res = ZBRes(NO, @"写入关闭配置失败", log, nil); return res;
            }
            NSData *chk = ZBReadData(plistPath, nil);
            BOOL enabledNow = YES, modelNow = NO;
            BOOL parsed = [self dataHasEnabled:chk enabled:&enabledNow model:model modelOk:&modelNow];
            BOOL ok = parsed && !enabledNow;
            ZBDebugLog(@"bili disable fallback parsed=%d enabled=%d ok=%d", parsed, enabledNow, ok);
            [log appendFormat:@"关闭回读：解析=%@ 开关=%@\n", parsed ? @"成功" : @"失败", enabledNow ? @"仍为 true" : @"false"];
            res = ok ? ZBRes(YES, @"已关闭 B 站液态玻璃，请重新打开 B 站", log, nil)
                     : ZBRes(NO, @"关闭后回读校验失败", log, nil);
            return res;
        }
        NSData *original = ZBReadData(plistPath, nil);
        if (!original.length) { res = ZBRes(NO, @"读取 dd_core_data.plist 失败", log, nil); return res; }
        [log appendFormat:@"读取原配置 %lu 字节\n", (unsigned long)original.length];
        NSData *existing = ZBReadData(backupPath, nil);
        if (!existing.length) {
            if (ZBWriteDataAtomic(backupPath, original, nil)) [log appendString:@"已备份原配置为 dd_core_data.glassbackup.plist\n"];
            else [log appendString:@"备份原配置失败（继续写入）\n"];
        } else [log appendString:@"已存在原配置备份\n"];
        NSData *patched = [self patchPlist:original model:model log:log];
        if (!patched.length) { res = ZBRes(NO, @"生成新配置失败，未修改", log, nil); return res; }
        if (!ZBWriteDataAtomic(plistPath, patched, nil)) { res = ZBRes(NO, @"写入配置失败", log, nil); return res; }
        [log appendFormat:@"已写入新配置 %lu 字节\n", (unsigned long)patched.length];
        NSData *readback = ZBReadData(plistPath, nil);
        BOOL ok = [self verifyPlist:readback model:model log:log];
        if (!ok) { ZBWriteDataAtomic(plistPath, original, nil); res = ZBRes(NO, @"回读校验失败，已恢复原配置", log, nil); return res; }
        res = ZBRes(YES, @"✅ 配置写入成功，请重新打开 B 站查看底栏", log, nil);
        return res;
    } @finally {
        [ZBBackend.shared releaseAccess:tok];
    }
}

@end
