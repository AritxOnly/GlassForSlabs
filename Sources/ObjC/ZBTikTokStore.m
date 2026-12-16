//
//  ZBTikTokStore.m
//  直板也要玻璃 —— TikTok 液态玻璃（com.zhiliaoapp.musically，按 48.2.0 MusicallyCore 字符串与反汇编整理）
//
//  已确认（MusicallyCore 48.2.0）：
//    +[TTKTabBarLiquidGlassConfig liquidGlassABEnabled] 读取布尔设置 ttk_tabbar_liquid_glass_enabled
//    +[TTKTabBarLiquidGlassConfig isLiquidGlassTabBarAllowed] 走 +[TTIOS26LiquidGlassSwitch isFixEnabled]
//      → 系统 >= 26 且 Info.plist UIDesignRequiresCompatibility=false 时再读 ttk_tabbar_liquid_glass_enabled
//    +foldScreenLiquidGlassEnabled 读取 ttk_tabbar_fold_screen_liquid_glass_enabled
//    +nonFullScreenLiquidGlassEnabled 读取 ttk_tabbar_non_fullscreen_liquid_glass_enabled
//    TUXSwiftBase 组件：tux_liquid_glass_enabled / tux_liquid_glass_component_versions /
//                       tux_liquid_glass_device_model_block_list
//  其它在二进制中出现的玻璃开关键见下方列表。
//
//  存储形式（NSUserDefaults 字典 / plist / JSON）以运行时探测为准：
//  inspect 会扫描容器内偏好与设置类文件，把命中键的文件复制到本 App 的
//  Documents/TTProbe/ 供离线复核，并写入 zb_debug.log。
//  写入时对命中且可解析（plist / JSON）的文件做递归布尔键修改，首次备份原文件后写入并回读校验。
//

#import "ZBStores.h"
#import "ZBBackend.h"
#import <sys/stat.h>
#import <sqlite3.h>

static NSString *const kTTBundle = @"com.zhiliaoapp.musically";
static NSString *const kTTBackupName = @"TikTok";
static NSString *const kTTABDomain = @"com.aweme.AWEStorage.foundation";
static NSString *const kTTABKey = @"com.aweme.abtestManager.persistDataKey";
static NSString *const kTTRowKeyPersist = @"com.aweme.abtestManager.persistDataKey";
static NSString *const kTTRowKeySettings = @"aweme.snssdk.com.v1.settings";
static NSString *const kTTRowKeyLibraGroup = @"com.aweme.TTKLibraCommonManager.groupData";
static NSString *const kTTLibraChunkRel = @"Documents/infra-filestorage/ab_chunk/regular/com.aweme.TTKLibraCommonManager.groupData.chunk";
static NSString *const kTTLibraMetaRel = @"Documents/infra-filestorage/ab_chunk/regular/__metadata";
static NSString *const kTTLibraChunkKey = @"com.aweme.TTKLibraCommonManager.groupData.chunk";
#define TT_SQLITE_TRANSIENT ((sqlite3_destructor_type)-1)

static NSArray<NSString *> *TTTabBarKeys(void) {
    return @[
        @"ttk_tabbar_liquid_glass_enabled",
        @"ttk_tabbar_non_fullscreen_liquid_glass_enabled",
        @"ttk_tabbar_fold_screen_liquid_glass_enabled",
        @"ttk_tabbar_liquid_glass_deferred_page_switch_enabled",
        @"ttk_tabbar_liquid_glass_fix",
        @"ttk_tabbar_liquid_glass_plus_button_size_fix",
        @"ttk_tabbar_liquid_glass_launch_opt",
        @"uses_liquid_glass_tabbar",
        @"is_liquid_glass_tabbar",
    ];
}

static NSArray<NSString *> *TTFullExtraKeys(void) {
    return @[
        @"tux_liquid_glass_enabled",
        @"is_liquid_glass_tab_bar_allowed",
        @"enable_big_card_liquid_glass",
        @"feed_standard_button_enable_liquid_glass",
        @"feed_tag_liquid_glass_enabled",
        @"inbox_liquid_glass_loadmore_inset_fix",
        @"ec_mix_mall_liquid_glass_enabled",
        @"ec_pdp_store_v2_enable_liquid_glass",
        @"live_ec_prompt_card_liquid_glass",
        @"result_liquid_glass_enabled",
        @"social_iap_liquid_glass_enable",
        @"social_iap_liquid_glass_interactive_enable",
        @"story_fix_viewerlist_relation_button_liquid_glass",
        @"story_guide_card_like_liquid_glass",
        @"story_liquid_glass_image_bottom_blur",
        @"story_liquid_glass_video_bottom_placeholder",
        @"studio_music_detail_bottom_button_liquid_glass",
        @"studio_text_editor_adapt_liquid_glass",
        @"ug_feed_card_liquid_glass_enable",
        @"should_survey_use_liquid_glass",
        @"enable_liquid_glass_smaller_450",
    ];
}

static NSArray<NSString *> *TTMarkers(void) {
    return @[@"ttk_tabbar_liquid_glass", @"tux_liquid_glass", @"liquid_glass_tabbar",
             @"uses_liquid_glass_tabbar", @"is_liquid_glass_tab_bar_allowed", @"ttk_tabbar_"];
}

#pragma mark - 递归查找与修改

/// 递归收集字典中所有命中键（key 名包含 liquid_glass 的键及其路径）。
static void TTCollectGlassKeys(id obj, NSString *path, NSMutableArray<NSString *> *out, NSUInteger depth) {
    if (depth > 8 || out.count > 400) return;
    if ([obj isKindOfClass:NSDictionary.class]) {
        NSDictionary *d = (NSDictionary *)obj;
        for (id k in d) {
            if (![k isKindOfClass:NSString.class]) continue;
            NSString *ks = (NSString *)k;
            NSString *sub = path.length ? [NSString stringWithFormat:@"%@.%@", path, ks] : ks;
            if ([ks.lowercaseString containsString:@"liquid_glass"] || [ks.lowercaseString containsString:@"liquidglass"]) {
                id v = d[k];
                if ([v isKindOfClass:NSNumber.class] || [v isKindOfClass:NSString.class]) {
                    [out addObject:[NSString stringWithFormat:@"%@=%@", sub, v]];
                } else {
                    [out addObject:[NSString stringWithFormat:@"%@=<%@>", sub, NSStringFromClass([v class])]];
                }
                if (out.count > 400) return;
            }
            id v = d[k];
            if ([v isKindOfClass:NSDictionary.class] || [v isKindOfClass:NSArray.class]) {
                TTCollectGlassKeys(v, sub, out, depth + 1);
            }
        }
    } else if ([obj isKindOfClass:NSArray.class]) {
        NSArray *a = (NSArray *)obj;
        NSUInteger i = 0;
        for (id v in a) {
            if (i >= 50) break;
            if ([v isKindOfClass:NSDictionary.class] || [v isKindOfClass:NSArray.class]) {
                TTCollectGlassKeys(v, [NSString stringWithFormat:@"%@[%lu]", path, (unsigned long)i], out, depth + 1);
            }
            i++;
        }
    }
}

/// 递归改写布尔键：已有布尔值才改；allowInsert=YES（根字典）时缺失键补写为 YES/NO。
static void TTPatchDict(NSMutableDictionary *dict, NSDictionary<NSString *, NSNumber *> *desired,
                        BOOL allowInsert, NSMutableArray<NSString *> *changed, NSUInteger depth) {
    if (depth > 8) return;
    for (NSString *k in desired) {
        id cur = dict[k];
        NSNumber *want = desired[k];
        if (cur == nil) {
            if (allowInsert) {
                dict[k] = [NSNumber numberWithBool:want.boolValue];
                [changed addObject:[NSString stringWithFormat:@"+%@=%@", k, want.boolValue ? @"true" : @"false"]];
            }
        } else if (CFGetTypeID((__bridge CFTypeRef)cur) == CFBooleanGetTypeID()) {
            if ([(NSNumber *)cur boolValue] != want.boolValue) {
                dict[k] = [NSNumber numberWithBool:want.boolValue];
                [changed addObject:[NSString stringWithFormat:@"~%@=%@", k, want.boolValue ? @"true" : @"false"]];
            }
        }
    }
    for (id key in [dict allKeys]) {
        id v = dict[key];
        if ([v isKindOfClass:NSMutableDictionary.class]) {
            TTPatchDict((NSMutableDictionary *)v, desired, NO, changed, depth + 1);
        } else if ([v isKindOfClass:NSArray.class]) {
            for (id item in (NSArray *)v) {
                if ([item isKindOfClass:NSMutableDictionary.class]) {
                    TTPatchDict((NSMutableDictionary *)item, desired, NO, changed, depth + 1);
                }
            }
        }
    }
}

/// 向 NSUserDefaults 里的 HybridAB 实验值缓存（JSON bytes）补写/改写布尔键。
/// 原条目格式：{"type":0,"reversed":false,"val":true,"vid":"122489610","key":"..."}
static void TTPatchHybridAB(NSMutableDictionary *prefs, NSDictionary<NSString *, NSNumber *> *desired,
                            NSMutableArray<NSString *> *changed) {
    id hy = prefs[@"__hybrid.swift.abtest.storage.key__"];
    if (![hy isKindOfClass:NSData.class]) return;
    id js = [NSJSONSerialization JSONObjectWithData:(NSData *)hy options:NSJSONReadingMutableContainers error:nil];
    if (![js isKindOfClass:NSMutableDictionary.class]) return;
    NSMutableDictionary *store = (NSMutableDictionary *)js;
    NSUInteger ins = 0, upd = 0;
    for (NSString *k in desired) {
        BOOL want = desired[k].boolValue;
        id cur = store[k];
        if ([cur isKindOfClass:NSMutableDictionary.class]) {
            NSMutableDictionary *e = (NSMutableDictionary *)cur;
            id val = e[@"val"];
            BOOL isBool = val && CFGetTypeID((__bridge CFTypeRef)val) == CFBooleanGetTypeID();
            if (!isBool || [(NSNumber *)val boolValue] != want) {
                e[@"val"] = @(want);
                upd++;
            }
            if (!e[@"key"]) e[@"key"] = k;
            if (!e[@"type"]) e[@"type"] = @0;
            if (!e[@"reversed"]) e[@"reversed"] = @NO;
            if (!e[@"vid"]) e[@"vid"] = @"0";
        } else {
            store[k] = [@{@"type": @0, @"reversed": @NO, @"val": @(want), @"vid": @"0", @"key": k} mutableCopy];
            ins++;
        }
    }
    if (ins + upd == 0) return;
    NSData *nd = [NSJSONSerialization dataWithJSONObject:store options:0 error:nil];
    if (!nd) return;
    prefs[@"__hybrid.swift.abtest.storage.key__"] = nd;
    [changed addObject:[NSString stringWithFormat:@"hybridAB(+%lu ~%lu)", (unsigned long)ins, (unsigned long)upd]];
}

static BOOL TTDataContainsAny(NSData *data, NSArray<NSData *> *markers) {
    if (!data.length) return NO;
    for (NSData *m in markers) {
        if ([data rangeOfData:m options:0 range:NSMakeRange(0, data.length)].location != NSNotFound) return YES;
    }
    return NO;
}

static NSData *TTMarkerData(NSString *s) { return [s dataUsingEncoding:NSUTF8StringEncoding]; }

/// 按扩展名/魔数解析 plist 或 JSON，返回可变容器对象（失败返回 nil，类型通过 kindOut 给出）。
static id TTParseConfig(NSData *data, NSString *ext, NSString **kindOut) {
    if (!data.length) return nil;
    const uint8_t *b = data.bytes;
    BOOL looksPlist = (data.length >= 6 && memcmp(b, "bplist", 6) == 0);
    BOOL looksXML = (data.length >= 5 && memcmp(b, "<?xml", 5) == 0);
    if (looksPlist || looksXML || [ext isEqualToString:@"plist"]) {
        NSError *err = nil;
        id obj = [NSPropertyListSerialization propertyListWithData:data
                                                           options:NSPropertyListMutableContainersAndLeaves
                                                            format:NULL error:&err];
        if (obj && ([obj isKindOfClass:NSMutableDictionary.class] || [obj isKindOfClass:NSDictionary.class])) {
            if (kindOut) *kindOut = looksPlist ? @"bplist" : @"plist";
            if ([obj isKindOfClass:NSMutableDictionary.class]) return obj;
            // 顶层不可变字典：转可变容器（值仍可能不可变，改写时只动顶层）
            return [obj mutableCopy];
        }
        if (looksPlist || looksXML) return nil;
    }
    id js = [NSJSONSerialization JSONObjectWithData:data options:NSJSONReadingMutableContainers error:nil];
    if ([js isKindOfClass:NSMutableDictionary.class] || [js isKindOfClass:NSDictionary.class]) {
        if (kindOut) *kindOut = @"json";
        return [js isKindOfClass:NSMutableDictionary.class] ? js : [js mutableCopy];
    }
    return nil;
}

static BOOL TTFileIsRegular(NSString *path, unsigned long long *sizeOut) {
    struct stat st;
    if (lstat(path.fileSystemRepresentation, &st) != 0) return NO;
    if ((st.st_mode & S_IFMT) != S_IFREG) return NO;
    if (sizeOut) *sizeOut = (unsigned long long)st.st_size;
    return YES;
}

#pragma mark - Store

@implementation ZBTikTokStore

+ (NSString *)probeDir {
    NSString *docs = [NSHomeDirectory() stringByAppendingPathComponent:@"Documents"];
    NSString *dir = [docs stringByAppendingPathComponent:@"TTProbe"];
    [[NSFileManager defaultManager] createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
    return dir;
}

+ (void)grantSubpaths:(NSString *)container backend:(ZBBackend *)be {
    [be grantAccess:container];
    for (NSString *rel in @[@"Documents", @"Library", @"Library/Preferences", @"Library/Caches", @"Library/Application Support",
                            @"Library/AWEStorage", @"Library/AWEDataLayer", @"Library/PIAMMKV", @"Library/TTMStrategyPlatform", @"tmp"]) {
        [be grantAccess:[container stringByAppendingPathComponent:rel]];
    }
}

/// 生成写入目标键集合：mode 0 = 全开，mode 1 = 仅底栏。
+ (NSDictionary<NSString *, NSNumber *> *)desiredForMode:(NSInteger)mode {
    NSMutableDictionary<NSString *, NSNumber *> *d = [NSMutableDictionary dictionary];
    for (NSString *k in TTTabBarKeys()) d[k] = @YES;
    if (mode == 0) {
        for (NSString *k in TTFullExtraKeys()) d[k] = @YES;
        // 负面含义的键：仅当原本存在时改成 NO；不存在则不新建（补在写入逻辑中单独处理）。
    }
    return d;
}

/// 探测容器：返回匹配文件数组（每项：rel/path/size/parsed/object/keys/kind）。
+ (NSArray<NSDictionary *> *)probeWithContainer:(NSString *)container log:(NSMutableString *)log saveCopy:(BOOL)saveCopy {
    ZBBackend *be = [ZBBackend shared];
    [self grantSubpaths:container backend:be];
    NSFileManager *fm = [NSFileManager defaultManager];
    NSMutableArray<NSDictionary *> *results = [NSMutableArray array];
    NSMutableString *report = [NSMutableString string];
    [report appendFormat:@"TikTok probe %@\ncontainer=%@\n", ZBTimestamp(), container];

    NSArray *rootItems = [fm contentsOfDirectoryAtPath:container error:nil];
    [report appendFormat:@"root: %@\n", [[rootItems sortedArrayUsingSelector:@selector(compare:)] componentsJoinedByString:@", "]];
    NSArray *libItems = [fm contentsOfDirectoryAtPath:[container stringByAppendingPathComponent:@"Library"] error:nil];
    [report appendFormat:@"Library: %@\n", [[libItems sortedArrayUsingSelector:@selector(compare:)] componentsJoinedByString:@", "]];

    // 1) Library/Preferences：逐个解析，找玻璃键与设置字典键
    NSString *prefsDir = [container stringByAppendingPathComponent:@"Library/Preferences"];
    NSArray *prefFiles = [fm contentsOfDirectoryAtPath:prefsDir error:nil];
    [report appendFormat:@"Preferences files: %@\n", [[prefFiles sortedArrayUsingSelector:@selector(compare:)] componentsJoinedByString:@", "]];
    for (NSString *name in prefFiles) {
        if (![name hasSuffix:@".plist"]) continue;
        NSString *path = [prefsDir stringByAppendingPathComponent:name];
        unsigned long long sz = 0;
        if (!TTFileIsRegular(path, &sz) || sz > 8 * 1024 * 1024) continue;
        NSData *data = ZBReadData(path, nil);
        NSString *kind = nil;
        id obj = TTParseConfig(data, @"plist", &kind);
        if (!obj) { [report appendFormat:@"  %@: 解析失败 (%llu bytes)\n", name, sz]; continue; }
        NSMutableArray<NSString *> *glass = [NSMutableArray array];
        TTCollectGlassKeys(obj, @"", glass, 0);
        NSDictionary *dict = (NSDictionary *)obj;
        NSArray *topKeys = [[dict allKeys] sortedArrayUsingSelector:@selector(compare:)];
        [report appendFormat:@"  %@: kind=%@ keys=%lu size=%llu\n", name, kind ?: @"?", (unsigned long)topKeys.count, sz];
        if (topKeys.count <= 400) [report appendFormat:@"    top: %@\n", [topKeys componentsJoinedByString:@", "]];
        else [report appendFormat:@"    top(first400): %@ ...\n", [[topKeys subarrayWithRange:NSMakeRange(0, 400)] componentsJoinedByString:@", "]];
        // 额外：列出键名含 setting/cache/abtest 的条目及类型，便于确认设置缓存位置
        NSMutableArray<NSString *> *settingKeys = [NSMutableArray array];
        for (id k in dict) {
            if (![k isKindOfClass:NSString.class]) continue;
            NSString *kl = [(NSString *)k lowercaseString];
            if ([kl containsString:@"setting"] || [kl containsString:@"abtest"] || [kl containsString:@"cache.key"]) {
                id v = dict[k];
                [settingKeys addObject:[NSString stringWithFormat:@"%@<%@>", k, NSStringFromClass([v class])]];
            }
        }
        if (settingKeys.count) [report appendFormat:@"    settingLike(%lu): %@\n", (unsigned long)settingKeys.count, [[settingKeys subarrayWithRange:NSMakeRange(0, MIN((NSUInteger)60, settingKeys.count))] componentsJoinedByString:@", "]];
        if (saveCopy && [name isEqualToString:@"com.zhiliaoapp.musically.plist"]) {
            [data writeToFile:[[self probeDir] stringByAppendingPathComponent:@"prefs_main.plist"] atomically:YES];
            [report appendString:@"    copy prefs_main -> TTProbe/prefs_main.plist\n"];
        }
        if ([name isEqualToString:@"com.zhiliaoapp.musically.plist"]) {
            id hy = dict[@"__hybrid.swift.abtest.storage.key__"];
            if ([hy isKindOfClass:NSData.class]) {
                NSData *hd = (NSData *)hy;
                BOOL contains = TTDataContainsAny(hd, @[TTMarkerData(@"liquid_glass")]);
                [report appendFormat:@"    hybridAB.storage: %lu bytes, contains liquid_glass=%d\n", (unsigned long)hd.length, contains];
            }
        }
        if (glass.count) {
            [report appendFormat:@"    glassKeys(%lu): %@\n", (unsigned long)glass.count, [[glass subarrayWithRange:NSMakeRange(0, MIN((NSUInteger)40, glass.count))] componentsJoinedByString:@", "]];
            NSDictionary *item = @{@"path": path, @"rel": [@"Library/Preferences" stringByAppendingPathComponent:name],
                                   @"size": @(sz), @"kind": kind ?: @"plist", @"object": obj, @"keys": glass};
            [results addObject:item];
        }
    }

    // 1.5) 指定文件强制导出（供离线分析：Libra chunk、业务设置 MMKV 等）
    if (saveCopy) {
        NSArray *forced = @[
            @[@"Documents/infra-filestorage/ab_chunk/regular/com.aweme.TTKLibraCommonManager.groupData.chunk", @"F_groupData.chunk"],
            @[@"Documents/infra-filestorage/ab_chunk/regular/__metadata", @"F___metadata"],
            @[@"Documents/infra-filestorage/ab_chunk/regular/com.aweme.TTKLibraCommonManager.ExposureVids.chunk", @"F_ExposureVids.chunk"],
            @[@"Documents/infra-filestorage/ab_chunk/regular/com.aweme.libra.hashList.chunk", @"F_hashList.chunk"],
            @[@"Documents/infra-filestorage/ab_chunk/regular/com.aweme.TTKLibraCommonManager.libraRequestHashKeys.chunk", @"F_libraRequestHashKeys.chunk"],
            @[@"Documents/mmkv/TikTokBizSettings", @"F_TikTokBizSettings"],
            @[@"Documents/mmkv/TikTokBizSettings.crc", @"F_TikTokBizSettings.crc"],
            @[@"Library/AWEStorage/UnifyStorage.sqlite", @"F_UnifyStorage.sqlite"],
            @[@"Library/AWEStorage/UnifyStorage.sqlite-wal", @"F_UnifyStorage.sqlite-wal"],
            @[@"Library/AWEStorage/UnifyStorage.sqlite-shm", @"F_UnifyStorage.sqlite-shm"],
        ];
        for (NSArray *pair in forced) {
            NSString *src = [container stringByAppendingPathComponent:pair[0]];
            unsigned long long sz = 0;
            if (TTFileIsRegular(src, &sz) && sz > 0 && sz <= 32ULL * 1024 * 1024) {
                NSData *fd = ZBReadData(src, nil);
                if (fd.length) {
                    NSString *dst = [[self probeDir] stringByAppendingPathComponent:pair[1]];
                    BOOL ok = [fd writeToFile:dst atomically:YES];
                    [report appendFormat:@"FORCE-COPY %@ size=%llu -> %@ (%@)\n", pair[0], sz, pair[1], ok ? @"ok" : @"fail"];
                }
            }
        }
        NSUInteger extraCopies = 0;
        for (NSString *rel in @[@"Library/AWEStorage", @"Library/AWEDataLayer", @"Library/PIAMMKV"]) {
            NSString *d = [container stringByAppendingPathComponent:rel];
            NSArray *its = [fm contentsOfDirectoryAtPath:d error:nil];
            [report appendFormat:@"DIR %@ exists=%d items=%lu %@\n", rel, ZBFileExists(d) ? 1 : 0, (unsigned long)its.count,
             its.count ? [[[its sortedArrayUsingSelector:@selector(compare:)] subarrayWithRange:NSMakeRange(0, MIN((NSUInteger)20, its.count))] componentsJoinedByString:@", "] : @""];
            // 把该目录下 1~2 层的普通文件（≤12MB）复制出来
            NSMutableArray *stack = [NSMutableArray arrayWithObject:@[d, @0]];
            while (stack.count && extraCopies < 16) {
                NSArray *top = stack.lastObject; [stack removeLastObject];
                NSString *cur = top[0]; NSUInteger depth = [top[1] unsignedIntegerValue];
                NSArray *sub = [fm contentsOfDirectoryAtPath:cur error:nil];
                for (NSString *nm in sub) {
                    if (extraCopies >= 16) break;
                    if ([nm hasPrefix:@"."]) continue;
                    NSString *fp = [cur stringByAppendingPathComponent:nm];
                    unsigned long long fsz = 0;
                    BOOL isDir = NO; [fm fileExistsAtPath:fp isDirectory:&isDir];
                    if (isDir) { if (depth < 2) [stack addObject:@[fp, @(depth + 1)]]; continue; }
                    if (!TTFileIsRegular(fp, &fsz) || fsz < 1 || fsz > 12ULL * 1024 * 1024) continue;
                    NSData *fd = ZBReadData(fp, nil);
                    if (!fd.length) continue;
                    NSString *relp = [fp substringFromIndex:container.length + 1];
                    NSString *clean = [[relp stringByReplacingOccurrencesOfString:@"/" withString:@"_"] stringByReplacingOccurrencesOfString:@" " withString:@"_"];
                    NSString *copyName = [NSString stringWithFormat:@"F2_%02lu_%@", (unsigned long)extraCopies++, clean];
                    BOOL ok = [fd writeToFile:[[self probeDir] stringByAppendingPathComponent:copyName] atomically:YES];
                    [report appendFormat:@"EXTRA-COPY %@ size=%llu -> %@ (%@)\n", relp, fsz, copyName, ok ? @"ok" : @"fail"];
                }
            }
        }
    }

    // 2) 遍历设置类文件
    NSMutableArray<NSData *> *markers = [NSMutableArray array];
    for (NSString *mk in TTMarkers()) [markers addObject:TTMarkerData(mk)];
    NSSet *candExt = [NSSet setWithArray:@[@"plist", @"json", @"txt", @"dat", @"config", @"cfg", @"conf", @"kv", @"mmkv", @"xml", @"ini", @"storage", @"bin", @"cache", @"db", @"sqlite"]];
    NSSet *mediaExt = [NSSet setWithArray:@[@"jpg", @"jpeg", @"png", @"gif", @"webp", @"heic", @"mp4", @"mov", @"m4v", @"mp3", @"m4a", @"aac", @"caf", @"wav", @"ttf", @"otf", @"ttc", @"car", @"nib", @"metallib", @"zip", @"gz", @"7z", @"apk", @"ipa", @"pdf"]];
    NSSet *skipDirs = [NSSet setWithArray:@[@"Gecko", @"WebKit", @"Snapshots", @"HTTPStorages", @"Cookies", @"SplashBoard",
                                            @"Saved Application State", @"Heimdallr", @"IESWebViewMonitorX", @"alog", @"Jato", @"TTEGKHome", @"Minis", @"TouchPoint", @"Pitaya"]];
    NSArray *roots = @[@"Documents", @"Library/Preferences", @"Library/Caches", @"Library/Application Support", @"Library/AWEStorage", @"Library/AWEDataLayer", @"Library/AWEResource", @"Library/PIAMMKV", @"Library/TTMStrategyPlatform", @"Library/ttnet_storage", @"Library/TTKImitatorDB", @"Library/passportStorage", @"Library/TTKDirectoryForBDUGSync"];
    __block NSUInteger visited = 0, candidates = 0, scanned = 0;
    __block unsigned long long scannedBytes = 0;
    __block NSUInteger savedCopies = 0;
    NSMutableSet<NSString *> *seenPaths = [NSMutableSet set];
    NSMutableString *tree = [NSMutableString string];

    for (NSString *rootRel in roots) {
        NSString *root = [container stringByAppendingPathComponent:rootRel];
        if (!ZBFileExists(root)) continue;
        // 手动深度优先遍历（NSDirectoryEnumerator 在大目录上较慢且受权限限制）
        NSMutableArray<NSArray *> *stack = [NSMutableArray arrayWithObject:@[root, @0]];
        while (stack.count && visited < 12000 && scannedBytes < 400ULL * 1024 * 1024) {
            NSArray *top = stack.lastObject; [stack removeLastObject];
            NSString *dir = top[0]; NSUInteger depth = [top[1] unsignedIntegerValue];
            NSArray *items = [fm contentsOfDirectoryAtPath:dir error:nil];
            if (!items) {
                if (tree.length < 150000) [tree appendFormat:@"%@/ <列表失败>\n", [dir substringFromIndex:container.length + 1]];
                continue;
            }
            for (NSString *name in items) {
                if (visited++ > 12000) break;
                if ([name hasPrefix:@"."]) continue;
                NSString *p = [dir stringByAppendingPathComponent:name];
                unsigned long long sz = 0;
                BOOL reg = TTFileIsRegular(p, &sz);
                NSString *rel = [p substringFromIndex:container.length + 1];
                if (tree.length < 150000) [tree appendFormat:@"%@%@%@%llu\n", rel, reg ? @"\t" : @"/\t", reg ? @"" : @"dir\t", reg ? sz : 0ULL];
                if (!reg) {
                    // 目录：控制深度与明显无关目录
                    if (depth < 6 && ![skipDirs containsObject:name]) {
                        [stack addObject:@[p, @(depth + 1)]];
                    }
                    continue;
                }
                if (sz < 8 || sz > 20 * 1024 * 1024) continue;
                NSString *lower = name.lowercaseString;
                NSString *ext = [lower pathExtension];
                if ([mediaExt containsObject:ext]) continue;
                BOOL nameHit = [lower containsString:@"setting"] || [lower containsString:@"config"] ||
                               [lower containsString:@"abtest"] || [lower containsString:@"feature"] ||
                               [lower containsString:@"experiment"] || [lower containsString:@"preference"] ||
                               [lower containsString:@"liquid"] || [lower containsString:@"mmkv"] || [lower containsString:@"storage"];
                if (sz > 3 * 1024 * 1024 && ![candExt containsObject:ext] && !nameHit) continue;
                if (candidates >= 2500) continue;
                candidates++;
                NSData *data = ZBReadData(p, nil);
                if (!data.length) continue;
                scanned++; scannedBytes += data.length;
                BOOL hit = NO;
                for (NSData *mk in markers) {
                    if ([data rangeOfData:mk options:0 range:NSMakeRange(0, data.length)].location != NSNotFound) { hit = YES; break; }
                }
                if (!hit) continue;
                if ([seenPaths containsObject:rel]) continue;
                [seenPaths addObject:rel];
                NSString *kind = nil;
                id obj = TTParseConfig(data, ext, &kind);
                NSMutableArray<NSString *> *glass = [NSMutableArray array];
                if (obj) TTCollectGlassKeys(obj, @"", glass, 0);
                [report appendFormat:@"MATCH %@ size=%llu kind=%@ parsed=%@ glassKeys=%lu\n", rel, sz, kind ?: @"?", obj ? @"yes" : @"no", (unsigned long)glass.count];
                if (glass.count) [report appendFormat:@"    keys: %@\n", [[glass subarrayWithRange:NSMakeRange(0, MIN((NSUInteger)30, glass.count))] componentsJoinedByString:@", "]];
                NSString *copyName = nil;
                if (saveCopy && savedCopies < 20) {
                    copyName = [NSString stringWithFormat:@"%02lu_%@", (unsigned long)savedCopies++, [name stringByReplacingOccurrencesOfString:@"/" withString:@"_"]];
                    NSString *dst = [[self probeDir] stringByAppendingPathComponent:copyName];
                    [data writeToFile:dst atomically:YES];
                    [report appendFormat:@"    copy -> TTProbe/%@\n", copyName];
                }
                NSDictionary *item = @{@"path": p, @"rel": rel, @"size": @(sz), @"kind": kind ?: @"binary",
                                       @"object": obj ?: [NSNull null], @"keys": glass, @"copy": copyName ?: @""};
                [results addObject:item];
            }
        }
    }
    if (saveCopy) [tree writeToFile:[[self probeDir] stringByAppendingPathComponent:@"tree.txt"] atomically:YES encoding:NSUTF8StringEncoding error:nil];
    [report appendFormat:@"visited=%lu candidates=%lu scanned=%lu scannedBytes=%llu matches=%lu\n", (unsigned long)visited, (unsigned long)candidates, (unsigned long)scanned, scannedBytes, (unsigned long)results.count];
    [[report dataUsingEncoding:NSUTF8StringEncoding] writeToFile:[[self probeDir] stringByAppendingPathComponent:@"report.txt"] atomically:YES];
    ZBDebugLog(@"TikTok probe: visited=%lu candidates=%lu scanned=%lu bytes=%llu matches=%lu", (unsigned long)visited, (unsigned long)candidates, (unsigned long)scanned, scannedBytes, (unsigned long)results.count);
    [log appendString:report];
    return results;
}

+ (ZBResult *)inspectWithLog:(NSMutableString *)log {
    [log appendString:@"正在探测 TikTok 配置位置…\n"];
    ZBBackend *be = [ZBBackend shared];
    NSString *container = [be containerForBundle:kTTBundle log:log];
    if (!container) {
        return ZBRes(NO, @"未找到 TikTok（com.zhiliaoapp.musically），请先安装并打开一次。", log, @{});
    }
    [log appendFormat:@"容器：%@\n", container];
    NSArray<NSDictionary *> *items = [self probeWithContainer:container log:log saveCopy:YES];
    // 开启状态：已写入 AB blob 备份存在，或配置里出现 ttk_tabbar_liquid_glass_enabled=true/1
    BOOL enabled = [self hasABMarkers];
    NSMutableString *summary = [NSMutableString string];
    for (NSDictionary *it in items) {
        for (NSString *k in it[@"keys"]) {
            if ([k hasPrefix:@"ttk_tabbar_liquid_glass_enabled="]) {
                NSString *val = [[k componentsSeparatedByString:@"="] lastObject].lowercaseString;
                if (![val isEqualToString:@"0"] && ![val isEqualToString:@"false"]) enabled = YES;
            }
        }
        if (summary.length < 300) [summary appendFormat:@"%@(%@) ", it[@"rel"], it[@"kind"]];
    }
    NSString *msg = items.count
        ? [NSString stringWithFormat:@"已定位 %lu 个 TikTok 配置文件：%@", (unsigned long)items.count, summary]
        : @"已扫描 TikTok 容器，暂未发现液态玻璃配置键（详见日志）";
    return ZBRes(YES, msg, log, @{@"enabled": @(enabled), @"container": container, @"matches": @(items.count)});
}

+ (NSString *)manifestPath {
    return [ZBBackupDir(kTTBackupName) stringByAppendingPathComponent:@"manifest.plist"];
}

+ (NSString *)abBackupPath {
    return [ZBBackupDir(kTTBackupName) stringByAppendingPathComponent:@"ab_persistDataKey.orig"];
}

+ (BOOL)hasABMarkers {
    NSArray *names = @[@"ab_persistDataKey.orig", @"ab_settings.orig", @"libra_groupData_sqlite.orig",
                       @"libra_groupData.chunk.orig", @"libra_metadata.orig"];
    for (NSString *n in names) {
        if (ZBFileExists([ZBBackupDir(kTTBackupName) stringByAppendingPathComponent:n])) return YES;
    }
    return NO;
}

/// 把一段数据写入 TikTok 的 AWEStorage 统一存储（UnifyStorage.sqlite 的 UNIFYTABLE 行）。
/// 写入前备份原始行数据（以 backupName 命名），写入后回读校验，失败自动回滚。
+ (BOOL)writeBlob:(NSData *)blob rowKey:(NSString *)rowKey backupName:(NSString *)backupName
        container:(NSString *)container log:(NSMutableString *)log errorOut:(NSString **)errOut {
    if (!blob.length) { if (errOut) *errOut = @"待写入数据为空"; return NO; }
    ZBBackend *be = [ZBBackend shared];
    NSString *storageDir = [container stringByAppendingPathComponent:@"Library/AWEStorage"];
    NSString *dbPath = [storageDir stringByAppendingPathComponent:@"UnifyStorage.sqlite"];
    [be grantAccess:storageDir];
    [be grantAccess:dbPath];
    [be grantAccess:[dbPath stringByAppendingString:@"-wal"]];
    [be grantAccess:[dbPath stringByAppendingString:@"-shm"]];
    if (!ZBFileExists(dbPath)) { if (errOut) *errOut = @"未找到 UnifyStorage.sqlite"; return NO; }
    NSString *backupPath = [ZBBackupDir(kTTBackupName) stringByAppendingPathComponent:backupName];

    sqlite3 *db = NULL;
    int rc = sqlite3_open_v2(dbPath.fileSystemRepresentation, &db, SQLITE_OPEN_READWRITE, NULL);
    if (rc != SQLITE_OK || !db) {
        NSString *msg = [NSString stringWithFormat:@"打开 UnifyStorage.sqlite 失败 rc=%d %s", rc, db ? sqlite3_errmsg(db) : "null"];
        [log appendFormat:@"AB[%@]: %@\n", rowKey, msg];
        if (errOut) *errOut = msg;
        if (db) sqlite3_close(db);
        return NO;
    }
    sqlite3_busy_timeout(db, 3000);

    NSData *cur = nil;
    sqlite3_stmt *st = NULL;
    if (sqlite3_prepare_v2(db, "SELECT DATA FROM UNIFYTABLE WHERE DOMAIN=?1 AND KEY=?2", -1, &st, NULL) == SQLITE_OK) {
        sqlite3_bind_text(st, 1, kTTABDomain.UTF8String, -1, TT_SQLITE_TRANSIENT);
        sqlite3_bind_text(st, 2, rowKey.UTF8String, -1, TT_SQLITE_TRANSIENT);
        if (sqlite3_step(st) == SQLITE_ROW) {
            const void *b = sqlite3_column_blob(st, 0);
            int n = sqlite3_column_bytes(st, 0);
            if (b && n > 0) cur = [NSData dataWithBytes:b length:(NSUInteger)n];
        }
        sqlite3_finalize(st);
    }
    if (!cur.length) {
        NSString *msg = [NSString stringWithFormat:@"UnifyStorage 中未找到行 %@", rowKey];
        [log appendFormat:@"AB[%@]: %@ (%s)\n", rowKey, msg, sqlite3_errmsg(db)];
        if (errOut) *errOut = msg;
        sqlite3_close(db);
        return NO;
    }
    [log appendFormat:@"AB[%@]: 当前数据 %lu 字节，待写入 %lu 字节\n", rowKey,
     (unsigned long)cur.length, (unsigned long)blob.length];
    if (!ZBFileExists(backupPath)) {
        [cur writeToFile:backupPath atomically:YES];
        [log appendFormat:@"AB[%@]: 已备份原始行数据\n", rowKey];
    }

    BOOL wrote = NO;
    sqlite3_exec(db, "BEGIN IMMEDIATE", NULL, NULL, NULL);
    rc = sqlite3_prepare_v2(db, "UPDATE UNIFYTABLE SET DATA=?1 WHERE DOMAIN=?2 AND KEY=?3", -1, &st, NULL);
    if (rc == SQLITE_OK) {
        sqlite3_bind_blob(st, 1, blob.bytes, (int)blob.length, TT_SQLITE_TRANSIENT);
        sqlite3_bind_text(st, 2, kTTABDomain.UTF8String, -1, TT_SQLITE_TRANSIENT);
        sqlite3_bind_text(st, 3, rowKey.UTF8String, -1, TT_SQLITE_TRANSIENT);
        rc = sqlite3_step(st);
        sqlite3_finalize(st);
        if (rc == SQLITE_DONE && sqlite3_changes(db) > 0) {
            if (sqlite3_exec(db, "COMMIT", NULL, NULL, NULL) == SQLITE_OK) wrote = YES;
        } else {
            [log appendFormat:@"AB[%@]: UPDATE 失败 rc=%d (%s)\n", rowKey, rc, sqlite3_errmsg(db)];
        }
    } else {
        [log appendFormat:@"AB[%@]: 准备 UPDATE 失败 (%s)\n", rowKey, sqlite3_errmsg(db)];
    }
    if (!wrote) sqlite3_exec(db, "ROLLBACK", NULL, NULL, NULL);

    BOOL verified = NO;
    if (wrote) {
        NSData *back = nil;
        if (sqlite3_prepare_v2(db, "SELECT DATA FROM UNIFYTABLE WHERE DOMAIN=?1 AND KEY=?2", -1, &st, NULL) == SQLITE_OK) {
            sqlite3_bind_text(st, 1, kTTABDomain.UTF8String, -1, TT_SQLITE_TRANSIENT);
            sqlite3_bind_text(st, 2, rowKey.UTF8String, -1, TT_SQLITE_TRANSIENT);
            if (sqlite3_step(st) == SQLITE_ROW) {
                const void *b = sqlite3_column_blob(st, 0);
                int n = sqlite3_column_bytes(st, 0);
                if (b && n > 0) back = [NSData dataWithBytes:b length:(NSUInteger)n];
            }
            sqlite3_finalize(st);
        }
        verified = back && [back isEqualToData:blob];
        if (verified) {
            sqlite3_exec(db, "PRAGMA wal_checkpoint(PASSIVE)", NULL, NULL, NULL);
            [log appendFormat:@"AB[%@]: 写入并回读校验成功\n", rowKey];
        } else {
            [log appendFormat:@"AB[%@]: 回读校验失败，尝试回滚\n", rowKey];
            sqlite3_exec(db, "BEGIN IMMEDIATE", NULL, NULL, NULL);
            if (sqlite3_prepare_v2(db, "UPDATE UNIFYTABLE SET DATA=?1 WHERE DOMAIN=?2 AND KEY=?3", -1, &st, NULL) == SQLITE_OK) {
                sqlite3_bind_blob(st, 1, cur.bytes, (int)cur.length, TT_SQLITE_TRANSIENT);
                sqlite3_bind_text(st, 2, kTTABDomain.UTF8String, -1, TT_SQLITE_TRANSIENT);
                sqlite3_bind_text(st, 3, rowKey.UTF8String, -1, TT_SQLITE_TRANSIENT);
                sqlite3_step(st);
                sqlite3_finalize(st);
            }
            sqlite3_exec(db, "COMMIT", NULL, NULL, NULL);
        }
    }
    sqlite3_close(db);
    if (!verified && errOut) *errOut = wrote ? [NSString stringWithFormat:@"%@ 回读校验失败", rowKey] : [NSString stringWithFormat:@"%@ 写入失败", rowKey];
    return verified;
}

/// 写入内置的 ttzip+zstd AB blob 到两行：persistDataKey 与 aweme.snssdk.com.v1.settings。
+ (BOOL)writeABBlobForMode:(NSInteger)mode container:(NSString *)container log:(NSMutableString *)log errorOut:(NSString **)errOut {
    NSString *suffix = (mode == 1) ? @"tabbar" : @"full";
    NSArray *jobs = @[
        @[@"tiktok_ab", kTTRowKeyPersist, @"ab_persistDataKey.orig"],
        @[@"tiktok_settings", kTTRowKeySettings, @"ab_settings.orig"],
    ];
    BOOL allOk = YES;
    NSString *lastErr = nil;
    for (NSArray *job in jobs) {
        NSString *res = [NSString stringWithFormat:@"%@_%@", job[0], suffix];
        NSString *path = [[NSBundle mainBundle] pathForResource:res ofType:@"bin"];
        NSData *blob = path ? [NSData dataWithContentsOfFile:path] : nil;
        if (!blob.length) {
            [log appendFormat:@"AB: 缺少内置资源 %@.bin\n", res];
            allOk = NO; lastErr = @"缺少内置 AB 数据包";
            continue;
        }
        NSString *err = nil;
        if (![self writeBlob:blob rowKey:job[1] backupName:job[2] container:container log:log errorOut:&err]) {
            allOk = NO; lastErr = err ?: @"AB blob 写入失败";
        }
    }
    if (!allOk && errOut) *errOut = lastErr ?: @"AB blob 写入失败";
    return allOk;
}

#pragma mark - Libra AB 存储（groupData 块文件 + sqlite 行）

+ (NSData *)fvS1Encode:(NSData *)jsonData {
    NSMutableData *out = [NSMutableData dataWithCapacity:jsonData.length + 12];
    [out appendBytes:"FvS1" length:4];
    uint32_t ver = 1, len = (uint32_t)jsonData.length;
    [out appendBytes:&ver length:4];
    [out appendBytes:&len length:4];
    [out appendData:jsonData];
    return out;
}

+ (nullable NSData *)fvS1Payload:(NSData *)data {
    if (data.length < 12 || memcmp(data.bytes, "FvS1", 4) != 0) return nil;
    uint32_t len = 0;
    memcpy(&len, (const uint8_t *)data.bytes + 8, 4);
    if (12 + (uint64_t)len > data.length) return nil;
    return [data subdataWithRange:NSMakeRange(12, len)];
}

/// 运行期修补 Documents/infra-filestorage/ab_chunk/regular 下的 groupData 块（FvS1+JSON），并同步 __metadata 尺寸。
+ (BOOL)patchLibraChunkWithDesired:(NSDictionary<NSString *, NSNumber *> *)desired container:(NSString *)container
                               log:(NSMutableString *)log errorOut:(NSString **)errOut {
    ZBBackend *be = [ZBBackend shared];
    [be grantAccess:[container stringByAppendingPathComponent:@"Documents/infra-filestorage"]];
    [be grantAccess:[container stringByAppendingPathComponent:@"Documents/infra-filestorage/ab_chunk"]];
    [be grantAccess:[container stringByAppendingPathComponent:@"Documents/infra-filestorage/ab_chunk/regular"]];
    NSString *chunkPath = [container stringByAppendingPathComponent:kTTLibraChunkRel];
    NSString *metaPath = [container stringByAppendingPathComponent:kTTLibraMetaRel];
    if (!ZBFileExists(chunkPath)) { if (errOut) *errOut = @"未找到 Libra groupData 块文件"; return NO; }
    NSData *origChunk = ZBReadData(chunkPath, nil);
    NSData *payload = [self fvS1Payload:origChunk];
    if (!payload.length) { if (errOut) *errOut = @"groupData 块格式不支持"; return NO; }
    id js = [NSJSONSerialization JSONObjectWithData:payload options:NSJSONReadingMutableContainers error:nil];
    if (![js isKindOfClass:NSMutableDictionary.class]) { if (errOut) *errOut = @"groupData 块 JSON 解析失败"; return NO; }
    NSMutableDictionary *dict = (NSMutableDictionary *)js;
    NSMutableArray<NSString *> *changed = [NSMutableArray array];
    for (NSString *k in desired) {
        BOOL want = desired[k].boolValue;
        id cur = dict[k];
        if (cur == nil) {
            dict[k] = @(want);
            [changed addObject:[NSString stringWithFormat:@"+%@=%@", k, want ? @"true" : @"false"]];
        } else if ([cur isKindOfClass:NSNumber.class] && CFGetTypeID((__bridge CFTypeRef)cur) == CFBooleanGetTypeID()) {
            if ([(NSNumber *)cur boolValue] != want) {
                dict[k] = @(want);
                [changed addObject:[NSString stringWithFormat:@"~%@=%@", k, want ? @"true" : @"false"]];
            }
        }
    }
    if (!changed.count) { [log appendString:@"Libra chunk: 无需修改\n"]; return YES; }
    NSData *newJSON = [NSJSONSerialization dataWithJSONObject:dict options:0 error:nil];
    if (!newJSON.length) { if (errOut) *errOut = @"groupData JSON 编码失败"; return NO; }
    NSData *newChunk = [self fvS1Encode:newJSON];
    NSString *bk = [ZBBackupDir(kTTBackupName) stringByAppendingPathComponent:@"libra_groupData.chunk.orig"];
    if (!ZBFileExists(bk)) {
        if (![origChunk writeToFile:bk atomically:YES]) { if (errOut) *errOut = @"groupData 块备份失败"; return NO; }
    }
    if (ZBFileExists(metaPath)) {
        NSString *mbk = [ZBBackupDir(kTTBackupName) stringByAppendingPathComponent:@"libra_metadata.orig"];
        if (!ZBFileExists(mbk)) {
            NSData *md = ZBReadData(metaPath, nil);
            if (md.length) [md writeToFile:mbk atomically:YES];
        }
    }
    if (!ZBWritePreserve(chunkPath, newChunk, nil)) { if (errOut) *errOut = @"groupData 块写入失败"; return NO; }
    NSData *chk = ZBReadData(chunkPath, nil);
    if (![chk isEqualToData:newChunk]) {
        ZBWritePreserve(chunkPath, origChunk, nil);
        if (errOut) *errOut = @"groupData 块回读校验失败";
        return NO;
    }
    if (ZBFileExists(metaPath)) {
        NSData *origMeta = ZBReadData(metaPath, nil);
        NSData *mp = [self fvS1Payload:origMeta];
        id mj = mp.length ? [NSJSONSerialization JSONObjectWithData:mp options:NSJSONReadingMutableContainers error:nil] : nil;
        if ([mj isKindOfClass:NSMutableDictionary.class]) {
            NSMutableDictionary *md = (NSMutableDictionary *)mj;
            id sizes = md[@"sizes"];
            if (![sizes isKindOfClass:NSMutableDictionary.class]) {
                sizes = [NSMutableDictionary dictionary];
                md[@"sizes"] = sizes;
            }
            ((NSMutableDictionary *)sizes)[kTTLibraChunkKey] = @(newChunk.length);
            NSData *mjData = [NSJSONSerialization dataWithJSONObject:md options:0 error:nil];
            if (mjData.length) {
                NSData *newMeta = [self fvS1Encode:mjData];
                if (ZBWritePreserve(metaPath, newMeta, nil)) {
                    [log appendFormat:@"Libra metadata: 已更新 sizes=%@\n", @(newChunk.length)];
                } else {
                    [log appendString:@"Libra metadata: 更新失败（继续）\n"];
                }
            }
        }
    }
    [log appendFormat:@"Libra chunk: 已写入 %lu 项（%@）\n", (unsigned long)changed.count,
     [[changed subarrayWithRange:NSMakeRange(0, MIN((NSUInteger)10, changed.count))] componentsJoinedByString:@", "]];
    return YES;
}

/// 修补 sqlite 行 com.aweme.TTKLibraCommonManager.groupData（未压缩 NSKeyedArchiver bplist）。
+ (BOOL)patchLibraRowWithDesired:(NSDictionary<NSString *, NSNumber *> *)desired container:(NSString *)container
                             log:(NSMutableString *)log errorOut:(NSString **)errOut {
    ZBBackend *be = [ZBBackend shared];
    NSString *storageDir = [container stringByAppendingPathComponent:@"Library/AWEStorage"];
    NSString *dbPath = [storageDir stringByAppendingPathComponent:@"UnifyStorage.sqlite"];
    [be grantAccess:storageDir];
    [be grantAccess:dbPath];
    [be grantAccess:[dbPath stringByAppendingString:@"-wal"]];
    [be grantAccess:[dbPath stringByAppendingString:@"-shm"]];
    if (!ZBFileExists(dbPath)) { if (errOut) *errOut = @"未找到 UnifyStorage.sqlite"; return NO; }

    NSData *cur = nil;
    sqlite3 *db = NULL;
    if (sqlite3_open_v2(dbPath.fileSystemRepresentation, &db, SQLITE_OPEN_READWRITE, NULL) != SQLITE_OK || !db) {
        if (db) sqlite3_close(db);
        if (errOut) *errOut = @"打开 UnifyStorage.sqlite 失败";
        return NO;
    }
    sqlite3_busy_timeout(db, 3000);
    sqlite3_stmt *st = NULL;
    if (sqlite3_prepare_v2(db, "SELECT DATA FROM UNIFYTABLE WHERE DOMAIN=?1 AND KEY=?2", -1, &st, NULL) == SQLITE_OK) {
        sqlite3_bind_text(st, 1, kTTABDomain.UTF8String, -1, TT_SQLITE_TRANSIENT);
        sqlite3_bind_text(st, 2, kTTRowKeyLibraGroup.UTF8String, -1, TT_SQLITE_TRANSIENT);
        if (sqlite3_step(st) == SQLITE_ROW) {
            const void *b = sqlite3_column_blob(st, 0);
            int n = sqlite3_column_bytes(st, 0);
            if (b && n > 0) cur = [NSData dataWithBytes:b length:(NSUInteger)n];
        }
        sqlite3_finalize(st);
    }
    sqlite3_close(db);
    if (!cur.length) { if (errOut) *errOut = @"未找到 Libra groupData 行"; return NO; }

    id arch = nil;
    @try { arch = [NSKeyedUnarchiver unarchiveObjectWithData:cur]; } @catch (NSException *ex) { arch = nil; }
    if (![arch isKindOfClass:NSDictionary.class]) {
        [log appendString:@"Libra row: 行数据无法解档，跳过\n"];
        if (errOut) *errOut = @"Libra 行数据无法解档";
        return NO;
    }
    NSMutableDictionary *dict = [(NSDictionary *)arch mutableCopy];
    NSMutableArray<NSString *> *changed = [NSMutableArray array];
    TTPatchDict(dict, desired, YES, changed, 0);
    if (!changed.count) { [log appendString:@"Libra row: 无需修改\n"]; return YES; }
    NSData *newData = nil;
    @try { newData = [NSKeyedArchiver archivedDataWithRootObject:dict]; } @catch (NSException *ex) { newData = nil; }
    if (!newData.length) { if (errOut) *errOut = @"Libra 行重新归档失败"; return NO; }
    if (![self writeBlob:newData rowKey:kTTRowKeyLibraGroup backupName:@"libra_groupData_sqlite.orig"
               container:container log:log errorOut:errOut]) return NO;
    [log appendFormat:@"Libra row: 已写入 %lu 项（%@）\n", (unsigned long)changed.count,
     [[changed subarrayWithRange:NSMakeRange(0, MIN((NSUInteger)10, changed.count))] componentsJoinedByString:@", "]];
    return YES;
}

+ (ZBResult *)applyMode:(NSInteger)mode log:(NSMutableString *)log {
    ZBBackend *be = [ZBBackend shared];
    NSString *container = [be containerForBundle:kTTBundle log:log];
    if (!container) return ZBRes(NO, @"未找到 TikTok（com.zhiliaoapp.musically），请先安装并打开一次。", log, @{});
    NSArray<NSDictionary *> *items = [self probeWithContainer:container log:log saveCopy:YES];
    NSMutableArray<NSDictionary *> *writable = [NSMutableArray array];
    for (NSDictionary *it in items) {
        id obj = it[@"object"];
        if ([obj isKindOfClass:NSMutableDictionary.class] || [obj isKindOfClass:NSDictionary.class]) [writable addObject:it];
    }
    // 强制纳入主偏好 plist（__hybrid.swift.abtest.storage.key__ 实验值缓存所在）
    NSString *prefsRel = @"Library/Preferences/com.zhiliaoapp.musically.plist";
    NSString *prefsPath = [container stringByAppendingPathComponent:prefsRel];
    BOOL hasPrefs = NO;
    for (NSDictionary *it in writable) if ([it[@"rel"] isEqualToString:prefsRel]) { hasPrefs = YES; break; }
    if (!hasPrefs) {
        NSData *pd = ZBReadData(prefsPath, nil);
        NSString *pk = nil;
        id pobj = TTParseConfig(pd, @"plist", &pk);
        if (pd.length && [pobj isKindOfClass:NSDictionary.class]) {
            [writable addObject:@{@"path": prefsPath, @"rel": prefsRel, @"size": @(pd.length),
                                  @"kind": pk ?: @"bplist", @"object": pobj, @"keys": @[]}];
        }
    }
    [log appendFormat:@"可写配置 %lu 个\n", (unsigned long)writable.count];
    if (!writable.count) {
        NSString *msg = items.count
            ? @"找到的配置文件暂不支持解析写入，已将样本复制到 Documents/TTProbe 供分析"
            : @"未找到 TikTok 液态玻璃配置存储位置，请先安装并启动 TikTok 后重试";
        return ZBRes(NO, msg, log, @{@"enabled": @NO});
    }
    NSDictionary<NSString *, NSNumber *> *desired = [self desiredForMode:mode];
    NSMutableArray *manifest = [NSMutableArray arrayWithContentsOfFile:[self manifestPath]] ?: [NSMutableArray array];
    NSUInteger changedFiles = 0, changedKeys = 0;
    for (NSDictionary *it in writable) {
        NSString *path = it[@"path"], *rel = it[@"rel"], *kind = it[@"kind"];
        NSData *origData = ZBReadData(path, nil);
        if (!origData) continue;
        NSMutableDictionary *dict = [(NSDictionary *)it[@"object"] mutableCopy];
        NSMutableArray<NSString *> *changed = [NSMutableArray array];
        TTPatchDict(dict, desired, YES, changed, 0);
        if ([rel isEqualToString:prefsRel]) TTPatchHybridAB(dict, desired, changed);
        if (!changed.count) { [log appendFormat:@"%@: 无需修改\n", rel]; continue; }
        NSData *newData = nil;
        if ([kind isEqualToString:@"json"]) {
            newData = [NSJSONSerialization dataWithJSONObject:dict options:0 error:nil];
        } else {
            newData = [NSPropertyListSerialization dataWithPropertyList:dict format:NSPropertyListBinaryFormat_v1_0 options:0 error:nil];
        }
        if (!newData) { [log appendFormat:@"%@: 编码失败，跳过\n", rel]; continue; }
        // 首次备份（按备份文件是否存在判断，避免容器 UUID 变化后重复应用覆盖原始备份）
        NSString *backupFile = [ZBBackupDir(kTTBackupName) stringByAppendingPathComponent:
                                [NSString stringWithFormat:@"%@.orig", ZBMD5Hex([rel dataUsingEncoding:NSUTF8StringEncoding])]];
        BOOL listed = NO;
        for (NSUInteger mi = 0; mi < manifest.count; mi++) {
            NSDictionary *m = manifest[mi];
            if (![m[@"rel"] isEqual:rel]) continue;
            listed = YES;
            if (![m[@"container"] isEqual:container] || ![m[@"path"] isEqual:path]) {
                NSMutableDictionary *nm = [m mutableCopy];
                nm[@"container"] = container;
                nm[@"path"] = path;
                manifest[mi] = nm;
                [manifest writeToFile:[self manifestPath] atomically:YES];
            }
        }
        if (!ZBFileExists(backupFile)) {
            if (![origData writeToFile:backupFile atomically:YES]) {
                [log appendFormat:@"%@: 备份失败，跳过写入\n", rel]; continue;
            }
        }
        if (!listed) {
            [manifest addObject:@{@"container": container, @"rel": rel, @"path": path, @"backup": backupFile, @"kind": kind ?: @"plist", @"created": ZBTimestamp()}];
            [manifest writeToFile:[self manifestPath] atomically:YES];
        }
        BOOL ok = ZBWritePreserve(path, newData, nil);
        BOOL verify = NO;
        if (ok) {
            NSData *back = ZBReadData(path, nil);
            NSString *k2 = nil;
            id obj2 = TTParseConfig(back, [path pathExtension], &k2);
            NSMutableArray<NSString *> *after = [NSMutableArray array];
            if (obj2) TTCollectGlassKeys(obj2, @"", after, 0);
            verify = (back.length == newData.length);
            [log appendFormat:@"%@: 写入 %lu 项 → %@；回读 %lu 项\n", rel, (unsigned long)changed.count,
             verify ? @"成功" : @"失败", (unsigned long)after.count];
        }
        if (!ok || !verify) {
            ZBWritePreserve(path, origData, nil);
            [log appendFormat:@"%@: 已回滚本次写入\n", rel];
            continue;
        }
        changedFiles++; changedKeys += changed.count;
        [log appendFormat:@"  改动：%@\n", [[changed subarrayWithRange:NSMakeRange(0, MIN((NSUInteger)18, changed.count))] componentsJoinedByString:@", "]];
    }
    // 写入 AB 数据存储：AWEStorage 两个行（persistDataKey / settings 均为 ttzip+zstd NSKeyedArchiver 块）
    NSString *abErr = nil;
    BOOL abOk = [self writeABBlobForMode:mode container:container log:log errorOut:&abErr];
    // 写入 Libra AB 存储：groupData 块文件（FvS1+JSON）与 sqlite 行（未压缩 NSKeyedArchiver）
    NSString *chunkErr = nil, *rowErr = nil;
    BOOL chunkOk = [self patchLibraChunkWithDesired:desired container:container log:log errorOut:&chunkErr];
    BOOL rowOk = [self patchLibraRowWithDesired:desired container:container log:log errorOut:&rowErr];
    if (!changedFiles && !abOk && !chunkOk && !rowOk) {
        NSArray *errs = @[abErr ?: @"", chunkErr ?: @"", rowErr ?: @""];
        NSString *detail = [[errs filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"length > 0"]] componentsJoinedByString:@"; "];
        detail = detail.length ? [NSString stringWithFormat:@"：%@", detail] : @"";
        return ZBRes(NO, [NSString stringWithFormat:@"TikTok 配置未发生改动（可能已是目标状态或结构不支持）%@", detail], log, @{@"enabled": @NO});
    }
    NSString *msg = mode == 1 ? @"已写入 TikTok 仅底栏液态玻璃配置（AB 存储 + 偏好），请完全退出 TikTok 后重新打开"
                              : @"已写入 TikTok 全开液态玻璃配置（AB 存储 + 偏好），请完全退出 TikTok 后重新打开";
    return ZBRes(YES, msg, log, @{@"enabled": @YES, @"changedFiles": @(changedFiles), @"changedKeys": @(changedKeys),
                         @"abBlob": @(abOk), @"libraChunk": @(chunkOk), @"libraRow": @(rowOk)});
}

+ (ZBResult *)restoreLog:(NSMutableString *)log {
    [log appendString:@"正在恢复 TikTok 原始配置…\n"];
    ZBBackend *be = [ZBBackend shared];
    NSString *container = [be containerForBundle:kTTBundle log:log];
    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *backupDir = ZBBackupDir(kTTBackupName);
    NSArray *manifest = [NSArray arrayWithContentsOfFile:[self manifestPath]];
    if (!manifest.count) manifest = @[];
    BOOL hasAny = (manifest.count > 0);
    NSUInteger failCount = 0, restoredCount = 0;

    // 1) AWEStorage 行与 Libra 行的原始数据
    NSArray *rowJobs = @[
        @[@"ab_persistDataKey.orig", kTTRowKeyPersist],
        @[@"ab_settings.orig", kTTRowKeySettings],
        @[@"libra_groupData_sqlite.orig", kTTRowKeyLibraGroup],
    ];
    for (NSArray *job in rowJobs) {
        NSString *key = job[1], *bkName = job[0];
        NSString *bk = [backupDir stringByAppendingPathComponent:bkName];
        if (!ZBFileExists(bk)) continue;
        hasAny = YES;
        NSData *orig = [NSData dataWithContentsOfFile:bk];
        if (!orig.length) { failCount++; [log appendFormat:@"%@: 备份为空\n", key]; continue; }
        if (!container) { failCount++; [log appendFormat:@"%@: 未找到 TikTok 容器\n", key]; continue; }
        NSString *err = nil;
        if ([self writeBlob:orig rowKey:key backupName:bkName container:container log:log errorOut:&err]) {
            [fm removeItemAtPath:bk error:nil];
            restoredCount++;
            [log appendFormat:@"AB[%@]: 已恢复原始行数据\n", key];
        } else {
            failCount++;
            [log appendFormat:@"AB[%@]: 恢复失败 %@\n", key, err ?: @"?"];
        }
    }

    // 2) Libra groupData 块与 __metadata
    NSArray *chunkJobs = @[
        @[kTTLibraChunkRel, @"libra_groupData.chunk.orig", @"Libra groupData 块"],
        @[kTTLibraMetaRel, @"libra_metadata.orig", @"Libra metadata"],
    ];
    for (NSArray *job in chunkJobs) {
        NSString *rel = job[0], *bkName = job[1], *label = job[2];
        NSString *bk = [backupDir stringByAppendingPathComponent:bkName];
        if (!ZBFileExists(bk)) continue;
        hasAny = YES;
        NSData *orig = [NSData dataWithContentsOfFile:bk];
        NSString *dst = container ? [container stringByAppendingPathComponent:rel] : nil;
        if (!orig.length || !dst) { failCount++; [log appendFormat:@"%@: 备份或容器缺失\n", label]; continue; }
        [be grantAccess:[dst stringByDeletingLastPathComponent]];
        BOOL ok = ZBWritePreserve(dst, orig, nil);
        BOOL verify = ok && [ZBReadData(dst, nil) isEqualToData:orig];
        if (verify) {
            [fm removeItemAtPath:bk error:nil];
            restoredCount++;
            [log appendFormat:@"%@: 已恢复\n", label];
        } else {
            failCount++;
            [log appendFormat:@"%@: 恢复失败\n", label];
        }
    }

    // 3) manifest 记录的文件（容器 UUID 可能变化：用当前 container + rel 重新拼接；备份按文件名在当前备份目录查找）
    for (NSDictionary *m in manifest) {
        hasAny = YES;
        NSString *rel = m[@"rel"];
        NSString *bkName = [m[@"backup"] lastPathComponent];
        NSString *bk = bkName.length ? [backupDir stringByAppendingPathComponent:bkName] : nil;
        NSData *orig = bk ? [NSData dataWithContentsOfFile:bk] : nil;
        if (!orig.length) { failCount++; [log appendFormat:@"%@: 备份缺失\n", rel]; continue; }
        NSString *dst = container ? [container stringByAppendingPathComponent:rel] : nil;
        if (!dst) { failCount++; [log appendFormat:@"%@: 未找到容器\n", rel]; continue; }
        [be grantAccess:[dst stringByDeletingLastPathComponent]];
        BOOL ok = ZBWritePreserve(dst, orig, nil);
        BOOL verify = ok && [ZBReadData(dst, nil) isEqualToData:orig];
        if (verify) {
            restoredCount++;
            [fm removeItemAtPath:bk error:nil];
            [log appendFormat:@"%@: 已恢复\n", rel];
        } else {
            failCount++;
            [log appendFormat:@"%@: 恢复失败\n", rel];
        }
    }

    if (!hasAny) return ZBRes(NO, @"尚未保存 TikTok 原始配置备份", log, @{});
    if (failCount) return ZBRes(NO, @"TikTok 原始配置恢复未完全成功", log, @{@"enabled": @YES});
    [fm removeItemAtPath:[self manifestPath] error:nil];
    return ZBRes(YES, @"已恢复 TikTok 原始配置，请完全退出 TikTok 后重新打开", log, @{@"enabled": @NO, @"restored": @(restoredCount)});
}

@end
