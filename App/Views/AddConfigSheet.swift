import SwiftUI
import UniformTypeIdentifiers

struct AddConfigSheet: View {
    @EnvironmentObject private var store: DataStore
    @Environment(\.dismiss) private var dismiss

    @State private var inputText = ""
    @State private var isSubmitting = false
    @State private var errorMessage: String?
    @State private var showScanner = false
    @State private var showFilePicker = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack(spacing: 12) {
                        Button {
                            if let str = UIPasteboard.general.string, !str.isEmpty {
                                inputText = str
                                errorMessage = nil
                            }
                        } label: {
                            Label("Вставить", systemImage: "doc.on.clipboard")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)

                        Button {
                            showScanner = true
                        } label: {
                            Label("QR-код", systemImage: "qrcode.viewfinder")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)

                        Button {
                            showFilePicker = true
                        } label: {
                            Label("Файл", systemImage: "folder")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                    }
                    .listRowInsets(EdgeInsets(top: 12, leading: 16, bottom: 12, trailing: 16))
                    .listRowBackground(Color.clear)
                }

                Section("Ссылка подписки, сервер или JSON") {
                    TextEditor(text: $inputText)
                        .font(.footnote.monospaced())
                        .frame(minHeight: 150)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                } footer: {
                    Text("Поддерживаются подписки https://…, ссылки vless://, vmess://, trojan://, ss://, hy2://, wireguard://, socks://, файлы .conf и JSON-конфиги Xray.")
                }

                if let errorMessage {
                    Section {
                        Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.red)
                            .font(.subheadline)
                    }
                }
            }
            .navigationTitle("Добавить")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Отмена") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if isSubmitting {
                        ProgressView()
                    } else {
                        Button("Добавить") {
                            submit(inputText)
                        }
                        .disabled(inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
            }
            .sheet(isPresented: $showScanner) {
                QRScannerView { scanned in
                    inputText = scanned
                    submit(scanned)
                }
            }
            .fileImporter(
                isPresented: $showFilePicker,
                allowedContentTypes: [.plainText, .json, .data],
                allowsMultipleSelection: false
            ) { result in
                guard case .success(let urls) = result, let url = urls.first else { return }
                let secured = url.startAccessingSecurityScopedResource()
                defer { if secured { url.stopAccessingSecurityScopedResource() } }
                if let text = try? String(contentsOf: url, encoding: .utf8) {
                    inputText = text
                    errorMessage = nil
                } else {
                    errorMessage = "Не удалось прочитать выбранный файл"
                }
            }
        }
    }

    private func submit(_ text: String) {
        isSubmitting = true
        errorMessage = nil
        Task {
            let result = await store.importInput(text)
            isSubmitting = false
            switch result {
            case .success:
                dismiss()
            case .failure(let error):
                errorMessage = error.localizedDescription
            }
        }
    }
}
