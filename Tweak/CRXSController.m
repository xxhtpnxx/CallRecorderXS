#import "CRXSController.h"
#import "CRXSShared.h"
#import <CallKit/CallKit.h>
#import <AudioToolbox/AudioToolbox.h>
#include <glob.h>
#include <math.h>
#include <float.h>
#define kChunk 4096

#define kTelephonyBundle @"com.apple.coretelephony"
#define kOutRate 24000.0

#pragma mark - Model

@interface CRXSCall : NSObject
@property (nonatomic, strong) NSUUID *uuid;
@property (nonatomic, copy)   NSString *number;
@property (nonatomic, copy)   NSString *name;
@property (nonatomic, copy)   NSString *bundleID;   // "telephony" hoặc bundle app VoIP
@property (nonatomic, assign) BOOL outgoing;
@property (nonatomic, assign) BOOL knownContact;
@property (nonatomic, assign) BOOL recording;
@property (nonatomic, assign) double startMs;
@end
@implementation CRXSCall @end

@interface CRXSRaw : NSObject
@property (nonatomic, copy) NSString *path;
@property (nonatomic) int kind;
@property (nonatomic) double tagMs, seconds, rms;
@end
@implementation CRXSRaw @end

#pragma mark - Controller

@interface CRXSController () <CXCallObserverDelegate>
@property (nonatomic, strong) CXCallObserver *observer;
@property (nonatomic, strong) NSMutableDictionary<NSUUID *, CRXSCall *> *calls;
@property (nonatomic, strong) dispatch_queue_t work;
@property (nonatomic, strong) dispatch_source_t retentionTimer;
@end

@implementation CRXSController

+ (instancetype)shared {
    static CRXSController *s; static dispatch_once_t once;
    dispatch_once(&once, ^{ s = [CRXSController new]; });
    return s;
}

- (void)start {
    self.calls = [NSMutableDictionary dictionary];
    self.work = dispatch_queue_create("com.htpn.crxs.mixer", DISPATCH_QUEUE_SERIAL);
    NSFileManager *fm = NSFileManager.defaultManager;
    for (NSString *d in @[CRXS_REC_DIR, CRXS_RAW_DIR, CRXS_ROOT_DIR @"/tmp"])
        [fm createDirectoryAtPath:d withIntermediateDirectories:YES
                       attributes:@{NSFilePosixPermissions: @0777} error:nil];

    dispatch_async(dispatch_get_main_queue(), ^{
        self.observer = [CXCallObserver new];
        [self.observer setDelegate:self queue:dispatch_get_main_queue()];
        CRXSLog(@"SpringBoard controller sẵn sàng");
    });
    // Đồng bộ filter với danh sách nguồn (gói cập nhật có thể ghi đè file filter)
    CRXSWriteFilter(CRXSSources(CRXSPrefs()));
    // Dọn dẹp định kỳ khi SpringBoard khởi động
    dispatch_async(self.work, ^{ [self applyRetention]; });
    dispatch_source_t t = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, self.work);
    dispatch_source_set_timer(t, dispatch_time(DISPATCH_TIME_NOW, 6 * 3600 * NSEC_PER_SEC), 6 * 3600 * NSEC_PER_SEC, 60 * NSEC_PER_SEC);
    dispatch_source_set_event_handler(t, ^{ [self applyRetention]; });
    dispatch_resume(t);
    self.retentionTimer = t;
}

#pragma mark - Lấy thông tin cuộc gọi

static id CRXSValue(id obj, NSString *key) {
    @try { return [obj valueForKey:key]; } @catch (__unused id e) { return nil; }
}

- (BOOL)fillInfo:(CRXSCall *)c {
    Class TUCallCenter = NSClassFromString(@"TUCallCenter");
    id center = [TUCallCenter respondsToSelector:@selector(sharedInstance)]
                    ? [TUCallCenter performSelector:@selector(sharedInstance)] : nil;
    NSArray *tuCalls = CRXSValue(center, @"currentCalls");
    for (id tu in tuCalls) {
        NSString *uid = CRXSValue(tu, @"callUUID");
        if (![uid isEqualToString:c.uuid.UUIDString]) continue;

        id provider = CRXSValue(tu, @"provider");
        NSString *pb = CRXSValue(provider, @"bundleIdentifier");
        BOOL tel = [CRXSValue(provider, @"isTelephonyProvider") boolValue] || [pb isEqualToString:kTelephonyBundle];
        c.bundleID = tel ? @"telephony" : (pb ?: @"unknown");

        c.number = CRXSValue(CRXSValue(tu, @"handle"), @"value") ?: @"";
        NSString *dn = CRXSValue(tu, @"displayName");
        c.name = dn.length ? dn : c.number;
        c.outgoing = [CRXSValue(tu, @"isOutgoing") boolValue];

        NSString *contactID = CRXSValue(tu, @"contactIdentifier");
        if (tel) {
            NSString *a = CRXSDigits(c.name), *b = CRXSDigits(c.number);
            c.knownContact = contactID.length > 0 || (c.name.length && ![a isEqualToString:b] && a.length < 3);
        } else {
            c.knownContact = YES; // VoIP: người gọi luôn là bạn bè/danh bạ trong app
        }
        return YES;
    }
    return NO;
}

#pragma mark - Luật ghi thông minh

- (BOOL)shouldRecord:(CRXSCall *)c reason:(NSString **)why {
    NSDictionary *p = CRXSPrefs();
    if (!CRXSPrefBool(p, kEnabled, YES)) { *why = @"tắt"; return NO; }

    BOOL tel = [c.bundleID isEqualToString:@"telephony"];
    BOOL srcOn = CRXSSourceEnabled(p, c.bundleID);
    if (!srcOn) { *why = @"nguồn bị tắt"; return NO; }

    if (CRXSNumberMatchesList(c.number, p[kWhitelist]) || CRXSNumberMatchesList(c.name, p[kWhitelist])) {
        *why = @"whitelist"; return YES;
    }
    if (CRXSNumberMatchesList(c.number, p[kBlacklist]) || CRXSNumberMatchesList(c.name, p[kBlacklist])) {
        *why = @"blacklist"; return NO;
    }
    NSString *digits = CRXSDigits(c.number);
    if (tel && CRXSPrefBool(p, kSkipShort, YES) && digits.length > 0 && digits.length <= 5) {
        *why = @"số tổng đài ngắn"; return NO;
    }
    NSInteger mode = CRXSPrefInt(p, kMode, 0);
    if (mode == 1 && c.knownContact)  { *why = @"chỉ ghi số lạ"; return NO; }
    if (mode == 2 && !c.knownContact) { *why = @"chỉ ghi danh bạ"; return NO; }
    *why = @"ok";
    return YES;
}

#pragma mark - CXCallObserverDelegate

- (void)callObserver:(CXCallObserver *)observer callChanged:(CXCall *)call {
    CRXSCall *c = self.calls[call.UUID];

    if (call.hasEnded) {
        if (c) {
            [self.calls removeObjectForKey:call.UUID];
            if (c.recording) [self finishCall:c];
        }
        return;
    }
    if (!call.hasConnected || c) return;

    c = [CRXSCall new];
    c.uuid = call.UUID;
    c.outgoing = call.isOutgoing;
    self.calls[call.UUID] = c;
    [self beginCall:c attempt:0];
}

- (void)beginCall:(CRXSCall *)c attempt:(int)attempt {
    if (!self.calls[c.uuid]) return; // đã cúp máy
    if (![self fillInfo:c] && attempt < 3) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 300 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
            [self beginCall:c attempt:attempt + 1];
        });
        return;
    }
    if (!c.bundleID) c.bundleID = @"telephony";

    // Đã có cuộc khác đang ghi (gọi chờ) -> bản ghi đang chạy sẽ bao luôn
    for (CRXSCall *o in self.calls.allValues) if (o.recording) return;

    NSString *why = nil;
    if (![self shouldRecord:c reason:&why]) {
        CRXSLog(@"bỏ qua %@ (%@): %@", c.name, c.bundleID, why);
        return;
    }
    c.recording = YES;
    c.startMs = [NSDate date].timeIntervalSince1970 * 1000.0;
    NSString *n = [c.bundleID isEqualToString:@"telephony"]
                      ? @CRXS_N_START_TEL
                      : [@CRXS_N_START_APP stringByAppendingString:c.bundleID];
    CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
                                         (__bridge CFStringRef)n, NULL, NULL, YES);
    CRXSLog(@"GHI %@ <%@> nguồn %@ (%@)", c.name, c.number, c.bundleID, why);
}

- (void)finishCall:(CRXSCall *)c {
    CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
                                         CFSTR(CRXS_N_STOP), NULL, NULL, YES);
    double endMs = [NSDate date].timeIntervalSince1970 * 1000.0;
    // Chờ tiến trình bắt âm thanh đóng file
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 1500 * NSEC_PER_MSEC), self.work, ^{
        @autoreleasepool { [self assemble:c endMs:endMs]; }
    });
}

#pragma mark - Tìm file thô

- (NSArray<NSString *> *)rawDirsFor:(CRXSCall *)c {
    NSMutableArray *dirs = [NSMutableArray arrayWithObjects:CRXS_ROOT_DIR @"/tmp", @"/var/tmp/crxs", nil];
    glob_t g;
    if (glob("/private/var/folders/*/*/T/crxs", 0, NULL, &g) == 0) {
        for (size_t i = 0; i < g.gl_pathc; i++) {
            BOOL isDir = NO;
            NSString *d = @(g.gl_pathv[i]);
            if ([NSFileManager.defaultManager fileExistsAtPath:d isDirectory:&isDir] && isDir) [dirs addObject:d];
        }
        globfree(&g);
    }
    if (![c.bundleID isEqualToString:@"telephony"]) {
        Class LSAP = NSClassFromString(@"LSApplicationProxy");
        id proxy = [LSAP respondsToSelector:@selector(applicationProxyForIdentifier:)]
                       ? [LSAP performSelector:@selector(applicationProxyForIdentifier:) withObject:c.bundleID] : nil;
        NSURL *data = CRXSValue(proxy, @"dataContainerURL");
        if (data) [dirs addObject:[data.path stringByAppendingPathComponent:@"tmp/crxs"]];
    }
    return dirs;
}

- (NSArray<CRXSRaw *> *)collectRaw:(CRXSCall *)c endMs:(double)endMs {
    NSMutableArray *out = [NSMutableArray array];
    NSFileManager *fm = NSFileManager.defaultManager;
    for (NSString *dir in [self rawDirsFor:c]) {
        for (NSString *f in [fm contentsOfDirectoryAtPath:dir error:nil]) {
            if (![f hasPrefix:CRXS_RAW_PREFIX] || ![f hasSuffix:@".caf"]) continue;
            // crxs_<tagMs>_<pid>_<idx>_k<kind>.caf
            NSArray *parts = [[f stringByDeletingPathExtension] componentsSeparatedByString:@"_"];
            if (parts.count < 5) continue;
            double tag = [parts[1] doubleValue];
            NSString *full = [dir stringByAppendingPathComponent:f];
            if (tag < c.startMs - 5000 || tag > endMs) {
                // file mồ côi quá 1 ngày thì xoá
                NSDate *m = [fm attributesOfItemAtPath:full error:nil].fileModificationDate;
                if (m && -m.timeIntervalSinceNow > 86400) [fm removeItemAtPath:full error:nil];
                continue;
            }
            CRXSRaw *r = [CRXSRaw new];
            r.path = full;
            r.tagMs = tag;
            r.kind = [[parts.lastObject substringFromIndex:1] intValue];
            [self analyze:r];
            [out addObject:r];
        }
    }
    return out;
}

// Đo độ dài & độ lớn (RMS) của một luồng
- (void)analyze:(CRXSRaw *)r {
    ExtAudioFileRef f = NULL;
    if (ExtAudioFileOpenURL((__bridge CFURLRef)[NSURL fileURLWithPath:r.path], &f) != noErr) return;
    AudioStreamBasicDescription cf = [self floatMono:8000];
    ExtAudioFileSetProperty(f, kExtAudioFileProperty_ClientDataFormat, sizeof(cf), &cf);
    const UInt32 N = kChunk;
    float buf[kChunk];
    double sum = 0; UInt64 total = 0;
    while (1) {
        AudioBufferList abl = { 1, { { 1, (UInt32)(N * sizeof(float)), buf } } };
        UInt32 frames = N;
        if (ExtAudioFileRead(f, &frames, &abl) != noErr || frames == 0) break;
        for (UInt32 i = 0; i < frames; i++) sum += buf[i] * buf[i];
        total += frames;
    }
    ExtAudioFileDispose(f);
    r.seconds = total / 8000.0;
    r.rms = total ? sqrt(sum / total) : 0;
}

- (AudioStreamBasicDescription)floatMono:(double)rate {
    AudioStreamBasicDescription d = {0};
    d.mSampleRate = rate;
    d.mFormatID = kAudioFormatLinearPCM;
    d.mFormatFlags = kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked;
    d.mChannelsPerFrame = 1;
    d.mBitsPerChannel = 32;
    d.mBytesPerFrame = d.mBytesPerPacket = 4;
    d.mFramesPerPacket = 1;
    return d;
}

#pragma mark - Chọn luồng thông minh

- (NSArray<CRXSRaw *> *)selectStreams:(NSArray<CRXSRaw *> *)all callSeconds:(double)callSec {
    const double kSilence = 0.0018; // ≈ -55 dBFS
    NSMutableArray *audible = [NSMutableArray array];
    for (CRXSRaw *r in all) if (r.seconds >= 1.0 && r.rms > kSilence) [audible addObject:r];

    if (!CRXSPrefBool(CRXSPrefs(), kSmartFilter, YES)) return audible;

    // Luồng cuộc gọi kéo dài gần suốt cuộc gọi; âm báo, nhạc chuông thì ngắn
    NSMutableArray *longEnough = [NSMutableArray array];
    for (CRXSRaw *r in audible)
        if (callSec < 20 || r.seconds >= callSec * 0.4) [longEnough addObject:r];
    if (!longEnough.count) longEnough = audible;

    // Ưu tiên mic/loa của AU vào-ra; sau đó AudioUnitProcess; cuối cùng AudioConverter
    for (NSArray *kinds in @[@[@0, @1], @[@3], @[@2]]) {
        NSMutableArray *pick = [NSMutableArray array];
        for (CRXSRaw *r in longEnough) if ([kinds containsObject:@(r.kind)]) [pick addObject:r];
        if (!pick.count) continue;
        // Mỗi chiều (mic/loa) giữ luồng "nặng" nhất để tránh tiếng vọng do trùng
        [pick sortUsingComparator:^NSComparisonResult(CRXSRaw *a, CRXSRaw *b) {
            double wa = a.rms * a.seconds, wb = b.rms * b.seconds;
            return wa > wb ? NSOrderedAscending : (wa < wb ? NSOrderedDescending : NSOrderedSame);
        }];
        NSMutableArray *keep = [NSMutableArray array];
        NSMutableSet *seenKinds = [NSMutableSet set];
        for (CRXSRaw *r in pick) {
            if (kinds.count > 1) {
                if ([seenKinds containsObject:@(r.kind)]) continue;
                [seenKinds addObject:@(r.kind)];
            }
            [keep addObject:r];
            if (keep.count == 2) break;
        }
        return keep;
    }
    return longEnough;
}

#pragma mark - Trộn & mã hoá AAC

- (BOOL)mix:(NSArray<CRXSRaw *> *)streams to:(NSString *)outPath {
    NSUInteger n = streams.count;
    ExtAudioFileRef in[8] = {0};
    UInt64 pad[8] = {0};
    n = MIN(n, 8);
    double minTag = DBL_MAX;
    for (CRXSRaw *r in streams) minTag = MIN(minTag, r.tagMs);

    AudioStreamBasicDescription cf = [self floatMono:kOutRate];
    double sumSq = 0;
    for (NSUInteger i = 0; i < n; i++) {
        CRXSRaw *r = streams[i];
        if (ExtAudioFileOpenURL((__bridge CFURLRef)[NSURL fileURLWithPath:r.path], &in[i]) != noErr) in[i] = NULL;
        else ExtAudioFileSetProperty(in[i], kExtAudioFileProperty_ClientDataFormat, sizeof(cf), &cf);
        pad[i] = (UInt64)((r.tagMs - minTag) / 1000.0 * kOutRate); // canh thời điểm giữa các tiến trình
        sumSq += r.rms * r.rms;
    }

    // Tăng âm thông minh: đưa về ~-20 dBFS, giới hạn x6, có limiter mềm
    double gain = 1.0;
    if (CRXSPrefBool(CRXSPrefs(), kVoiceBoost, YES) && sumSq > 0)
        gain = fmin(6.0, fmax(1.0, 0.1 / sqrt(sumSq)));

    AudioStreamBasicDescription aac = {0};
    aac.mSampleRate = kOutRate;
    aac.mFormatID = kAudioFormatMPEG4AAC;
    aac.mChannelsPerFrame = 1;
    ExtAudioFileRef out = NULL;
    [NSFileManager.defaultManager removeItemAtPath:outPath error:nil];
    OSStatus st = ExtAudioFileCreateWithURL((__bridge CFURLRef)[NSURL fileURLWithPath:outPath],
                                            kAudioFileM4AType, &aac, NULL, kAudioFileFlags_EraseFile, &out);
    if (st != noErr) { CRXSLog(@"tạo m4a lỗi %d", (int)st); goto fail; }
    ExtAudioFileSetProperty(out, kExtAudioFileProperty_ClientDataFormat, sizeof(cf), &cf);
    {
        AudioConverterRef conv = NULL; UInt32 sz = sizeof(conv);
        if (ExtAudioFileGetProperty(out, kExtAudioFileProperty_AudioConverter, &sz, &conv) == noErr && conv) {
            UInt32 br = 48000;
            AudioConverterSetProperty(conv, kAudioConverterEncodeBitRate, sizeof(br), &br);
            CFArrayRef cfg = NULL;
            ExtAudioFileSetProperty(out, kExtAudioFileProperty_ConverterConfig, sizeof(cfg), &cfg);
        }
    }

    {
        const UInt32 N = kChunk;
        float mixbuf[kChunk], tmp[kChunk];
        BOOL alive[8];
        for (NSUInteger i = 0; i < n; i++) alive[i] = in[i] != NULL;
        while (1) {
            memset(mixbuf, 0, sizeof(mixbuf));
            UInt32 produced = 0;
            BOOL any = NO;
            for (NSUInteger i = 0; i < n; i++) {
                if (!alive[i]) continue;
                any = YES;
                UInt32 off = 0;
                if (pad[i]) { off = (UInt32)MIN((UInt64)N, pad[i]); pad[i] -= off; }
                UInt32 want = N - off, got = want;
                if (want) {
                    AudioBufferList abl = { 1, { { 1, (UInt32)(want * sizeof(float)), tmp } } };
                    if (ExtAudioFileRead(in[i], &got, &abl) != noErr || got == 0) { alive[i] = NO; got = 0; }
                    for (UInt32 k = 0; k < got; k++) mixbuf[off + k] += tmp[k];
                }
                produced = MAX(produced, off + got);
            }
            if (!any || produced == 0) break;
            for (UInt32 k = 0; k < produced; k++) {
                float y = mixbuf[k] * gain;
                if (fabsf(y) > 0.9f) y = copysignf(0.9f + 0.1f * tanhf((fabsf(y) - 0.9f) * 10.0f), y);
                mixbuf[k] = y;
            }
            AudioBufferList ob = { 1, { { 1, (UInt32)(produced * sizeof(float)), mixbuf } } };
            if (ExtAudioFileWrite(out, produced, &ob) != noErr) break;
        }
    }
    ExtAudioFileDispose(out);
    for (NSUInteger i = 0; i < n; i++) if (in[i]) ExtAudioFileDispose(in[i]);
    return YES;
fail:
    for (NSUInteger i = 0; i < n; i++) if (in[i]) ExtAudioFileDispose(in[i]);
    return NO;
}

#pragma mark - Hoàn tất một cuộc gọi

- (void)assemble:(CRXSCall *)c endMs:(double)endMs {
    NSDictionary *p = CRXSPrefs();
    NSFileManager *fm = NSFileManager.defaultManager;
    double callSec = (endMs - c.startMs) / 1000.0;
    NSArray<CRXSRaw *> *raw = [self collectRaw:c endMs:endMs];
    BOOL keepRaw = CRXSPrefBool(p, kDebugKeepRaw, NO);
    NSString *recID = [NSUUID UUID].UUIDString;

    void (^disposeRaw)(void) = ^{
        NSString *dst = [CRXS_RAW_DIR stringByAppendingPathComponent:recID];
        if (keepRaw) [fm createDirectoryAtPath:dst withIntermediateDirectories:YES attributes:nil error:nil];
        for (CRXSRaw *r in raw) {
            if (keepRaw) [fm moveItemAtPath:r.path toPath:[dst stringByAppendingPathComponent:r.path.lastPathComponent] error:nil];
            else [fm removeItemAtPath:r.path error:nil];
        }
    };

    for (CRXSRaw *r in raw)
        CRXSLog(@"  luồng k%d %.1fs rms=%.4f %@", r.kind, r.seconds, r.rms, r.path.lastPathComponent);

    if (callSec < CRXSPrefInt(p, kMinDuration, 3)) {
        CRXSLog(@"cuộc gọi %.1fs ngắn hơn ngưỡng, bỏ", callSec);
        disposeRaw(); return;
    }
    NSArray *sel = [self selectStreams:raw callSeconds:callSec];
    if (!sel.count) {
        CRXSLog(@"không tìm thấy luồng âm thanh hợp lệ (%lu file thô)", (unsigned long)raw.count);
        disposeRaw(); return;
    }

    NSDate *date = [NSDate dateWithTimeIntervalSince1970:c.startMs / 1000.0];
    NSDateFormatter *df = [NSDateFormatter new];
    df.dateFormat = @"yyyyMMdd_HHmmss";
    NSString *who = CRXSDigits(c.number).length ? CRXSDigits(c.number) : @"voip";
    NSString *file = [NSString stringWithFormat:@"%@_%@.m4a", [df stringFromDate:date], who];
    NSString *outPath = [CRXS_REC_DIR stringByAppendingPathComponent:file];

    if (![self mix:sel to:outPath]) { disposeRaw(); return; }
    disposeRaw();

    unsigned long long size = [fm attributesOfItemAtPath:outPath error:nil].fileSize;
    NSMutableArray *idx = CRXSLoadIndex(); // luôn đọc lại: app có thể vừa sửa
    [idx insertObject:[@{ rID: recID, rFile: file, rName: c.name ?: @"",
                          rNumber: c.number ?: @"", rSource: c.bundleID ?: @"telephony",
                          rOutgoing: @(c.outgoing), rDate: date, rDuration: @(round(callSec)),
                          rSize: @(size), rStarred: @NO, rNote: @"" } mutableCopy] atIndex:0];
    CRXSSaveIndex(idx);
    CRXSLog(@"đã lưu %@ (%.0fs, %llu bytes, %lu luồng)", file, callSec, size, (unsigned long)sel.count);
    [self applyRetention];
    CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
                                         CFSTR(CRXS_N_UPDATED), NULL, NULL, YES);
}

#pragma mark - Tự dọn dẹp

- (void)applyRetention { CRXSApplyRetention(); }

@end
