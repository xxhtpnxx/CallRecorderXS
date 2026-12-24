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
    }
}
