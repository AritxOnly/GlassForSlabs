//
//  ZBStores.h
//  直板也要玻璃 —— 各目标 App 的本地配置读写模块（Objective-C 数据层）
//
//  所有模块共用 ZBBackend（hotd0g / worse_query 混合路由）取得数据容器访问权。
//  微信与微博模块分别复用 WCDuoGlass 与 WBDuoGlass 的上游实现（GPL-3.0）。
//

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface ZBResult : NSObject
@property (nonatomic) BOOL ok;
@property (nonatomic, copy) NSString *message;
@property (nonatomic, copy) NSString *log;
@property (nonatomic, copy) NSDictionary *info;
@end

ZBResult *ZBRes(BOOL ok, NSString *message, NSString *log, NSDictionary *_Nullable info);

/// 各类错误文本映射（共享少量辅助）。
NSString *ZBErrText(NSError *_Nullable err);

/// 十六进制 MD5 / SHA256。
NSString *ZBMD5Hex(NSData *data);
NSString *ZBSHA256Hex(NSData *data);

/// 递归枚举 URL，深度受限。
NSArray<NSURL *> *ZBEnumerate(NSString *root, NSUInteger maxDepth, BOOL dirsOnly);

/// 备份根目录（App 沙盒 Documents/Backups/<name>）。
NSString *ZBBackupDir(NSString *name);

/// 原子写 + 可选保留原文件属性。
BOOL ZBWritePreserve(NSString *path, NSData *data, NSError *_Nullable *_Nullable err);

/// 更换 Bundle ID 后，把旧 App 容器里的 Documents/Backups 迁到新容器（只补缺，不覆盖）。
void ZBMigrateLegacyBackups(void);

#pragma mark - Mall / 美团 / 拼多多 不纳入
// 按用户要求：拼多多、美团无法使用，未纳入本工具。

#pragma mark - QQ

@interface ZBQQStore : NSObject
+ (ZBResult *)inspectWithLog:(NSMutableString *)log;
+ (ZBResult *)setEnabled:(BOOL)enabled log:(NSMutableString *)log;
+ (ZBResult *)restoreLog:(NSMutableString *)log;
@end

#pragma mark - WeChat（整合 WCLab 的 WCLabExptEngine / ExptStore）

@interface ZBWeChatStore : NSObject
+ (ZBResult *)inspectWithLog:(NSMutableString *)log;
+ (ZBResult *)setEnabled:(BOOL)enabled log:(NSMutableString *)log;
+ (ZBResult *)restoreLog:(NSMutableString *)log;
@end

#pragma mark - X

@interface ZBXStore : NSObject
+ (ZBResult *)inspectWithLog:(NSMutableString *)log;
+ (ZBResult *)setEnabled:(BOOL)enabled log:(NSMutableString *)log;
+ (ZBResult *)restoreLog:(NSMutableString *)log;
@end

#pragma mark - 京东

@interface ZBJDStore : NSObject
+ (ZBResult *)inspectWithLog:(NSMutableString *)log;
+ (ZBResult *)setEnabled:(BOOL)enabled log:(NSMutableString *)log;
+ (ZBResult *)restoreLog:(NSMutableString *)log;
@end

#pragma mark - 微博（复用 WBDuoGlass 的 WBABStore）

@interface ZBWeiboStore : NSObject
+ (ZBResult *)inspectWithLog:(NSMutableString *)log;
+ (ZBResult *)setEnabled:(BOOL)enabled log:(NSMutableString *)log;
+ (ZBResult *)restoreLog:(NSMutableString *)log;
@end

#pragma mark - 淘宝

@interface ZBTaobaoStore : NSObject
+ (ZBResult *)inspectWithLog:(NSMutableString *)log;
+ (ZBResult *)setEnabled:(BOOL)enabled log:(NSMutableString *)log;
+ (ZBResult *)restoreLog:(NSMutableString *)log;
@end

#pragma mark - B站（移植自 Bilibili-GlassHelper）

@interface ZBBiliStore : NSObject
+ (ZBResult *)performBundle:(NSString *)bundleID restore:(BOOL)restore log:(NSMutableString *)log;
/// 只读检查当前配置状态（不写文件）；info[@"enabled"] 表示是否已开启。
+ (ZBResult *)inspectBundle:(NSString *)bundleID log:(NSMutableString *)log;
@end

#pragma mark - 大众点评（移植自 DP-GlassHelper）

@interface ZBDPStore : NSObject
+ (ZBResult *)applyLog:(NSMutableString *)log;
+ (ZBResult *)restoreLog:(NSMutableString *)log;
/// 只读检查当前配置状态（不写文件）；info[@"enabled"] 表示是否已开启。
+ (ZBResult *)inspectLog:(NSMutableString *)log;
@end

#pragma mark - 小红书（按公开配置资料重写）

@interface ZBXHSStore : NSObject
/// mode: 0 = 全局版（activation-profile），1 = 直板优化版（phone-profile）
+ (ZBResult *)applyMode:(NSInteger)mode log:(NSMutableString *)log;
+ (ZBResult *)restoreLog:(NSMutableString *)log;
+ (ZBResult *)inspectWithLog:(NSMutableString *)log;
@end

#pragma mark - TikTok（com.zhiliaoapp.musically，48.2.0）

@interface ZBTikTokStore : NSObject
/// 只读探测 TikTok 容器中的液态玻璃配置位置（并复制命中样本到 Documents/TTProbe）。
+ (ZBResult *)inspectWithLog:(NSMutableString *)log;
/// mode: 0 = 全开（底栏 + 其他界面开关），1 = 仅底栏
+ (ZBResult *)applyMode:(NSInteger)mode log:(NSMutableString *)log;
+ (ZBResult *)restoreLog:(NSMutableString *)log;
@end

NS_ASSUME_NONNULL_END
