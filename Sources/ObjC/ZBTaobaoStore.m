//
//  ZBTaobaoStore.m
//  直板也要玻璃 —— 淘宝液态玻璃（com.taobao.taobao4iphone）
//
//  淘宝把界面开关放在 Documents/orange_storage 下的灰度配置 JSON：
//    orange_config_<a>_<b>_TBUIKitConfig.json   （内容缓存）
//    orange_launch_configs_<a>_<b>.json          （启动缓存，同步更新）
//  JSON 形如 { "name": "TBUIKitConfig", "content": { ... } }。
//  受影响键（6 个，取值与玻璃助手 1.5.6 一致）：
//    DeprecatedSystemTabV2                     开启 "false"（关闭 "true"）
//    enableIPadCustomTabBar                    开启 "false"（关闭 "true"）
//    enableFoldableCustomTabBar                开启 "false"（关闭 "false"）
//    enableLiquidGlassOverlayTouchPriority     开启 "true"
//    enablePreserveSystemTabbarContainer       开启 "true"
//    enableSystemTabBarStackedLayout           开启 "true"
//  说明：淘宝普通直板 iPhone 读取 DeprecatedSystemTabV2（二进制默认 true）；
//        isDeprecated == DeprecatedSystemTab，useCustomTabbar == isDeprecated，
//        UIKit 分类 isLiquidGlassTabBar == (iOS 27+ ? !isDeprecated : false)。
//        因此只有 DeprecatedSystemTabV2 = "false" 才会走系统底栏与液态玻璃。
//  launch 缓存不是顶层 {name,content} 结构：它按配置文件名作为键，
//  值为 { "name": "TBUIKitConfig", "content": { ... } }；这里按玻璃助手的
//  方式定位该键对应的 JSON 对象并做文本替换。
//  写入前把原文件完整备份到 Documents/Backups/Taobao/manifest.plist。
//

#import "ZBStores.h"
#import "ZBBackend.h"

static NSString *const kTBBundle = @"com.taobao.taobao4iphone";
static NSString *const kTBPrefsRel = @"Library/Preferences/com.taobao.taobao4iphone.plist";
static NSString *const kTBStorageRel = @"Documents/orange_storage";

static NSArray<NSString *> *TBKeys(void) {
    return @[@"DeprecatedSystemTabV2",
             @"enableIPadCustomTabBar",
             @"enableFoldableCustomTabBar",
             @"enableLiquidGlassOverlayTouchPriority",
             @"enablePreserveSystemTabbarContainer",
             @"enableSystemTabBarStackedLayout"];
}

/// 开启时的写入值（与玻璃助手 1.5.6 开启分支一致）
static NSDictionary<NSString *, NSString *> *TBEnabledValues(void) {
    return @{@"DeprecatedSystemTabV2": @"false",
             @"enableIPadCustomTabBar": @"false",
             @"enableFoldableCustomTabBar": @"false",
             @"enableLiquidGlassOverlayTouchPriority": @"true",
             @"enablePreserveSystemTabbarContainer": @"true",
             @"enableSystemTabBarStackedLayout": @"true"};
}

/// 关闭时的写入值（与玻璃助手 1.5.6 关闭分支一致）
static NSDictionary<NSString *, NSString *> *TBDisabledValues(void) {
    return @{@"DeprecatedSystemTabV2": @"true",
             @"enableIPadCustomTabBar": @"true",
             @"enableFoldableCustomTabBar": @"false",
             @"enableLiquidGlassOverlayTouchPriority": @"true",
             @"enablePreserveSystemTabbarContainer": @"true",
             @"enableSystemTabBarStackedLayout": @"true"};
}

static NSString *TBBackupRoot(void) { return ZBBackupDir(@"Taobao"); }
static NSString *TBManifestPath(void) { return [TBBackupRoot() stringByAppendingPathComponent:@"manifest.plist"]; }

/// 列出 orange_storage 中匹配的文件，返回 [{name,path,a,b}...]
static NSMutableArray<NSDictionary *> *TBMatch(NSString *dir, NSString *pattern) {
    NSMutableArray *out = [NSMutableArray array];
    NSError *reErr = nil;
    NSRegularExpression *re = [NSRegularExpression regularExpressionWithPattern:pattern options:0 error:&reErr];
    if (!re) return out;
    NSArray<NSString *> *files = [[NSFileManager defaultManager] contentsOfDirectoryAtPath:dir error:nil];
    if (!files) return out;
    for (NSString *name in files) {
        NSTextCheckingResult *m = [re firstMatchInString:name options:0 range:NSMakeRange(0, name.length)];
        if (!m || m.numberOfRanges < 3) continue;
        NSString *a = [name substringWithRange:[m rangeAtIndex:1]];
        NSString *b = [name substringWithRange:[m rangeAtIndex:2]];
        [out addObject:@{@"name": name, @"path": [dir stringByAppendingPathComponent:name], @"a": a, @"b": b}];
    }
    return out;
}

/// 按配置值规则改写单个 {name:TBUIKitConfig, content:{...}} JSON；返回新数据或 nil 并写出错误文本。
static NSData *TBRewriteData(NSData *raw, BOOL enabled, NSString *rel, NSString **errOut) {
    NSError *err = nil;
    id obj = [NSJSONSerialization JSONObjectWithData:raw options:0 error:&err];
    if (![obj isKindOfClass:NSDictionary.class]) {
        if (errOut) *errOut = [NSString stringWithFormat:@"%@：淘宝界面配置无法解析（%@）", rel, ZBErrText(err)];
        return nil;
    }
    NSMutableDictionary *root = [(NSDictionary *)obj mutableCopy];
    id name = root[@"name"];
    if (![name isKindOfClass:NSString.class] || ![(NSString *)name isEqualToString:@"TBUIKitConfig"]) {
        if (errOut) *errOut = [NSString stringWithFormat:@"%@：淘宝界面配置名称不匹配，未进行修改", rel];
        return nil;
    }
    id contentObj = root[@"content"];
    if (![contentObj isKindOfClass:NSDictionary.class]) {
        if (errOut) *errOut = [NSString stringWithFormat:@"%@：淘宝界面配置缺少内容，未进行修改", rel];
        return nil;
    }
    NSMutableDictionary *content = [(NSDictionary *)contentObj mutableCopy];
    for (NSString *key in TBKeys()) {
        id v = content[key];
        if (v != nil && ![v isKindOfClass:NSString.class]) {
            if (errOut) *errOut = [NSString stringWithFormat:@"%@：淘宝灰度值不是字符串，未进行修改", rel];
            return nil;
        }
    }
    NSDictionary<NSString *, NSString *> *target = enabled ? TBEnabledValues() : TBDisabledValues();
    for (NSString *key in TBKeys()) {
        content[key] = target[key];
    }
    root[@"content"] = content;
    NSData *out = [NSJSONSerialization dataWithJSONObject:root options:9 error:&err];
    if (!out) {
        if (errOut) *errOut = [NSString stringWithFormat:@"%@：淘宝界面配置无法编码（%@）", rel, ZBErrText(err)];
        return nil;
    }
    return out;
}

/// 按玻璃助手 1.5.6 的逻辑改写 orange_launch_configs：定位 "配置文件名": {...} 的值对象并替换。
static NSData *TBRewriteLaunchData(NSData *raw, NSString *configName, BOOL enabled, NSString *rel, NSString **errOut) {
    if (![configName isKindOfClass:NSString.class] || configName.length == 0) {
        if (errOut) *errOut = [NSString stringWithFormat:@"%@：淘宝启动缓存缺少配置名，未进行修改", rel];
        return nil;
    }
    NSString *text = [[NSString alloc] initWithData:raw encoding:NSUTF8StringEncoding];
    if (!text) {
        if (errOut) *errOut = [NSString stringWithFormat:@"%@：淘宝启动缓存无法解析为文本", rel];
        return nil;
    }
    NSString *needle = [NSString stringWithFormat:@"\"%@\"", configName];
    NSUInteger count = 0;
    NSRange lastMatch = NSMakeRange(NSNotFound, 0);
    NSUInteger searchFrom = 0;
    while (searchFrom < text.length) {
        NSRange r = [text rangeOfString:needle options:0 range:NSMakeRange(searchFrom, text.length - searchFrom)];
        if (r.location == NSNotFound) break;
        count++;
        lastMatch = r;
        searchFrom = NSMaxRange(r);
    }
    if (count == 0) {
        if (errOut) *errOut = [NSString stringWithFormat:@"%@：淘宝启动缓存中未找到 %@，未进行修改", rel, configName];
        return nil;
    }
    if (count > 1) {
        if (errOut) *errOut = [NSString stringWithFormat:@"%@：淘宝启动缓存中找到多个 %@，无法确定要修改的对象", rel, configName];
        return nil;
    }

    NSCharacterSet *ws = [NSCharacterSet whitespaceAndNewlineCharacterSet];
    NSUInteger i = NSMaxRange(lastMatch);
    while (i < text.length && [ws characterIsMember:[text characterAtIndex:i]]) i++;
    if (i >= text.length || [text characterAtIndex:i] != ':') {
        if (errOut) *errOut = [NSString stringWithFormat:@"%@：淘宝启动缓存中 %@ 后缺少冒号，未进行修改", rel, configName];
        return nil;
    }
    i++;
    while (i < text.length && [ws characterIsMember:[text characterAtIndex:i]]) i++;
    if (i >= text.length || [text characterAtIndex:i] != '{') {
        if (errOut) *errOut = [NSString stringWithFormat:@"%@：淘宝启动缓存中 %@ 的值不是对象，未进行修改", rel, configName];
        return nil;
    }

    NSUInteger start = i;
    NSUInteger depth = 0;
    NSUInteger end = NSNotFound;
    BOOL inString = NO;
    BOOL escaped = NO;
    for (NSUInteger j = start; j < text.length; j++) {
        unichar c = [text characterAtIndex:j];
        if (inString) {
            if (escaped) {
                escaped = NO;
            } else if (c == '\\') {
                escaped = YES;
            } else if (c == '"') {
                inString = NO;
            }
            continue;
        }
        if (c == '"') {
            inString = YES;
        } else if (c == '{') {
            depth++;
        } else if (c == '}') {
            if (depth == 0) break;
            depth--;
            if (depth == 0) {
                end = j;
                break;
            }
        }
    }
    if (end == NSNotFound) {
        if (errOut) *errOut = [NSString stringWithFormat:@"%@：淘宝启动缓存中 %@ 的对象不完整，未进行修改", rel, configName];
        return nil;
    }

    NSRange objRange = NSMakeRange(start, end - start + 1);
    NSString *objText = [text substringWithRange:objRange];
    NSData *objData = [objText dataUsingEncoding:NSUTF8StringEncoding];
    NSString *innerErr = nil;
    NSData *newObjData = TBRewriteData(objData, enabled, rel, &innerErr);
    if (!newObjData) {
        if (errOut) *errOut = innerErr ?: [NSString stringWithFormat:@"%@：淘宝启动缓存中的配置无法改写", rel];
        return nil;
    }
    NSString *newObjText = [[NSString alloc] initWithData:newObjData encoding:NSUTF8StringEncoding];
    if (!newObjText) {
        if (errOut) *errOut = [NSString stringWithFormat:@"%@：淘宝启动缓存改写结果无法编码为文本", rel];
        return nil;
    }
    NSString *newText = [text stringByReplacingCharactersInRange:objRange withString:newObjText];
    return [newText dataUsingEncoding:NSUTF8StringEncoding];
}

static NSDictionary *TBReadPrefs(NSString *container) {
    NSString *p = [container stringByAppendingPathComponent:kTBPrefsRel];
    id d = [NSDictionary dictionaryWithContentsOfFile:p];
    if (![d isKindOfClass:NSDictionary.class]) return @{};
    NSMutableDictionary *out = [NSMutableDictionary dictionary];
    for (NSString *k in @[@"orange_local_env", @"orange_local_env_app_version", @"sd_version"]) {
        id v = d[k];
        if (v != nil) out[k] = v;
    }
    return out;
}

/// 针对当前安装扫描出的所有需要改写的文件
static NSArray<NSDictionary *> *TBPrepare(NSString *container, BOOL enabled,
                                          NSMutableArray<NSDictionary *> *backupItems,
                                          NSString **errOut, NSMutableString *log) {
    NSString *dir = [container stringByAppendingPathComponent:kTBStorageRel];
    NSMutableArray<NSDictionary *> *configs = TBMatch(dir, @"^orange_config_([0-9]+)_([0-9]+)_TBUIKitConfig\\.json$");
    NSMutableArray<NSDictionary *> *launches = TBMatch(dir, @"^orange_launch_configs_([0-9]+)_([0-9]+)\\.json$");
    if (configs.count == 0) {
        if (errOut) *errOut = @"未找到淘宝系统底栏配置，请先打开淘宝首页一次，再完全退出重试";
        return nil;
    }
    NSMutableDictionary<NSString *, NSDictionary *> *launchByAB = [NSMutableDictionary dictionary];
    for (NSDictionary *l in launches) launchByAB[[NSString stringWithFormat:@"%@_%@", l[@"a"], l[@"b"]]] = l;

    NSMutableArray<NSDictionary *> *out = [NSMutableArray array];
    void (^addTarget)(NSDictionary *, NSData *) = ^(NSDictionary *file, NSData *newData) {
        NSString *rel = [NSString stringWithFormat:@"%@/%@", kTBStorageRel, file[@"name"]];
        NSString *path = file[@"path"];
        NSData *raw = ZBReadData(path, nil);
        [backupItems addObject:@{@"rel": rel, @"path": path, @"raw": raw ?: [NSData data]}];
        [out addObject:@{@"rel": rel, @"path": path, @"newData": newData, @"raw": raw ?: [NSData data]}];
        [log appendFormat:@"准备改写 %@（%lu → %lu 字节）\n", rel, (unsigned long)raw.length, (unsigned long)newData.length];
    };

    for (NSDictionary *c in configs) {
        NSString *rel = [NSString stringWithFormat:@"%@/%@", kTBStorageRel, c[@"name"]];
        NSData *raw = ZBReadData(c[@"path"], nil);
        if (!raw) {
            if (errOut) *errOut = [NSString stringWithFormat:@"%@：淘宝界面配置无法读取", rel];
            return nil;
        }
        NSString *errText = nil;
        NSData *newData = TBRewriteData(raw, enabled, rel, &errText);
        if (!newData) {
            if (errOut) *errOut = errText;
            return nil;
        }
        addTarget(c, newData);

        NSDictionary *l = launchByAB[[NSString stringWithFormat:@"%@_%@", c[@"a"], c[@"b"]]];
        if (l) {
            NSString *lrel = [NSString stringWithFormat:@"%@/%@", kTBStorageRel, l[@"name"]];
            NSData *lraw = ZBReadData(l[@"path"], nil);
            if (!lraw) {
                if (errOut) *errOut = [NSString stringWithFormat:@"%@：淘宝启动缓存无法读取", lrel];
                return nil;
            }
            NSString *lerr = nil;
            NSData *lnew = TBRewriteLaunchData(lraw, c[@"name"], enabled, lrel, &lerr);
            if (!lnew) {
                if (errOut) *errOut = lerr;
                return nil;
            }
            addTarget(l, lnew);
        }
    }
    return out;
}

@implementation ZBTaobaoStore

+ (ZBResult *)inspectWithLog:(NSMutableString *)log {
    [log appendString:@"正在定位淘宝数据目录…\n"];
    ZBBackend *be = [ZBBackend shared];
    NSString *container = [be containerForBundle:kTBBundle log:log];
    if (!container) return ZBRes(NO, @"未找到淘宝，请先安装并打开首页一次，再刷新。", log, @{});
    [be grantAccess:[container stringByAppendingPathComponent:kTBStorageRel]];
    [be grantAccess:[container stringByAppendingPathComponent:@"Library/Preferences"]];
    NSDictionary *prefs = TBReadPrefs(container);
    NSString *dir = [container stringByAppendingPathComponent:kTBStorageRel];
    NSArray *configs = TBMatch(dir, @"^orange_config_([0-9]+)_([0-9]+)_TBUIKitConfig\\.json$");
    NSArray *launches = TBMatch(dir, @"^orange_launch_configs_([0-9]+)_([0-9]+)\\.json$");
    NSDictionary<NSString *, NSString *> *expected = TBEnabledValues();
    NSMutableArray *states = [NSMutableArray array];
    for (NSDictionary *c in configs) {
        NSData *raw = ZBReadData(c[@"path"], nil);
        id obj = raw ? [NSJSONSerialization JSONObjectWithData:raw options:0 error:nil] : nil;
        NSDictionary *content = [obj isKindOfClass:NSDictionary.class] ? obj[@"content"] : nil;
        BOOL enabled = NO;
        if ([content isKindOfClass:NSDictionary.class]) {
            enabled = YES;
            for (NSString *k in TBKeys()) {
                if (![content[k] isKindOfClass:NSString.class] || ![content[k] isEqualToString:expected[k]]) { enabled = NO; break; }
            }
        }
        [states addObject:@{@"name": c[@"name"], @"enabled": @(enabled)}];
        [log appendFormat:@"%@ → %@\n", c[@"name"], enabled ? @"已开启" : @"未开启"];
    }
    [log appendFormat:@"launch 缓存 %lu 个；偏好 %@\n", (unsigned long)launches.count, prefs];
    BOOL canRestore = ZBFileExists(TBManifestPath());
    [log appendFormat:@"原始备份：%@\n", canRestore ? @"存在" : @"无"];
    NSDictionary *info = @{
        @"container": container,
        @"files": states,
        @"canRestore": @(canRestore),
        @"prefs": prefs,
    };
    if (configs.count == 0) return ZBRes(NO, @"未找到淘宝界面配置，请先打开淘宝首页一次，再完全退出后刷新", log, info);
    return ZBRes(YES, canRestore ? @"已定位淘宝界面配置" : @"已定位淘宝界面配置", log, info);
}

+ (ZBResult *)setEnabled:(BOOL)enabled log:(NSMutableString *)log {
    [log appendFormat:@"%@…\n", enabled ? @"正在写入淘宝系统底栏配置" : @"正在关闭淘宝系统底栏配置"];
    ZBBackend *be = [ZBBackend shared];
    NSString *container = [be containerForBundle:kTBBundle log:log];
    if (!container) return ZBRes(NO, @"未找到淘宝，请先安装并打开首页一次，再刷新。", log, @{});
    [be grantAccess:[container stringByAppendingPathComponent:kTBStorageRel]];
    [be grantAccess:[container stringByAppendingPathComponent:@"Library/Preferences"]];
    NSMutableArray *backupItems = [NSMutableArray array];
    NSString *errText = nil;
    NSArray<NSDictionary *> *targets = TBPrepare(container, enabled, backupItems, &errText, log);
    if (!targets) return ZBRes(NO, errText ?: @"淘宝界面配置无法读取", log, @{});

    // 首次写入前保存完整原始备份；已有备份则保留最早的原件
    NSString *manifest = TBManifestPath();
    if (!ZBFileExists(manifest)) {
        NSMutableArray *list = [NSMutableArray array];
        for (NSDictionary *b in backupItems) {
            [list addObject:@{@"rel": b[@"rel"], @"raw": b[@"raw"]}];
        }
        NSDictionary *m = @{@"container": container, @"created": ZBTimestamp(), @"files": list};
        NSError *werr = nil;
        NSData *md = [NSPropertyListSerialization dataWithPropertyList:m format:NSPropertyListBinaryFormat_v1_0 options:0 error:&werr];
        if (!md || ![md writeToFile:manifest atomically:YES]) {
            return ZBRes(NO, @"淘宝操作备份失败，已停止修改", log, @{});
        }
        [log appendFormat:@"已保存原始界面配置备份（%lu 个文件）\n", (unsigned long)list.count];
    } else {
        [log appendString:@"沿用首次保存的原始备份\n"];
    }

    // 写入并回读校验
    NSMutableArray *done = [NSMutableArray array];
    for (NSDictionary *t in targets) {
        NSString *path = t[@"path"];
        NSData *orig = ZBReadData(path, nil);
        if (!ZBWritePreserve(path, t[@"newData"], nil) || ![ZBReadData(path, nil) isEqualToData:t[@"newData"]]) {
            for (NSDictionary *d in done) ZBWritePreserve(d[@"path"], d[@"raw"], nil);
            if (orig) ZBWritePreserve(path, orig, nil);
            return ZBRes(NO, @"淘宝界面配置写入失败，已回滚本次修改", log, @{});
        }
        [done addObject:@{@"path": path, @"raw": orig ?: [NSData data]}];
    }
    [log appendFormat:@"已写入 %lu 个界面配置文件\n", (unsigned long)done.count];
    return ZBRes(YES, enabled ? @"已写入淘宝系统底栏配置，请重新打开淘宝" : @"已关闭淘宝系统底栏配置，请重新打开淘宝",
                 log, @{@"container": container});
}

+ (ZBResult *)restoreLog:(NSMutableString *)log {
    [log appendString:@"正在恢复淘宝原始界面配置…\n"];
    ZBBackend *be = [ZBBackend shared];
    NSString *container = [be containerForBundle:kTBBundle log:log];
    if (!container) return ZBRes(NO, @"未找到淘宝，请先安装并打开首页一次，再刷新。", log, @{});
    [be grantAccess:[container stringByAppendingPathComponent:kTBStorageRel]];
    [be grantAccess:[container stringByAppendingPathComponent:@"Library/Preferences"]];
    NSString *manifest = TBManifestPath();
    NSDictionary *m = [NSDictionary dictionaryWithContentsOfFile:manifest];
    if (![m isKindOfClass:NSDictionary.class]) return ZBRes(NO, @"尚未保存淘宝原始界面配置", log, @{});
    NSString *mContainer = m[@"container"];
    if (![mContainer isKindOfClass:NSString.class] || ![mContainer isEqualToString:container]) {
        return ZBRes(NO, @"原始备份属于另一次淘宝安装，不能自动恢复", log, @{});
    }
    NSArray *files = [m[@"files"] isKindOfClass:NSArray.class] ? m[@"files"] : @[];
    if (files.count == 0) return ZBRes(NO, @"淘宝原始备份为空", log, @{});
    NSUInteger okCount = 0;
    for (NSDictionary *f in files) {
        NSString *rel = f[@"rel"];
        NSData *raw = f[@"raw"];
        if (![rel isKindOfClass:NSString.class] || ![raw isKindOfClass:NSData.class]) continue;
        NSString *path = [container stringByAppendingPathComponent:rel];
        if (ZBWritePreserve(path, raw, nil) && [ZBReadData(path, nil) isEqualToData:raw]) okCount++;
    }
    [log appendFormat:@"已还原 %lu/%lu 个文件\n", (unsigned long)okCount, (unsigned long)files.count];
    if (okCount != files.count) return ZBRes(NO, @"淘宝原始界面配置恢复不完整", log, @{});
    return ZBRes(YES, @"已恢复淘宝原始界面配置", log, @{@"container": container});
}

@end
