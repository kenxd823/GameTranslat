import SwiftUI

struct SettingsView: View {
    @ObservedObject var coordinator: TranslationCoordinator
    @State private var newGlossarySource: String = ""
    @State private var newGlossaryTarget: String = ""

    var body: some View {
        NavigationStack {
            Form {
                // 1. Translation Engine
                Section {
                    Picker("ระบบแปลภาษา", selection: $coordinator.settings.provider) {
                        ForEach(TranslationProviderType.allCases) { provider in
                            Text(provider.displayName).tag(provider)
                        }
                    }

                    if coordinator.settings.provider == .gemini {
                        SecureField("Gemini API Key (AI Studio)", text: $coordinator.settings.geminiAPIKey)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        TextField("Model (เช่น gemini-2.5-flash)", text: $coordinator.settings.geminiModel)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                    }

                    if coordinator.settings.provider == .openAICompatible {
                        TextField("Base URL (เช่น https://api.openai.com/v1)", text: $coordinator.settings.openAIBaseURL)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        SecureField("API Key", text: $coordinator.settings.openAIAPIKey)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        TextField("Model (เช่น gpt-4o-mini)", text: $coordinator.settings.openAIModel)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                    }
                } header: {
                    Text("เครื่องมือแปลภาษา (อังกฤษ → ไทย)")
                } footer: {
                    Text("โหมด Google ฟรีใช้งานได้ทันทีโดยไม่ต้องใส่คีย์ แต่ถ้าใช้ Gemini API จะแปลบทสนทนาเกมและชื่อเฉพาะได้เป็นธรรมชาติกว่ามาก")
                }

                // 2. Game Context & Glossary (for AI providers)
                Section {
                    TextField("บริบท/แนวเกม", text: $coordinator.settings.gameContextHint, axis: .vertical)
                        .lineLimit(2...4)

                    HStack {
                        TextField("คำอังกฤษ (เช่น Estus)", text: $newGlossarySource)
                            .textInputAutocapitalization(.never)
                        Text("→")
                            .foregroundColor(.secondary)
                        TextField("คำไทย (เช่น เอสตัส)", text: $newGlossaryTarget)
                        Button {
                            addGlossaryItem()
                        } label: {
                            Image(systemName: "plus.circle.fill")
                                .font(.title3)
                        }
                        .disabled(
                            newGlossarySource.trimmingCharacters(in: .whitespaces).isEmpty ||
                            newGlossaryTarget.trimmingCharacters(in: .whitespaces).isEmpty
                        )
                    }

                    ForEach(coordinator.settings.glossary) { entry in
                        HStack {
                            Text(entry.source)
                                .fontWeight(.medium)
                            Spacer()
                            Text("→ \(entry.target)")
                                .foregroundColor(.secondary)
                        }
                    }
                    .onDelete { offsets in
                        coordinator.settings.glossary.remove(atOffsets: offsets)
                    }
                } header: {
                    Text("คลังคำศัพท์เฉพาะของเกม (Glossary)")
                } footer: {
                    Text("ใช้กับ Gemini / OpenAI-Compatible เพื่อให้แปลชื่อตัวละคร สกิล และไอเทมตรงกันตลอดทั้งเกม")
                }

                // 3. Screen Capture & OCR
                Section {
                    NavigationLink {
                        ROISelectorView(settings: $coordinator.settings)
                    } label: {
                        LabeledContent("โซนตรวจจับข้อความ", value: coordinator.settings.roiPreset.shortLabel)
                    }

                    Picker("โหมด Apple Vision OCR", selection: $coordinator.settings.ocrMode) {
                        ForEach(OCRSpeedMode.allCases) { mode in
                            Text(mode.displayName).tag(mode)
                        }
                    }

                    VStack(alignment: .leading) {
                        HStack {
                            Text("ความถี่การสแกนหน้าจอ")
                            Spacer()
                            Text(String(format: "ทุก %.2f วินาที", coordinator.settings.scanIntervalSeconds))
                                .foregroundColor(.secondary)
                                .monospacedDigit()
                        }
                        Slider(value: $coordinator.settings.scanIntervalSeconds, in: 0.5...3.0, step: 0.1)
                    }

                    Toggle("กรองตัวเลข HUD สั้นๆ (เช่น HP, FPS)", isOn: $coordinator.settings.filterShortHUDNoise)

                    VStack(alignment: .leading) {
                        HStack {
                            Text("เกณฑ์ข้ามข้อความซ้ำ")
                            Spacer()
                            Text("\(Int(coordinator.settings.textSimilarityThreshold * 100))%")
                                .foregroundColor(.secondary)
                                .monospacedDigit()
                        }
                        Slider(value: $coordinator.settings.textSimilarityThreshold, in: 0.75...0.98, step: 0.01)
                    }
                } header: {
                    Text("การจับภาพหน้าจอ & OCR")
                }

                // 4. PiP Overlay Style
                Section {
                    Picker("รูปแบบการแสดงผลใน PiP", selection: $coordinator.settings.pipDisplayMode) {
                        ForEach(PiPDisplayMode.allCases) { mode in
                            Text(mode.displayName).tag(mode)
                        }
                    }

                    Picker("สัดส่วนหน้าต่าง PiP", selection: $coordinator.settings.pipAspect) {
                        ForEach(PiPAspectPreset.allCases) { preset in
                            Text(preset.displayName).tag(preset)
                        }
                    }

                    VStack(alignment: .leading) {
                        HStack {
                            Text("ขนาดตัวอักษรภาษาไทย")
                            Spacer()
                            Text("\(Int(coordinator.settings.pipFontSize)) pt")
                                .foregroundColor(.secondary)
                                .monospacedDigit()
                        }
                        Slider(value: $coordinator.settings.pipFontSize, in: 22...52, step: 2)
                    }

                    VStack(alignment: .leading) {
                        HStack {
                            Text("ความทึบพื้นหลัง PiP")
                            Spacer()
                            Text("\(Int(coordinator.settings.pipBackgroundOpacity * 100))%")
                                .foregroundColor(.secondary)
                                .monospacedDigit()
                        }
                        Slider(value: $coordinator.settings.pipBackgroundOpacity, in: 0.5...1.0, step: 0.05)
                    }

                    Toggle("แสดงข้อความอังกฤษต้นฉบับควบคู่ใน PiP", isOn: $coordinator.settings.showOriginalEnglishInPiP)
                } header: {
                    Text("รูปแบบหน้าต่างลอย PiP")
                }

                // 5. Maintenance & Info
                Section {
                    Button(role: .destructive) {
                        coordinator.clearHistoryAndCache()
                    } label: {
                        Label("ล้างแคชคำแปลและประวัติ", systemImage: "trash")
                    }

                    LabeledContent("App Group ID", value: AppConstants.appGroupID)
                        .font(.caption)
                    LabeledContent("Broadcast Bundle ID", value: AppConstants.broadcastExtensionBundleID)
                        .font(.caption)
                } header: {
                    Text("ข้อมูลระบบ")
                }
            }
            .navigationTitle("ตั้งค่า")
        }
    }

    private func addGlossaryItem() {
        let src = newGlossarySource.trimmingCharacters(in: .whitespacesAndNewlines)
        let dst = newGlossaryTarget.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !src.isEmpty, !dst.isEmpty else { return }
        coordinator.settings.glossary.append(GlossaryEntry(source: src, target: dst))
        newGlossarySource = ""
        newGlossaryTarget = ""
    }
}

private extension ROIPreset {
    var shortLabel: String {
        switch self {
        case .bottomDialogue: return "ด้านล่าง"
        case .lowerHalf: return "ครึ่งล่าง"
        case .centerDialog: return "กลางจอ"
        case .topBanner: return "ด้านบน"
        case .fullScreen: return "ทั้งจอ"
        case .custom: return "กำหนดเอง"
        }
    }
}
