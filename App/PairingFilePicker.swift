import SwiftUI
import UniformTypeIdentifiers

/// Document Picker chọn tệp ghép nối Lockdown (.mobiledevicepairing /
/// pairingFile.plist) — chỉ iOS 26 trở xuống (hàng này ẩn trên iOS 27).
/// Trả về Data của tệp đã chọn; lỗi đọc / hủy thì báo qua onCancel.
struct PairingFilePicker: UIViewControllerRepresentable {
    var onPick: (Data) -> Void
    var onCancel: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onPick: onPick, onCancel: onCancel)
    }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        // .mobiledevicepairing là plist — chấp nhận cả đuôi đó, .plist chung và .data.
        let types: [UTType] = [
            UTType(filenameExtension: "mobiledevicepairing") ?? .propertyList,
            .propertyList,
            .data
        ]
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: types)
        picker.delegate = context.coordinator
        picker.allowsMultipleSelection = false
        return picker
    }

    func updateUIViewController(_ uiViewController: UIDocumentPickerViewController, context: Context) {}

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let onPick: (Data) -> Void
        let onCancel: () -> Void

        init(onPick: @escaping (Data) -> Void, onCancel: @escaping () -> Void) {
            self.onPick = onPick
            self.onCancel = onCancel
        }

        func documentPicker(_ controller: UIDocumentPickerViewController,
                            didPickDocumentsAt urls: [URL]) {
            guard let url = urls.first,
                  url.startAccessingSecurityScopedResource() else {
                onCancel()
                return
            }
            defer { url.stopAccessingSecurityScopedResource() }
            guard let data = try? Data(contentsOf: url) else {
                onCancel()
                return
            }
            onPick(data)
        }

        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            onCancel()
        }
    }
}
