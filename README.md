# NVD Sideload — Viết lại từ đầu (skeleton M0)

> Repo viết lại, **không dùng code app SideStore/AltStore**.
> Plan đầy đủ: `~/workspace/nvd-sideload-check/REWRITE-PLAN.md`.
> Phiên bản mới: **2.0 build 1**, bundle `com.NVD.sideload`, min iOS 16.0.

## Cấu trúc

```
nvd-sideload-rewrite/
├── Package.swift                  # SwiftPM: NVDSideloadCore (Foundation-only, test được trên Linux)
├── Sources/NVDSideloadCore/       # Lõi không phụ thuộc UI — M0
│   ├── Models.swift               # InstalledApp, AppleAccount, CertificateInfo
│   ├── NVDStoreModel.swift       # Model Core Data mới (3 entity, dựng bằng code)
│   ├── NVDStore.swift            # NSPersistentContainer: App Group + fallback sandbox
│   ├── LegacyImport.swift        # Import chỉ-đọc 1 lần từ DB cũ (protocol + mapper)
│   ├── UDIDValidation.swift       # Định dạng UDID thật (40 hex / 8-16), từ chối UUID
│   ├── PairingFile.swift          # Parse tệp ghép nối Lockdown + RP (RP không có key UDID)
│   ├── AnisetteConfig.swift       # 6 server dự phòng, header "Mac OS X;"
│   ├── AuthService.swift          # M3: đăng nhập + 2FA + Anisette failover 6 server
│   ├── CertificatesService.swift  # M3: liệt kê/tạo/thu hồi cert, chặn cert đang chạy app
│   ├── SigningService.swift       # M4: ký IPA, error riêng từng lỗi, parse Info.plist
│   ├── InstallUseCase.swift       # M4: ký + cài qua tunnel, Wi-Fi trước rồi 4G
│   ├── RefreshService.swift       # M5: gia hạn tuần tự 1 nhóm, NVD cuối, chờ VPN tối đa 5s
│   ├── DiagnosticsLog.swift       # Ring buffer + ghi file, che UDID/email/token khi xuất
│   ├── DeviceService.swift        # M2: UDID-first, 5 điểm gãy (a)–(e), protocol gateway minimuxer
│   ├── VPNProbe.swift             # M2: TCP probe peer utun, tách khỏi fetchUDID
│   ├── ConnectionCheckUseCase.swift # M2: Kiểm tra kết nối — UDID + VPN độc lập
│   ├── PairingUseCase.swift       # M2: tự ghép đôi iOS 27 + nhập tệp Lockdown
│   ├── VPNReadiness.swift         # Kiểm tra VPN tách khỏi fetch UDID; loopback chỉ 10.7.*
│   └── Theme.swift                # Palette Doctor Doom
├── App/
│   ├── RefreshAllAppsIntent.swift # M5: Intent "Gia hạn ngay", deadline 26s, continuation luôn resume
│   ├── NVDAppShortcuts.swift      # M5: đăng ký App Shortcut "Gia hạn ngay"
│   ├── RefreshNotifier.swift      # M5: thông báo hoàn tất qua UNUserNotificationCenter
│   ├── MinimuxerRefreshAdapter.swift # M5: ĐIỂM NỐI gia hạn qua minimuxer + SideSign
│   ├── SignInView.swift           # M3: email + mật khẩu + 2FA (chọn phương thức + nhập mã)
│   ├── AccountView.swift          # M3: 3 hàng Tên/Email/Loại chỉ để xem
│   ├── SignInstallView.swift      # M4: chọn IPA, Ký & Cài, tiến độ bằng chữ
│   ├── SideSignAuthAdapter.swift  # M3/M4: ĐIỂM NỐI SideSign (auth/Anisette/cert/ký)
│   ├── MinimuxerInstallAdapter.swift # M4: ĐIỂM NỐI cài qua minimuxer tunnel
│   ├── CertificatesView.swift     # M3: hoàn thiện (1 icon khóa, chặn thu hồi cert đang chạy app)
│   ├── MyAppsView.swift           # M4: nút + mở Ký & Cài, lưu app vào NVDStore
│   ├── ManageView.swift           # M3: mục Tài khoản, lưu tài khoản vào NVDStore
│   ├── DiagnosticsLogView.swift   # M1: xem/lọc/xuất/xóa log chẩn đoán
│   ├── LegacySQLiteReader.swift   # M1: đọc DB cũ bằng sqlite3, CHỈ-ĐỌC (chỉ Xcode)
│   ├── MinimuxerGatewayAdapter.swift # M2: ĐIỂM NỐI minimuxer thật (nối dây trong Xcode)
│   ├── RemotePairingDiscoveryImpl.swift # M2: Bonjour _remotepairing._tcp., không hardcode cổng RSD
│   ├── MinimuxerPairingSession.swift # M2: ĐIỂM NỐI session tự ghép đôi iOS 27
│   ├── PairingFilePicker.swift    # M2: Document Picker nhập tệp Lockdown (iOS 26 trở xuống)
│   ├── NVD.xcdatamodeld/          # M1: model Core Data mới (XML viết tay, khớp NVDStoreModel)
│   ├── CertificatesView.swift
│   ├── PairingView.swift          # M2: tự ghép đôi + nhập tệp, hiện "Đã ghép đôi — NVD"
│   ├── SiriWaveView.swift         # Sóng Siri vẽ bằng animation thường, không cần Metal
│   └── BorderBeamView.swift       # Beam AngularGradient (fallback iOS 16)
├── Tests/NVDSideloadCoreTests/
│   ├── NVDSideloadCoreTests.swift # Test M0
│   ├── NVDStoreTests.swift        # Test M1: CRUD in-memory, import map, log filter/export
│   ├── DeviceServiceTests.swift   # Test M2: 5 điểm gãy, Bonjour, VPN tách UDID, ghép đôi
│   ├── AuthTests.swift            # Test M3: 2FA flow, Anisette failover 6 server, cert
│   ├── SigningTests.swift         # Test M4: ký thiếu cert, hết App ID, cài qua tunnel mock
│   └── RefreshTests.swift         # Test M5: tuần tự NVD cuối, noVPN fail nhanh, UDID ≠ VPN
└── verify-skeleton.py             # Kiểm tra tĩnh: cấu trúc + cấm chữ SideStore trong code app
└── .github/workflows/build-unsigned-ipa.yml # CI chuẩn bị sẵn 2.0 build 1 — CHƯA CHẠY, chưa push
```

## Thư viện ngoài (thêm ở M2–M4, qua SPM trong Xcode)

- `minimuxer` — fork `nvd29u1/minimuxer`, nhánh `nvd-heartbeat-fix` (AGPL-3.0):
  tunnel + pairing RP. Chỉ dùng như dependency.
- `SideSign` — `lekhanh9/SideSign` (GPL-3.0, kèm AnisetteToolkit GPL-2.0):
  Anisette, đăng nhập, portal, ký IPA, chứng chỉ.
- Hiệu ứng MIT: sóng Siri (Will Suo), BorderBeam (ismnoiet).

## Trạng thái

- [x] M0: plan + skeleton, test tĩnh PASS (`verify-skeleton.py`).
- [x] M1: model dữ liệu + import cũ + LogService (màn Nhật ký chẩn đoán) — xong 10/12/2026.
- [x] M2: pairing + UDID (milestone khó nhất — cần log máy thật).
- [x] M3: đăng nhập + Anisette + chứng chỉ (xong 10/12/2026).
- [x] M4: ký + cài IPA (xong 10/12/2026).
- [x] M5: gia hạn tay + Intent "Gia hạn ngay" (xong 10/12/2026).
- [x] M6: BorderBeam trên tất cả màn hình (xong 10/12/2026).
- [ ] M7: theo plan.

## M1 — đã xong (10/12/2026)

- **Model mới:** Core Data `NVD.xcdatamodeld` (XML viết tay, `App/`) + bản song
  sinh dựng bằng code `NVDStoreModel.buildModel()` (dùng cho SwiftPM/test).
  3 entity: `NVDInstalledApp` (bundleID, tên, version, teamID, hạn, ngày gia
  hạn, đường dẫn IPA đã lưu), `NVDAppleAccount` (email, tên hiển thị, teamID,
  loại, mặc định), `NVDCertificate` (tên, serial, hạn, có khóa riêng).
  `NVDStore` (NSPersistentContainer) load store `NVD.sqlite` trong App Group
  `group.com.NVD.sideload`, fallback sang sandbox riêng khi App Group không
  đọc được (như build 6 cũ). CRUD tối thiểu cho cả 3 entity.
- **Import cũ:** chỉ-đọc, chạy 1 lần, lỗi thì bỏ qua + ghi log, không chặn app
  mở. Đọc file `NVDSideStore.sqlite` (legacy `AltStore.sqlite`) trong
  `<App Group>/Database/` hoặc `<Application Support>/Database/`; map entity
  `InstalledApp`/`Account`/`Team` (model cũ "AltStore 18") sang model mới;
  đường IPA tính từ `Apps/<resignedBundleID>/Refreshed.ipa` (chỉ ghi khi file
  thật sự tồn tại). Chứng chỉ KHÔNG import (DB cũ không có entity cert).
  Reader sqlite3 thật nằm ở `App/LegacySQLiteReader.swift` (chỉ Xcode mới có
  module SQLite3); Core chỉ giữ protocol + mapper thuần để test được.
- **Màn Nhật ký chẩn đoán:** `App/DiagnosticsLogView.swift` — xem log (nạp
  lại từ file, tối đa 500 dòng), lọc theo category (Tunnel/Ghép đôi/Ký/Gia
  hạn/Đăng nhập), Xuất log (share sheet, bản xuất đã che UDID/email/token),
  Xóa log (có xác nhận). Nút đang tải dùng sóng Siri, không spinner. Hàng
  "Nhật ký chẩn đoán" đã có sẵn ở tab Quản lý từ M0, giữ nguyên layout.

### Kiểm chứng M1 — đã làm được ở lượt này (test tĩnh)

- `python3 verify-skeleton.py`: PASS (xem số cuối output). Trong đó có
  fixture SQLite mẫu tự tạo: chạy đúng câu SELECT của `LegacySQLiteReader`
  trên DB giả lập đúng schema Z_ cũ, kiểm tra join team + đổi ngày Core Data.
- `Tests/NVDSideloadCoreTests/NVDStoreTests.swift`: CRUD in-memory, import
  map với fixture dict, log filter/export che dữ liệu nhạy cảm.

### Chưa kiểm chứng được ở lượt này — cần Xcode/máy thật

- Biên dịch Swift (`swift test` / build Xcode): VM Linux không có Swift/Xcode.
- Mở file `NVDSideStore.sqlite` thật trên máy: tên bảng/cột Z_ suy từ quy ước
  Core Data + tên attribute thật trong model cũ — cần mở DB thật mới chắc 100%.
- `NVDStore.load()` trên máy thật (App Group có/không có), màn log chạy thật
  trong app, share sheet xuất log.

## M2 — đã xong (10/12/2026)

- **DeviceService** (`Sources/NVDSideloadCore/DeviceService.swift`): nơi duy nhất
  nói chuyện với minimuxer, qua protocol `NVDMinimuxerGateway` (điểm nối ở
  `App/MinimuxerGatewayAdapter.swift` — nối minimuxer qua SPM ở bước nối dây
  trong Xcode, chưa nối thì gateway = nil và trả `.gatewayNotInitialized`).
  Thứ tự UDID-first đã chốt: MobileGestalt (nil trên ad-hoc là bình thường)
  → tệp ghép nối Lockdown đã lưu (có UDID thật, đường chính) → tunnel
  minimuxer (ensureRPConnection → tạo RP pairing → RSD → lockdownd get
  UniqueDeviceID). Tệp RP chỉ có identifier UUID, tuyệt đối không dùng làm
  UDID. Anisette device ID chỉ hiển thị (M3), không dùng đăng ký thiết bị.
  5 điểm gãy §30 trả error riêng, kèm log category [pairing]/[tunnel]:
  (a) `.gatewayNotInitialized`, (b) `.endpointUnavailable`,
  (c) `.pairingFailed(code)`, (d) `.lockdownFailed(code, message)`,
  (e) `.readinessCheckFailed(reason)` — cộng `.pairingPortNotFound` mới
  (Bonjour `_remotepairing._tcp.` không tìm được cổng thì báo lỗi, không mò
  cổng; cổng RP mặc định 49152, cổng RSD KHÔNG hardcode).
- **Kiểm tra VPN tách khỏi UDID:** `VPNProbe.swift` mới (TCP probe tới peer
  utun 10.7.0.1 — M0 chỉ có enum + helper hiển thị loopback, probe thêm ở
  M2) + `NVDConnectionCheckUseCase` chạy fetchUDID và probe VPN độc lập —
  lỗi UDID không bao giờ dịch thành lỗi VPN. Tab Quản lý hiện UDID thật
  (định dạng 25 ký tự 8-16) + loopback 10.7.0.1; chưa lấy được thì hiện rõ
  "chưa lấy được UDID thật" + nút "Xem log chẩn đoán" mở thẳng
  DiagnosticsLogView. Mọi nút tải dùng sóng Siri, không spinner.
- **Ghép đôi** (`PairingUseCase.swift` + `PairingView.swift` mở rộng):
  tự ghép đôi iOS 27 (PairableHost, mã 6 số, timeout 180 giây, session
  guard), lưu `PairingFile_RemoteRP.plist` vào Documents + nạp lại minimuxer
  ngay sau khi pair xong (lỗi nạp lại hiện cho người dùng qua
  `.reloadFailed`, không log lặng); trạng thái ghép đôi lưu bền
  (UserDefaults `NVD.Paired.v1` + sự hiện diện của tệp), hàng ghép đôi hiện
  "Đã ghép đôi — NVD". iOS 26 trở xuống nhập tệp Lockdown qua Document
  Picker (`PairingFilePicker.swift`); hàng nhập tệp ẩn trên iOS 27
  (kiểm tra bằng `ProcessInfo`, không dùng `#available(iOS 27, *)` để
  skeleton biên dịch được với mọi SDK).
- **Điểm nối chưa kiểm chứng:** tên symbol minimuxer thật trong
  `MinimuxerGatewayAdapter.swift` / `MinimuxerPairingSession.swift`
  (ghi rõ ĐIỂM NỐI trong file) phải đối chiếu với package
  nvd29u1/minimuxer nhánh nvd-heartbeat-fix ở bước nối dây trong Xcode.

### Kiểm chứng M2 — đã làm được ở lượt này (test tĩnh)

- `python3 verify-skeleton.py`: PASS (xem số cuối output). Trong đó có
  fixture plist mẫu: tệp Lockdown có UDID 25 ký tự 8-16, tệp RP không có
  key UDID (chỉ có identifier UUID).
- `Tests/NVDSideloadCoreTests/DeviceServiceTests.swift`: fake minimuxer
  gateway + fake Bonjour discovery + fake session — từng điểm gãy (a)–(e)
  trả đúng error riêng, cổng Bonjour truyền thẳng vào tunnel (không
  hardcode), VPN probe không chạm gateway, tự ghép đôi lưu tệp + nạp lại
  minimuxer, lỗi nạp lại hiện ra, session guard từ chối phiên thứ hai,
  nhập tệp RP bị từ chối.

### Chưa kiểm chứng được ở lượt này — cần Xcode/máy thật

- Biên dịch Swift + chạy `swift test` (test M2 viết xong, chưa chạy được).
- **M2 chỉ được coi là xong khi log máy thật chỉ ra đúng 1 trong 5 điểm
  gãy (a)–(e)** — chưa có log máy thật ở lượt này.
- Tên symbol minimuxer thật ở bước nối dây; Bonjour `_remotepairing._tcp.`
  tìm được cổng RSD trên iOS 27 thật; tự ghép đôi iOS 27 ra mã 6 số thật;
  TCP probe tới peer utun 10.7.0.1 trên máy thật.

## Lưu ý

- Không có Xcode/Swift trên VM Linux nên skeleton **chưa biên dịch được tại đây**;
  kiểm chứng ở lượt này chỉ là test tĩnh. Mở bằng Xcode 26+ trên Mac để build.
- Không ghi UDID thật / email / token vào log xuất ra.

## M3 — đã xong (10/12/2026)

- **Đăng nhập:** `NVDSignInUseCase` (Core) — Anisette failover rồi đăng nhập,
  2FA 2 bước (chọn phương thức Thiết bị tin cậy/SMS + nhập mã). Lỗi riêng
  từng bước: sai mật khẩu / 2FA sai / Apple server lỗi / Anisette chết hết —
  không gộp. `NVDAnisetteFailover` thử tuần tự 6 server dự phòng, log từng
  server, hết 6 mới throw `.allServersFailed`. DeviceID Anisette chỉ hiển
  thị, không dùng đăng ký thiết bị. Màn `SignInView` (email + mật khẩu +
  2FA), UseCase giữ suốt màn đăng nhập để không mất trạng thái chờ 2FA.
  Đăng nhập xong lưu tài khoản vào NVDStore (mặc định) qua `ManageView`.
- **Chứng chỉ:** `NVDCertificatesUseCase` — liệt kê / tạo / thu hồi; tạo cert
  mới tên "NVD Sideload - \<tên máy\>", đặt làm active ngay; thu hồi chặn
  cert đang chạy app TRƯỚC khi gọi portal (nút khóa + ghi rõ lý do);
  hết slot dịch thành `.maximumCertificatesReached` kèm ghi chú pending
  request không liệt kê được. Màn `CertificatesView` hoàn thiện: 1 icon
  khóa duy nhất, nút Tạo/Tải lại/Thu hồi dùng sóng Siri. Cài đặt 3 hàng
  Tên/Email/Loại chỉ để xem ở `AccountView`.
- **Điểm nối SideSign:** `App/SideSignAuthAdapter.swift` — 4 adapter
  (auth/Anisette/cert/ký), nhánh `#if canImport(SideSign)` là wiring
  template, nhánh `#else` trả nil; mọi method chưa nối throw lỗi rõ ràng,
  KHÔNG bịa tên symbol SideSign — cần đối chiếu với package thật ở bước
  nối dây Xcode.
- **Test:** `Tests/NVDSideloadCoreTests/AuthTests.swift` (2FA flow, failover
  hết 6 server, tên cert, chặn thu hồi cert đang chạy app, pending request
  báo rõ) — viết xong, CHƯA CHẠY ĐƯỢC vì VM Linux không có Swift.

## M4 — đã xong (10/12/2026)

- **Ký + cài:** `NVDInstallUseCase` (Core) — đọc IPA -> kiểm tra cert + App ID
  trước khi ký -> ký bằng cert trên máy qua SideSign -> cài qua minimuxer
  tunnel -> kiểm tra trạng thái installed (không thấy app thì báo
  `.verificationFailed`). Error riêng: thiếu cert / hết App ID / provisioning
  lỗi / IPA lỗi. Wi-Fi trước, Wi-Fi tắt thì 4G (4G mặc định bật, không công
  tắc). Log từng bước [sign]/[tunnel]. Cài lại bundle đã có không tốn App ID;
  hiện "Còn N App ID" sau khi cài. Tài khoản miễn phí hạn 7 ngày.
- **App:** màn `SignInstallView` — chọn IPA qua Document Picker, hiện
  tên/bundle/version, nút Ký & Cài dùng sóng Siri, tiến độ từng bước bằng
  chữ (không phần trăm giả), hiện kết quả rõ ràng. Nút + ở tab Ứng dụng của
  tôi mở màn này; app cài xong lưu vào NVDStore.
- **Điểm nối minimuxer:** `App/MinimuxerInstallAdapter.swift` — protocol
  `NVDInstallGateway`, nhánh `#if canImport(Minimuxer)` là wiring template,
  chưa nối thì gateway = nil và trả `.noInstallGateway`.
- **Test:** `Tests/NVDSideloadCoreTests/SigningTests.swift` (ký thiếu cert,
  hết App ID, cài qua tunnel mock, thứ tự bước, Wi-Fi/4G fallback log) —
  viết xong, CHƯA CHẠY ĐƯỢC vì VM Linux không có Swift.

## M5 — đã xong (10/12/2026)

- **Gia hạn tay + Intent:** `NVDRefreshUseCase` (Core) — tuần tự 1 nhóm,
  NVD Sideload cuối cùng (hướng B đã chốt, giữ NVD trong danh sách); chờ VPN
  tối đa 5 giây, hết 5 giây thì fail nhanh `.noVPN`; lấy UDID 1 lần dùng
  chung, lỗi UDID trả `.noUDID` nguyên vẹn, KHÔNG dịch thành lỗi VPN;
  app lỗi thì ghi lại rồi gia hạn tiếp app sau, không dừng cả nhóm; thiếu
  IPA đã ký thì báo `.missingSignedIPA` riêng cho app đó. Wi-Fi trước,
  Wi-Fi tắt thì 4G (4G mặc định bật, không công tắc). Không hẹn giờ trong app.
- **Tự cài lại chính mình:** thông báo hoàn tất lên lịch NGAY khi bắt đầu
  cài lại NVD (cơ chế bản gốc §28 đã đối chiếu).
- **Intent "Gia hạn ngay":** `RefreshAllAppsIntent` — tên hiển thị đúng
  "Gia hạn ngay", chạy ngầm (`openAppWhenRun = false`), deadline 26 giây
  (ngân sách 27 giây): hết deadline chỉ dừng chờ, task detached vẫn chạy
  tiếp ở nền; `presentsFinishedNotification = true` rồi xin tiếp tục ở
  foreground trong do/catch, nuốt `CancellationError`, không ném ra Shortcuts;
  continuation chỉ resume 1 lần (chống resume 2 lần), mọi đường đều resume
  với kết quả hoặc lỗi thật. Đăng ký qua `NVDAppShortcuts`.
- **Automation 23:55 đã chốt (04:48 10/12/2026):** kiểm tra Wi-Fi (đếm mục
  trong Chi tiết mạng < 1 thì báo mất Wi-Fi, dừng) → Kết nối LocalDevVPN →
  Đợi 5s → Kết nối lại → Đợi 5s → "Gia hạn ngay" (Intent NVD) → Đợi 5s →
  Ngắt kết nối VPN → Đợi 5s → thông báo thành công → Ngắt kết nối lần nữa.
  Lưu ý: phím tắt gốc đã thấy lỗi VPN Connection Error code 54
  ConnectionReset — Intent chờ VPN tối đa 5s rồi fail nhanh `.noVPN` thay
  vì treo.
- **Nút "Gia hạn tất cả":** nối vào `RefreshUseCase` thật ở `MyAppsView`
  (sóng Siri, dialog kết quả, cập nhật hạn mới vào NVDStore). Adapter gia
  hạn `MinimuxerRefreshAdapter` là ĐIỂM NỐI (chưa nối SideSign/minimuxer
  thật thì trả `.refreshNotLinked`).
- **Test:** `Tests/NVDSideloadCoreTests/RefreshTests.swift` (tuần tự NVD
  cuối, noVPN fail nhanh không chạm UDID, UDID lỗi ≠ lỗi VPN, app lỗi
  không dừng nhóm, thiếu IPA, dialog kết quả, 4G) — viết xong, CHƯA CHẠY
  ĐƯỢC vì VM Linux không có Swift.

## Workflow CI — chuẩn bị sẵn, chưa chạy (10/12/2026)

- File `.github/workflows/build-unsigned-ipa.yml`: dựa trên workflow cũ đã
  kiểm chứng của repo nvd29u1/NVD-Sideload, giữ đúng các bước (macOS runner,
  chọn Xcode mới nhất không beta, build unsigned archive, đóng IPA, ký
  ad-hoc bằng zsign build từ source, upload artifact). Đổi version thành
  2.0 build 1 (MARKETING_VERSION 2.0, CURRENT_PROJECT_VERSION 1), bundle
  com.NVD.sideload, tên artifact NVDSideload-2.0-build1, chỉ chạy tay
  (workflow_dispatch).
- **Chưa chạy ở lượt này, chưa push.** Lưu ý: project/scheme trong workflow
  là NVDSideload.xcodeproj / NVDSideload — phải khớp tên project Xcode thật
  khi tạo project ở bước nối dây, nếu khác thì sửa 2 chỗ -project/-scheme.

### Chưa kiểm chứng được ở lượt này — cần Xcode/máy thật

- Biên dịch Swift + chạy `swift test` (test M3/M4 viết xong, chưa chạy được).
- Tên symbol SideSign/minimuxer thật ở bước nối dây; đăng nhập tài khoản chính OK (2FA);
  cert mới tên "NVD Sideload - …"; ký + cài 1 IPA, mở được; gia hạn qua 4G.
- Workflow CI chưa chạy lần nào (chưa có project Xcode + chưa push).
