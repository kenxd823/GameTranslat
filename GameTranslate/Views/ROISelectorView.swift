import SwiftUI
import UIKit

/// Visual Region-of-Interest (ROI) editor so users can restrict OCR
/// to the game's subtitle / dialogue box (faster, cleaner, less API usage).
struct ROISelectorView: View {
    @Binding var settings: TranslatorSettings
    @State private var previewLandscape: Bool = true

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                Picker("แนวหน้าจอเกม (ตัวอย่าง)", selection: $previewLandscape) {
                    Text("แนวนอน (Landscape)").tag(true)
                    Text("แนวตั้ง (Portrait)").tag(false)
                }
                .pickerStyle(.segmented)

                // Visual Screen Mockup
                ZStack {
                    RoundedRectangle(cornerRadius: 20)
                        .fill(
                            LinearGradient(
                                colors: [Color(white: 0.14), Color(white: 0.08)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 20)
                                .stroke(Color.white.opacity(0.2), lineWidth: 2)
                        )

                    GeometryReader { geo in
                        let roi = settings.activeROI.clamped
                        let rectX = roi.x * geo.size.width
                        let rectY = roi.y * geo.size.height
                        let rectW = roi.width * geo.size.width
                        let rectH = roi.height * geo.size.height

                        // Dimmed mask outside ROI
                        Color.black.opacity(0.35)
                            .clipShape(RoundedRectangle(cornerRadius: 18))

                        // Highlighted ROI Box
                        RoundedRectangle(cornerRadius: 8)
                            .fill(Color.accentColor.opacity(0.24))
                            .overlay(
                                RoundedRectangle(cornerRadius: 8)
                                    .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 2.5, dash: [6, 4]))
                            )
                            .overlay(
                                VStack(spacing: 2) {
                                    Text("โซนตรวจจับข้อความ")
                                        .font(.caption.bold())
                                        .foregroundColor(.white)
                                    Text("\(Int(roi.width * 100))% × \(Int(roi.height * 100))%")
                                        .font(.caption2)
                                        .foregroundColor(.white.opacity(0.85))
                                }
                                .padding(4)
                            )
                            .frame(width: max(24, rectW), height: max(24, rectH))
                            .position(x: rectX + rectW / 2, y: rectY + rectH / 2)
                    }
                    .padding(10)
                }
                .frame(height: previewLandscape ? 200 : 340)
                .frame(maxWidth: previewLandscape ? .infinity : 200)

                // Preset buttons
                VStack(alignment: .leading, spacing: 10) {
                    Text("เลือกโซนสำเร็จรูป")
                        .font(.headline)

                    ForEach(ROIPreset.allCases) { preset in
                        Button {
                            settings.roiPreset = preset
                            if preset != .custom {
                                settings.customROI = preset.defaultRect
                            }
                        } label: {
                            HStack {
                                Image(systemName: settings.roiPreset == preset ? "checkmark.circle.fill" : "circle")
                                    .foregroundColor(settings.roiPreset == preset ? .accentColor : .secondary)
                                Text(preset.displayName)
                                    .foregroundColor(.primary)
                                Spacer()
                            }
                            .padding(.vertical, 10)
                            .padding(.horizontal, 14)
                            .background(Color(.secondarySystemGroupedBackground))
                            .cornerRadius(12)
                        }
                    }
                }

                // Custom sliders
                VStack(alignment: .leading, spacing: 12) {
                    Text("ปรับตำแหน่งโซนด้วยตนเอง")
                        .font(.headline)

                    roiSlider(
                        title: "ขอบซ้าย (X)",
                        value: Binding(
                            get: { settings.activeROI.x },
                            set: { val in
                                settings.roiPreset = .custom
                                settings.customROI.x = min(val, 0.90)
                                settings.customROI = settings.customROI.clamped
                            }
                        ),
                        range: 0.0...0.85
                    )

                    roiSlider(
                        title: "ขอบบน (Y)",
                        value: Binding(
                            get: { settings.activeROI.y },
                            set: { val in
                                settings.roiPreset = .custom
                                settings.customROI.y = min(val, 0.90)
                                settings.customROI = settings.customROI.clamped
                            }
                        ),
                        range: 0.0...0.85
                    )

                    roiSlider(
                        title: "ความกว้าง (Width)",
                        value: Binding(
                            get: { settings.activeROI.width },
                            set: { val in
                                settings.roiPreset = .custom
                                settings.customROI.width = val
                                settings.customROI = settings.customROI.clamped
                            }
                        ),
                        range: 0.15...1.0
                    )

                    roiSlider(
                        title: "ความสูง (Height)",
                        value: Binding(
                            get: { settings.activeROI.height },
                            set: { val in
                                settings.roiPreset = .custom
                                settings.customROI.height = val
                                settings.customROI = settings.customROI.clamped
                            }
                        ),
                        range: 0.12...1.0
                    )
                }
                .padding()
                .background(Color(.secondarySystemGroupedBackground))
                .cornerRadius(14)
            }
            .padding()
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle("โซนแปลบนหน้าจอ")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func roiSlider(title: String, value: Binding<Double>, range: ClosedRange<Double>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title)
                    .font(.subheadline)
                Spacer()
                Text("\(Int(value.wrappedValue * 100))%")
                    .font(.subheadline.monospacedDigit())
                    .foregroundColor(.secondary)
            }
            Slider(value: value, in: range, step: 0.01)
        }
    }
}
