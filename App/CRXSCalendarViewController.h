#import <UIKit/UIKit.h>

// Bảng chọn ngày: chọn năm, dải tháng (có số cuộc), lưới ngày ô lớn có số cuộc gọi,
// chọn 1 ngày / khoảng ngày / cả tháng / cả năm
@interface CRXSCalendarViewController : UIViewController
@property (nonatomic, copy) NSArray<NSDictionary *> *records;   // đã lọc theo mục đang chọn
@property (nonatomic, strong) NSDate *selected;                  // ngày đang lọc (nếu có)
// kind: 1 = ngày/khoảng ngày, 2 = tháng, 3 = năm; start = nil nghĩa là bỏ lọc
@property (nonatomic, copy) void (^onRange)(NSDate *start, NSDate *end, NSInteger kind, NSString *title);
@end
