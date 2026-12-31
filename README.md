<p align="center">
  <img src="logo.png" alt="Logo NVD Sideload" width="120">
</p>

# NVD Sideload

[![Platform](https://img.shields.io/badge/Platform-iOS%2018%20%7C%20iOS%2027-blue?style=flat-square)](https://github.com/nvd29u1/NVD-Sideload)
[![License](https://img.shields.io/badge/License-AGPL--3.0-green?style=flat-square)](LICENSE)
[![Swift](https://img.shields.io/badge/Swift-5.0-orange?style=flat-square)](https://swift.org)

**Hỗ trợ cả iOS 18 và iOS 27 — tải đúng bản IPA cho phiên bản iOS của máy.**

Ứng dụng ký và cài file IPA bằng Apple ID cá nhân, gia hạn thủ công qua Wi-Fi hoặc 4G, giao diện tiếng Việt. Có thêm tab Ký .p12 để ký bằng chứng chỉ doanh nghiệp và tab Tải IPA để tải file IPA từ App Store bằng nhiều tài khoản.

## Cài đặt

- Tải file IPA ở mục [Releases](https://github.com/nvd29u1/NVD-Sideload/releases): máy iOS 27 dùng bản build 50, máy iOS 18 dùng bản build 51 có hậu tố `ios18`; cài lên máy bằng Apple ID của bạn.
- Chọn một ứng dụng VPN vòng lặp ở tab Quản lý: Clash Mi, LocalDevVPN hoặc WireGuard. LocalDevVPN đã bị gỡ khỏi App Store, máy đã cài sẵn thì vẫn dùng được, máy mới nên dùng Clash Mi.
- Mở NVD Sideload, đăng nhập Apple ID, ghép đôi máy một lần (iOS 18 nhập tệp ghép nối từ máy tính), rồi nhập file IPA để ký và cài.

## Chọn VPN vòng lặp

- **Clash Mi**: cài Clash Mi từ App Store, vào tab Quản lý chọn Clash Mi, bấm thêm hồ sơ vòng lặp rồi chọn Clash Mi trong bảng chia sẻ, cho phép cấu hình VPN khi iOS hỏi. Chạy cả Wi-Fi lẫn 4G, ứng dụng tự bật hầm khi gia hạn, xong tự tắt.
- **LocalDevVPN**: chỉ dành cho máy đã cài sẵn, vì ứng dụng đã bị gỡ khỏi App Store. Chạy cả Wi-Fi lẫn 4G.
- **WireGuard**: vào tab Quản lý chọn WireGuard, chia sẻ hồ sơ đường hầm vào WireGuard, bật thủ công hoặc đặt On-Demand. Chỉ chạy trên Wi-Fi, không chạy trên 4G.

## Gia hạn

- Mở tab Ứng dụng của tôi, bấm "Gia hạn tất cả" để gia hạn các app đã ký.
- Gia hạn chạy qua Wi-Fi, nếu Wi-Fi tắt thì dùng 4G.
- VPN vòng lặp được bật trong lúc gia hạn, gia hạn xong tự tắt để tiết kiệm pin.
- Gia hạn bằng 4G cần hai phím tắt dữ liệu di động tên "Tắt 5G" và "Bật 5G". Đổi tên phím tắt trong ứng dụng Phím tắt cho khớp, hoặc sửa tên ở tab Quản lý.

## Tự động hoá

- Dùng Phím tắt (Shortcuts) để tự động gia hạn vào giờ bạn chọn, ví dụ 23:55 mỗi ngày.
- Trong phím tắt: bật VPN vòng lặp đang chọn, chờ 5 giây, chạy tác vụ "Gia hạn ngay" của NVD Sideload, chờ 5 giây, tắt VPN.
- Đặt giờ tự động hoá trong ứng dụng Phím tắt theo ý bạn. Trong app không có hẹn giờ sẵn.
- Phím tắt mẫu:
  - [gia hạn NVDsideload](https://www.icloud.com/shortcuts/62f07e7b64224ca397f58e03f709064f)
  - [Tắt 5G](https://www.icloud.com/shortcuts/91248e51a12d458384c424f5e010ab9e)
  - [Bật 5G](https://www.icloud.com/shortcuts/3ac9fe09712f468fb97cee4ed1cf132e)

## Container đa nhiệm

- Tab Container chạy thêm ứng dụng khách ngay trong NVD Sideload, không tốn lượt ký Apple ID.
- Mở đa nhiệm để chạy nhiều ứng dụng khách cùng lúc trong cửa sổ nổi, phóng to, thu nhỏ và kéo thả được, cửa sổ vẫn nổi khi chuyển tab.
- Ứng dụng cần chạy ổn định lâu dài nên cài thẳng qua gia hạn như trước; Container hợp để thử nhiều ứng dụng.
- Cài đặt Container có mục Tweak để nhập và bật/tắt tweak cho ứng dụng khách.
- Xoá ứng dụng khách kèm dữ liệu sẽ dọn luôn dữ liệu của ứng dụng đó trong vùng chung.
- Nhật ký ứng dụng tự giới hạn dung lượng và tự xoá file cũ, không phình bộ nhớ.

## Đăng nhập Apple ID

- Đã sửa lỗi đăng nhập GrandSlam -20970 do Apple siết xác thực từ cuối tháng 12/2026: ứng dụng khai danh tính ngay từ yêu cầu xác thực đầu tiên.

## Ký .p12 và Tải IPA

- Tab Ký .p12: nhập chứng chỉ .p12 kèm hồ sơ cấp phép, ký và cài file IPA trực tiếp trên máy.
- Tab Tải IPA: đăng nhập tài khoản App Store (nhiều tài khoản) để tải file IPA mã hoá, tải xong ký ở tab Ký .p12 hoặc cài qua gia hạn.
- Tệp ghép nối và máy chủ Anisette dùng chung một chỗ ở tab Quản lý cho mọi công cụ.
