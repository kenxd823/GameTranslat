import SwiftUI
import UIKit

struct LiveControlView: View {
    @ObservedObject var coordinator: TranslationCoordinator
    @ObservedObject var pipManager: PiPManager

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    // 1. Live PiP Preview Box (also serves as PiP source layer)
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Label("ตัวอย่างหน้าต่างลอย PiP", systemImage: "pip.enter")
                                .font(.subheadline.bold())
                            Spacer()
                            statusBadge(
                                text: pipManager.isPiPActive ? "PiP เปิดอยู่" : "PiP พร้อม",
                                color: pipManager.isPiPActive ? .green : .blue
                            )
                        }

                        PiPHostView(displayLayer: pipManager.displayLayer)
                            .aspectRatio(
                                coordinator.settings.pipDisplayMode == .fullScreenAnnotated
                                    ? (16.0 / 9.0)
                                    : (coordinator.settings.pipAspect.pixelSize.width /
                                       coordinator.settings.pipAspect.pixelSize.height),
                                contentMode: .fit
                            )
                            .frame(maxWidth: .infinity)
                            .overlay(
                                RoundedRectangle(cornerRadius: 14)
                                    .stroke(Color.white.opacity(0.12), lineWidth: 1)
                            )

                        Picker("รูปแบบใน PiP", selection: $coordinator.settings.pipDisplayMode) {
                            ForEach(PiPDisplayMode.allCases) { mode in
                                Text(mode.shortName).tag(mode)
                            }
                        }
                        .pickerStyle(.segmented)

                        if coordinator.settings.pipDisplayMode == .fullScreenAnnotated &&
                           coordinator.settings.roiPreset != .fullScreen {
                            Button {
                                coordinator.settings.roiPreset = .fullScreen
                            } label: {
                                Label("แตะเพื่อตั้งโซนเป็น \"ทั้งหน้าจอ\" (แนะนำสำหรับโหมดทับภาพ)", systemImage: "viewfinder")
                                    .font(.caption.bold())
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 8)
                                    .background(Color.accentColor.opacity(0.15))
                                    .foregroundColor(.accentColor)
                                    .cornerRadius(10)
                            }
                        }
                    }
                    .padding()
                    .background(Color(.secondarySystemGroupedBackground))
                    .cornerRadius(16)

                    // 2. Two-step Launch Controls
                    VStack(spacing: 12) {
                        // Step 1: Start / Stop PiP
                        Button {
                            if pipManager.isPiPActive {
                                coordinator.stopPiP()
                            } else {
                                coordinator.startPiP()
                            }
                        } label: {
                            HStack {
                                Image(systemName: pipManager.isPiPActive ? "pip.exit" : "pip.enter")
                                    .font(.title3)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(pipManager.isPiPActive ? "ปิดหน้าต่างลอย PiP" : "ขั้นที่ 1: เปิดหน้าต่างลอย PiP")
                                        .font(.headline)
                                    Text("เปิดค้างไว้เพื่อให้คำแปลลอยเหนือเกม")
                                        .font(.caption)
                                        .opacity(0.85)
                                }
                                Spacer()
                            }
                            .padding()
                            .frame(maxWidth: .infinity)
                            .foregroundColor(.white)
                            .background(pipManager.isPiPActive ? Color.orange : Color.accentColor)
                            .cornerRadius(14)
                        }

                        // Step 2: Start Screen Broadcast (ReplayKit)
                        BroadcastActionButton(
                            isBroadcastActive: coordinator.isBroadcastActive,
                            preferredExtensionBundleID: AppConstants.broadcastExtensionBundleID
                        )

                        if !coordinator.isBroadcastExtensionEmbedded {
                            HStack(alignment: .top, spacing: 8) {
                                Image(systemName: "exclamationmark.triangle.fill")
                                    .foregroundColor(.orange)
                                Text("ไม่พบ BroadcastExtension ในแพ็กเกจแอป (โปรแกรมลงแอปอาจตัด Extension ออก) — แนะนำติดตั้งด้วย AltStore/SideStore หรือตรวจ Advanced Options ใน Sideloadly")
                                    .font(.caption)
                            }
                            .padding(10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color.orange.opacity(0.14))
                            .cornerRadius(10)
                        }
                    }

                    // 3. Diagnostics & Quick Settings Bar
                    VStack(spacing: 10) {
                        HStack {
                            Label("สถานะระบบ", systemImage: "waveform.path.ecg")
                                .font(.subheadline.bold())
                            Spacer()
                            statusBadge(
                                text: coordinator.isBroadcastActive ? "LIVE" : "รอแชร์จอ",
                                color: coordinator.isBroadcastActive ? .red : .gray
                            )
                        }

                        Divider()

                        HStack {
                            diagnosticPill(
                                title: "ช่องทางส่งภาพ",
                                value: coordinator.ipcChannelStatusText,
                                ok: true
                            )
                            diagnosticPill(
                                title: "Extension",
                                value: coordinator.isBroadcastExtensionEmbedded ? "พบ" : "ไม่พบ",
                                ok: coordinator.isBroadcastExtensionEmbedded
                            )
                            diagnosticPill(
                                title: "เฟรมที่รับ",
                                value: "\(coordinator.framesReceivedCount)",
                                ok: true
                            )
                            diagnosticPill(
                                title: "ตัวแปล",
                                value: coordinator.settings.provider.shortName,
                                ok: true
                            )
                        }

                        HStack {
                            Text("ความเร็วล่าสุด: \(coordinator.lastLatencyText)")
                                .font(.caption)
                                .foregroundColor(.secondary)
                            Spacer()
                            Text("ขนาด ROI: \(coordinator.lastFrameSizeText)")
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }

                        NavigationLink {
                            ROISelectorView(settings: $coordinator.settings)
                        } label: {
                            HStack {
                                Image(systemName: "viewfinder")
                                Text("โซนแปล: \(coordinator.settings.roiPreset.displayName)")
                                    .font(.subheadline)
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                            }
                            .padding(.vertical, 8)
                            .padding(.horizontal, 12)
                            .background(Color(.tertiarySystemGroupedBackground))
                            .cornerRadius(10)
                        }
                    }
                    .padding()
                    .background(Color(.secondarySystemGroupedBackground))
                    .cornerRadius(16)

                    // 4. Error Banner (if any)
                    if let errorText = coordinator.lastError ?? pipManager.lastErrorMessage {
                        HStack(alignment: .top, spacing: 10) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundColor(.red)
                            Text(errorText)
                                .font(.caption)
                                .foregroundColor(.primary)
                            Spacer()
                        }
                        .padding()
                        .background(Color.red.opacity(0.12))
                        .cornerRadius(12)
                    }

                    // 5. Latest Translation & History
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Label("ประวัติคำแปลล่าสุด", systemImage: "clock.arrow.circlepath")
                                .font(.subheadline.bold())
                            Spacer()
                            if !coordinator.history.isEmpty {
                                Button("ล้าง") {
                                    coordinator.clearHistoryAndCache()
                                }
                                .font(.caption)
                            }
                        }

                        if coordinator.history.isEmpty {
                            Text("ยังไม่มีคำแปล • ลองเปิด PiP แล้วไปที่แท็บ \"ทดสอบ\" หรือเริ่ม Broadcast เพื่อดูคำแปลเรียลไทม์")
                                .font(.caption)
                                .foregroundColor(.secondary)
                                .padding(.vertical, 8)
                        } else {
                            ForEach(coordinator.history.prefix(15)) { item in
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(item.translatedThai)
                                        .font(.body.weight(.semibold))
                                    Text(item.sourceEnglish)
                                        .font(.caption)
                                        .foregroundColor(.secondary)
                                    HStack {
                                        Text(item.providerName)
                                        Text("•")
                                        Text("OCR \(item.ocrMs)ms / แปล \(item.translateMs)ms")
                                        if item.fromCache {
                                            Text("• Cache")
                                        }
                                        Spacer()
                                        Text(item.timestamp, style: .time)
                                    }
                                    .font(.caption2)
                                    .foregroundColor(.secondary)
                                }
                                .padding(10)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(Color(.tertiarySystemGroupedBackground))
                                .cornerRadius(10)
                            }
                        }
                    }
                    .padding()
                    .background(Color(.secondarySystemGroupedBackground))
                    .cornerRadius(16)
                }
                .padding()
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("GameTranslate")
        }
    }

    private func statusBadge(text: String, color: Color) -> some View {
        Text(text)
            .font(.caption2.bold())
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(color.opacity(0.18))
            .foregroundColor(color)
            .clipShape(Capsule())
    }

    private func diagnosticPill(title: String, value: String, ok: Bool) -> some View {
        VStack(spacing: 3) {
            Text(title)
                .font(.caption2)
                .foregroundColor(.secondary)
            Text(value)
                .font(.caption.bold())
                .foregroundColor(ok ? .primary : .red)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .background(Color(.tertiarySystemGroupedBackground))
        .cornerRadius(10)
    }
}
