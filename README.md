<p align="center">
  <img src="logo.png" alt="Logo NVD Sideload" width="120">
</p>

# NVD Sideload

[![Platform](https://img.shields.io/badge/Platform-iOS%2027-blue?style=flat-square)](https://github.com/nvd29u1/NVD-Sideload)
[![License](https://img.shields.io/badge/License-AGPL--3.0-green?style=flat-square)](LICENSE)
[![Swift](https://img.shields.io/badge/Swift-5.0-orange?style=flat-square)](https://swift.org)

**Chỉ hỗ trợ iOS 27 — máy iOS thấp hơn không cài được bản này.**

Ứng dụng ký và cài file IPA bằng Apple ID cá nhân, gia hạn thủ công qua Wi-Fi hoặc 4G, giao diện tiếng Việt.

## Cài đặt

- Tải `NVDSideload-v1.ipa` ở mục [Releases](https://github.com/nvd29u1/NVD-Sideload/releases), cài lên máy bằng Apple ID của bạn.
- Cài app LocalDevVPN (miễn phí trên App Store) để có tunnel VPN cục bộ.
- Mở NVD Sideload, đăng nhập Apple ID, ghép đôi máy một lần, rồi nhập file IPA để ký và cài.

## Gia hạn

- Mở tab Ứng dụng của tôi, bấm "Gia hạn tất cả" để gia hạn các app đã ký.
- Gia hạn chạy qua Wi-Fi, nếu Wi-Fi tắt thì dùng 4G.
- Bật LocalDevVPN trong lúc gia hạn, gia hạn xong tắt VPN để tiết kiệm pin.

## Tự động hoá

- Dùng Phím tắt (Shortcuts) để tự động gia hạn vào giờ bạn chọn, ví dụ 23:55 mỗi ngày.
- Trong phím tắt: bật LocalDevVPN, chờ 5 giây, chạy tác vụ "Gia hạn ngay" của NVD Sideload, chờ 5 giây, tắt LocalDevVPN.
- Đặt giờ tự động hoá trong ứng dụng Phím tắt theo ý bạn. Trong app không có hẹn giờ sẵn.
- Phím tắt mẫu:
  - [gia hạn NVDsideload](https://www.icloud.com/shortcuts/62f07e7b64224ca397f58e03f709064f)
  - https://www.icloud.com/shortcuts/132e83071093416a9b3234e9e7e593e7
  - [TurnOffData](https://www.icloud.com/shortcuts/91248e51a12d458384c424f5e010ab9e)
  - [TurnOnData](https://www.icloud.com/shortcuts/3ac9fe09712f468fb97cee4ed1cf132e)
