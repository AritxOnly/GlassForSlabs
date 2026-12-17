//
//  ISBContext.m
//  IoSBosed —— 执行上下文（实现）
//

#import "ISBContext.h"
#import "ISBBridge.h"
#import "ZBStores.h"   // ZBBackupDir

@implementation ISBContext {
    NSString *_backupDir;
    BOOL _containerResolved;
    NSString *_containerPath;
}

+ (instancetype)contextForModuleID:(NSString *)moduleID
                          bundleID:(NSString *)bundleID
                           variant:(NSInteger)variant {
    ISBContext *ctx = [ISBContext new];
    ctx->_moduleID = [moduleID copy];
    ctx->_bundleID = [bundleID copy];
    ctx->_variant = variant;
    ctx->_log = [NSMutableString string];
    return ctx;
}

@synthesize moduleID = _moduleID;
@synthesize bundleID = _bundleID;
@synthesize variant = _variant;
@synthesize log = _log;

- (NSString *)backupDir {
    if (!_backupDir) _backupDir = ZBBackupDir(_moduleID ?: @"_");
    return _backupDir;
}

- (NSString *)containerPath {
    if (_containerResolved) return _containerPath;
    _containerResolved = YES;
    if (_bundleID.length) {
        _containerPath = [ISBBridge.shared containerForBundle:_bundleID log:_log];
    }
    return _containerPath;
}

@end
