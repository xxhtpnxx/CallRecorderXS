#import "CRXSPlayerViewController.h"
#import "CRXSListViewController.h"
#import "CRXSShared.h"
#import <AVFoundation/AVFoundation.h>

@interface CRXSPlayerViewController () <UITextViewDelegate, AVAudioPlayerDelegate>
@property (nonatomic, strong) AVAudioPlayer *player;
@property (nonatomic, strong) UISlider *slider;
@property (nonatomic, strong) UILabel *curL, *totL;
@property (nonatomic, strong) UIButton *playB, *speedB;
@property (nonatomic, strong) UITextView *noteV;
@property (nonatomic, strong) NSTimer *timer;
@property (nonatomic) NSInteger speedIdx;
@end

@implementation CRXSPlayerViewController

- (NSString *)path { return [CRXS_REC_DIR stringByAppendingPathComponent:self.record[rFile]]; }

- (UIButton *)symbolButton:(NSString *)sym size:(CGFloat)sz action:(SEL)sel {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
    [b setImage:[UIImage systemImageNamed:sym withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:sz]]
       forState:UIControlStateNormal];
    [b addTarget:self action:sel forControlEvents:UIControlEventTouchUpInside];
    return b;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = UIColor.systemBackgroundColor;
    NSDictionary *r = self.record;
    self.title = [r[rName] length] ? r[rName] : r[rNumber];

    BOOL starred = [r[rStarred] boolValue];
    self.navigationItem.rightBarButtonItems = @[
        [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemAction target:self action:@selector(share:)],
        [[UIBarButtonItem alloc] initWithImage:[UIImage systemImageNamed:starred ? @"star.fill" : @"star"]
                                         style:UIBarButtonItemStylePlain target:self action:@selector(toggleStar:)]];

    [[AVAudioSession sharedInstance] setCategory:AVAudioSessionCategoryPlayback error:nil];
    [[AVAudioSession sharedInstance] setActive:YES error:nil];
    self.player = [[AVAudioPlayer alloc] initWithContentsOfURL:[NSURL fileURLWithPath:[self path]] error:nil];
    self.player.enableRate = YES;
    self.player.delegate = self;
    [self.player prepareToPlay];

    NSDateFormatter *df = [NSDateFormatter new];
    df.dateFormat = @"HH:mm  dd/MM/yyyy";
    UILabel *info = [UILabel new];
    info.numberOfLines = 0;
    info.textAlignment = NSTextAlignmentCenter;
    info.textColor = UIColor.secondaryLabelColor;
    info.text = [NSString stringWithFormat:@"%@ %@ · %@\n%@ · %@ · %@",
                 [r[rOutgoing] boolValue] ? @"Gọi đi" : @"Gọi đến",
                 CRXSLooksLikePhone(r[rNumber]) ? r[rNumber] : @"(chưa có số)", CRXSSourceName(r[rSource]),
                 [df stringFromDate:r[rDate]], CRXSFormatDuration([r[rDuration] doubleValue]),
                 CRXSFormatSize([r[rSize] unsignedLongLongValue])];

    self.slider = [UISlider new];
    self.slider.maximumValue = self.player.duration;
    [self.slider addTarget:self action:@selector(seek:) forControlEvents:UIControlEventValueChanged];
    self.curL = [UILabel new]; self.totL = [UILabel new];
    for (UILabel *l in @[self.curL, self.totL]) {
        l.font = [UIFont monospacedDigitSystemFontOfSize:13 weight:UIFontWeightRegular];
        l.textColor = UIColor.secondaryLabelColor;
    }
    self.totL.text = CRXSFormatDuration(self.player.duration);
    self.curL.text = @"00:00";
    UIStackView *times = [[UIStackView alloc] initWithArrangedSubviews:@[self.curL, [UIView new], self.totL]];

    self.playB = [self symbolButton:@"play.circle.fill" size:64 action:@selector(togglePlay)];
    UIButton *back = [self symbolButton:@"gobackward.10" size:28 action:@selector(back10)];
    UIButton *fwd = [self symbolButton:@"goforward.10" size:28 action:@selector(fwd10)];
    self.speedB = [UIButton buttonWithType:UIButtonTypeSystem];
    self.speedB.titleLabel.font = [UIFont systemFontOfSize:17 weight:UIFontWeightBold];
    [self.speedB setTitle:@"1x" forState:UIControlStateNormal];
    [self.speedB addTarget:self action:@selector(cycleSpeed) forControlEvents:UIControlEventTouchUpInside];
    UIButton *spk = [self symbolButton:@"ear" size:24 action:@selector(toggleEarpiece:)];
    UIStackView *ctrls = [[UIStackView alloc] initWithArrangedSubviews:@[spk, back, self.playB, fwd, self.speedB]];
    ctrls.distribution = UIStackViewDistributionEqualCentering;
    ctrls.alignment = UIStackViewAlignmentCenter;

    UILabel *noteT = [UILabel new];
    noteT.text = @"Ghi chú";
    noteT.font = [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold];
    self.noteV = [UITextView new];
    self.noteV.font = [UIFont systemFontOfSize:16];
    self.noteV.text = r[rNote];
    self.noteV.delegate = self;
    self.noteV.backgroundColor = UIColor.secondarySystemBackgroundColor;
    self.noteV.layer.cornerRadius = 10;
    [self.noteV.heightAnchor constraintEqualToConstant:120].active = YES;

    NSMutableArray *items = [NSMutableArray arrayWithObject:info];
    if (![r[rSource] isEqualToString:@"telephony"]) {
        // Zalo/Messenger…: mở đúng cuộc trò chuyện + gắn số
        UIButtonConfiguration *c1 = [UIButtonConfiguration tintedButtonConfiguration];
        c1.title = CRXSOpenAppTitle(r);
        c1.image = [UIImage systemImageNamed:@"bubble.left.and.bubble.right.fill"];
        c1.imagePadding = 6;
        UIButton *open = [UIButton buttonWithConfiguration:c1 primaryAction:[UIAction actionWithHandler:^(UIAction *a) {
            CRXSOpenInApp(self, self.record);
        }]];
        UIButtonConfiguration *c2 = [UIButtonConfiguration tintedButtonConfiguration];
        c2.title = CRXSLooksLikePhone(r[rNumber]) ? @"Sửa số" : @"Gắn số";
        c2.image = [UIImage systemImageNamed:@"number"];
        c2.imagePadding = 6;
        __weak typeof(self) ws = self;
        __weak UILabel *winfo = info;
        UIButton *assign = [UIButton buttonWithConfiguration:c2 primaryAction:[UIAction actionWithHandler:^(UIAction *a) {
            CRXSAssignNumber(ws, ws.record, ^(NSString *n) {
                NSMutableDictionary *m = [ws.record mutableCopy]; m[rNumber] = n; ws.record = m;
                winfo.text = [winfo.text stringByReplacingOccurrencesOfString:@"(chưa có số)" withString:n.length ? n : @"(chưa có số)"];
            });
        }]];
        UIStackView *row = [[UIStackView alloc] initWithArrangedSubviews:@[open, assign]];
        row.distribution = UIStackViewDistributionFillEqually;
        row.spacing = 10;
        [items addObject:row];
    }
    UIButtonConfiguration *cp = [UIButtonConfiguration grayButtonConfiguration];
    cp.title = @"Các cuộc gọi với người này";
    cp.image = [UIImage systemImageNamed:@"person.crop.circle"];
    cp.imagePadding = 6;
    __weak typeof(self) wself = self;
    UIButton *personB = [UIButton buttonWithConfiguration:cp primaryAction:[UIAction actionWithHandler:^(UIAction *a) {
        CRXSPersonViewController *pv = [CRXSPersonViewController new];
        pv.personKey = CRXSPersonKey(wself.record);
        pv.sample = wself.record;
        [wself.navigationController pushViewController:pv animated:YES];
    }]];
    [items addObject:personB];
    [items addObjectsFromArray:@[self.slider, times, ctrls, noteT, self.noteV]];
    UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:items];
    stack.axis = UILayoutConstraintAxisVertical;
    stack.spacing = 16;
    [stack setCustomSpacing:4 afterView:self.slider];
    [stack setCustomSpacing:28 afterView:ctrls];
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:stack];
    UILayoutGuide *g = self.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [stack.topAnchor constraintEqualToAnchor:g.topAnchor constant:24],
        [stack.leadingAnchor constraintEqualToAnchor:g.leadingAnchor constant:20],
        [stack.trailingAnchor constraintEqualToAnchor:g.trailingAnchor constant:-20]]];

    self.timer = [NSTimer scheduledTimerWithTimeInterval:0.25 target:self selector:@selector(tick) userInfo:nil repeats:YES];
}

- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    [self.player stop];
    [self.timer invalidate];
    [self saveNote];
}

- (void)tick {
    if (!self.slider.tracking) self.slider.value = self.player.currentTime;
    self.curL.text = CRXSFormatDuration(self.player.currentTime);
}

- (void)setPlayIcon:(BOOL)playing {
    [self.playB setImage:[UIImage systemImageNamed:playing ? @"pause.circle.fill" : @"play.circle.fill"
                                 withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:64]]
                forState:UIControlStateNormal];
}

- (void)togglePlay {
    if (self.player.playing) [self.player pause]; else [self.player play];
    [self setPlayIcon:self.player.playing];
}

- (void)audioPlayerDidFinishPlaying:(AVAudioPlayer *)p successfully:(BOOL)ok { [self setPlayIcon:NO]; }
- (void)seek:(UISlider *)s { self.player.currentTime = s.value; }
- (void)back10 { self.player.currentTime = MAX(0, self.player.currentTime - 10); }
- (void)fwd10 { self.player.currentTime = MIN(self.player.duration, self.player.currentTime + 10); }

- (void)cycleSpeed {
    NSArray *speeds = @[@1.0, @1.25, @1.5, @2.0];
    self.speedIdx = (self.speedIdx + 1) % speeds.count;
    float s = [speeds[self.speedIdx] floatValue];
    self.player.rate = s;
    [self.speedB setTitle:[NSString stringWithFormat:@"%gx", s] forState:UIControlStateNormal];
}

// Nghe bằng loa trong (áp tai) cho kín đáo
- (void)toggleEarpiece:(UIButton *)b {
    AVAudioSession *s = AVAudioSession.sharedInstance;
    BOOL ear = [s.category isEqualToString:AVAudioSessionCategoryPlayAndRecord];
    if (ear) {
        [s setCategory:AVAudioSessionCategoryPlayback error:nil];
    } else {
        [s setCategory:AVAudioSessionCategoryPlayAndRecord error:nil];
        [s overrideOutputAudioPort:AVAudioSessionPortOverrideNone error:nil];
    }
    b.tintColor = ear ? nil : UIColor.systemOrangeColor;
}

- (void)updateIndex:(NSString *)key value:(id)v {
    NSMutableArray *idx = CRXSLoadIndex();
    for (NSMutableDictionary *d in idx) if ([d[rID] isEqual:self.record[rID]]) d[key] = v;
    CRXSSaveIndex(idx);
    NSMutableDictionary *m = [self.record mutableCopy]; m[key] = v; self.record = m;
}

- (void)saveNote {
    if (![self.noteV.text isEqualToString:self.record[rNote] ?: @""]) [self updateIndex:rNote value:self.noteV.text ?: @""];
}

- (void)textViewDidEndEditing:(UITextView *)tv { [self saveNote]; }

- (void)toggleStar:(UIBarButtonItem *)item {
    BOOL s = ![self.record[rStarred] boolValue];
    [self updateIndex:rStarred value:@(s)];
    item.image = [UIImage systemImageNamed:s ? @"star.fill" : @"star"];
}

- (void)share:(UIBarButtonItem *)item {
    CRXSShareRecord(self, self.record, self.view, item);
}

@end
