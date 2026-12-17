//
//  ISBBuiltinModules.m
//  IoSBosed —— 内置模块的自注册（类比 LSPosed 的 xposed_init 清单）
//
//  每个目标 App 在此登记一个处理块，块内转发给对应的 ZB*Store。登记发生在 +load，
//  因此 Swift 侧只需按 moduleID 做一次 ISBModuleRegistry.perform 统一分发，取代原来
//  run(module:action:) 的大 switch。动作与 store 方法的映射逐条对应原 switch，行为等价。
//

#import "ISBModule.h"
#import "ZBStores.h"

/// 标准模块：inspect/enable/disable/restore 四连，映射到 inspectWithLog: / setEnabled:log: /
/// restoreLog:，且支持 disable。涵盖 QQ / 微信 / X / 京东 / 微博 / 淘宝。
#define ISB_REGISTER_STD(mid, bundle, Klass)                                              \
    [ISBModuleRegistry registerModuleID:(mid) bundleIDs:@[(bundle)] supportsDisable:YES   \
        handler:^ISBResult *(ISBAction action, ISBContext *ctx) {                         \
            NSMutableString *log = ctx.log;                                               \
            switch (action) {                                                             \
                case ISBActionInspect: return [Klass inspectWithLog:log];                 \
                case ISBActionEnable:  return [Klass setEnabled:YES log:log];             \
                case ISBActionDisable: return [Klass setEnabled:NO log:log];              \
                case ISBActionRestore: return [Klass restoreLog:log];                     \
            }                                                                             \
            return [Klass inspectWithLog:log];                                            \
        }]

@interface ISBBuiltinModules : NSObject
@end

@implementation ISBBuiltinModules

+ (void)load {
    @autoreleasepool {
        ISB_REGISTER_STD(@"qq",     @"com.tencent.mqq",          ZBQQStore);
        ISB_REGISTER_STD(@"wechat", @"com.tencent.xin",          ZBWeChatStore);
        ISB_REGISTER_STD(@"x",      @"com.atebits.Tweetie2",     ZBXStore);
        ISB_REGISTER_STD(@"jd",     @"com.360buy.jdmobile",      ZBJDStore);
        ISB_REGISTER_STD(@"weibo",  @"com.sina.weibo",           ZBWeiboStore);
        ISB_REGISTER_STD(@"taobao", @"com.taobao.taobao4iphone", ZBTaobaoStore);

        // 哔哩哔哩：国内 / 国际版同逻辑、不同包名；disable 与 restore 都走 restore:YES（与原 switch 一致）。
        ISBModuleHandler biliHandler = ^ISBResult *(ISBAction action, ISBContext *ctx) {
            NSString *bundle = ctx.bundleID.length ? ctx.bundleID
                             : (ctx.variant == 1 ? @"com.bilibili.inter" : @"tv.danmaku.bilianime");
            NSMutableString *log = ctx.log;
            switch (action) {
                case ISBActionInspect: return [ZBBiliStore inspectBundle:bundle log:log];
                case ISBActionEnable:  return [ZBBiliStore performBundle:bundle restore:NO log:log];
                case ISBActionDisable:
                case ISBActionRestore: return [ZBBiliStore performBundle:bundle restore:YES log:log];
            }
            return [ZBBiliStore inspectBundle:bundle log:log];
        };
        [ISBModuleRegistry registerModuleID:@"bili"     bundleIDs:@[@"tv.danmaku.bilianime"] supportsDisable:NO handler:biliHandler];
        [ISBModuleRegistry registerModuleID:@"biliIntl" bundleIDs:@[@"com.bilibili.inter"]   supportsDisable:NO handler:biliHandler];

        // 大众点评：disable 与 restore 都走 restore（与原 switch 一致）。
        [ISBModuleRegistry registerModuleID:@"dp" bundleIDs:@[@"com.dianping.dpscope"] supportsDisable:NO
            handler:^ISBResult *(ISBAction action, ISBContext *ctx) {
                NSMutableString *log = ctx.log;
                switch (action) {
                    case ISBActionInspect: return [ZBDPStore inspectLog:log];
                    case ISBActionEnable:  return [ZBDPStore applyLog:log];
                    case ISBActionDisable:
                    case ISBActionRestore: return [ZBDPStore restoreLog:log];
                }
                return [ZBDPStore inspectLog:log];
            }];

        // 小红书：enable 带变体（0=全局 / 1=直板优化）；不支持 disable，disable 回落到 restore。
        [ISBModuleRegistry registerModuleID:@"xhs" bundleIDs:@[@"com.xingin.discover"] supportsDisable:NO
            handler:^ISBResult *(ISBAction action, ISBContext *ctx) {
                NSMutableString *log = ctx.log;
                switch (action) {
                    case ISBActionInspect: return [ZBXHSStore inspectWithLog:log];
                    case ISBActionEnable:  return [ZBXHSStore applyMode:ctx.variant log:log];
                    case ISBActionDisable:
                    case ISBActionRestore: return [ZBXHSStore restoreLog:log];
                }
                return [ZBXHSStore inspectWithLog:log];
            }];

        // TikTok：enable 带变体（0=全开 / 1=仅底栏）；disable 与 restore 都走 restore（与原 switch 一致）。
        [ISBModuleRegistry registerModuleID:@"tiktok" bundleIDs:@[@"com.zhiliaoapp.musically"] supportsDisable:NO
            handler:^ISBResult *(ISBAction action, ISBContext *ctx) {
                NSMutableString *log = ctx.log;
                switch (action) {
                    case ISBActionInspect: return [ZBTikTokStore inspectWithLog:log];
                    case ISBActionEnable:  return [ZBTikTokStore applyMode:ctx.variant log:log];
                    case ISBActionDisable:
                    case ISBActionRestore: return [ZBTikTokStore restoreLog:log];
                }
                return [ZBTikTokStore inspectWithLog:log];
            }];
    }
}

@end

#undef ISB_REGISTER_STD
