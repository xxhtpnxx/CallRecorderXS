#import <UIKit/UIKit.h>
@interface CRXSListViewController : UITableViewController
@end

NSString *CRXSFormatDuration(double sec);
NSString *CRXSFormatSize(unsigned long long bytes);

// Chia sẻ / lưu vào Tệp một bản ghi (chép ra thư mục tạm trước để tránh văng)
void CRXSShareRecord(UIViewController *host, NSDictionary *record, UIView *sourceView, UIBarButtonItem *barItem);
