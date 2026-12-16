//
//  ZBStoreCommon.m
//  直板也要玻璃 —— 模块公共工具
//

#import "ZBStores.h"
#import "ZBBackend.h"
#import <CommonCrypto/CommonDigest.h>
#import <sys/stat.h>
#import <copyfile.h>

@implementation ZBResult
- (NSString *)description {
    return [NSString stringWithFormat:@"<ZBResult ok=%d msg=%@>", self.ok, self.message];
}
@end

ZBResult *ZBRes(BOOL ok, NSString *message, NSString *log, NSDictionary *info) {
    ZBResult *r = [ZBResult new];
    r.ok = ok;
    r.message = message ?: @"";
    r.log = log ?: @"";
    r.info = info ?: @{};
    return r;
}

NSString *ZBErrText(NSError *err) {
    if (!err) return @"";
    return err.localizedDescription ?: err.description ?: @"未知错误";
}

NSString *ZBMD5Hex(NSData *data) {
    unsigned char d[CC_MD5_DIGEST_LENGTH] = {0};
    CC_MD5(data.bytes, (CC_LONG)data.length, d);
    NSMutableString *s = [NSMutableString stringWithCapacity:CC_MD5_DIGEST_LENGTH * 2];
    for (int i = 0; i < CC_MD5_DIGEST_LENGTH; i++) [s appendFormat:@"%02x", d[i]];
    return s;
}

NSString *ZBSHA256Hex(NSData *data) {
    unsigned char d[CC_SHA256_DIGEST_LENGTH] = {0};
    CC_SHA256(data.bytes, (CC_LONG)data.length, d);
    NSMutableString *s = [NSMutableString stringWithCapacity:CC_SHA256_DIGEST_LENGTH * 2];
    for (int i = 0; i < CC_SHA256_DIGEST_LENGTH; i++) [s appendFormat:@"%02x", d[i]];
    return s;
}

NSArray<NSURL *> *ZBEnumerate(NSString *root, NSUInteger maxDepth, BOOL dirsOnly) {
    NSMutableArray<NSURL *> *out = [NSMutableArray array];
    NSString *base = ZBNormalizePath(root);
    if (!base.length || !ZBFileExists(base)) return out;
    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *basePrefix = [base hasSuffix:@"/"] ? base : [base stringByAppendingString:@"/"];
    NSDirectoryEnumerator<NSURL *> *en = [fm enumeratorAtURL:[NSURL fileURLWithPath:base]
                                  includingPropertiesForKeys:@[NSURLIsDirectoryKey, NSURLIsSymbolicLinkKey]
                                                     options:NSDirectoryEnumerationSkipsHiddenFiles
                                                errorHandler:nil];
    for (NSURL *u in en) {
        NSNumber *isDir = nil;
        [u getResourceValue:&isDir forKey:NSURLIsDirectoryKey error:nil];
        NSString *p = ZBNormalizePath(u.path);
        NSInteger depth = 0;
        if ([p hasPrefix:basePrefix]) {
            NSString *rel = [p substringFromIndex:basePrefix.length];
            depth = (NSInteger)[rel componentsSeparatedByString:@"/"].count;
        }
        if (depth > (NSInteger)maxDepth) { if (isDir.boolValue) [en skipDescendants]; continue; }
        if (dirsOnly && !isDir.boolValue) continue;
        if (!dirsOnly && isDir.boolValue) continue;
        [out addObject:u];
    }
    return out;
}

NSString *ZBBackupDir(NSString *name) {
    NSString *docs = [NSHomeDirectory() stringByAppendingPathComponent:@"Documents"];
    NSString *dir = [[docs stringByAppendingPathComponent:@"Backups"] stringByAppendingPathComponent:name];
    [[NSFileManager defaultManager] createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
    return dir;
}

static void ZBMigrateCopyTree(NSFileManager *fm, NSString *src, NSString *dst, NSUInteger *count) {
    BOOL isDir = NO;
    if (![fm fileExistsAtPath:src isDirectory:&isDir]) return;
    if (!isDir) {
        if ([fm fileExistsAtPath:dst]) return;
        if ([fm copyItemAtPath:src toPath:dst error:nil]) (*count)++;
        return;
    }
    BOOL dstDir = NO;
    if (!([fm fileExistsAtPath:dst isDirectory:&dstDir] && dstDir)) {
        [fm createDirectoryAtPath:dst withIntermediateDirectories:YES attributes:nil error:nil];
    }
    NSArray<NSString *> *items = [fm contentsOfDirectoryAtPath:src error:nil];
    for (NSString *name in items) {
        if ([name hasPrefix:@"."]) continue;
        ZBMigrateCopyTree(fm, [src stringByAppendingPathComponent:name],
                          [dst stringByAppendingPathComponent:name], count);
    }
}

void ZBMigrateLegacyBackups(void) {
    static BOOL checked = NO;
    if (checked) return;
    checked = YES;
    NSFileManager *fm = NSFileManager.defaultManager;
    NSString *docs = [NSHomeDirectory() stringByAppendingPathComponent:@"Documents"];
    NSString *newRoot = [docs stringByAppendingPathComponent:@"Backups"];
    NSString *marker = [newRoot stringByAppendingPathComponent:@".legacy_migrated"];
    if (ZBFileExists(marker)) return;
    NSString *oldContainer = [ZBBackend.shared fastContainerForBundle:@"com.vinc.zhibanyaoBoli" log:nil];
    if (!oldContainer.length) {
        ZBDebugLog(@"legacy backup migrate: old container com.vinc.zhibanyaoBoli not found");
        return;
    }
    NSString *oldBackups = [oldContainer stringByAppendingPathComponent:@"Documents/Backups"];
    int64_t tok = [ZBBackend.shared grantAccess:oldBackups];
    if (tok < 0) {
        ZBDebugLog(@"legacy backup migrate: grant failed %@", oldBackups);
        return;
    }
    [fm createDirectoryAtPath:newRoot withIntermediateDirectories:YES attributes:nil error:nil];
    NSArray<NSString *> *items = [fm contentsOfDirectoryAtPath:oldBackups error:nil];
    NSUInteger copied = 0;
    for (NSString *name in items) {
        if ([name hasPrefix:@"."]) continue;
        ZBMigrateCopyTree(fm, [oldBackups stringByAppendingPathComponent:name],
                          [newRoot stringByAppendingPathComponent:name], &copied);
    }
    if (copied > 0 || items.count == 0) {
        [@"ok" writeToFile:marker atomically:YES encoding:NSUTF8StringEncoding error:nil];
    }
    ZBDebugLog(@"legacy backup migrate: copied=%lu from=%@", (unsigned long)copied, oldContainer);
}

BOOL ZBWritePreserve(NSString *path, NSData *data, NSError **err) {
    NSString *p = ZBNormalizePath(path);
    struct stat st;
    BOOL had = (lstat(p.fileSystemRepresentation, &st) == 0);
    if (had && ((st.st_flags & (UF_IMMUTABLE | SF_IMMUTABLE)) || !(st.st_mode & 0222))) {
        ZBSetFrozen(p, NO);
        if (lstat(p.fileSystemRepresentation, &st) != 0) return NO;
    }
    mode_t mode = had ? (st.st_mode & 0777) : 0644;
    if ((mode & 0222) == 0) mode |= 0200;
    NSString *tmp = [[p stringByDeletingLastPathComponent] stringByAppendingPathComponent:
                     [NSString stringWithFormat:@".%@.zbtmp", p.lastPathComponent]];
    int fd = open(tmp.fileSystemRepresentation, O_WRONLY | O_CREAT | O_TRUNC | O_CLOEXEC, mode);
    if (fd >= 0) {
        const uint8_t *ptr = data.bytes; NSUInteger rem = data.length; BOOL ok = YES;
        while (rem > 0) {
            ssize_t w = write(fd, ptr, rem);
            if (w < 0) { if (errno == EINTR) continue; ok = NO; break; }
            ptr += w; rem -= (NSUInteger)w;
        }
        if (ok) fsync(fd);
        close(fd);
        if (ok && rename(tmp.fileSystemRepresentation, p.fileSystemRepresentation) == 0) return YES;
        unlink(tmp.fileSystemRepresentation);
    }
    return ZBWriteData(p, data, err);
}
