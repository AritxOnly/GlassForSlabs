//
//  ISBModule.m
//  IoSBosed —— 模块注册表（实现）
//

#import "ISBModule.h"

@interface ISBModuleEntry : NSObject
@property (nonatomic, copy) NSString *moduleID;
@property (nonatomic, copy) NSArray<NSString *> *bundleIDs;
@property (nonatomic) BOOL supportsDisable;
@property (nonatomic, copy) ISBModuleHandler handler;
@end
@implementation ISBModuleEntry
@end

@implementation ISBModuleRegistry

static NSMutableDictionary<NSString *, ISBModuleEntry *> *gByID;   // moduleID -> entry
static NSMutableDictionary<NSString *, NSString *> *gByBundle;      // bundleID -> moduleID
static dispatch_once_t gOnce;
static id gLock;

static void ISBRegistryInit(void) {
    dispatch_once(&gOnce, ^{
        gByID = [NSMutableDictionary dictionary];
        gByBundle = [NSMutableDictionary dictionary];
        gLock = [NSObject new];
    });
}

+ (void)registerModuleID:(NSString *)moduleID
               bundleIDs:(NSArray<NSString *> *)bundleIDs
         supportsDisable:(BOOL)supportsDisable
                 handler:(ISBModuleHandler)handler {
    if (!moduleID.length || !handler) return;
    ISBRegistryInit();
    @synchronized (gLock) {
        ISBModuleEntry *e = [ISBModuleEntry new];
        e.moduleID = moduleID;
        e.bundleIDs = bundleIDs ?: @[];
        e.supportsDisable = supportsDisable;
        e.handler = handler;
        gByID[moduleID] = e;
        for (NSString *b in e.bundleIDs) {
            if (b.length) gByBundle[b] = moduleID;
        }
    }
}

+ (ISBModuleEntry *)entryForID:(NSString *)moduleID {
    ISBRegistryInit();
    @synchronized (gLock) { return gByID[moduleID]; }
}

+ (ISBResult *)perform:(ISBAction)action
              moduleID:(NSString *)moduleID
               context:(ISBContext *)ctx {
    ISBModuleEntry *e = [self entryForID:moduleID];
    if (!e) {
        return ISBRes(NO, [NSString stringWithFormat:@"未注册的模块：%@", moduleID ?: @"(nil)"], nil, nil);
    }
    return e.handler(action, ctx);
}

+ (BOOL)supportsDisable:(NSString *)moduleID {
    return [self entryForID:moduleID].supportsDisable;
}

+ (NSString *)moduleIDForBundle:(NSString *)bundleID {
    if (!bundleID.length) return nil;
    ISBRegistryInit();
    @synchronized (gLock) { return gByBundle[bundleID]; }
}

+ (NSArray<NSString *> *)registeredModuleIDs {
    ISBRegistryInit();
    @synchronized (gLock) { return gByID.allKeys; }
}

@end
