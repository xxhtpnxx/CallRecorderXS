#import <UIKit/UIKit.h>

// Danh sách app đã cài để thêm làm nguồn ghi âm (nút "+")
@interface CRXSAppPickerViewController : UITableViewController
@property (nonatomic, copy) NSArray<NSString *> *excluded;            // bundle đã có
@property (nonatomic, copy) void (^onPick)(NSString *bundleID, NSString *name, NSString *executable);
@end

UIImage *CRXSAppIcon(NSString *bundleID);

// Thêm app vào danh sách nguồn + cập nhật filter, rồi hỏi khởi động lại app đó
void CRXSAddSourceFlow(UIViewController *host, void (^done)(void));
