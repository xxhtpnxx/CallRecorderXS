#import <UIKit/UIKit.h>
@interface CRXSListViewController : UITableViewController
@end

// Trang một người: thống kê + mọi cuộc gọi với họ
@interface CRXSPersonViewController : UITableViewController
@property (nonatomic, copy) NSString *personKey;
@property (nonatomic, strong) NSDictionary *sample;   // một bản ghi của người này (lấy tên, số, nguồn)
@end

NSString *CRXSPersonKey(NSDictionary *record);

NSString *CRXSFormatDuration(double sec);
NSString *CRXSFormatSize(unsigned long long bytes);

// Chia sẻ / lưu vào Tệp một bản ghi (chép ra thư mục tạm trước để tránh văng)
void CRXSShareRecord(UIViewController *host, NSDictionary *record, UIView *sourceView, UIBarButtonItem *barItem);

// VoIP (Zalo…): tìm số theo tên trong danh bạ, gắn số tay, mở đúng cuộc trò chuyện
NSString *CRXSContactPhoneForName(NSString *name);
NSString *CRXSVoipIDOf(NSDictionary *record);
NSString *CRXSOpenAppTitle(NSDictionary *record);
void CRXSOpenInApp(UIViewController *host, NSDictionary *record);
void CRXSAssignNumber(UIViewController *host, NSDictionary *record, void (^done)(NSString *number));

// Menu số điện thoại (giống Phone Magic): gọi, nhắn tin, Zalo theo số, sao chép, lưu danh bạ
void CRXSShowNumberActions(UIViewController *host, NSDictionary *record, UIView *sourceView);
NSString *CRXSPhoneOf(NSDictionary *record);
