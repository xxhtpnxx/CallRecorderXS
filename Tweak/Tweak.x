// Tweak.x — một dylib, nhiều vai trò tuỳ tiến trình:
//   SpringBoard            : theo dõi cuộc gọi, áp luật, trộn & lưu bản ghi (CRXSController)
//   mediaserverd/audiomxd  : bắt âm thanh cuộc gọi di động
//   Zalo/Messenger/...     : bắt âm thanh cuộc gọi VoIP ngay trong app

#import <AudioToolbox/AudioToolbox.h>
#import "CRXSShared.h"
#import "CRXSCapture.h"
#import "CRXSController.h"

#pragma mark - Bọc render callback (giọng bên kia, bus 0)

typedef struct {
    AURenderCallback proc;
    void *refCon;
    AudioUnit unit;
} CRXSCallbackBox;

static OSStatus CRXSRenderTrampoline(void *inRefCon, AudioUnitRenderActionFlags *flags,
                                     const AudioTimeStamp *ts, UInt32 bus, UInt32 frames,
                                     AudioBufferList *io) {
    CRXSCallbackBox *box = (CRXSCallbackBox *)inRefCon;
    OSStatus st = box->proc ? box->proc(box->refCon, flags, ts, bus, frames, io) : noErr;
    if (st == noErr && CRXSIsRecording() && !(flags && (*flags & kAudioUnitRenderAction_OutputIsSilence)))
        CRXSCaptureUnit(box->unit, CRXSKindSpeaker, frames, io);
    return st;
}

%group IOUnits

%hookf(OSStatus, AudioUnitSetProperty, AudioUnit unit, AudioUnitPropertyID pid, AudioUnitScope scope,
       AudioUnitElement el, const void *data, UInt32 size) {
    if (pid == kAudioUnitProperty_SetRenderCallback && scope == kAudioUnitScope_Input && el == 0 &&
        data && size >= sizeof(AURenderCallbackStruct)) {
        const AURenderCallbackStruct *orig = (const AURenderCallbackStruct *)data;
        if (orig->inputProc && orig->inputProc != CRXSRenderTrampoline) {
            CRXSCallbackBox *box = calloc(1, sizeof(CRXSCallbackBox)); // sống cùng AU, rò rỉ rất nhỏ
            box->proc = orig->inputProc;
            box->refCon = orig->inputProcRefCon;
            box->unit = unit;
            AURenderCallbackStruct mine = { CRXSRenderTrampoline, box };
            return %orig(unit, pid, scope, el, &mine, sizeof(mine));
        }
    }
    return %orig;
}

// Giọng mình: app/daemon kéo dữ liệu micro qua AudioUnitRender trên bus 1
%hookf(OSStatus, AudioUnitRender, AudioUnit unit, AudioUnitRenderActionFlags *flags,
       const AudioTimeStamp *ts, UInt32 bus, UInt32 frames, AudioBufferList *io) {
    OSStatus st = %orig;
    if (st == noErr && bus == 1 && CRXSIsRecording())
        CRXSCaptureUnit(unit, CRXSKindMic, frames, io);
    return st;
}

%end

#pragma mark - IOProc thiết bị (tầng phần cứng, giống AudioRecorder)

#include <dlfcn.h>
#include <mach/mach_time.h>

// AudioHardware.h chỉ có trên macOS — khai báo tay
typedef OSStatus (*CRXSDeviceIOProc)(UInt32 dev, const AudioTimeStamp *now, const AudioBufferList *inData,
                                     const AudioTimeStamp *inTime, AudioBufferList *outData,
                                     const AudioTimeStamp *outTime, void *client);
typedef OSStatus (*CRXSCreateIOProcFn)(UInt32 dev, CRXSDeviceIOProc proc, void *client, CRXSDeviceIOProc *outID);

typedef struct {
    CRXSDeviceIOProc proc;
    void *client;
    UInt32 dev;
    int armed;
    double t0Sample;
    uint64_t t0Host;
    double rate;
} __attribute__((aligned(16))) CRXSIOBox;

static double gHostToSec;
static CRXSCreateIOProcFn gOrigCreateIOProc;

static double CRXSSnapRate(double r) {
    static const double std[] = { 8000, 11025, 12000, 16000, 22050, 24000, 32000, 44100, 48000, 88200, 96000 };
    double best = 0, bd = 1e9;
    for (unsigned i = 0; i < sizeof(std) / sizeof(std[0]); i++) {
        double d = fabs(r - std[i]) / std[i];
        if (d < bd) { bd = d; best = std[i]; }
    }
    return bd < 0.03 ? best : 0;
}

static OSStatus CRXSIOTrampoline(UInt32 dev, const AudioTimeStamp *now, const AudioBufferList *inData,
                                 const AudioTimeStamp *inTime, AudioBufferList *outData,
                                 const AudioTimeStamp *outTime, void *client) {
    CRXSIOBox *box = (CRXSIOBox *)client;
    OSStatus st = box->proc ? box->proc(dev, now, inData, inTime, outData, outTime, box->client) : noErr;
    if (!CRXSIsRecording()) { box->armed = 0; box->rate = 0; return st; }
    if (box->rate == 0) {
        // Ước lượng tần số từ đồng hồ của chính IOProc (không gọi API HAL trong luồng realtime)
        if (!now || (now->mFlags & (kAudioTimeStampSampleTimeValid | kAudioTimeStampHostTimeValid)) !=
                        (kAudioTimeStampSampleTimeValid | kAudioTimeStampHostTimeValid)) return st;
        if (!box->armed) { box->armed = 1; box->t0Sample = now->mSampleTime; box->t0Host = now->mHostTime; return st; }
        double dt = (double)(now->mHostTime - box->t0Host) * gHostToSec;
        if (dt < 0.3) return st;
        double r = CRXSSnapRate((now->mSampleTime - box->t0Sample) / dt);
        if (r == 0) { box->armed = 0; return st; }
        box->rate = r;
    }
    if (inData) CRXSCaptureDevice((void *)box, CRXSKindDevIn, box->rate, inData);
    if (outData) CRXSCaptureDevice((void *)box, CRXSKindDevOut, box->rate, outData);
    return st;
}

static OSStatus CRXSHookCreateIOProc(UInt32 dev, CRXSDeviceIOProc proc, void *client, CRXSDeviceIOProc *outID) {
    if (!proc || proc == CRXSIOTrampoline) return gOrigCreateIOProc(dev, proc, client, outID);
    CRXSIOBox *box = NULL;
    if (posix_memalign((void **)&box, 16, sizeof(CRXSIOBox)) != 0 || !box) return gOrigCreateIOProc(dev, proc, client, outID);
    memset(box, 0, sizeof(*box));
    box->proc = proc; box->client = client; box->dev = dev;
    OSStatus st = gOrigCreateIOProc(dev, CRXSIOTrampoline, box, outID);
    if (st != noErr) free(box);
    else CRXSLog(@"bọc IOProc thiết bị %u", (unsigned)dev);
    return st;
}

typedef void (^CRXSDeviceIOBlock)(const AudioTimeStamp *now, const AudioBufferList *inData, const AudioTimeStamp *inTime,
                                  AudioBufferList *outData, const AudioTimeStamp *outTime);
typedef OSStatus (*CRXSCreateIOBlockFn)(CRXSDeviceIOProc *outID, UInt32 dev, dispatch_queue_t q, CRXSDeviceIOBlock block);
static CRXSCreateIOBlockFn gOrigCreateIOBlock;

static OSStatus CRXSHookCreateIOBlock(CRXSDeviceIOProc *outID, UInt32 dev, dispatch_queue_t q, CRXSDeviceIOBlock block) {
    if (!block) return gOrigCreateIOBlock(outID, dev, q, block);
    CRXSIOBox *box = NULL;
    if (posix_memalign((void **)&box, 16, sizeof(CRXSIOBox)) != 0 || !box) return gOrigCreateIOBlock(outID, dev, q, block);
    memset(box, 0, sizeof(*box));
    box->dev = dev;
    CRXSDeviceIOBlock orig = [block copy];
    CRXSDeviceIOBlock mine = ^(const AudioTimeStamp *now, const AudioBufferList *inData, const AudioTimeStamp *inTime,
                               AudioBufferList *outData, const AudioTimeStamp *outTime) {
        orig(now, inData, inTime, outData, outTime);
        // dùng lại trampoline với proc = NULL: chỉ ghi, không gọi lại
        CRXSIOTrampoline(dev, now, inData, inTime, outData, outTime, box);
    };
    OSStatus st = gOrigCreateIOBlock(outID, dev, q, mine);
    if (st == noErr) CRXSLog(@"bọc IOBlock thiết bị %u", (unsigned)dev);
    return st;
}

static void CRXSInstallDeviceIO(void) {
    mach_timebase_info_data_t tb; mach_timebase_info(&tb);
    gHostToSec = (double)tb.numer / tb.denom / 1e9;
    void *sym = dlsym(RTLD_DEFAULT, "AudioDeviceCreateIOProcID");
    if (sym) MSHookFunction(sym, (void *)CRXSHookCreateIOProc, (void **)&gOrigCreateIOProc);
    void *sym2 = dlsym(RTLD_DEFAULT, "AudioDeviceCreateIOProcIDWithBlock");
    if (sym2) MSHookFunction(sym2, (void *)CRXSHookCreateIOBlock, (void **)&gOrigCreateIOBlock);
    CRXSLog(@"đã cài hook IOProc thiết bị (%s)", sym2 ? "proc+block" : "proc");
}

%group UnitLife

// iOS huỷ AudioUnit -> đóng luồng ghi của nó trước khi bộ nhớ bị giải phóng
%hookf(OSStatus, AudioComponentInstanceDispose, AudioComponentInstance inst) {
    CRXSUnitDisposed((void *)inst);
    return %orig;
}

%end

%group DaemonProcess

%hookf(OSStatus, AudioUnitProcess, AudioUnit unit, AudioUnitRenderActionFlags *flags,
       const AudioTimeStamp *ts, UInt32 frames, AudioBufferList *io) {
    OSStatus st = %orig;
    if (st == noErr && CRXSIsRecording()) CRXSCaptureUnit(unit, CRXSKindProcess, frames, io);
    return st;
}

%end

%group DaemonConverter

%hookf(OSStatus, AudioConverterNew, const AudioStreamBasicDescription *src,
       const AudioStreamBasicDescription *dst, AudioConverterRef *out) {
    OSStatus st = %orig;
    if (st == noErr && out && *out) CRXSConverterRegister(*out, dst);
    return st;
}

%hookf(OSStatus, AudioConverterNewSpecific, const AudioStreamBasicDescription *src,
       const AudioStreamBasicDescription *dst, UInt32 n, const AudioClassDescription *cls,
       AudioConverterRef *out) {
    OSStatus st = %orig;
    if (st == noErr && out && *out) CRXSConverterRegister(*out, dst);
    return st;
}

%hookf(OSStatus, AudioConverterDispose, AudioConverterRef conv) {
    CRXSConverterUnregister(conv);
    return %orig;
}

%hookf(OSStatus, AudioConverterConvertComplexBuffer, AudioConverterRef conv, UInt32 frames,
       const AudioBufferList *inData, AudioBufferList *outData) {
    OSStatus st = %orig;
    if (st == noErr && CRXSIsRecording()) CRXSCaptureConverter(conv, frames, outData);
    return st;
}

%hookf(OSStatus, AudioConverterFillComplexBuffer, AudioConverterRef conv,
       AudioConverterComplexInputDataProc proc, void *userData, UInt32 *ioPackets,
       AudioBufferList *outData, AudioStreamPacketDescription *outDesc) {
    OSStatus st = %orig;
    if (st == noErr && CRXSIsRecording() && ioPackets && *ioPackets)
        CRXSCaptureConverter(conv, *ioPackets, outData); // PCM: 1 packet = 1 frame
    return st;
}

%end

%ctor {
    @autoreleasepool {
        NSString *bid = NSBundle.mainBundle.bundleIdentifier;
        NSString *exe = NSProcessInfo.processInfo.processName;

        if ([bid isEqualToString:@"com.apple.springboard"]) {
            [[CRXSController shared] start];
            return;
        }

        BOOL daemon = [exe isEqualToString:@"mediaserverd"] || [exe isEqualToString:@"audiomxd"];
        CRXSCaptureInit(daemon, bid);

        // Daemon có sandbox, có thể không đọc được prefs -> mặc định 1|2. App VoIP: chỉ AudioUnit IO.
        NSInteger mask = daemon ? CRXSPrefInt(CRXSPrefs(), kDaemonHooks, 3) : 1;
        if (mask & 3) { %init(UnitLife); }
        if (mask & 1) { %init(IOUnits); }
        if (mask & 2) { %init(DaemonProcess); }
        if (mask & 4) { %init(DaemonConverter); }
        // Tầng phần cứng (mic thật + loa thật) — mặc định bật trong daemon
        if (daemon && CRXSPrefBool(CRXSPrefs(), kDeviceIO, YES)) CRXSInstallDeviceIO();
    }
}
