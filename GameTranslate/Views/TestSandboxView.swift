import SwiftUI
import UIKit
import PhotosUI

/// Lets the user test English -> Thai translation, Vision OCR from a game screenshot,
/// and live PiP rendering immediately without needing to start Broadcast.
struct TestSandboxView: View {
    @ObservedObject var coordinator: TranslationCoordinator

    @State private var sampleInput: String = "Commander: The northern gate has fallen! Regroup at the citadel before nightfall."
    @State private var selectedPhotoItem: PhotosPickerItem?
    @State private var previewImage: UIImage?

    private let quickSamples: [String] = [
        "Press [A] to parry enemy attacks and restore stamina.",
        "Merchant: Looking for rare relics? I have just what you need, traveler.",
        "QUEST UPDATED: Defeat the Crimson Warden inside the Sunken Ruins.",
        "Warning: Leaving the combat zone will forfeit your current bounty."
    ]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    // Text translation test
                    VStack(alignment: .leading, spacing: 10) {
                        Label("ทดสอบแปลข้อความเกม (EN → TH)", systemImage: "text.bubble")
                            .font(.headline)

                        TextEditor(text: $sampleInput)
                            .frame(minHeight: 84)
                            .padding(8)
                            .background(Color(.tertiarySystemGroupedBackground))
                            .cornerRadius(10)

                        Button {
                            Task {
                                await coordinator.translateSampleText(sampleInput)
                            }
                        } label: {
                            HStack {
                                if coordinator.isProcessingFrame {
                                    ProgressView()
                                        .tint(.white)
                                } else {
                                    Image(systemName: "arrow.triangle.2.circlepath")
                                }
                                Text("แปลและส่งเข้าหน้าต่าง PiP")
                                    .fontWeight(.semibold)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                            .foregroundColor(.white)
                            .background(Color.accentColor)
                            .cornerRadius(12)
                        }
                        .disabled(coordinator.isProcessingFrame)

                        Text("ประโยคตัวอย่างกดทดสอบเร็ว:")
                            .font(.caption)
                            .foregroundColor(.secondary)

                        ForEach(quickSamples, id: \.self) { line in
                            Button {
                                sampleInput = line
                                Task {
                                    await coordinator.translateSampleText(line)
                                }
                            } label: {
                                Text(line)
                                    .font(.caption)
                                    .multilineTextAlignment(.leading)
                                    .foregroundColor(.primary)
                                    .padding(10)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(Color(.tertiarySystemGroupedBackground))
                                    .cornerRadius(8)
                            }
                        }
                    }
                    .padding()
                    .background(Color(.secondarySystemGroupedBackground))
                    .cornerRadius(16)

                    // Screenshot OCR + Translation test
                    VStack(alignment: .leading, spacing: 10) {
                        Label("ทดสอบ OCR จากภาพแคปหน้าจอเกม", systemImage: "photo.on.rectangle.angled")
                            .font(.headline)

                        Text("เลือกรูปแคปหน้าจอเกมภาษาอังกฤษจากคลังรูปภาพ เพื่อทดสอบความแม่นยำของ Apple Vision OCR และการแปลภาษาไทย")
                            .font(.caption)
                            .foregroundColor(.secondary)

                        PhotosPicker(selection: $selectedPhotoItem, matching: .images) {
                            HStack {
                                Image(systemName: "photo.badge.plus")
                                Text("เลือกรูปหน้าจอเกมจากคลังภาพ")
                                    .fontWeight(.semibold)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                            .foregroundColor(.white)
                            .background(Color.indigo)
                            .cornerRadius(12)
                        }

                        if let annotated = coordinator.lastAnnotatedImage {
                            VStack(alignment: .leading, spacing: 6) {
                                Text("ภาพที่แปลทับตำแหน่งเดิมแล้ว (แตะรูปเพื่อดูเต็มจอ/ซูม):")
                                    .font(.caption.bold())
                                    .foregroundColor(.accentColor)
                                Image(uiImage: annotated)
                                    .resizable()
                                    .scaledToFit()
                                    .frame(maxHeight: 240)
                                    .cornerRadius(10)
                                    .onTapGesture {
                                        coordinator.reopenLastFullScreenTranslation()
                                    }
                            }
                        } else if let img = previewImage {
                            Image(uiImage: img)
                                .resizable()
                                .scaledToFit()
                                .frame(maxHeight: 200)
                                .cornerRadius(10)
                        }
                    }
                    .padding()
                    .background(Color(.secondarySystemGroupedBackground))
                    .cornerRadius(16)

                    // Latest Result Card
                    if !coordinator.lastThaiText.isEmpty || coordinator.lastError != nil {
                        VStack(alignment: .leading, spacing: 8) {
                            Label("ผลลัพธ์ล่าสุด", systemImage: "sparkles")
                                .font(.headline)

                            if let err = coordinator.lastError {
                                Text(err)
                                    .font(.subheadline)
                                    .foregroundColor(.red)
                            } else {
                                Text(coordinator.lastThaiText)
                                    .font(.title3.bold())
                                if !coordinator.lastEnglishText.isEmpty {
                                    Text("ต้นฉบับ: \(coordinator.lastEnglishText)")
                                        .font(.caption)
                                        .foregroundColor(.secondary)
                                }
                                Text(coordinator.lastLatencyText)
                                    .font(.caption2)
                                    .foregroundColor(.secondary)
                            }
                        }
                        .padding()
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color(.secondarySystemGroupedBackground))
                        .cornerRadius(16)
                    }
                }
                .padding()
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("ทดสอบแปล & OCR")
            .onChange(of: selectedPhotoItem) { newItem in
                guard let newItem = newItem else { return }
                Task {
                    if let data = try? await newItem.loadTransferable(type: Data.self),
                       let uiImage = UIImage(data: data) {
                        await MainActor.run {
                            self.previewImage = uiImage
                        }
                        await coordinator.translateSampleImage(uiImage)
                    }
                }
            }
        }
    }
}
