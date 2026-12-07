#import <Foundation/Foundation.h>

// Chạy trong SpringBoard: theo dõi cuộc gọi (CallKit + TelephonyUtilities),
// quyết định có ghi hay không, rồi gom & trộn các luồng thô thành .m4a.
@interface CRXSController : NSObject
+ (instancetype)shared;
- (void)start;
@end
