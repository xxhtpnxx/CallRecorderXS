// CRXSShared.h — hằng số & tiện ích dùng chung cho tweak và app
#import <Foundation/Foundation.h>

#define CRXS_PREFS_PATH   @"/var/mobile/Library/Preferences/com.htpn.crxs.plist"
#define CRXS_ROOT_DIR     @"/var/mobile/Library/CallRecorderXS"
#define CRXS_REC_DIR      CRXS_ROOT_DIR @"/Recordings"
#define CRXS_RAW_DIR      CRXS_ROOT_DIR @"/Raw"
#define CRXS_INDEX_PATH   CRXS_REC_DIR @"/index.plist"
#define CRXS_LOG_PATH     CRXS_ROOT_DIR @"/crxs.log"
#define CRXS_FILTER_PATH  @"/var/jb/Library/MobileSubstrate/DynamicLibraries/CallRecorderXS.plist"

// Darwin notifications
#define CRXS_N_START_TEL  "com.htpn.crxs.start.telephony"   // cuộc gọi di động -> daemon audio
#define CRXS_N_START_APP  "com.htpn.crxs.start."            // + bundleID -> app VoIP
#define CRXS_N_STOP       "com.htpn.crxs.stop"
#define CRXS_N_PREFS      "com.htpn.crxs.prefs"             // app đổi cài đặt
#define CRXS_N_UPDATED    "com.htpn.crxs.updated"           // có bản ghi mới / index thay đổi
#define CRXS_N_SHARE      "com.htpn.crxs.share"             // app nhờ SpringBoard mở bảng chia sẻ
#define CRXS_N_RECPREVIEW "com.htpn.crxs.recpreview"        // app: xem thử vị trí REC (hiện 4 giây)
#define CRXS_SHARE_REQ    CRXS_ROOT_DIR @"/share-request.plist"

#define CRXS_RAW_PREFIX   @"crxs_"

// ---- Khoá cài đặt ----
#define kEnabled          @"enabled"          // BOOL
#define kMode             @"mode"             // 0 tất cả, 1 chỉ số lạ, 2 chỉ danh bạ
#define kSrcTelephony     @"src.telephony"    // BOOL
#define kSrcPrefix        @"src."             // + bundleID -> BOOL
#define kSkipShort        @"skipShortNumbers" // bỏ số tổng đài <= 5 chữ số (900, 1080…)
#define kBlacklist        @"blacklist"        // "0900..., 1900*" (hỗ trợ * cuối)
#define kWhitelist        @"whitelist"        // luôn ghi, bỏ qua mọi luật
#define kMinDuration      @"minDuration"      // giây; ngắn hơn thì xoá
#define kAutoDeleteDays   @"autoDeleteDays"   // 0 = tắt
#define kMaxStorageMB     @"maxStorageMB"     // 0 = không giới hạn
#define kKeepStarred      @"keepStarred"      // bản gắn sao không bị dọn
#define kDebugKeepRaw     @"debugKeepRaw"     // giữ file thô để dò lỗi
#define kAppLock          @"appLock"          // Face ID khi mở app
#define kSmartFilter      @"smartFilter"      // lọc luồng im lặng/ngắn khi trộn
#define kDeviceIO         @"deviceIO"         // bắt ở tầng IOProc thiết bị (mic/loa thật)
#define kDaemonHooks      @"daemonHooks"      // bitmask: 1 AudioUnit IO, 2 AudioUnitProcess, 4 AudioConverter
#define kSources         @"sources"          // [{id, name, on}] — mục nguồn, có thể thêm app
#define kFontSize        @"fontSize"         // 0 nhỏ, 1 vừa, 2 lớn, 3 rất lớn
#define kRecBadge        @"recBadge"         // chấm REC đỏ khi đang ghi
#define kRecBadgeStyle   @"recBadgeStyle"    // 0 gắn vào Dynamic Island, 1 viên REC có đồng hồ, 2 chỉ chấm đỏ
#define kRecOffsetY      @"recOffsetY"       // pt: dời lên(-)/xuống(+) (kiểu 1, 2)
#define kRecAlign        @"recAlign"         // 0 trái, 1 giữa, 2 phải (kiểu 1, 2)
#define kRecScale        @"recScale"         // % cỡ: 70..150
#define kRecAlpha        @"recAlpha"         // % độ đậm: 30..100
#define kTGEnabled       @"tg.enabled"
#define kTGToken         @"tg.token"
#define kTGChat          @"tg.chat"
#define kICloudEnabled   @"icloud.enabled"
#define kBackupSince     @"backup.since"     // chỉ tự sao lưu bản ghi mới hơn mốc này
#define kVoiceBoost       @"voiceBoost"       // (cũ) tăng âm — thay bằng kBoostLevel
#define kQuality          @"quality"          // 0 Tiết kiệm, 1 Chuẩn, 2 Cao, 3 Gốc (ALAC không nén)
#define kStereoSplit      @"stereoSplit"      // 0 mono, 1 stereo: mình bên trái, người kia bên phải
#define kBoostLevel       @"boostLevel"       // 0 tắt, 1 nhẹ, 2 mạnh
#define kSmoothRemote     @"smoothRemote"     // lọc rè giọng bên kia (low-pass theo tần số gốc)
#define kDenoise          @"denoise"          // lọc tiếng ù + giảm ồn nền khi im lặng

NSDictionary *CRXSPrefs(void);
BOOL CRXSPrefBool(NSDictionary *p, NSString *key, BOOL def);
NSInteger CRXSPrefInt(NSDictionary *p, NSString *key, NSInteger def);
void CRXSSavePrefs(NSDictionary *p);

NSMutableArray<NSMutableDictionary *> *CRXSLoadIndex(void);
void CRXSSaveIndex(NSArray *items);

NSString *CRXSDigits(NSString *s);
BOOL CRXSLooksLikePhone(NSString *s);   // chỉ gồm số và + - ( ) khoảng trắng
double CRXSFontScale(void);
BOOL CRXSNumberMatchesList(NSString *number, NSString *list);
// ---- Nguồn ghi (Điện thoại, Zalo, … + app người dùng thêm) ----
#define sID   @"id"     // "telephony" hoặc bundleID
#define sName @"name"
#define sOn   @"on"
NSArray<NSMutableDictionary *> *CRXSSources(NSDictionary *prefs);
BOOL CRXSSourceEnabled(NSDictionary *prefs, NSString *bundleID);
NSString *CRXSSourceNameIn(NSArray *sources, NSString *bundleID);
NSString *CRXSSourceName(NSString *bundleID);
BOOL CRXSWriteFilter(NSArray *sources);      // cập nhật danh sách app được inject
int CRXSKillall(NSArray<NSString *> *names);

// Mốc tự xoá: 0 = tắt
#define CRXS_DAY_OPTIONS @[@0, @30, @45, @60, @90, @120, @180, @240, @360]
// Xoá bản ghi cũ hơn `days` ngày (days<=0 bỏ qua) và/hoặc vượt `maxMB`. Trả về số bản đã xoá.
NSUInteger CRXSPurge(NSInteger days, NSInteger maxMB, BOOL keepStarred);
NSUInteger CRXSApplyRetention(void);   // theo cài đặt hiện tại
void CRXSLog(NSString *fmt, ...) NS_FORMAT_FUNCTION(1, 2);

// Các khoá trong mỗi bản ghi của index.plist
#define rID        @"id"
#define rFile      @"file"
#define rName      @"name"
#define rNumber    @"number"
#define rSource    @"source"      // bundleID hoặc "telephony"
#define rOutgoing  @"outgoing"
#define rDate      @"date"
#define rDuration  @"duration"
#define rSize      @"size"
#define rStarred   @"starred"
#define rNote      @"note"
#define rBkTG      @"bk.tg"       // đã gửi Telegram
#define rBkICloud  @"bk.icloud"   // đã chép iCloud Drive
#define rVoipID    @"voipID"     // ID nội bộ của Zalo/Messenger… (không phải số)

// Gắn số cho người gọi VoIP: tweak tự áp dụng cho các cuộc gọi sau
#define kVoipNumbers @"voipNumbers"   // { "bundle|voipID hoặc bundle|tên" : "0912…" }
