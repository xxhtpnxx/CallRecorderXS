#import "CRXSShared.h"
#include <unistd.h>
#include <spawn.h>
#include <sys/wait.h>

NSDictionary *CRXSPrefs(void) {
    NSDictionary *d = [NSDictionary dictionaryWithContentsOfFile:CRXS_PREFS_PATH];
    return d ?: @{};
}

BOOL CRXSPrefBool(NSDictionary *p, NSString *key, BOOL def) {
    id v = p[key];
    return v ? [v boolValue] : def;
}

NSInteger CRXSPrefInt(NSDictionary *p, NSString *key, NSInteger def) {
    id v = p[key];
    return v ? [v integerValue] : def;
}

void CRXSSavePrefs(NSDictionary *p) {
    [p writeToFile:CRXS_PREFS_PATH atomically:YES];
    CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
                                         CFSTR(CRXS_N_PREFS), NULL, NULL, YES);
}

NSMutableArray<NSMutableDictionary *> *CRXSLoadIndex(void) {
    NSArray *arr = [NSArray arrayWithContentsOfFile:CRXS_INDEX_PATH];
    NSMutableArray *out = [NSMutableArray arrayWithCapacity:arr.count];
    for (NSDictionary *d in arr) [out addObject:[d mutableCopy]];
    return out;
}

void CRXSSaveIndex(NSArray *items) {
    [[NSFileManager defaultManager] createDirectoryAtPath:CRXS_REC_DIR
                              withIntermediateDirectories:YES attributes:nil error:nil];
    [items writeToFile:CRXS_INDEX_PATH atomically:YES];
}

NSString *CRXSDigits(NSString *s) {
    if (!s) return @"";
    NSMutableString *o = [NSMutableString string];
    for (NSUInteger i = 0; i < s.length; i++) {
        unichar c = [s characterAtIndex:i];
        if ((c >= '0' && c <= '9') || (c == '+' && o.length == 0)) [o appendFormat:@"%C", c];
    }
    // Chuẩn hoá +84xxx -> 0xxx để so khớp danh sách
    if ([o hasPrefix:@"+84"]) [o replaceCharactersInRange:NSMakeRange(0, 3) withString:@"0"];
    else if ([o hasPrefix:@"84"] && o.length >= 11) [o replaceCharactersInRange:NSMakeRange(0, 2) withString:@"0"];
    return o;
}

BOOL CRXSLooksLikePhone(NSString *s) {
    if (s.length < 3) return NO;
    NSCharacterSet *ok = [NSCharacterSet characterSetWithCharactersInString:@"0123456789+-() ."];
    return [s stringByTrimmingCharactersInSet:ok].length == 0 && CRXSDigits(s).length >= 3;
}

double CRXSFontScale(void) {
    NSInteger i = CRXSPrefInt(CRXSPrefs(), kFontSize, 1);
    const double f[] = {0.88, 1.0, 1.12, 1.25};
    return f[MAX(0, MIN(3, i))];
}

BOOL CRXSNumberMatchesList(NSString *number, NSString *list) {
    if (!number.length || !list.length) return NO;
    NSString *num = CRXSDigits(number);
    NSCharacterSet *sep = [NSCharacterSet characterSetWithCharactersInString:@",;\n "];
    for (NSString *raw in [list componentsSeparatedByCharactersInSet:sep]) {
        NSString *item = [raw stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
        if (!item.length) continue;
        if ([item hasSuffix:@"*"]) {
            NSString *prefix = CRXSDigits([item substringToIndex:item.length - 1]);
            if (prefix.length && [num hasPrefix:prefix]) return YES;
        } else if ([num isEqualToString:CRXSDigits(item)]) {
            return YES;
        } else if ([[number lowercaseString] isEqualToString:[item lowercaseString]]) {
            return YES; // cho phép chặn theo tên Zalo/Messenger
        }
    }
    return NO;
}

static NSArray *CRXSDefaultSources(void) {
    return @[ @[@"telephony", @"Điện thoại"],
              @[@"vn.com.vng.zingalo", @"Zalo"],
              @[@"com.facebook.Messenger", @"Messenger"],
              @[@"net.whatsapp.WhatsApp", @"WhatsApp"],
              @[@"ph.telegra.Telegraph", @"Telegram"],
              @[@"com.viber", @"Viber"] ];
}

NSArray<NSMutableDictionary *> *CRXSSources(NSDictionary *p) {
    NSMutableArray *out = [NSMutableArray array];
    NSArray *saved = p[kSources];
    if ([saved isKindOfClass:NSArray.class] && saved.count) {
        for (NSDictionary *d in saved) if (d[sID]) [out addObject:[d mutableCopy]];
    } else {
        for (NSArray *pair in CRXSDefaultSources()) {
            NSString *key = [pair[0] isEqualToString:@"telephony"] ? kSrcTelephony : [kSrcPrefix stringByAppendingString:pair[0]];
            [out addObject:[@{ sID: pair[0], sName: pair[1], sOn: @(CRXSPrefBool(p, key, YES)) } mutableCopy]];
        }
    }
    BOOL hasTel = NO;
    for (NSDictionary *d in out) if ([d[sID] isEqualToString:@"telephony"]) hasTel = YES;
    if (!hasTel) [out insertObject:[@{ sID: @"telephony", sName: @"Điện thoại", sOn: @YES } mutableCopy] atIndex:0];
    return out;
}

BOOL CRXSSourceEnabled(NSDictionary *p, NSString *bid) {
    for (NSDictionary *d in CRXSSources(p)) if ([d[sID] isEqualToString:bid]) return [d[sOn] boolValue];
    return NO; // app chưa được thêm vào danh sách thì không ghi
}

NSString *CRXSSourceNameIn(NSArray *sources, NSString *bid) {
    for (NSDictionary *d in sources) if ([d[sID] isEqualToString:bid]) return d[sName];
    return bid ?: @"?";
}

NSString *CRXSSourceName(NSString *bid) { return CRXSSourceNameIn(CRXSSources(CRXSPrefs()), bid); }

BOOL CRXSWriteFilter(NSArray *sources) {
    NSMutableArray *bundles = [NSMutableArray arrayWithObject:@"com.apple.springboard"];
    for (NSDictionary *d in sources)
        if (![d[sID] isEqualToString:@"telephony"] && ![bundles containsObject:d[sID]]) [bundles addObject:d[sID]];
    NSDictionary *f = @{ @"Filter": @{ @"Mode": @"Any", @"Bundles": bundles,
                                       @"Executables": @[@"mediaserverd", @"audiomxd"] } };
    BOOL ok = [f writeToFile:CRXS_FILTER_PATH atomically:NO];
    if (!ok) CRXSLog(@"không ghi được %@ (quyền file?)", CRXS_FILTER_PATH);
    return ok;
}

NSUInteger CRXSPurge(NSInteger days, NSInteger maxMB, BOOL keepStar) {
    if (days <= 0 && maxMB <= 0) return 0;
    NSMutableArray *idx = CRXSLoadIndex();
    [idx sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
        return [b[rDate] compare:a[rDate]];  // mới nhất trước
    }];
    unsigned long long total = 0;
    for (NSDictionary *r in idx) total += [r[rSize] unsignedLongLongValue];
    NSUInteger removed = 0;
    for (NSInteger i = (NSInteger)idx.count - 1; i >= 0; i--) { // từ cũ nhất
        NSDictionary *r = idx[i];
        if (keepStar && [r[rStarred] boolValue]) continue;
        BOOL tooOld = days > 0 && -[r[rDate] timeIntervalSinceNow] > days * 86400.0;
        BOOL tooBig = maxMB > 0 && total > (unsigned long long)maxMB * 1024 * 1024;
        if (!tooOld && !tooBig) continue;
        [NSFileManager.defaultManager removeItemAtPath:[CRXS_REC_DIR stringByAppendingPathComponent:r[rFile]] error:nil];
        total -= [r[rSize] unsignedLongLongValue];
        [idx removeObjectAtIndex:i];
        removed++;
    }
    if (removed) {
        CRXSSaveIndex(idx);
        CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
                                             CFSTR(CRXS_N_UPDATED), NULL, NULL, YES);
        CRXSLog(@"tự dọn: xoá %lu bản ghi", (unsigned long)removed);
    }
    return removed;
}

NSUInteger CRXSApplyRetention(void) {
    NSDictionary *p = CRXSPrefs();
    return CRXSPurge(CRXSPrefInt(p, kAutoDeleteDays, 0), CRXSPrefInt(p, kMaxStorageMB, 0),
                     CRXSPrefBool(p, kKeepStarred, YES));
}

extern char **environ;
int CRXSKillall(NSArray<NSString *> *names) {
    const char *bins[] = { "/var/jb/usr/bin/killall", "/var/jb/bin/killall", NULL };
    for (int i = 0; bins[i]; i++) {
        if (access(bins[i], X_OK) != 0) continue;
        NSMutableArray *args = [NSMutableArray arrayWithObjects:@"killall", @"-9", nil];
        [args addObjectsFromArray:names];
        const char **argv = calloc(args.count + 1, sizeof(char *));
        for (NSUInteger k = 0; k < args.count; k++) argv[k] = [args[k] UTF8String];
        pid_t pid; int st = -1;
        int rc = posix_spawn(&pid, bins[i], NULL, NULL, (char **)argv, environ);
        if (rc == 0) waitpid(pid, &st, 0);
        free(argv);
        return rc;
    }
    return -1;
}

void CRXSLog(NSString *fmt, ...) {
    va_list ap; va_start(ap, fmt);
    NSString *msg = [[NSString alloc] initWithFormat:fmt arguments:ap];
    va_end(ap);
    NSLog(@"[CRXS] %@", msg);
    if (!CRXSPrefBool(CRXSPrefs(), kDebugKeepRaw, NO)) return;
    NSString *line = [NSString stringWithFormat:@"%@ [%d] %@\n", [NSDate date], getpid(), msg];
    NSFileHandle *fh = [NSFileHandle fileHandleForWritingAtPath:CRXS_LOG_PATH];
    if (!fh) {
        [line writeToFile:CRXS_LOG_PATH atomically:NO encoding:NSUTF8StringEncoding error:nil];
        return;
    }
    [fh seekToEndOfFile];
    [fh writeData:[line dataUsingEncoding:NSUTF8StringEncoding]];
    [fh closeFile];
}
