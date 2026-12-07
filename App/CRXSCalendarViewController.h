#import <UIKit/UIKit.h>

// Lịch tìm nhanh: ngày có bản ghi hiện số lượng, chạm để lọc danh sách theo ngày
@interface CRXSCalendarViewController : UIViewController
@property (nonatomic, copy) NSArray<NSDictionary *> *records;   // đã lọc theo mục đang chọn
@property (nonatomic, strong) NSDate *selected;
@property (nonatomic, copy) void (^onPick)(NSDate *dayOrNil);
@end
