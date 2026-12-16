// SPDX-License-Identifier: GPL-3.0-only
//
//  WBABStore.h
//  微博 AB 实验配置（WBAB2 / Alchemy）读写引擎。
//  微博的液态玻璃开关不在本地 UserDefaults，而是服务端 AB 实验下发，
//  落盘在 Library/Preferences 的 WBAB2GlobalConfiguration.plist、
//  <uid>_WBAB2Configuration.plist 以及 com.sina.weibo.plist 的
//  com.mobileconfig.alchemy.session-user-<uid> 里。直接改这几个文件。
//
//  微博 16.12.1（WBAB2 SDK）：
//    - 主开关 p_current_liquidGlass_tab_enable 通过
//      -[WBABTest2Manager boolean:policy:2]（app 策略）读取，实际回退到
//      combinedDictionary = server(WBAB2ServerABDictionaryConfiguration)
//        <- push <- rescue <- manual(1612010_WBAB2DataManual，最高优先级)
//    - feature_use_liquidGlass_tab_disable 取反门控（默认 false 即允许玻璃）
//    - WBAB2ServerValidVersionConfiguration 里若键值 > "GC1" 会直接判无效，
//      开启时会把该键从版本字典里摘掉（快照可还原）。
//

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// 一条写操作的结果。
@interface WBWriteResult : NSObject
@property (nonatomic, assign) BOOL ok;
@property (nonatomic, copy) NSString *message;
@property (nonatomic, copy) NSArray<NSString *> *changedPaths;
+ (instancetype)ok:(NSString *)message paths:(NSArray<NSString *> *)paths;
+ (instancetype)fail:(NSString *)message;
@end

/// 一份 AB 配置文件的概况。
@interface WBABFile : NSObject
@property (nonatomic, copy) NSString *path;
@property (nonatomic, copy) NSString *name;       // 文件名
@property (nonatomic, copy) NSString *uid;        // "Global" 或账号 uid
@property (nonatomic, strong) NSDictionary *dict;         // WBAB2ServerABDictionaryConfiguration
@property (nonatomic, strong) NSDictionary *pushDict;       // WBAB2PushPlistFileName
@property (nonatomic, strong) NSDictionary *rescueDict;     // 1612010_WBAB2DataRescue
@property (nonatomic, strong) NSDictionary *manualDict;     // 1612010_WBAB2DataManual（最高优先级）
@property (nonatomic, strong) NSDictionary *validVersionDict; // WBAB2ServerValidVersionConfiguration
@property (nonatomic, assign) BOOL liquidGlassOn;       // 主开关开 且 禁用开关未开（按生效配置计算）
@property (nonatomic, assign) BOOL glassDisableFlagOn;  // feature_use_liquidGlass_tab_disable
@property (nonatomic, assign) BOOL glassSearchOn;       // 旧版兼容键
@property (nonatomic, assign) BOOL glassHeightOn;       // 旧版兼容键
@end

@interface WBABStore : NSObject

/// 已发现的账号 uid（来自 <uid>_WBAB2Configuration.plist）。
+ (NSArray<NSString *> *)accountsInPreferences:(NSString *)prefsDir;

/// 全部 AB 配置文件（Global + 每个账号）。
+ (NSArray<WBABFile *> *)abFilesInPreferences:(NSString *)prefsDir;

/// 当前登录账号 uid（来自 com.sina.weibo.plist 的 WBLatestAccountUserID）；未登录返回 nil。
+ (NSString *_Nullable)latestAccountUIDInPreferences:(NSString *)prefsDir;

/// 微博 16.12.1 WBAB2 实际读取的配置文件：登录时 <uid>_WBAB2Configuration.plist，否则 Global。
+ (NSString *)activeConfigurationNameInPreferences:(NSString *)prefsDir;

/// 读某个键在当前生效配置文件里是否开启（包含账号优先、合并表优先级与版本字典失效判定）。
+ (BOOL)isKeyEffectivelyOn:(NSString *)key inPreferences:(NSString *)prefsDir;

/// 同 isKeyEffectivelyOn:（保留旧签名）。
+ (BOOL)isKeyOn:(NSString *)key inPreferences:(NSString *)prefsDir;
/// 逐文件读取键值（文件 → value 字符串），用于界面展示。
+ (NSDictionary<NSString *, NSString *> *)valuesForKey:(NSString *)key inPreferences:(NSString *)prefsDir;

/// 写键（布尔语义）：WBAB2 各文件写入 "true"/"false"，Alchemy 会话里已有的条目同步更新。
+ (WBWriteResult *)setKey:(NSString *)key on:(BOOL)on inPreferences:(NSString *)prefsDir;

/// 写键（指定字符串值）：16.12.1 的 feature_use_liquidGlass_tab_disable 需要写 "false" 才启用。
/// 核心键会同时写入 Global 的 server 字典与 manual 字典；旧版兼容键仅在原文件已存在时更新。
/// 第一次写入前会记录原始值（快照），用于精准还原。
+ (WBWriteResult *)setKey:(NSString *)key stringValue:(NSString *)value inPreferences:(NSString *)prefsDir;

/// 按快照还原某个键（原本没有的键会被删除）。
+ (WBWriteResult *)restoreKey:(NSString *)key inPreferences:(NSString *)prefsDir;
+ (BOOL)hasSnapshotForKey:(NSString *)key inPreferences:(NSString *)prefsDir;
/// 在任何写入之前，一次性为多个键保存原始快照（避免第二个键的快照拍到第一个键写入后的状态）。
+ (void)ensureSnapshotForKeys:(NSArray<NSString *> *)keys inPreferences:(NSString *)prefsDir;

/// 是否已锁缓存（AB 文件加了 UF_IMMUTABLE）。
+ (BOOL)isLocked:(NSString *)prefsDir;

/// 完整诊断文本。
+ (NSString *)diagnosticsInPreferences:(NSString *)prefsDir;

/// 备份 / 还原。
+ (NSString *_Nullable)backupPreferences:(NSString *)prefsDir error:(NSError **)error;
+ (NSArray<NSDictionary *> *)listBackups;
+ (BOOL)restoreBackupNamed:(NSString *)name toPreferences:(NSString *)prefsDir error:(NSError **)error;

/// 写入前要确认微博已退出（否则启动后会用内存里的实验表覆盖）。
+ (BOOL)weiboRunning;

@end

NS_ASSUME_NONNULL_END
