//
//  ISBHelpers.h
//  IoSBosed —— 数据格式工具集（类比 XposedHelpers）
//
//  ISBContext 只管「文件字节」；本工具集管「文件里的数据格式」：plist 读写成字典、
//  MMKV 键值、写入后回读校验、哈希。都是无状态静态方法，供各模块按需取用，
//  避免把这些业务无关的样板散落在每个 store 里。
//

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@class ISBContext;

@interface ISBHelpers : NSObject

#pragma mark - plist

/// 读相对路径为可变字典（非法/不存在返回 nil）。
+ (nullable NSMutableDictionary *)readPlist:(ISBContext *)ctx relative:(NSString *)rel;
/// 把字典原子写回相对路径（binary plist）。
+ (BOOL)writePlist:(ISBContext *)ctx relative:(NSString *)rel dictionary:(NSDictionary *)dict;

#pragma mark - MMKV（腾讯 MMKV v2/v3 本地键值文件）

/// 从 MMKV 文件解析出键值字典（含 CRC 校验）；失败返回 nil。
+ (nullable NSDictionary *)readMMKV:(ISBContext *)ctx relative:(NSString *)rel;
/// 把更新后的键值写回 MMKV 文件（维护 CRC 与序列号）。
+ (BOOL)writeMMKV:(ISBContext *)ctx relative:(NSString *)rel values:(NSDictionary *)values;

#pragma mark - 写入后回读校验（现有 store 高频用到的 verify 模式）

/// 写入 data 后立即回读，逐字节比对；不一致时由调用方决定回滚。
+ (BOOL)verifyRelative:(ISBContext *)ctx relative:(NSString *)rel equals:(NSData *)expected;

#pragma mark - 哈希

+ (NSString *)md5Hex:(NSData *)data;      ///< 等价 ZBMD5Hex
+ (NSString *)sha256Hex:(NSData *)data;   ///< 等价 ZBSHA256Hex

@end

NS_ASSUME_NONNULL_END
