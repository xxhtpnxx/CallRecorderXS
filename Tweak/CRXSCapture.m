// CRXSCapture.m — ghi các luồng PCM ra file .caf, an toàn với luồng realtime
//
// Nguyên tắc:
//  - Luồng audio (realtime) chỉ tra bảng slot bằng atomic và gọi ExtAudioFileWriteAsync
//    (hàm này được Apple thiết kế để gọi từ render thread).
//  - Mở/đóng file, đọc format luôn làm trên hàng đợi nền gQ.
//  - Mỗi (đối tượng audio, loại) = 1 luồng = 1 file. SpringBoard sẽ lọc & trộn.

#import "CRXSCapture.h"
#import "CRXSShared.h"
#include <stdatomic.h>
#include <unistd.h>
#include <mach/mach_time.h>

#define kMaxSlots 32
#define kMaxAuxFiles 24     // giới hạn chỉ cho luồng phụ (process/converter); mic/loa luôn được ghi
#define kMaxConv  64

enum { kSlotEmpty = 0, kSlotPending, kSlotReady, kSlotIgnored, kSlotDone };

typedef struct {
    _Atomic uintptr_t key;      // (pointer | kind), 0 = trống
    _Atomic int state;
    ExtAudioFileRef file;
    _Atomic uint64_t lastWrite;   // mach_absolute_time lần ghi cuối
    int kind;
} CRXSSlot;

typedef struct {
    _Atomic uintptr_t conv;
    AudioStreamBasicDescription dst;
} CRXSConv;

static CRXSSlot gSlots[kMaxSlots];
static CRXSConv gConvs[kMaxConv];
static _Atomic bool gRecording;
static _Atomic uint32_t gGeneration;
static dispatch_queue_t gQ;
static NSString *gOutDir;
static NSString *gSessionTag;
static BOOL gIsDaemon;
static _Atomic int gOpenFiles;

bool CRXSIsRecording(void) { return atomic_load_explicit(&gRecording, memory_order_relaxed); }

#pragma mark - Thư mục ghi tạm

static BOOL CRXSDirWritable(NSString *dir) {
    NSFileManager *fm = NSFileManager.defaultManager;
    [fm createDirectoryAtPath:dir withIntermediateDirectories:YES
                   attributes:@{NSFilePosixPermissions: @0777} error:nil];
    NSString *probe = [dir stringByAppendingPathComponent:@".probe"];
    BOOL ok = [@"1" writeToFile:probe atomically:NO encoding:NSUTF8StringEncoding error:nil];
    [fm removeItemAtPath:probe error:nil];
    return ok;
}

static NSString *CRXSPickOutDir(void) {
    NSMutableArray *cands = [NSMutableArray array];
    if (gIsDaemon) {
        [cands addObject:CRXS_ROOT_DIR @"/tmp"];
        [cands addObject:@"/var/tmp/crxs"];
    }
    // App VoIP bị sandbox: chỉ ghi được trong container; SpringBoard sẽ tự vào lấy.
    [cands addObject:[NSTemporaryDirectory() stringByAppendingPathComponent:@"crxs"]];
    for (NSString *d in cands) if (CRXSDirWritable(d)) return d;
    return nil;
}

#pragma mark - Định dạng

static BOOL CRXSFormatUsable(const AudioStreamBasicDescription *f) {
    return f->mFormatID == kAudioFormatLinearPCM && f->mSampleRate >= 4000 &&
           f->mSampleRate <= 192000 && f->mChannelsPerFrame >= 1 &&
           f->mChannelsPerFrame <= 8 && f->mBytesPerFrame > 0;
}

static BOOL CRXSUnitIsIO(AudioUnit unit) {
    AudioComponentDescription d = {0};
    if (AudioComponentGetDescription(AudioComponentInstanceGetComponent(unit), &d) != noErr) return NO;
    return d.componentType == kAudioUnitType_Output &&
           (d.componentSubType == kAudioUnitSubType_VoiceProcessingIO ||
            d.componentSubType == kAudioUnitSubType_RemoteIO);
}

static BOOL CRXSFormatForUnit(AudioUnit unit, CRXSKind kind, AudioStreamBasicDescription *out) {
    AudioUnitScope scope; AudioUnitElement el;
    switch (kind) {
        case CRXSKindMic:     scope = kAudioUnitScope_Output; el = 1; break;
        case CRXSKindSpeaker: scope = kAudioUnitScope_Input;  el = 0; break;
        default:              scope = kAudioUnitScope_Output; el = 0; break;
    }
    UInt32 sz = sizeof(*out);
    return AudioUnitGetProperty(unit, kAudioUnitProperty_StreamFormat, scope, el, out, &sz) == noErr;
}

#pragma mark - Slot

// Mỗi lần iOS huỷ một AudioUnit, tăng bộ đếm của địa chỉ đó; khi địa chỉ được dùng lại
// cho bộ xử lý mới thì định danh luồng (s<id>) khác đi, SpringBoard không gộp nhầm.
#define kMaxDisposed 128
static _Atomic uintptr_t gDispKey[kMaxDisposed];
static _Atomic int gDispCount[kMaxDisposed];

static int CRXSDisposeCount(uintptr_t p) {
    for (int i = 0; i < kMaxDisposed; i++) if (atomic_load(&gDispKey[i]) == p) return atomic_load(&gDispCount[i]);
    return 0;
}

static void CRXSBumpDispose(uintptr_t p) {
    for (int i = 0; i < kMaxDisposed; i++) if (atomic_load(&gDispKey[i]) == p) { atomic_fetch_add(&gDispCount[i], 1); return; }
    for (int i = 0; i < kMaxDisposed; i++) {
        uintptr_t z = 0;
        if (atomic_compare_exchange_strong(&gDispKey[i], &z, p)) { atomic_store(&gDispCount[i], 1); return; }
    }
}

static ExtAudioFileRef CRXSOpenFile(int idx, void *obj, CRXSKind kind, const AudioStreamBasicDescription *client) {
    if (!gOutDir) return NULL;
    // Thời điểm mở file thật (không phải đầu phiên) để canh đúng khi luồng mở muộn / mở lại.
    // s<id> = định danh đối tượng audio: các đoạn của cùng một luồng được SpringBoard gộp lại.
    long long nowMs = (long long)([NSDate date].timeIntervalSince1970 * 1000);
    NSString *name = [NSString stringWithFormat:@"%@%lld_%d_%02d_s%lx_k%d.caf",
                      CRXS_RAW_PREFIX, nowMs, getpid(), idx,
                      (unsigned long)((uintptr_t)obj ^ ((uintptr_t)CRXSDisposeCount((uintptr_t)obj) << 44)), (int)kind];
    NSURL *url = [NSURL fileURLWithPath:[gOutDir stringByAppendingPathComponent:name]];

    AudioStreamBasicDescription ff = {0};
    ff.mSampleRate       = client->mSampleRate;
    ff.mFormatID         = kAudioFormatLinearPCM;
    ff.mFormatFlags      = kLinearPCMFormatFlagIsFloat | kLinearPCMFormatFlagIsPacked;   // float: không cắt đỉnh
    ff.mChannelsPerFrame = 1;                 // thoại: mono là đủ, file nhỏ
    ff.mBitsPerChannel   = 32;
    ff.mBytesPerFrame    = 4;
    ff.mBytesPerPacket   = 4;
    ff.mFramesPerPacket  = 1;

    ExtAudioFileRef f = NULL;
    if (ExtAudioFileCreateWithURL((__bridge CFURLRef)url, kAudioFileCAFType, &ff, NULL,
                                  kAudioFileFlags_EraseFile, &f) != noErr) return NULL;
    if (ExtAudioFileSetProperty(f, kExtAudioFileProperty_ClientDataFormat,
                                sizeof(*client), client) != noErr) {
        ExtAudioFileDispose(f);
        return NULL;
    }
    ExtAudioFileWriteAsync(f, 0, NULL); // khởi tạo bộ đệm async ngoài luồng realtime
    CRXSLog(@"mở luồng %@ (%.0f Hz, %u kênh)", name, client->mSampleRate, client->mChannelsPerFrame);
    return f;
}

static void CRXSPrepareSlot(int idx, void *obj, CRXSKind kind, const AudioStreamBasicDescription *known) {
    AudioStreamBasicDescription fmt = {0};
    BOOL hasFmt = NO;
    if (known) { fmt = *known; hasFmt = YES; }
    uint32_t gen = atomic_load(&gGeneration);

    dispatch_async(gQ, ^{
        CRXSSlot *s = &gSlots[idx];
        AudioStreamBasicDescription f = fmt;
        BOOL ok = hasFmt;   // định dạng luôn được lấy sẵn lúc AudioUnit còn sống (trong CRXSWrite)
        if (!ok || !CRXSFormatUsable(&f) || gen != atomic_load(&gGeneration) || !CRXSIsRecording()) {
            atomic_store(&s->state, kSlotIgnored);
            return;
        }
        BOOL aux = (kind == CRXSKindProcess || kind == CRXSKindConverter);
        if (aux && atomic_load(&gOpenFiles) >= kMaxAuxFiles) { atomic_store(&s->state, kSlotIgnored); return; }
        s->file = CRXSOpenFile(idx, obj, kind, &f);
        s->kind = kind;
        atomic_store(&s->lastWrite, mach_absolute_time());
        if (s->file && aux) atomic_fetch_add(&gOpenFiles, 1);
        atomic_store_explicit(&s->state, s->file ? kSlotReady : kSlotIgnored, memory_order_release);
    });
}

static void CRXSWrite(void *obj, CRXSKind kind, const AudioStreamBasicDescription *knownFmt,
                      UInt32 frames, const AudioBufferList *abl) {
    if (!CRXSIsRecording() || !obj || !abl || frames == 0 || abl->mNumberBuffers == 0 ||
        !abl->mBuffers[0].mData) return;
    uintptr_t key = ((uintptr_t)obj) | (uintptr_t)kind;   // con trỏ căn 16 byte, 4 bit thấp rảnh

    int freeIdx = -1;
    for (int i = 0; i < kMaxSlots; i++) {
        uintptr_t k = atomic_load_explicit(&gSlots[i].key, memory_order_acquire);
        if (k == key) {
            if (atomic_load_explicit(&gSlots[i].state, memory_order_acquire) == kSlotReady)
            {
                ExtAudioFileWriteAsync(gSlots[i].file, frames, abl);
                atomic_store_explicit(&gSlots[i].lastWrite, mach_absolute_time(), memory_order_relaxed);
            }
            return;
        }
        if (k == 0 && freeIdx < 0) freeIdx = i;
    }
    if (freeIdx < 0) return;
    uintptr_t expected = 0;
    if (atomic_compare_exchange_strong(&gSlots[freeIdx].key, &expected, key)) {
        atomic_store(&gSlots[freeIdx].state, kSlotPending);
        AudioStreamBasicDescription f;
        if (knownFmt) {
            f = *knownFmt;
        } else {
            // Đang ở trong lần render của chính AudioUnit này -> nó còn sống. Trước đây việc hỏi
            // định dạng được dời sang luồng nền; nếu iOS huỷ AudioUnit trong lúc chờ (rất hay xảy ra
            // lúc mới nhấc máy) thì mediaserverd crash (SIGBUS) và cuộc gọi bị rớt.
            AudioUnit unit = (AudioUnit)obj;
            BOOL needIO = (kind == CRXSKindMic || kind == CRXSKindSpeaker);
            BOOL ok = (!needIO || CRXSUnitIsIO(unit)) && CRXSFormatForUnit(unit, kind, &f);
            if (!ok) { atomic_store(&gSlots[freeIdx].state, kSlotIgnored); return; }
        }
        CRXSPrepareSlot(freeIdx, obj, kind, &f);
    }
}

void CRXSUnitDisposed(void *unit) {
    if (!unit) return;
    CRXSBumpDispose((uintptr_t)unit);
    for (int i = 0; i < kMaxSlots; i++) {
        CRXSSlot *s = &gSlots[i];
        uintptr_t k = atomic_load(&s->key);
        if (!k || (k & ~(uintptr_t)15) != (uintptr_t)unit) continue;
        int st = atomic_load(&s->state);
        if (st == kSlotReady) {
            int expected = kSlotReady;
            if (!atomic_compare_exchange_strong(&s->state, &expected, kSlotDone)) continue;
            ExtAudioFileRef f = s->file;
            int kind = s->kind;
            dispatch_async(gQ, ^{
                usleep(30 * 1000);
                if (s->file == f && f) {            // chưa bị phiên mới dùng lại slot
                    ExtAudioFileDispose(f);
                    s->file = NULL;
                    if (kind == CRXSKindProcess || kind == CRXSKindConverter) atomic_fetch_sub(&gOpenFiles, 1);
                    CRXSLog(@"đóng luồng #%02d k%d (AudioUnit bị huỷ)", i, kind);
                }
            });
        } else if (st == kSlotPending || st == kSlotIgnored) {
            atomic_store(&s->state, kSlotDone);
        }
    }
}

void CRXSCaptureUnit(AudioUnit unit, CRXSKind kind, UInt32 frames, const AudioBufferList *abl) {
    CRXSWrite((void *)unit, kind, NULL, frames, abl);
}

#pragma mark - IOProc thiết bị (giống cách AudioRecorder: lấy tiếng ở tầng phần cứng)

void CRXSCaptureDevice(void *obj, CRXSKind kind, double rate, const AudioBufferList *abl) {
    if (!abl || abl->mNumberBuffers == 0 || !abl->mBuffers[0].mData || rate < 4000) return;
    UInt32 ch = abl->mBuffers[0].mNumberChannels ?: 1;
    UInt32 frames = abl->mBuffers[0].mDataByteSize / (4 * ch);
    if (!frames) return;
    // Bộ đệm IOProc của HAL luôn là Float32 xen kẽ theo từng bộ đệm; chỉ lấy bộ đệm đầu
    AudioStreamBasicDescription f = {0};
    f.mSampleRate = rate;
    f.mFormatID = kAudioFormatLinearPCM;
    f.mFormatFlags = kLinearPCMFormatFlagIsFloat | kLinearPCMFormatFlagIsPacked;
    f.mChannelsPerFrame = ch;
    f.mBitsPerChannel = 32;
    f.mBytesPerFrame = 4 * ch;
    f.mBytesPerPacket = 4 * ch;
    f.mFramesPerPacket = 1;
    AudioBufferList one;
    one.mNumberBuffers = 1;
    one.mBuffers[0] = abl->mBuffers[0];
    CRXSWrite(obj, kind, &f, frames, &one);
}

#pragma mark - AudioConverter (daemon)

void CRXSConverterRegister(AudioConverterRef conv, const AudioStreamBasicDescription *dst) {
    if (!conv || !dst || !CRXSFormatUsable(dst)) return;
    for (int i = 0; i < kMaxConv; i++) {
        uintptr_t expected = 0;
        if (atomic_load(&gConvs[i].conv) == 0 &&
            atomic_compare_exchange_strong(&gConvs[i].conv, &expected, (uintptr_t)1)) {
            gConvs[i].dst = *dst;
            atomic_store_explicit(&gConvs[i].conv, (uintptr_t)conv, memory_order_release);
            return;
        }
    }
}

void CRXSConverterUnregister(AudioConverterRef conv) {
    for (int i = 0; i < kMaxConv; i++)
        if (atomic_load(&gConvs[i].conv) == (uintptr_t)conv) atomic_store(&gConvs[i].conv, 0);
}

void CRXSCaptureConverter(AudioConverterRef conv, UInt32 frames, const AudioBufferList *abl) {
    if (!CRXSIsRecording()) return;
    for (int i = 0; i < kMaxConv; i++) {
        if (atomic_load_explicit(&gConvs[i].conv, memory_order_acquire) == (uintptr_t)conv) {
            CRXSWrite((void *)conv, CRXSKindConverter, &gConvs[i].dst, frames, abl);
            return;
        }
    }
}

#pragma mark - Dọn luồng đã ngừng

static double CRXSSecondsSince(uint64_t t) {
    static mach_timebase_info_data_t tb;
    if (!tb.denom) mach_timebase_info(&tb);
    return (double)(mach_absolute_time() - t) * tb.numer / tb.denom / 1e9;
}

static void CRXSReapIdle(void) {
    for (int i = 0; i < kMaxSlots; i++) {
        CRXSSlot *s = &gSlots[i];
        if (atomic_load(&s->state) != kSlotReady || !s->file) continue;
        if (CRXSSecondsSince(atomic_load(&s->lastWrite)) < 1.5) continue;
        int expected = kSlotReady;
        if (!atomic_compare_exchange_strong(&s->state, &expected, kSlotDone)) continue;
        usleep(30 * 1000);              // để lần ghi đang dở (nếu có) xong
        ExtAudioFileDispose(s->file);
        s->file = NULL;
        if (s->kind == CRXSKindProcess || s->kind == CRXSKindConverter) atomic_fetch_sub(&gOpenFiles, 1);
        CRXSLog(@"đóng luồng ngừng #%02d k%d (sẽ mở đoạn mới nếu có tiếng lại)", i, s->kind);
        // Giải phóng slot: nếu luồng chạy lại (vd. mic khởi động lại lúc nhấc máy cuộc gọi đến)
        // thì mở file đoạn mới thay vì bỏ qua tới hết cuộc gọi. Đặt state trước, key sau.
        atomic_store(&s->state, kSlotEmpty);
        atomic_store(&s->key, 0);
    }
}

static void CRXSScheduleReaper(uint32_t gen) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), gQ, ^{
        if (!CRXSIsRecording() || gen != atomic_load(&gGeneration)) return;
        CRXSReapIdle();
        CRXSScheduleReaper(gen);
    });
}

#pragma mark - Phiên ghi

static void CRXSStartSession(void) {
    dispatch_async(gQ, ^{
        if (CRXSIsRecording()) return;
        gOutDir = CRXSPickOutDir();
        if (!gOutDir) { CRXSLog(@"không có thư mục ghi được"); return; }
        gSessionTag = [NSString stringWithFormat:@"%lld", (long long)([NSDate date].timeIntervalSince1970 * 1000)];
        atomic_fetch_add(&gGeneration, 1);
        atomic_store(&gRecording, true);
        CRXSScheduleReaper(atomic_load(&gGeneration));
        CRXSLog(@"bắt đầu ghi -> %@", gOutDir);
    });
}

static void CRXSStopSession(void) {
    dispatch_async(gQ, ^{
        if (!CRXSIsRecording()) return;
        atomic_store(&gRecording, false);
        atomic_fetch_add(&gGeneration, 1);
        usleep(300 * 1000); // đợi các render đang chạy kết thúc lần ghi cuối
        atomic_store(&gOpenFiles, 0);
        for (int i = 0; i < kMaxSlots; i++) {
            if ((atomic_load(&gSlots[i].state) == kSlotReady) && gSlots[i].file) {
                ExtAudioFileDispose(gSlots[i].file);
            }
            gSlots[i].file = NULL;
            atomic_store(&gSlots[i].state, kSlotEmpty);
            atomic_store(&gSlots[i].key, 0);
        }
        CRXSLog(@"dừng ghi");
    });
}

static void CRXSOnStart(CFNotificationCenterRef c, void *o, CFStringRef n, const void *obj, CFDictionaryRef u) { CRXSStartSession(); }
static void CRXSOnStop(CFNotificationCenterRef c, void *o, CFStringRef n, const void *obj, CFDictionaryRef u) { CRXSStopSession(); }

// SpringBoard hỏi "đã nạp tweak chưa?" -> dịch vụ âm thanh trả lời
static void CRXSOnPing(CFNotificationCenterRef c, void *o, CFStringRef n, const void *obj, CFDictionaryRef u) {
    NSString *name = [@"com.htpn.crxs.alive." stringByAppendingString:NSProcessInfo.processInfo.processName];
    CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(), (__bridge CFStringRef)name, NULL, NULL, true);
}

void CRXSCaptureInit(BOOL isDaemon, NSString *bundleID) {
    gIsDaemon = isDaemon;
    if (isDaemon) {
        CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(), NULL, CRXSOnPing, CFSTR("com.htpn.crxs.ping"),
                                        NULL, CFNotificationSuspensionBehaviorDeliverImmediately);
        CRXSOnPing(NULL, NULL, NULL, NULL, NULL);
    }
    gQ = dispatch_queue_create("com.htpn.crxs.capture", DISPATCH_QUEUE_SERIAL);
    CFNotificationCenterRef dc = CFNotificationCenterGetDarwinNotifyCenter();
    NSString *startName = isDaemon ? @CRXS_N_START_TEL
                                   : [@CRXS_N_START_APP stringByAppendingString:bundleID ?: @"?"];
    CFNotificationCenterAddObserver(dc, NULL, CRXSOnStart, (__bridge CFStringRef)startName, NULL,
                                    CFNotificationSuspensionBehaviorDeliverImmediately);
    CFNotificationCenterAddObserver(dc, NULL, CRXSOnStop, CFSTR(CRXS_N_STOP), NULL,
                                    CFNotificationSuspensionBehaviorDeliverImmediately);
}
