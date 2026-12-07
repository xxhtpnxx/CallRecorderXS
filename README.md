# CallRecorder XS — tweak ghi âm cuộc gọi (iOS 15–16, rootless / Dopamine)

## Cấu trúc

```
CallRecorderXS/
├── Makefile, control, layout/DEBIAN/postinst
├── Tweak/                      (1 dylib, tự đổi vai trò theo tiến trình)
│   ├── Tweak.x                 hook AudioUnit / AudioConverter + %ctor phân vai
│   ├── CRXSCapture.m           ghi PCM realtime-safe ra .caf (ExtAudioFileWriteAsync)
│   ├── CRXSController.m        SpringBoard: theo dõi cuộc gọi, luật, trộn → .m4a, tự dọn
│   ├── CRXSShared.[hm]         đường dẫn, khoá cài đặt, index
│   └── CallRecorderXS.plist    filter: SpringBoard, mediaserverd, audiomxd, Zalo, Messenger…
└── App/                        app "Ghi âm XS" (danh sách, nghe lại, cài đặt)
```

## Luồng hoạt động

1. **SpringBoard** dùng `CXCallObserver` để biết lúc cuộc gọi *được nhấc máy*, lấy số/tên/app
   từ `TUCallCenter` (TelephonyUtilities), rồi áp luật ghi.
2. Nếu được ghi, nó gửi Darwin notification:
   - cuộc gọi SIM → `com.htpn.crxs.start.telephony` → `mediaserverd` / `audiomxd` bắt âm thanh
   - cuộc gọi VoIP → `com.htpn.crxs.start.<bundleID>` → chỉ app đó (Zalo…) bắt âm thanh
3. Tiến trình bắt âm thanh ghi từng luồng (mic = giọng mình, loa = giọng bên kia) ra file `.caf` tạm.
4. Cúp máy → SpringBoard gom file, **lọc luồng thông minh** (bỏ luồng im lặng, luồng ngắn như
   nhạc chuông/âm báo, chống trùng gây vọng), canh thời gian, tăng âm + limiter, mã hoá AAC 48 kbps
   mono, lưu `/var/mobile/Library/CallRecorderXS/Recordings/` và cập nhật `index.plist`.

## Tính năng

- Mục riêng cho từng nguồn trên màn hình chính: **Tất cả | Điện thoại | Zalo | Messenger | WhatsApp |
  Telegram | Viber | ★ | +**, mỗi mục có icon app và số bản ghi
- Nút **+** mở danh sách app đã cài → chọn app VoIP bất kỳ (Skype, LINE, Discord, FaceTime…) →
  tự thêm mục mới + tự ghi bundle vào file filter để tweak inject vào app đó, có nút khởi động lại app
- Giữ lâu một mục: đổi tên, tạm dừng ghi, xoá mục (bản ghi cũ vẫn giữ trong "Tất cả")
- Chế độ: ghi tất cả / chỉ số lạ / chỉ danh bạ
- Whitelist (luôn ghi) & blacklist (không ghi), hỗ trợ `1900*`, chuẩn hoá `+84` ↔ `0`, nhận cả tên Zalo
- Tự bỏ số tổng đài ngắn (900, 1080…) — như mấy bản ghi "900" trong ảnh của bạn
- Tự xoá cuộc gọi ngắn hơn N giây
- Tự xoá bản ghi cũ hơn **30 / 45 / 60 / 90 / 120 / 180 / 240 / 360 ngày** (hiện trước số bản sẽ bị xoá,
  hỏi xác nhận), chạy mỗi 6 giờ + mỗi khi có bản ghi mới; nút "Xoá ngay bản ghi cũ hơn…" để dọn tay
- Giới hạn dung lượng, luôn giữ lại bản gắn sao
- **Lịch tìm nhanh** (nút lịch trên thanh trên cùng): ngày có bản ghi hiện số cuộc gọi (xanh <5, cam ≥5,
  đỏ ≥20), chạm ngày để lọc, nút nhanh Hôm nay / Hôm qua / 7 / 30 ngày trước; kết hợp được với mục
  Zalo/Điện thoại… và ô tìm kiếm; chip ngày màu cam, bấm để bỏ lọc
- Tự tăng âm lượng giọng nói (có limiter mềm chống rè)
- App: nhóm theo ngày, tìm theo tên/số/ghi chú, lọc Điện thoại / VoIP / ★, vuốt để gọi lại,
  chia sẻ, gắn sao, xoá; chọn nhiều để xoá; trình phát tua ±10s, tốc độ 1–2x, nghe bằng loa trong,
  ghi chú cho từng bản ghi; khoá app bằng Face ID
- Chế độ Debug: giữ file thô + log để dò lỗi

## Tải bản build sẵn (GitHub Actions)

Mỗi lần đẩy code lên `main`, GitHub tự build:
1. Vào tab **Actions** của repo → chọn lần chạy mới nhất có dấu ✓ xanh.
2. Kéo xuống **Artifacts** → tải **CallRecorderXS-deb** (file zip chứa .deb).
3. Giải nén, mở .deb bằng Sileo/Filza để cài.

Tạo bản phát hành: đẩy tag, ví dụ `git tag v1.0.0 && git push origin v1.0.0` → file .deb
nằm ở tab **Releases**. Có thể bấm **Run workflow** trong tab Actions để build tay.

## Build trên máy

Cần Theos + SDK iOS 16 (vd từ theos/sdks) trên macOS hoặc Linux:

```sh
export THEOS=~/theos
make clean package FINALPACKAGE=1
# -> packages/com.htpn.callrecorderxs_1.0.0_iphoneos-arm64.deb
```

Cài: mở file .deb bằng Sileo/Filza, hoặc `make install THEOS_DEVICE_IP=<ip iPhone>`.
Gói sẽ khởi động lại SpringBoard, mediaserverd, audiomxd.

## Lưu ý quan trọng — đọc trước khi test

- **Chưa build/test được trên máy thật** trong lúc viết. Có thể cần sửa lỗi biên dịch nhỏ.
- **App thêm bằng "+"** chỉ ghi được nếu app đó dùng AudioUnit VoiceProcessingIO/RemoteIO
  (đa số app gọi điện dùng WebRTC nên thường được). Filter được đồng bộ lại mỗi lần respring.
- **Zalo bundle ID**: mình dùng `vn.com.vng.zingalo`. Kiểm tra lại bằng Filza
  (`/var/containers/Bundle/Application/*/Zalo.app/Info.plist` → `CFBundleIdentifier`) rồi sửa ở
  `CallRecorderXS.plist`, `CRXSShared.m` (CRXSSourceName) và `CRXSSettingsViewController.m`.
- **Ghi VoIP (Zalo…)** là phần chắc chắn nhất: app tự dùng VoiceProcessingIO nên hook bắt đúng 2 chiều.
- **Ghi cuộc gọi SIM** phụ thuộc cách iOS 16 xử lý thoại trong `mediaserverd`/`audiomxd` trên 14 Pro Max:
  1. Bật *Debug* trong Cài đặt app, gọi thử 30 giây.
  2. Xem *Log*: mỗi luồng in ra `k<loại> <giây> rms=<độ lớn>`.
  3. Không có luồng nào → đổi *Hook daemon* thành `7` (thêm AudioConverter), bấm
     *Khởi động lại dịch vụ âm thanh*, gọi lại. Bị vọng/lặp tiếng → giảm về `1` hoặc `2`.
  4. Nếu log báo "không có thư mục ghi được" thì sandbox của daemon chặn ghi file — gửi log cho mình.
- Daemon bị sandbox nên có thể không đọc được file cài đặt; khi đó dùng mặc định `3`.
- **Pháp lý**: chỉ ghi các cuộc gọi bạn tham gia và báo cho người kia khi luật nơi bạn sống yêu cầu.
