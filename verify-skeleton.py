#!/usr/bin/env python3
"""Kiểm tra tĩnh skeleton viết lại NVD Sideload (M0).
Chạy: python3 verify-skeleton.py
Không cần Xcode/Swift — chỉ kiểm tra cấu trúc + nội dung.
"""
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent
fails = []
passes = 0


def check(name, ok, detail=""):
    global passes
    if ok:
        passes += 1
        print(f"PASS {name}")
    else:
        fails.append(name)
        print(f"FAIL {name} {detail}")


# 1. File bắt buộc phải có
required = [
    "README.md", "Package.swift",
    "Sources/NVDSideloadCore/Models.swift",
    "Sources/NVDSideloadCore/UDIDValidation.swift",
    "Sources/NVDSideloadCore/PairingFile.swift",
    "Sources/NVDSideloadCore/AnisetteConfig.swift",
    "Sources/NVDSideloadCore/DiagnosticsLog.swift",
    "Sources/NVDSideloadCore/VPNReadiness.swift",
    "Sources/NVDSideloadCore/Theme.swift",
    "Tests/NVDSideloadCoreTests/NVDSideloadCoreTests.swift",
    "App/NVDSideloadApp.swift",
    "App/MyAppsView.swift",
    "App/ManageView.swift",
    "App/CertificatesView.swift",
    "App/PairingView.swift",
    "App/SiriWaveView.swift",
    "App/BorderBeamView.swift",
]
for rel in required:
    check(f"tồn tại {rel}", (ROOT / rel).exists())

all_swift = list(ROOT.rglob("*.swift"))
check("có file Swift", len(all_swift) >= 15, f"({len(all_swift)})")

# 2. Cấm chữ SideStore/AltStore trong code app mới (trừ Anisette URL được giữ theo lệnh).
#    Cho phép trong REWRITE-PLAN.md / README.md (tài liệu giải thích), cấm trong *.swift.
#    NGOẠI LỆ M1 (có ghi chú trong code): 3 file import DB cũ được phép nhắc tên
#    file/model cũ — CHỈ đúng các literal này, chữ nào khác vẫn FAIL:
#    "NVDSideStore" (tên file store cũ), "AltStore.sqlite" (tên file legacy),
#    "AltStore 18" (bản model cũ), "AltStore.xcdatamodeld" (tên model cũ).
allowed_legacy_literals = ("NVDSideStore", "AltStore.sqlite",
                           "AltStore 18", "AltStore.xcdatamodeld")
legacy_allowlist = {"LegacyImport.swift", "LegacySQLiteReader.swift", "NVDStoreTests.swift"}
bad = []
for path in all_swift:
    text = path.read_text(errors="ignore")
    if path.name in legacy_allowlist:
        for lit in allowed_legacy_literals:
            text = text.replace(lit, "")
    for pat in ("SideStore", "AltStore"):
        if pat in text:
            bad.append(f"{path.name}:{pat}")
check("code Swift không chứa SideStore/AltStore (trừ literal DB cũ ở 3 file import)", not bad, str(bad))

# Anisette URL được giữ theo lệnh — phải có trong AnisetteConfig.
anisette = (ROOT / "Sources/NVDSideloadCore/AnisetteConfig.swift").read_text()
check("Anisette mặc định jcoxson",
      "https://mac-ani.jkcoxson.com" in anisette)
check("Anisette header Mac OS X;",
      '"Mac OS X;"' in anisette)
check("Anisette 6 server dự phòng",
      anisette.count("https://") >= 6)

# 3. Không còn spinner trong nút: cấm UIActivityIndicatorView/ProgressView trong App/.
spinner = [str(p) for p in (ROOT / "App").rglob("*.swift")
           if "UIActivityIndicatorView" in p.read_text(errors="ignore")
           or "ProgressView" in p.read_text(errors="ignore")]
check("App/ không dùng spinner/ProgressView", not spinner, str(spinner))
check("SiriWaveView dùng animation thường",
      "repeatForever" in (ROOT / "App/SiriWaveView.swift").read_text())

# 4. Định danh + theme.
pkg = (ROOT / "Package.swift").read_text()
check("Package min iOS 16", ".iOS(.v16)" in pkg)
app = (ROOT / "App/NVDSideloadApp.swift").read_text()
check("Theme Doctor Doom #0B1E13", "#0B1E13" in app)
check("Bundle com.NVD.sideload trong plan/README",
      "com.NVD.sideload" in (ROOT / "README.md").read_text())

# 5. UDID: từ chối UUID, nhận 8-16; RP không có UDID.
udid = (ROOT / "Sources/NVDSideloadCore/UDIDValidation.swift").read_text()
check("UDID từ chối UUID (isUUID)", "isUUID" in udid)
pairing = (ROOT / "Sources/NVDSideloadCore/PairingFile.swift").read_text()
check("PairingFile phân biệt RP/Lockdown", "remotePairing" in pairing and "lockdown" in pairing)

# 6. Log che UDID/email khi xuất.
diag = (ROOT / "Sources/NVDSideloadCore/DiagnosticsLog.swift").read_text()
check("Log che UDID/email khi xuất", "redacted" in diag and "***UDID***" in diag)

# 7. VPN tách khỏi UDID; loopback chỉ 10.7.*.
vpn = (ROOT / "Sources/NVDSideloadCore/VPNReadiness.swift").read_text()
check("Loopback chỉ nhận 10.7.*", 'hasPrefix("10.7.")' in vpn)
check("Cổng RP 49152", "49152" in vpn)

# 8. Plan có đủ milestone M0–M7.
plan = Path(__file__).resolve().parent.parent / "nvd-sideload-check" / "REWRITE-PLAN.md"
check("REWRITE-PLAN.md tồn tại", plan.exists())
if plan.exists():
    plan_text = plan.read_text()
    check("Plan có M0–M7", all(f"M{i}" in plan_text for i in range(8)))

# 9. M1 — Model dữ liệu + import cũ + màn Nhật ký chẩn đoán.
import ast
import sqlite3
import tempfile
import xml.etree.ElementTree as ET

m1_files = [
    "Sources/NVDSideloadCore/NVDStoreModel.swift",
    "Sources/NVDSideloadCore/NVDStore.swift",
    "Sources/NVDSideloadCore/LegacyImport.swift",
    "App/DiagnosticsLogView.swift",
    "App/LegacySQLiteReader.swift",
    "Tests/NVDSideloadCoreTests/NVDStoreTests.swift",
    "App/NVD.xcdatamodeld/NVD.xcdatamodel/contents",
    "App/NVD.xcdatamodeld/.xccurrentversion",
]
for rel in m1_files:
    check(f"M1 tồn tại {rel}", (ROOT / rel).exists())

# 9a. Model XML: 3 entity + đủ thuộc tính theo brief.
xcdm = ROOT / "App/NVD.xcdatamodeld/NVD.xcdatamodel/contents"
xml_entities = {}
if xcdm.exists():
    xml_root = ET.parse(xcdm).getroot()
    for ent in xml_root.findall("entity"):
        xml_entities[ent.get("name")] = {
            a.get("name") for a in ent.findall("attribute")}
    check("xcdatamodeld có 3 entity",
          set(xml_entities) == {"NVDInstalledApp", "NVDAppleAccount", "NVDCertificate"},
          str(set(xml_entities)))
    for ent, req in {
        "NVDInstalledApp": {"bundleIdentifier", "name", "version", "teamID",
                            "expirationDate", "refreshedDate", "storedIPAURL"},
        "NVDAppleAccount": {"email", "displayName", "teamID", "accountType", "isDefault"},
        "NVDCertificate": {"name", "serialNumber", "expirationDate",
                           "hasPrivateKeyOnDevice"},
    }.items():
        check(f"xcdatamodeld {ent} đủ thuộc tính",
              req <= xml_entities.get(ent, set()),
              str(req - xml_entities.get(ent, set())))

# 9b. Model bằng code khớp XML (cùng entity + cùng thuộc tính).
model_swift = (ROOT / "Sources/NVDSideloadCore/NVDStoreModel.swift").read_text()
code_entities = {}
for func_name, ent_name in (("installedAppEntity", "NVDInstalledApp"),
                            ("appleAccountEntity", "NVDAppleAccount"),
                            ("certificateEntity", "NVDCertificate")):
    m = re.search(rf"func {func_name}\(\)[^{{]*\{{(.*?)\n    \}}",
                  model_swift, re.S)
    if m:
        code_entities[ent_name] = set(re.findall(r'attribute\("(\w+)"', m.group(1)))
check("model code khớp XML (entity + thuộc tính)",
      code_entities == xml_entities,
      str({k: (code_entities.get(k), xml_entities.get(k))
           for k in set(code_entities) | set(xml_entities)
           if code_entities.get(k) != xml_entities.get(k)}))

# 9c. NVDStore: App Group + fallback sandbox riêng + CRUD.
store_swift = (ROOT / "Sources/NVDSideloadCore/NVDStore.swift").read_text()
check("NVDStore dùng App Group group.com.NVD.sideload",
      "group.com.NVD.sideload" in store_swift)
check("NVDStore fallback Application Support khi mất App Group",
      "applicationSupportDirectory" in store_swift and "isUsingPrivateDatabase" in store_swift)
check("NVDStore file mới NVD.sqlite",
      '"NVD.sqlite"' in (ROOT / "Sources/NVDSideloadCore/NVDStoreModel.swift").read_text()
      and "NVDStoreIdentity.storeFileName" in store_swift)
for method in ("fetchInstalledApps", "insertApp", "updateApp", "deleteApp",
               "fetchAccounts", "insertAccount", "setDefaultAccount", "deleteAccount",
               "fetchCertificates", "insertCertificate", "deleteCertificate"):
    check(f"NVDStore có CRUD {method}", f"func {method}" in store_swift)

# 9d. Import cũ: chỉ-đọc, tên file/entity thật từ source cũ, chạy 1 lần.
legacy_swift = (ROOT / "Sources/NVDSideloadCore/LegacyImport.swift").read_text()
reader_swift = (ROOT / "App/LegacySQLiteReader.swift").read_text()
check("Import biết file store cũ NVDSideStore.sqlite + legacy AltStore.sqlite",
      '"NVDSideStore.sqlite"' in legacy_swift and '"AltStore.sqlite"' in legacy_swift)
check("Import biết entity cũ InstalledApp/Account/Team",
      all(s in legacy_swift for s in ("ZINSTALLEDAPP", "ZACCOUNT", "ZTEAM")))
check("Reader mở DB cũ CHỈ-ĐỌC (SQLITE_OPEN_READONLY)",
      "SQLITE_OPEN_READONLY" in reader_swift)
check("Reader không có câu SQL ghi (INSERT/UPDATE/DELETE)",
      not re.search(r"\b(INSERT\s+INTO|UPDATE\s+\w+\s+SET|DELETE\s+FROM)\b",
                    reader_swift, re.I), "có câu SQL ghi trong reader")
check("Import chạy 1 lần (cờ UserDefaults)",
      "NVD.LegacyImportCompleted.v1" in legacy_swift)
check("Import lỗi thì bỏ qua + ghi log, không throw ra ngoài",
      "importIfNeeded" in legacy_swift and "Bỏ qua import DB cũ" in legacy_swift)
check("Import KHÔNG import chứng chỉ (DB cũ không có entity cert)",
      "KHÔNG import" in legacy_swift)

# 9e. Màn Nhật ký chẩn đoán: xem/lọc/xuất/xóa, sóng Siri thay spinner.
diag_view = (ROOT / "App/DiagnosticsLogView.swift").read_text()
check("DiagnosticsLogView có lọc theo category",
      "Picker" in diag_view and "segmented" in diag_view
      and all(c in diag_view for c in ("tunnel", "pairing", "sign", "refresh", "auth")))
check("DiagnosticsLogView xuất log qua share sheet (UIActivityViewController)",
      "UIActivityViewController" in diag_view and "exportText" in diag_view)
check("DiagnosticsLogView có nút Xóa log + xác nhận",
      "Xóa log" in diag_view and "confirmationDialog" in diag_view)
check("DiagnosticsLogView dùng sóng Siri khi tải, không spinner",
      "SiriWaveView" in diag_view and "SiriWaveButton" in diag_view)
check("DiagnosticsLogView đọc log từ file đã lưu",
      "loadPersistedEntries" in diag_view)
check("DiagnosticsLog che thêm token khi xuất",
      "***TOKEN***" in (ROOT / "Sources/NVDSideloadCore/DiagnosticsLog.swift").read_text())

# 9f. Test mới cho M1.
tests_m1 = (ROOT / "Tests/NVDSideloadCoreTests/NVDStoreTests.swift").read_text()
for case in ("testModelHasThreeEntities", "testInstalledAppCRUDInMemory",
             "testAccountDefaultCRUDInMemory", "testCertificateCRUDInMemory",
             "testLegacyMapApp", "testLegacyMapAppStoredIPAOnlyWhenFileExists",
             "testLegacyMapAccount", "testLogFilterByCategory",
             "testLogExportRedactsUDIDEmailAndToken", "testLogParseRoundTrip"):
    check(f"test M1 có {case}", f"func {case}" in tests_m1)

# 9g. Fixture SQLite mẫu: chạy đúng câu SELECT của reader trên DB cũ giả lập.
#     (Schema fixture dựng từ tên attribute thật trong model cũ "AltStore 18"
#     + quy ước Z_ của Core Data; DB thật trên máy mới kiểm chứng 100%.)
def _swift_string_list(src, var_name):
    m = re.search(rf"let {var_name} = (\[[^\]]*\])", src)
    return ast.literal_eval(m.group(1)) if m else []

try:
    app_cols = _swift_string_list(reader_swift, "appColumns")
    account_cols = _swift_string_list(reader_swift, "accountColumns")
    check("fixture: đọc được cột SELECT từ LegacySQLiteReader.swift",
          len(app_cols) >= 10 and len(account_cols) >= 4, f"{app_cols} {account_cols}")
    with tempfile.TemporaryDirectory() as tmp:
        db_path = f"{tmp}/NVDSideStore.sqlite"
        con = sqlite3.connect(db_path)
        cur = con.cursor()
        cur.execute("""CREATE TABLE ZINSTALLEDAPP (Z_PK INTEGER PRIMARY KEY, ZNAME TEXT,
            ZVERSION TEXT, ZBUILDVERSION TEXT, ZBUNDLEIDENTIFIER TEXT,
            ZRESIGNEDBUNDLEIDENTIFIER TEXT, ZEXPIRATIONDATE REAL, ZREFRESHEDDATE REAL,
            ZISACTIVE INTEGER, ZSIGNINGACCOUNTID TEXT, ZTEAM INTEGER)""")
        cur.execute("""CREATE TABLE ZACCOUNT (Z_PK INTEGER PRIMARY KEY, ZAPPLEID TEXT,
            ZIDENTIFIER TEXT, ZFIRSTNAME TEXT, ZLASTNAME TEXT, ZISACTIVEACCOUNT INTEGER)""")
        cur.execute("""CREATE TABLE ZTEAM (Z_PK INTEGER PRIMARY KEY, ZIDENTIFIER TEXT,
            ZNAME TEXT, ZTYPE INTEGER, ZISACTIVETEAM INTEGER, ZACCOUNT INTEGER)""")
        cur.execute("INSERT INTO ZTEAM VALUES (1, 'ABCDE12345', 'Team 1', 3, 1, 10)")
        cur.execute("INSERT INTO ZACCOUNT VALUES (10, 'test1@example.com', 'ACC1', "
                    "'Kỹ thuật', 'SCN', 1)")
        cur.execute("INSERT INTO ZINSTALLEDAPP VALUES (100, 'NVD Files', '3.0.0', '3', "
                    "'com.NVD.files', 'com.NVD.files', 800000000.0, 799400000.0, 1, "
                    "'11111111-2222-3333-4444-555555555555', 1)")
        con.commit()
        cols = ["Z_PK"] + [c for c in app_cols if c != "Z_PK"]
        row = cur.execute(
            f"SELECT {', '.join(cols)} FROM ZINSTALLEDAPP").fetchone()
        got = dict(zip(cols, row))
        check("fixture: SELECT app trả đúng hàng",
              got.get("ZNAME") == "NVD Files" and got.get("ZVERSION") == "3.0.0"
              and got.get("ZRESIGNEDBUNDLEIDENTIFIER") == "com.NVD.files"
              and got.get("ZTEAM") == 1, str(got))
        # Join team bằng tay như reader làm: ZTEAM (FK) -> ZTEAM.ZIDENTIFIER.
        team = cur.execute("SELECT ZIDENTIFIER, ZTYPE FROM ZTEAM WHERE Z_PK = ?",
                           (got["ZTEAM"],)).fetchone()
        check("fixture: join team ra đúng teamID + loại free",
              team == ("ABCDE12345", 3), str(team))
        cols2 = ["Z_PK"] + [c for c in account_cols if c != "Z_PK"]
        arow = cur.execute(
            f"SELECT {', '.join(cols2)} FROM ZACCOUNT").fetchone()
        agot = dict(zip(cols2, arow))
        check("fixture: SELECT account trả đúng hàng",
              agot.get("ZAPPLEID") == "test1@example.com"
              and agot.get("ZISACTIVEACCOUNT") == 1, str(agot))
        # Ngày Core Data: REAL = giây từ 2001-01-01.
        import datetime
        ref = datetime.datetime(2001, 1, 1, tzinfo=datetime.timezone.utc)
        expiry = ref + datetime.timedelta(seconds=got["ZEXPIRATIONDATE"])
        check("fixture: ngày hết hạn Core Data đổi đúng",
              expiry.year == 2026 and expiry.month == 5, str(expiry))
        con.close()
except Exception as e:  # noqa: BLE001 - fixture lỗi thì báo FAIL rõ ràng
    check("fixture SQLite mẫu chạy được", False, repr(e))

# 9h. README đánh dấu M1 xong.
check("README đánh dấu M1 xong", "[x] M1" in (ROOT / "README.md").read_text())

# 10. M2 — Pairing + UDID + Kiểm tra kết nối.
m2_files = [
    "Sources/NVDSideloadCore/DeviceService.swift",
    "Sources/NVDSideloadCore/VPNProbe.swift",
    "Sources/NVDSideloadCore/ConnectionCheckUseCase.swift",
    "Sources/NVDSideloadCore/PairingUseCase.swift",
    "App/MinimuxerGatewayAdapter.swift",
    "App/RemotePairingDiscoveryImpl.swift",
    "App/MinimuxerPairingSession.swift",
    "App/PairingFilePicker.swift",
    "Tests/NVDSideloadCoreTests/DeviceServiceTests.swift",
]
for rel in m2_files:
    check(f"M2 tồn tại {rel}", (ROOT / rel).exists())

ds = (ROOT / "Sources/NVDSideloadCore/DeviceService.swift").read_text()
udid_err = (ROOT / "Sources/NVDSideloadCore/UDIDValidation.swift").read_text()
check("M2 UDIDError có .pairingPortNotFound",
      "case pairingPortNotFound" in udid_err
      and "Không tìm thấy cổng ghép nối qua Bonjour" in udid_err)
for case in ("gatewayNotInitialized", "endpointUnavailable", "pairingFailed",
             "lockdownFailed", "readinessCheckFailed", "pairingPortNotFound"):
    check(f"M2 DeviceService phân biệt lỗi .{case}", case in ds)
_m = re.search(r"public func fetchUDID\(\) async throws -> UDIDResult \{(.*?)\n    private func fetchUDIDViaTunnel",
                ds, re.S)
_fetch_body = _m.group(1) if _m else ""
check("M2 thứ tự UDID-first: MobileGestalt -> tệp Lockdown -> tunnel",
      bool(_fetch_body)
      and _fetch_body.index("mobileGestaltUDID") < _fetch_body.index("savedLockdownUDID")
      < _fetch_body.index("fetchUDIDViaTunnel"))
check("M2 tệp RP không dùng identifier làm UDID",
      "không dùng làm UDID" in ds)
check("M2 Anisette chỉ hiển thị, không dùng đăng ký thiết bị",
      "CHỈ hiển thị" in ds)
check("M2 DeviceService log theo category [pairing]/[tunnel]",
      'log.log(.tunnel,' in ds and 'log.log(.pairing,' in ds)
check("M2 DeviceService dùng protocol gateway (điểm nối minimuxer)",
      "protocol NVDMinimuxerGateway" in ds and "NVDMinimuxerGatewayAdapter" in
      (ROOT / "App/MinimuxerGatewayAdapter.swift").read_text())
check("M2 adapter ghi rõ ĐIỂM NỐI + makeIfAvailable",
      "ĐIỂM NỐI" in (ROOT / "App/MinimuxerGatewayAdapter.swift").read_text()
      and "makeIfAvailable" in (ROOT / "App/MinimuxerGatewayAdapter.swift").read_text())

# 10a. Không hardcode cổng RSD (ngoại trừ 49152 là cổng RP).
core_app_swift = [p for p in list((ROOT / "Sources").rglob("*.swift"))
                  + list((ROOT / "App").rglob("*.swift"))]
check("M2 không hardcode cổng lockdown 62078",
      not any("62078" in p.read_text(errors="ignore") for p in core_app_swift))
check("M2 DeviceService không chứa literal 49152 (dùng NVDVPN.remotePairingPort)",
      "49152" not in ds and "remotePairingPort" in ds)
check("M2 VPNProbe mặc định dùng NVDVPN.remotePairingPort",
      "NVDVPN.remotePairingPort" in (ROOT / "Sources/NVDSideloadCore/VPNProbe.swift").read_text())
check("M2 VPNProbe không gọi fetchUDID (tách khỏi UDID)",
      "fetchUDID" not in (ROOT / "Sources/NVDSideloadCore/VPNProbe.swift").read_text())
check("M2 Bonjour _remotepairing._tcp. trong discovery",
      "_remotepairing._tcp." in
      (ROOT / "App/RemotePairingDiscoveryImpl.swift").read_text())

# 10b. Pairing: 180 giây, session guard, lưu PairingFile_RemoteRP.plist,
#      nạp lại minimuxer hiện lỗi, nhập tệp Lockdown, ẩn hàng nhập trên iOS 27.
pairing_uc = (ROOT / "Sources/NVDSideloadCore/PairingUseCase.swift").read_text()
check("M2 PairingUseCase timeout 180 giây", "pairingTimeout: TimeInterval = 180" in pairing_uc)
check("M2 PairingUseCase có session guard",
      "sessionAlreadyActive" in pairing_uc)
check("M2 PairingUseCase lưu PairingFile_RemoteRP.plist",
      "PairingFile_RemoteRP.plist" in
      (ROOT / "Sources/NVDSideloadCore/DeviceService.swift").read_text())
check("M2 lỗi nạp lại minimuxer hiện cho người dùng (reloadFailed)",
      "reloadFailed" in pairing_uc and "không log lặng" in pairing_uc)
check("M2 nhập tệp Lockdown từ chối tệp RP",
      "invalidPairingFile" in pairing_uc)
pairing_view = (ROOT / "App/PairingView.swift").read_text()
check("M2 PairingView hiện 'Đã ghép đôi — NVD'",
      "Đã ghép đôi — NVD" in pairing_view)
check("M2 PairingView ẩn hàng nhập tệp trên iOS 27",
      "if !NVDDeviceInfo.isIOS27OrLater" in pairing_view)
check("M2 PairingView dùng Document Picker nhập tệp",
      "PairingFilePicker" in pairing_view)
check("M2 PairingView không còn TODO M2", "TODO M2" not in pairing_view)

# 10c. Kiểm tra kết nối: UDID thật + loopback, chưa lấy được thì nói rõ + nút xem log.
manage = (ROOT / "App/ManageView.swift").read_text()
check("M2 ManageView chạy NVDConnectionCheckUseCase thật",
      "NVDConnectionCheckUseCase" in manage and "TODO M2" not in manage)
check("M2 ManageView hiện 'chưa lấy được UDID thật' + nút 'Xem log chẩn đoán'",
      "Chưa lấy được UDID thật." in manage
      and "Xem log chẩn đoán" in manage and "DiagnosticsLogView()" in manage)
check("M2 ManageView trạng thái ghép đôi lấy từ NVDPairingState",
      "NVDPairingState.isPaired()" in manage)
check("M2 UseCase tách UDID khỏi VPN (không dịch lỗi UDID thành lỗi VPN)",
      "KHÔNG BAO GIỜ dịch thành lỗi VPN" in
      (ROOT / "Sources/NVDSideloadCore/ConnectionCheckUseCase.swift").read_text())

# 10d. Test mới cho M2.
tests_m2 = (ROOT / "Tests/NVDSideloadCoreTests/DeviceServiceTests.swift").read_text()
for case in ("testFetchUDIDFromLockdownFile", "testRPFileHasNoUDIDFallsThroughToTunnel",
             "testUDIDFormat25Chars", "testGatewayNilIsPointA",
             "testPairingFileNilIsPointA", "testEndpointNilIsPointB",
             "testPairingFailedIsPointC", "testLockdownFailedIsPointD",
             "testLockdownNoValueIsPointD", "testReadinessFailedIsPointE",
             "testPairingPortNotFoundWhenBonjourFindsNothing",
             "testDiscoveredPortPassedToTunnelNotHardcoded",
             "testDiscoveredDefaultRPPort49152", "testMobileGestaltNilOnLinux",
             "testConnectionCheckReportsUDIDErrorAndVPNSeparately",
             "testConnectionCheckHappyPath", "testPairingTimeoutIs180",
             "testSelfPairingSavesFileAndReloadsGateway",
             "testSelfPairingReloadFailureSurfacesError",
             "testSessionGuardRejectsSecondSession",
             "testImportLockdownFile", "testImportRPFileIsRejected",
             "testPairingStateRoundTrip"):
    check(f"test M2 có {case}", f"func {case}" in tests_m2)
check("test M2 có fake minimuxer gateway",
      "FakeMinimuxerGateway" in tests_m2 and "FakeRemotePairingDiscovery" in tests_m2
      and "FakeSelfPairingSession" in tests_m2)

# 10e. Fixture plist mẫu: tệp Lockdown có UDID thật, tệp RP không có UDID.
#      (Kiểm tra dữ liệu fixture + quy tắc phân loại, vì test Swift chưa chạy
#      được trên VM Linux — test Swift thật chạy bằng `swift test` trên Mac.)
import plistlib
try:
    with tempfile.TemporaryDirectory() as tmp:
        lockdown_path = f"{tmp}/PairingFile_Lockdown.plist"
        rp_path = f"{tmp}/PairingFile_RemoteRP.plist"
        with open(lockdown_path, "wb") as f:
            plistlib.dump({"UDID": "12345678-1234567890ABCDEF",
                           "EscrowBag": b"\x01\x02\x03"}, f, fmt=plistlib.FMT_BINARY)
        with open(rp_path, "wb") as f:
            plistlib.dump({"identifier": "11111111-2222-3333-4444-555555555555",
                           "private_key": b"\x01", "public_key": b"\x02"},
                          f, fmt=plistlib.FMT_BINARY)
        with open(lockdown_path, "rb") as f:
            lockdown = plistlib.load(f)
        with open(rp_path, "rb") as f:
            rp = plistlib.load(f)
        check("fixture M2: tệp Lockdown có UDID 25 ký tự 8-16",
              lockdown.get("UDID") == "12345678-1234567890ABCDEF"
              and len(lockdown["UDID"]) == 25)
        check("fixture M2: tệp RP không có key UDID, chỉ có identifier UUID",
              "UDID" not in rp and "UniqueDeviceID" not in rp
              and rp.get("identifier") == "11111111-2222-3333-4444-555555555555")
        check("fixture M2: identifier RP là UUID, không phải UDID thật",
              len(rp["identifier"].split("-")) == 5
              and len(lockdown["UDID"].split("-")) == 2)
except Exception as e:  # noqa: BLE001
    check("fixture plist M2 chạy được", False, repr(e))

# 10f. README đánh dấu M2 xong.
check("README đánh dấu M2 xong", "[x] M2" in (ROOT / "README.md").read_text())

# 11. M3 — Đăng nhập + Anisette + Chứng chỉ.
m3_files = [
    "Sources/NVDSideloadCore/AuthService.swift",
    "Sources/NVDSideloadCore/CertificatesService.swift",
    "App/SideSignAuthAdapter.swift",
    "App/SignInView.swift",
    "App/AccountView.swift",
    "Tests/NVDSideloadCoreTests/AuthTests.swift",
]
for rel in m3_files:
    check(f"M3 tồn tại {rel}", (ROOT / rel).exists())

auth = (ROOT / "Sources/NVDSideloadCore/AuthService.swift").read_text()
for case in ("wrongPassword", "twoFactorRequired", "wrongTwoFactorCode",
             "appleServerError", "anisetteUnavailable", "authNotLinked"):
    check(f"M3 AuthError có .{case}", f"case {case}" in auth)
check("M3 lỗi đăng nhập không gộp (mỗi bước một case)",
      "MỖI BƯỚC MỘT LỖI RIÊNG" in auth)
check("M3 2FA có chọn phương thức (trustedDevice/sms)",
      "trustedDevice" in auth and "case sms" in auth)
check("M3 SignInUseCase có trạng thái chờ 2FA",
      "awaitingTwoFactor" in auth and "submitTwoFactorCode" in auth)
check("M3 Anisette failover thử tuần tự 6 server + log từng server",
      "fallbackServers" in auth and "allServersFailed" in auth
      and "thử server" in auth)
check("M3 Anisette deviceID chỉ hiển thị, không dùng đăng ký thiết bị",
      "CHỈ để đăng nhập/ký" in auth)
check("M3 đăng nhập ghi log [auth] trước khi hiện UI",
      "log.log(.auth," in auth)

certs = (ROOT / "Sources/NVDSideloadCore/CertificatesService.swift").read_text()
for case in ("certificatesNotLinked", "maximumCertificatesReached",
             "cannotRevokeRunningAppCertificate", "noUsableCertificate"):
    check(f"M3 CertificateError có .{case}", f"case {case}" in certs)
check("M3 hết slot báo rõ pending request không liệt kê được",
      "không liệt kê được" in certs and "chờ xử lý" in certs)
check("M3 thu hồi chặn cert đang chạy app trước khi gọi portal",
      "canRevoke" in certs and "cannotRevokeRunningAppCertificate" in certs)
check("M3 cert mới đặt làm active ngay",
      "setActive(serialNumber:" in certs)
check("M3 tên cert mới 'NVD Sideload - <tên máy>'",
      "newCertificateName(deviceName:" in certs)

adapter = (ROOT / "App/SideSignAuthAdapter.swift").read_text()
check("M3 adapter ghi rõ ĐIỂM NỐI + không bịa tên symbol SideSign",
      "ĐIỂM NỐI" in adapter and "KHÔNG BỊA tên symbol" in adapter)
check("M3 adapter có nhánh #if canImport(SideSign) + nhánh #else throw rõ",
      "#if canImport(SideSign)" in adapter and "#else" in adapter
      and "authNotLinked" in adapter)
for cls in ("NVDSideSignAuthAdapter", "NVDSideSignAnisetteAdapter",
            "NVDSideSignCertificatesAdapter", "NVDSideSignSigningAdapter"):
    check(f"M3 adapter có {cls}", cls in adapter)

signin_view = (ROOT / "App/SignInView.swift").read_text()
check("M3 SignInView có email + mật khẩu + mã 2FA",
      "TextField(\"Email\"" in signin_view and "SecureField(\"Mật khẩu\"" in signin_view
      and "Mã xác minh" in signin_view)
check("M3 SignInView có chọn phương thức 2FA",
      "Picker(\"Nhận mã qua\"" in signin_view)
check("M3 SignInView dùng sóng Siri khi tải",
      "SiriWaveButton" in signin_view)
check("M3 SignInView giữ UseCase suốt phiên 2FA (không tạo mới ở bước nhập mã)",
      "signInUseCase" in signin_view)

account_view = (ROOT / "App/AccountView.swift").read_text()
check("M3 AccountView có 3 hàng Tên/Email/Loại chỉ để xem",
      all(s in account_view for s in ('Text("Tên")', 'Text("Email")', 'Text("Loại")'))
      and "TextField" not in account_view)

cert_view = (ROOT / "App/CertificatesView.swift").read_text()
check("M3 CertificatesView dùng sóng Siri cho Tạo/Tải lại",
      cert_view.count("SiriWaveButton") >= 2)
check("M3 CertificatesView chỉ 1 icon khóa",
      cert_view.count("key.fill") == 1, f"({cert_view.count('key.fill')})")
check("M3 CertificatesView khóa nút Thu hồi cert đang chạy app + ghi rõ lý do",
      "Đang chạy app này nên không thu hồi được." in cert_view
      and "canRevoke" in cert_view)
check("M3 CertificatesView không còn TODO M3", "TODO M3" not in cert_view)

tests_m3 = (ROOT / "Tests/NVDSideloadCoreTests/AuthTests.swift").read_text()
for case in ("testTwoFactorFlow", "testWrongPasswordIsDistinctError",
             "testWrongTwoFactorCodeIsDistinctError", "testAppleServerErrorIsDistinctError",
             "testAnisetteFailoverSucceedsOnLastServer",
             "testAnisetteFailoverAllSixServersDead",
             "testSignInFailsDistinctlyWhenAnisetteDead",
             "testCertificateNameUsesDeviceName",
             "testRevokeRunningAppCertificateIsBlocked",
             "testRevokeOtherCertificateIsAllowed",
             "testMaximumCertificatesReportsPendingRequestClearly",
             "testCreateCertificateSetsActive", "testListCertificatesReturnsCerts"):
    check(f"test M3 có {case}", f"func {case}" in tests_m3)

# 12. M4 — Ký + cài IPA.
m4_files = [
    "Sources/NVDSideloadCore/SigningService.swift",
    "Sources/NVDSideloadCore/InstallUseCase.swift",
    "App/MinimuxerInstallAdapter.swift",
    "App/SignInstallView.swift",
    "Tests/NVDSideloadCoreTests/SigningTests.swift",
]
for rel in m4_files:
    check(f"M4 tồn tại {rel}", (ROOT / rel).exists())

signing = (ROOT / "Sources/NVDSideloadCore/SigningService.swift").read_text()
for case in ("noCertificate", "appIDsExhausted", "provisioningFailed",
             "invalidIPA", "signingNotLinked"):
    check(f"M4 SigningError có .{case}", f"case {case}" in signing)
check("M4 IPAInfo parse Info.plist (CFBundleIdentifier/ShortVersionString)",
      "CFBundleIdentifier" in signing and "CFBundleShortVersionString" in signing)

install = (ROOT / "Sources/NVDSideloadCore/InstallUseCase.swift").read_text()
check("M4 InstallUseCase có bước đọc IPA -> ký -> cài -> kiểm tra",
      all(s in install for s in ("readingIPA", "signing", "installing", "verifying", "done")))
check("M4 cài xong kiểm tra trạng thái installed",
      "isAppInstalled" in install and "verificationFailed" in install)
check("M4 Wi-Fi trước, Wi-Fi tắt thì 4G",
      "Cài qua Wi-Fi" in install and "cài qua 4G" in install)
check("M4 log từng bước [sign]/[install] ([sign] + [tunnel])",
      "log.log(.sign," in install and "log.log(.tunnel," in install)
check("M4 hết App ID báo đúng lỗi, cài lại bundle cũ không tốn App ID",
      "appIDsExhausted" in install and "appIDsConsumed" in install)
check("M4 cập nhật 'Còn N App ID' sau khi cài",
      "remainingAppIDsAfterInstall" in install)
check("M4 tài khoản miễn phí hạn 7 ngày",
      "isFreeAccount ? 7 : 365" in install)

minimuxer_install = (ROOT / "App/MinimuxerInstallAdapter.swift").read_text()
check("M4 adapter cài ghi rõ ĐIỂM NỐI + nhánh #else trả nil",
      "ĐIỂM NỐI" in minimuxer_install and "#if canImport(Minimuxer)" in minimuxer_install
      and "makeIfAvailable" in minimuxer_install)

sign_view = (ROOT / "App/SignInstallView.swift").read_text()
check("M4 SignInstallView chọn IPA qua Document Picker",
      "fileImporter" in sign_view and '"ipa"' in sign_view)
check("M4 SignInstallView hiện tên/bundle/version IPA",
      'Text("Tên")' in sign_view and 'Text("Bundle")' in sign_view
      and 'Text("Phiên bản")' in sign_view)
check("M4 SignInstallView nút Ký & Cài dùng sóng Siri",
      "SiriWaveButton" in sign_view and '"Ký & Cài"' in sign_view)
check("M4 SignInstallView tiến độ bằng chữ, không phần trăm giả",
      "currentStep" in sign_view and "100%" not in sign_view and "percent" not in sign_view.lower())
check("M4 SignInstallView hiện 'Còn N App ID'",
      "Còn App ID" in sign_view)
check("M4 SignInstallView lưu app đã cài qua onInstalled",
      "onInstalled" in sign_view)
check("M4 MyAppsView nút + mở SignInstallView + lưu app vào NVDStore",
      "SignInstallView" in (ROOT / "App/MyAppsView.swift").read_text()
      and "insertApp" in (ROOT / "App/MyAppsView.swift").read_text()
      and "TODO M4" not in (ROOT / "App/MyAppsView.swift").read_text())
check("M4 ManageView lưu tài khoản đăng nhập vào NVDStore",
      "saveAccount" in manage and "insertAccount" in manage)

tests_m4 = (ROOT / "Tests/NVDSideloadCoreTests/SigningTests.swift").read_text()
for case in ("testSignWithoutCertificateReportsNoCertificate",
             "testAppIDsExhaustedReportsCorrectError",
             "testKnownBundleDoesNotConsumeAppID",
             "testRemainingAppIDsAfterInstall",
             "testIPAInfoParsing",
             "testIPAInfoParsingMissingBundleIDThrowsInvalidIPA",
             "testInstallViaTunnelMockReportsStepsInOrder",
             "testInstallFailureIsDistinctError",
             "testVerificationFailedWhenAppNotInstalled",
             "testWiFiFirstCellularFallbackLog",
             "testNoInstallGatewayReportsDistinctError"):
    check(f"test M4 có {case}", f"func {case}" in tests_m4)

# 13. Workflow CI (chuẩn bị sẵn, chưa push, chưa chạy).
wf = ROOT / ".github/workflows/build-unsigned-ipa.yml"
check("CI tồn tại .github/workflows/build-unsigned-ipa.yml", wf.exists())
if wf.exists():
    wf_text = wf.read_text()
    check("CI ghi rõ chưa chạy ở lượt này",
          "CHƯA CHẠY" in wf_text)
    check("CI version 2.0 build 1",
          "MARKETING_VERSION=2.0" in wf_text and "CURRENT_PROJECT_VERSION=1" in wf_text)
    check("CI bundle com.NVD.sideload",
          "com.NVD.sideload" in wf_text)
    check("CI tên artifact NVDSideload-2.0-build1",
          "NVDSideload-2.0-build1" in wf_text)
    check("CI giữ các bước đã kiểm chứng (macOS, Xcode, build unsigned, zsign, upload)",
          all(s in wf_text for s in ("macos-latest", "xcodebuild archive",
                                     "CODE_SIGNING_ALLOWED=NO", "zsign", "upload-artifact")))
    check("CI chỉ chạy tay (workflow_dispatch)",
          "workflow_dispatch" in wf_text)

# 14. M5 — Gia hạn tay + Intent "Gia hạn ngay".
refresh = (ROOT / "Sources/NVDSideloadCore/RefreshService.swift").read_text()
check("M5 có RefreshService.swift", (ROOT / "Sources/NVDSideloadCore/RefreshService.swift").exists())
check("M5 lỗi UDID giữ nguyên, không dịch thành lỗi VPN",
      "case noUDID(NVDUDIDError)" in refresh and "case noVPN" in refresh)
check("M5 chờ VPN tối đa 5 giây, fail nhanh noVPN",
      "maxVPNWaitSeconds: TimeInterval = 5" in refresh and ".noVPN" in refresh)
check("M5 tuần tự 1 nhóm, NVD Sideload cuối cùng (hướng B)",
      "selfBundleIdentifier" in refresh and "NVD Sideload (cuối cùng)" in refresh)
check("M5 NVD vẫn trong danh sách gia hạn, không tách ra",
      "selfRefreshed" in refresh)
check("M5 thông báo hoàn tất lên lịch ngay khi bắt đầu cài lại chính mình",
      "scheduleCompletionNotification" in refresh)
check("M5 app lỗi không dừng cả nhóm (failed riêng từng app)",
      "failed.append" in refresh and "refreshed.append" in refresh)
check("M5 thiếu IPA đã ký báo lỗi riêng, không crash",
      "missingSignedIPA" in refresh)
check("M5 4G mặc định bật: Wi-Fi trước, Wi-Fi tắt thì 4G",
      "Gia hạn qua Wi-Fi" in refresh and "gia hạn qua 4G" in refresh)
check("M5 không hẹn giờ trong app",
      "KHÔNG hẹn giờ trong app" in refresh and "23:55" in refresh)
check("M5 cờ presentsFinishedNotification trên operation (mẫu SideStore cũ)",
      "presentsFinishedNotification" in refresh)

intent = (ROOT / "App/RefreshAllAppsIntent.swift").read_text()
check("M5 Intent tên hiển thị đúng 'Gia hạn ngay'",
      '"Gia hạn ngay"' in intent)
check("M5 Intent chạy ngầm, không mở app (openAppWhenRun = false)",
      "openAppWhenRun: Bool = false" in intent)
check("M5 Intent deadline 26 giây (ngân sách 27 giây)",
      "intentDeadlineSeconds: TimeInterval = 26" in intent)
check("M5 Intent hết deadline chỉ dừng chờ, task detached vẫn chạy tiếp",
      "Task.detached" in intent and "CHỈ DỪNG CHỜ" in intent)
check("M5 Intent continuation chỉ resume 1 lần (chống resume 2 lần)",
      "NVDContinuationOnce" in intent)
check("M5 Intent không có đường guard-return trơ làm treo continuation",
      "guard let operation else" not in intent)
check("M5 Intent bọc requestToContinueInForeground trong do/catch, nuốt CancellationError",
      "requestToContinueInForeground()" in intent and "CancellationError" in intent
      and "KHÔNG BAO GIỜ ném ra Shortcuts" in intent)
check("M5 Intent đặt presentsFinishedNotification = true khi hết deadline",
      "presentsFinishedNotification = true" in intent)
check("M5 Intent lỗi chặn trả dialog, không throw ra Shortcuts",
      "ProvidesDialog" in intent and "IntentDialog" in intent)

check("M5 AppShortcutsProvider đăng ký 'Gia hạn ngay'",
      '"Gia hạn ngay"' in (ROOT / "App/NVDAppShortcuts.swift").read_text()
      and "AppShortcutsProvider" in (ROOT / "App/NVDAppShortcuts.swift").read_text())

refresh_adapter = (ROOT / "App/MinimuxerRefreshAdapter.swift").read_text()
check("M5 adapter gia hạn ghi rõ ĐIỂM NỐI + nhánh #else trả nil",
      "ĐIỂM NỐI" in refresh_adapter and "#if canImport(Minimuxer)" in refresh_adapter
      and "makeIfAvailable" in refresh_adapter)

myapps = (ROOT / "App/MyAppsView.swift").read_text()
check("M5 MyAppsView nút Gia hạn tất cả gọi RefreshUseCase thật, không còn TODO M5",
      "NVDRefreshUseCase" in myapps and "TODO M5" not in myapps)
check("M5 MyAppsView hiện dialog kết quả gia hạn",
      "refreshResult" in myapps and "showRefreshResult" in myapps)
check("M5 MyAppsView cập nhật hạn mới vào NVDStore sau khi gia hạn",
      "applyRefreshReport" in myapps and "updateApp" in myapps)
check("M5 MyAppsView không còn spinner/ProgressView",
      "ProgressView" not in myapps and "UIActivityIndicatorView" not in myapps)

tests_m5 = (ROOT / "Tests/NVDSideloadCoreTests/RefreshTests.swift").read_text()
for case in ("testRefreshAllSequentialNVDLast",
             "testNVDIncludedInRefreshList",
             "testNoVPNFailsFastWithoutCallingUDID",
             "testVPNConnectsOnThirdProbeThenRefreshProceeds",
             "testUDIDErrorIsNotVPNError",
             "testPerAppFailureDoesNotStopOthers",
             "testMissingSignedIPAReportsDistinctError",
             "testNoAccountReportsDistinctError",
             "testNoCertificateReportsDistinctError",
             "testNoGatewayReportsRefreshNotLinked",
             "testSummaryDialogCountsRefreshedAndFailed",
             "testCellularFallbackIsLogged",
             "testNoVPNFatalDialogMentionsVPN"):
    check(f"test M5 có {case}", f"func {case}" in tests_m5)

# 15. README đánh dấu M3 + M4 + M5 xong.
readme_text = (ROOT / "README.md").read_text()
check("README đánh dấu M3 xong", "[x] M3" in readme_text)
check("README đánh dấu M4 xong", "[x] M4" in readme_text)
check("README đánh dấu M5 xong", "[x] M5" in readme_text)

# 16. M6 — BorderBeam trên TẤT CẢ màn hình.
m6_screens = [
    "App/MyAppsView.swift",
    "App/ManageView.swift",
    "App/CertificatesView.swift",
    "App/SignInView.swift",
    "App/SignInstallView.swift",
    "App/PairingView.swift",
    "App/DiagnosticsLogView.swift",
    "App/AccountView.swift",
]
for rel in m6_screens:
    check(f"M6 {rel} gắn BorderBeamView", "BorderBeamView" in (ROOT / rel).read_text())
spinner_m6 = [str(p) for p in (ROOT / "App").rglob("*.swift")
              if "UIActivityIndicatorView" in p.read_text(errors="ignore")
              or "ProgressView" in p.read_text(errors="ignore")]
check("M6 App/ vẫn 0 ProgressView/UIActivityIndicatorView", not spinner_m6, str(spinner_m6))
check("README đánh dấu M6 xong", "[x] M6" in readme_text)

print(f"\nPASS={passes} FAIL={len(fails)}")
sys.exit(1 if fails else 0)
