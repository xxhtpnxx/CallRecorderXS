#import "CRXSBackup.h"
#import "CRXSShared.h"

static dispatch_queue_t CRXSBackupQueue(void) {
    static dispatch_queue_t q; static dispatch_once_t once;
    dispatch_once(&once, ^{ q = dispatch_queue_create("com.htpn.crxs.backup", DISPATCH_QUEUE_SERIAL); });
    return q;
}

static NSString *CRXSTGBase(NSString *token, NSString *method) {
    return [NSString stringWithFormat:@"https://api.telegram.org/bot%@/%@", token, method];
}

// Gọi HTTP đồng bộ (chỉ dùng trên hàng đợi nền)
static NSDictionary *CRXSSyncJSON(NSURLRequest *req, NSString **err) {
    __block NSData *data = nil; __block NSError *e = nil;
    dispatch_semaphore_t sem = dispatch_semaphore_create(0);
    NSURLSessionConfiguration *cfg = NSURLSessionConfiguration.ephemeralSessionConfiguration;
    cfg.timeoutIntervalForRequest = 60;
    cfg.timeoutIntervalForResource = 600;
    NSURLSession *ses = [NSURLSession sessionWithConfiguration:cfg];
    [[ses dataTaskWithRequest:req completionHandler:^(NSData *d, NSURLResponse *r, NSError *er) {
        data = d; e = er; dispatch_semaphore_signal(sem);
    }] resume];
    dispatch_semaphore_wait(sem, DISPATCH_TIME_FOREVER);
    [ses finishTasksAndInvalidate];
    if (e) { if (err) *err = e.localizedDescription; return nil; }
    NSDictionary *j = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
    if (![j isKindOfClass:NSDictionary.class]) { if (err) *err = @"Phản hồi không hợp lệ"; return nil; }
    if (![j[@"ok"] boolValue] && err) *err = j[@"description"] ?: @"Telegram báo lỗi";
    return j;
}

static BOOL CRXSTGSendFileSync(NSString *token, NSString *chat, NSString *path, NSString *caption, NSString **err) {
    NSData *file = [NSData dataWithContentsOfFile:path];
    if (!file) { if (err) *err = @"Không đọc được file"; return NO; }
    NSString *boundary = [NSString stringWithFormat:@"crxs-%@", NSUUID.UUID.UUIDString];
    NSMutableData *body = [NSMutableData data];
    void (^field)(NSString *, NSString *) = ^(NSString *k, NSString *v) {
        [body appendData:[[NSString stringWithFormat:@"--%@\r\nContent-Disposition: form-data; name=\"%@\"\r\n\r\n%@\r\n",
                           boundary, k, v] dataUsingEncoding:NSUTF8StringEncoding]];
    };
    field(@"chat_id", chat);
    if (caption.length) field(@"caption", caption.length > 1000 ? [caption substringToIndex:1000] : caption);
    [body appendData:[[NSString stringWithFormat:@"--%@\r\nContent-Disposition: form-data; name=\"audio\"; filename=\"%@\"\r\n"
                       "Content-Type: audio/mp4\r\n\r\n", boundary, path.lastPathComponent] dataUsingEncoding:NSUTF8StringEncoding]];
    [body appendData:file];
    [body appendData:[[NSString stringWithFormat:@"\r\n--%@--\r\n", boundary] dataUsingEncoding:NSUTF8StringEncoding]];

    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:CRXSTGBase(token, @"sendAudio")]];
    req.HTTPMethod = @"POST";
    [req setValue:[@"multipart/form-data; boundary=" stringByAppendingString:boundary] forHTTPHeaderField:@"Content-Type"];
    req.HTTPBody = body;
    NSString *e = nil;
    NSDictionary *j = CRXSSyncJSON(req, &e);
    if (err) *err = e;
    return [j[@"ok"] boolValue];
}

void CRXSTelegramSendFile(NSString *token, NSString *chat, NSString *path, NSString *caption, void (^cb)(BOOL, NSString *)) {
    dispatch_async(CRXSBackupQueue(), ^{
        NSString *e = nil;
        BOOL ok = CRXSTGSendFileSync(token, chat, path, caption, &e);
        if (cb) dispatch_async(dispatch_get_main_queue(), ^{ cb(ok, e); });
    });
}

void CRXSTelegramSendText(NSString *token, NSString *chat, NSString *text, void (^cb)(BOOL, NSString *)) {
    dispatch_async(CRXSBackupQueue(), ^{
        NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:CRXSTGBase(token, @"sendMessage")]];
        req.HTTPMethod = @"POST";
        [req setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
        req.HTTPBody = [NSJSONSerialization dataWithJSONObject:@{@"chat_id": chat ?: @"", @"text": text ?: @""} options:0 error:nil];
        NSString *e = nil;
        NSDictionary *j = CRXSSyncJSON(req, &e);
        BOOL ok = [j[@"ok"] boolValue];
        if (cb) dispatch_async(dispatch_get_main_queue(), ^{ cb(ok, e); });
    });
}

void CRXSTelegramFindChatID(NSString *token, void (^cb)(NSString *, NSString *, NSString *)) {
    dispatch_async(CRXSBackupQueue(), ^{
        NSString *e = nil;
        NSDictionary *j = CRXSSyncJSON([NSURLRequest requestWithURL:[NSURL URLWithString:CRXSTGBase(token, @"getUpdates")]], &e);
        NSString *chatID = nil, *who = nil;
        for (NSDictionary *u in [j[@"result"] reverseObjectEnumerator]) {
            NSDictionary *msg = u[@"message"] ?: u[@"channel_post"];
            NSDictionary *chat = msg[@"chat"];
            if (chat[@"id"]) {
                chatID = [chat[@"id"] description];
                who = chat[@"title"] ?: [NSString stringWithFormat:@"%@ %@", chat[@"first_name"] ?: @"", chat[@"last_name"] ?: @""];
                break;
            }
        }
        if (!chatID && !e) e = @"Chưa thấy tin nhắn nào. Mở bot trong Telegram, bấm Start (hoặc nhắn bất kỳ) rồi thử lại.";
        if (cb) dispatch_async(dispatch_get_main_queue(), ^{ cb(chatID, who, e); });
    });
}

#pragma mark - iCloud Drive (thử nghiệm)

static BOOL CRXSICloudCopy(NSString *src, NSDate *date, NSString *niceName, NSString **err) {
    NSFileManager *fm = NSFileManager.defaultManager;
    NSString *root = [CRXS_ICLOUD_DIR stringByDeletingLastPathComponent];
    if (![fm fileExistsAtPath:root]) { if (err) *err = @"iCloud Drive chưa bật trên máy"; return NO; }
    NSDateFormatter *df = [NSDateFormatter new];
    df.dateFormat = @"yyyy-MM";
    NSString *dir = [CRXS_ICLOUD_DIR stringByAppendingPathComponent:[df stringFromDate:date] ?: @"khac"];
    [fm createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
    NSURL *dst = [NSURL fileURLWithPath:[dir stringByAppendingPathComponent:niceName]];
    __block BOOL ok = NO; __block NSError *e2 = nil;
    NSError *ce = nil;
    // Ghi có phối hợp để tiến trình đồng bộ iCloud (bird) nhận ra file mới
    [[[NSFileCoordinator alloc] initWithFilePresenter:nil] coordinateWritingItemAtURL:dst
        options:NSFileCoordinatorWritingForReplacing error:&ce byAccessor:^(NSURL *u) {
            [fm removeItemAtURL:u error:nil];
            ok = [fm copyItemAtURL:[NSURL fileURLWithPath:src] toURL:u error:&e2];
        }];
    if (!ok && err) *err = (e2 ?: ce).localizedDescription ?: @"Không chép được";
    return ok;
}

#pragma mark - Sao lưu hàng loạt

static NSString *CRXSNiceName(NSDictionary *r) {
    NSString *who = [r[rName] length] ? r[rName] : ([r[rNumber] length] ? r[rNumber] : @"GhiAm");
    NSCharacterSet *bad = [NSCharacterSet characterSetWithCharactersInString:@"/\\:*?\"<>|\n\r\t"];
    who = [[who componentsSeparatedByCharactersInSet:bad] componentsJoinedByString:@"_"];
    if (who.length > 40) who = [who substringToIndex:40];
    NSDateFormatter *df = [NSDateFormatter new];
    df.dateFormat = @"yyyyMMdd_HHmm";
    return [NSString stringWithFormat:@"%@_%@.m4a", who, [df stringFromDate:r[rDate]] ?: @"call"];
}

static NSString *CRXSCaption(NSDictionary *r) {
    NSDateFormatter *df = [NSDateFormatter new];
    df.dateFormat = @"dd/MM/yyyy HH:mm";
    NSString *num = CRXSLooksLikePhone(r[rNumber]) ? r[rNumber] : @"";
    NSString *name = [r[rName] length] ? r[rName] : (num.length ? num : @"Không rõ số");
    int s = [r[rDuration] intValue];
    NSMutableString *c = [NSMutableString stringWithFormat:@"%@ %@", [r[rOutgoing] boolValue] ? @"📤" : @"📥", name];
    if (num.length && ![name isEqualToString:num]) [c appendFormat:@" (%@)", num];
    [c appendFormat:@"\n%@ · %@ · %02d:%02d", CRXSSourceName(r[rSource]), [df stringFromDate:r[rDate]], s / 60, s % 60];
    if ([r[rNote] length]) [c appendFormat:@"\n✎ %@", r[rNote]];
    if (num.length) [c appendFormat:@"\n#so%@", CRXSDigits(num)];
    return c;
}

static void CRXSMarkBackup(NSString *rid, NSString *key) {
    NSMutableArray *idx = CRXSLoadIndex();
    for (NSMutableDictionary *d in idx) if ([d[rID] isEqual:rid]) d[key] = @YES;
    CRXSSaveIndex(idx);
}

static NSArray<NSDictionary *> *CRXSPendingRecords(NSDictionary *p, BOOL all) {
    BOOL tg = CRXSPrefBool(p, kTGEnabled, NO) && [p[kTGToken] length] && [p[kTGChat] length];
    BOOL ic = CRXSPrefBool(p, kICloudEnabled, NO);
    NSDate *since = p[kBackupSince];
    NSMutableArray *out = [NSMutableArray array];
    for (NSDictionary *r in CRXSLoadIndex()) {
        if (!all && since && [r[rDate] compare:since] == NSOrderedAscending) continue;
        if ((tg && ![r[rBkTG] boolValue]) || (ic && ![r[rBkICloud] boolValue])) [out addObject:r];
    }
    // cũ trước, mới sau
    return [out sortedArrayUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) { return [a[rDate] compare:b[rDate]]; }];
}

NSUInteger CRXSBackupPendingCount(void) { return CRXSPendingRecords(CRXSPrefs(), YES).count; }

void CRXSBackupPending(BOOL all, void (^done)(NSUInteger, NSUInteger, NSString *)) {
    dispatch_async(CRXSBackupQueue(), ^{
        NSDictionary *p = CRXSPrefs();
        BOOL tg = CRXSPrefBool(p, kTGEnabled, NO) && [p[kTGToken] length] && [p[kTGChat] length];
        BOOL ic = CRXSPrefBool(p, kICloudEnabled, NO);
        NSUInteger ok = 0, fail = 0;
        NSString *lastErr = nil;
        for (NSDictionary *r in CRXSPendingRecords(p, all)) {
            NSString *path = [CRXS_REC_DIR stringByAppendingPathComponent:r[rFile] ?: @""];
            if (![NSFileManager.defaultManager fileExistsAtPath:path]) continue;
            BOOL good = YES;
            if (tg && ![r[rBkTG] boolValue]) {
                NSString *e = nil;
                // Telegram cần tên file đẹp -> gửi bản sao tạm
                NSString *tmp = [NSTemporaryDirectory() stringByAppendingPathComponent:CRXSNiceName(r)];
                [NSFileManager.defaultManager removeItemAtPath:tmp error:nil];
                [NSFileManager.defaultManager copyItemAtPath:path toPath:tmp error:nil];
                if (CRXSTGSendFileSync(p[kTGToken], p[kTGChat], tmp, CRXSCaption(r), &e)) CRXSMarkBackup(r[rID], rBkTG);
                else { good = NO; lastErr = [@"Telegram: " stringByAppendingString:e ?: @"lỗi"]; }
                [NSFileManager.defaultManager removeItemAtPath:tmp error:nil];
                [NSThread sleepForTimeInterval:1.1];   // tránh giới hạn tốc độ của Telegram
            }
            if (ic && ![r[rBkICloud] boolValue]) {
                NSString *e = nil;
                if (CRXSICloudCopy(path, r[rDate], CRXSNiceName(r), &e)) CRXSMarkBackup(r[rID], rBkICloud);
                else { good = NO; lastErr = [@"iCloud: " stringByAppendingString:e ?: @"lỗi"]; }
            }
            good ? ok++ : fail++;
            if (fail >= 3 && ok == 0) break;   // lỗi liên tục (sai token, mất mạng) -> dừng
        }
        if (ok || fail) CRXSLog(@"sao lưu: %lu ok, %lu lỗi %@", (unsigned long)ok, (unsigned long)fail, lastErr ?: @"");
        if (ok) CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
                                                     CFSTR(CRXS_N_UPDATED), NULL, NULL, YES);
        if (done) dispatch_async(dispatch_get_main_queue(), ^{ done(ok, fail, lastErr); });
    });
}
