//
//  WBSandbox.h
//  直板也要玻璃 —— 为上游 WBDuoGlass 的微博 AB 配置引擎提供本地沙盒后端。
//

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

NSArray<NSString *> *WBEntitledAppGroups(void);
NSString *_Nullable WBResolvedAppGroup(void);
void WBSetAppGroupOverride(NSString *_Nullable group);
NSString *_Nullable WBAppGroupOverride(void);
int64_t WBGrantAccess(NSString *path, NSString *_Nullable *_Nullable method);
void WBReleaseAccess(int64_t handle);
NSString *_Nullable WBWeiboDataContainer(NSString *_Nullable *_Nullable diagnostic);
NSArray<NSString *> *WBPreferencesDirectories(NSString *_Nullable *_Nullable diagnostic);
BOOL WBSetPrefsLocked(NSString *prefsDir, BOOL locked);
BOOL WBPrefsLocked(NSString *prefsDir);
BOOL WBProcessIsRunning(NSString *name);
NSString *WBAppGroupDiagnostics(void);

NS_ASSUME_NONNULL_END
