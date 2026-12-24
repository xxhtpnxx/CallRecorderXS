// CRXSCapture.h — bắt PCM trong tiến trình (daemon audio hoặc app VoIP)
#import <Foundation/Foundation.h>
#import <AudioToolbox/AudioToolbox.h>

typedef enum {
    CRXSKindMic       = 0,  // AudioUnitRender bus 1  (giọng mình)
    CRXSKindSpeaker   = 1,  // render callback bus 0  (giọng bên kia)
    CRXSKindConverter = 2,  // đầu ra AudioConverter trong daemon
    CRXSKindProcess   = 3,  // AudioUnitProcess (xử lý thoại trong daemon)
} CRXSKind;

void CRXSCaptureInit(BOOL isDaemon, NSString *bundleID);
bool CRXSIsRecording(void);

// Gọi từ luồng realtime — không cấp phát, không khoá.
void CRXSCaptureUnit(AudioUnit unit, CRXSKind kind, UInt32 frames, const AudioBufferList *abl);
void CRXSCaptureConverter(AudioConverterRef conv, UInt32 frames, const AudioBufferList *abl);

void CRXSConverterRegister(AudioConverterRef conv, const AudioStreamBasicDescription *dst);
void CRXSConverterUnregister(AudioConverterRef conv);
void CRXSUnitDisposed(void *unit);   // gọi khi iOS huỷ một AudioUnit
