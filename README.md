# NVD Sideload

> **App sideload IPA riêng: ký + cài IPA bằng Apple ID cá nhân, gia hạn tay qua Wi-Fi hoặc 4G, giao diện tiếng Việt. Không chạy nền, không tự gia hạn — hẹn giờ bằng Phím tắt để đỡ tốn pin.**
>
> A personal IPA sideloading app: sign + install IPAs with your own Apple ID, manual refresh over Wi-Fi or 4G, fully Vietnamese UI. No background refresh — schedule refresh with Shortcuts to save battery.

[![Platform: iOS 16.0+](https://img.shields.io/badge/Platform-iOS%2016.0%2B-lightgrey.svg)](https://github.com/nvd29u1/NVD-Sideload)
[![Language: Swift](https://img.shields.io/badge/Language-Swift-orange.svg)](https://github.com/nvd29u1/NVD-Sideload)

## NVD Sideload là gì

- Ký + cài file IPA bằng Apple ID cá nhân (chứng chỉ miễn phí, 7 ngày), đa tài khoản.
- Đăng ký thiết bị UDID-first: thử lần lượt MobileGestalt → tệp ghép nối → tunnel (VPN cục bộ) → mã Anisette (chỉ để đối chiếu, không phải UDID thật).
- Gia hạn tay: nút "Gia hạn tất cả" trong app, hoặc action "Gia hạn ngay" trong Phím tắt. Wi-Fi trước, 4G dự phòng (bật công tắc 4G trong tab Quản lý nếu cần).
- Kết nối: VPN cục bộ (LocalDevVPN, tự bật/tắt lúc cài hoặc gia hạn tay) hoặc IP từ xa, kèm nút "Kiểm tra kết nối".
- Giao diện tiếng Việt, theme xanh lá Doctor Doom, viền BorderBeam, sóng Siri thay thanh tiến độ. Min iOS 16.0 – iOS 27.

## Cách sideload IPA

1. Tải file IPA ở mục [Releases](https://github.com/nvd29u1/NVD-Sideload/releases) (bản `NVDSideload-v1.ipa`), cài lên máy bằng Apple ID của bạn (dùng công cụ sideload bạn đang có).
2. Cài app LocalDevVPN (miễn phí trên App Store) để có tunnel VPN cục bộ.
3. Mở NVD Sideload, đăng nhập Apple ID cá nhân.
4. Ghép nối máy (chỉ làm 1 lần, app sẽ nhớ):
   - iOS 27 trở lên: tab Quản lý → "Ghép đôi trên máy này", làm theo hướng dẫn trên màn hình (Cài đặt → Quyền riêng tư & Bảo mật → Chế độ nhà phát triển → Ghép đôi với NVD Sideload).
   - iOS 26 trở xuống: tab Quản lý → "Nhập tệp ghép nối", chọn file `.mobiledevicepairing` của máy.
5. Bấm "Kiểm tra kết nối" để chắc máy đã nhận đúng UDID thật.
6. Nhập file IPA vào app (tab Ứng dụng của tôi), app ký bằng Apple ID rồi cài lên máy. Hết hạn 7 ngày thì gia hạn tay (xem dưới).

## Tự động hoá gia hạn bằng Phím tắt (khuyên dùng)

NVD Sideload **không** tự chạy nền, không tự ký lại khi mở app, không báo hết hạn — để đỡ tốn pin, hẹn giờ bằng Phím tắt:

1. Mở app Phím tắt → Tự động hoá → tạo mới → "Thời gian trong ngày" → 23:00 hằng ngày → tắt "Hỏi trước khi chạy".
2. Thêm 3 tác vụ theo thứ tự: **Bật VPN** (action của NVD Sideload) → **Gia hạn ngay** (action của NVD Sideload) → **Tắt VPN**.
3. Máy iOS 16–17 không có action Bật/Tắt VPN: thay 2 bước đó bằng tác vụ "Mở URL" với `localdevvpn://enable?scheme=nvdsideload` và `localdevvpn://disable?scheme=nvdsideload`.
4. Trong app, tab Quản lý có nút hướng dẫn đầy đủ các bước trên.

Lưu ý: iOS không cho app tự bật VPN từ nền, nên bước Bật VPN phải chạy qua tự động hoá Phím tắt như trên. Gia hạn tay trong app vẫn chạy bình thường bất cứ lúc nào.

## Không có trong bản này

- Không gia hạn nền, không lịch gia hạn trong app, không tự ký lại khi mở app, không thông báo hết hạn.
- Không nhúng VPN trong app: tunnel nằm ở app LocalDevVPN ngoài, NVD Sideload chỉ bật/tắt nó qua URL scheme lúc cài hoặc gia hạn tay.

## Ghi công

Dựa trên SideStore / AltStore — giấy phép GNU Affero General Public License v3.0, xem `LICENSE`.

## Build

Chạy tay: Actions → Build unsigned IPA (macOS) → Run workflow. Không tự chạy khi push (chỉ `workflow_dispatch`).
