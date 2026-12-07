// CRXSBackup.h — sao lưu bản ghi lên bot Telegram và iCloud Drive (dùng chung tweak + app)
#import <Foundation/Foundation.h>

// Gửi các bản ghi chưa sao lưu. all = NO: chỉ bản ghi mới hơn mốc bật sao lưu (tự động).
// Chạy nền, tuần tự; done(okCount, failCount, lastError) gọi trên main queue.
void CRXSBackupPending(BOOL all, void (^done)(NSUInteger ok, NSUInteger fail, NSString *err));

// Telegram
void CRXSTelegramSendFile(NSString *token, NSString *chat, NSString *path, NSString *caption,
                          void (^cb)(BOOL ok, NSString *err));
void CRXSTelegramSendText(NSString *token, NSString *chat, NSString *text, void (^cb)(BOOL ok, NSString *err));
void CRXSTelegramFindChatID(NSString *token, void (^cb)(NSString *chatID, NSString *who, NSString *err));

// Đếm bản ghi chưa sao lưu theo cài đặt hiện tại
NSUInteger CRXSBackupPendingCount(void);

#define CRXS_ICLOUD_DIR @"/var/mobile/Library/Mobile Documents/com~apple~CloudDocs/GhiAmXS"
