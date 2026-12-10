import Foundation

/// ĐIỂM NỐI M2 — session tự ghép đôi iOS 27 qua minimuxer pairing stack.
/// Chỉ biên dịch nhánh thật khi SPM đã nối minimuxer; chưa nối thì session
/// throw .minimuxerNotLinked rõ ràng (không log lặng, không treo).
/// Luồng đã kiểm chứng 8/12: PairableHost Bonjour
/// `_remotepairing-pairable-host._tcp`, mã 6 số, timeout 180 giây.
/// Symbol thật đã kiểm chứng 10/12 (xem /tmp/m7-symbols.md):
/// - `Minimuxer.shared.wirelessPair: any WirelessPairAPI`
///   (minimuxer/Sources/MinimuxerApi.swift, protocol WirelessPairAPI).
/// - `WirelessPairAPI.start(hostName:hostModel:outPath:resolveFileName:completion:)`
///   — completion trả `PairedDeviceRecord(name:model:pairingFilePath:pairingFile)`.
/// - `WirelessPairAPI.onPinReceived: ((String) -> Void)?` — minimuxer gọi khi
///   sinh mã 6 số (WirelessPairService gọi trên MainActor).
/// - `WirelessPairAPI.stop()` — hủy session đang chạy + dừng quảng bá.
/// - `MinimuxerConstants.defaultHostModel = "Mac17,7"`; hostName "NVD Sideload"
///   theo code cũ build 15 (ManagementView gọi wirelessPairing.start với
///   hostName "NVD Sideload" để máy hiện "Ghép đôi với NVD Sideload").
/// - resolveFileName trả `NVDPairingFileStore.remotePairingFileName`
///   ("PairingFile_RemoteRP.plist") như code cũ.
#if canImport(Minimuxer)
import Minimuxer

/// Hộp giữ continuation của phiên ghép đôi — chỉ resume đúng 1 lần, an toàn
/// khi timeout/cancel và completion của minimuxer đua nhau resume.
private final class NVDPairingContinuationBox: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Data, Error>?
    private var finished = false

    func store(_ value: CheckedContinuation<Data, Error>) {
        lock.withLock {
            if finished {
                // Phiên đã kết thúc (timeout/cancel thắng) — resume ngay để
                // task chờ không treo.
                value.resume(throwing: NVDPairingError.userCancelled)
            } else {
                continuation = value
            }
        }
    }

    func resume(returning data: Data) { take()?.resume(returning: data) }
    func resume(throwing error: Error) { take()?.resume(throwing: error) }

    private func take() -> CheckedContinuation<Data, Error>? {
        lock.withLock {
            guard !finished else { return nil }
            finished = true
            let value = continuation
            continuation = nil
            return value
        }
    }
}

/// Session ghép đôi thật — nối vào minimuxer pairing stack ở bước nối dây.
final class NVDMinimuxerPairingSession: NVDSelfPairingSession {
    private let log = NVDDiagnosticsLog.shared
    private let boxLock = NSLock()
    private var continuationBox: NVDPairingContinuationBox?
    private var cancelled = false

    static func makeIfAvailable() -> NVDSelfPairingSession {
        NVDMinimuxerPairingSession()
    }

    func start(timeout: TimeInterval, onCode: @escaping (String) -> Void) async throws -> Data {
        // ĐIỂM NỐI ĐÃ KIỂM CHỨNG: wirelessPair.onPinReceived + wirelessPair.start.
        Minimuxer.shared.wirelessPair.onPinReceived = { code in onCode(code) }
        let box = NVDPairingContinuationBox()
        boxLock.withLock { continuationBox = box; cancelled = false }
        defer { boxLock.withLock { continuationBox = nil } }

        let documentsPath = FileManager.default.urls(
            for: .documentDirectory, in: .userDomainMask).first?.path
            ?? FileManager.default.temporaryDirectory.path
        let result = try await withThrowingTaskGroup(of: Data.self) { group in
            group.addTask {
                try await withTaskCancellationHandler {
                    try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Data, Error>) in
                        box.store(continuation)
                        Minimuxer.shared.wirelessPair.start(
                            hostName: "NVD Sideload",
                            hostModel: MinimuxerConstants.defaultHostModel,
                            outPath: documentsPath,
                            resolveFileName: { _, _ in NVDPairingFileStore.remotePairingFileName }
                        ) { result in
                            switch result {
                            case .success(let record):
                                do {
                                    let data = try Data(contentsOf: URL(fileURLWithPath: record.pairingFilePath))
                                    box.resume(returning: data)
                                } catch {
                                    box.resume(throwing: error)
                                }
                            case .failure(let error):
                                box.resume(throwing: error)
                            }
                        }
                    }
                } onCancel: {
                    Minimuxer.shared.wirelessPair.stop()
                    box.resume(throwing: NVDPairingError.userCancelled)
                }
            }
            group.addTask {
                try await Task.sleep(nanoseconds: UInt64(max(timeout, 0.1) * 1_000_000_000))
                Minimuxer.shared.wirelessPair.stop()
                throw NVDPairingError.timedOut
            }
            guard let first = try await group.next() else {
                throw NVDPairingError.timedOut
            }
            group.cancelAll()
            return first
        }
        // Lỗi từ minimuxer (không phải NVDPairingError) cứ để nguyên cho
        // caller thấy — NVDPairingError không có case lỗi chung.
        return result
    }

    func cancel() {
        boxLock.withLock { cancelled = true }
        Minimuxer.shared.wirelessPair.stop()
        log.log(.pairing, "Đã hủy phiên ghép đôi")
        boxLock.withLock { continuationBox }?.resume(throwing: NVDPairingError.userCancelled)
    }
}

#else

/// Chưa nối minimuxer: session tồn tại để UI chạy được, nhưng start luôn
/// throw .minimuxerNotLinked rõ ràng — người dùng biết cần bước nối dây Xcode.
final class NVDMinimuxerPairingSession: NVDSelfPairingSession {
    static func makeIfAvailable() -> NVDSelfPairingSession {
        NVDMinimuxerPairingSession()
    }

    func start(timeout: TimeInterval, onCode: @escaping (String) -> Void) async throws -> Data {
        NVDDiagnosticsLog.shared.log(.pairing,
            "Tự ghép đôi: minimuxer chưa nối — cần bước nối dây trong Xcode")
        throw NVDPairingError.minimuxerNotLinked
    }

    func cancel() {}
}

#endif
