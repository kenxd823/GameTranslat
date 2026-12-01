import SwiftUI

/// Interactive Full-Screen In-Place Game Translation Viewer.
/// Supports pinch-to-zoom, 1-tap Original EN / Translated TH toggle,
/// and a slide-up text list for reading long card descriptions easily.
struct FullScreenOverlayView: View {
    let session: FullScreenOverlaySession
    let onClose: () -> Void

    @State private var showOriginal: Bool = false
    @State private var showBlockList: Bool = false
    @State private var zoomScale: CGFloat = 1.0
    @State private var lastZoomScale: CGFloat = 1.0

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            // Main zoomable image
            Image(uiImage: showOriginal ? session.originalImage : session.annotatedImage)
                .resizable()
                .scaledToFit()
                .scaleEffect(zoomScale)
                .gesture(
                    MagnificationGesture()
                        .onChanged { value in
                            zoomScale = min(max(lastZoomScale * value, 1.0), 4.0)
                        }
                        .onEnded { _ in
                            lastZoomScale = zoomScale
                        }
                )
                .onTapGesture(count: 2) {
                    withAnimation(.spring()) {
                        if zoomScale > 1.05 {
                            zoomScale = 1.0
                            lastZoomScale = 1.0
                        } else {
                            zoomScale = 2.2
                            lastZoomScale = 2.2
                        }
                    }
                }
                .ignoresSafeArea()

            // Floating HUD controls
            VStack {
                HStack(spacing: 10) {
                    Button {
                        showOriginal.toggle()
                    } label: {
                        Label(
                            showOriginal ? "ต้นฉบับ (EN)" : "แปลไทยแล้ว",
                            systemImage: showOriginal ? "eye" : "character.bubble.fill"
                        )
                        .font(.caption.bold())
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(showOriginal ? Color.orange : Color.accentColor)
                        .foregroundColor(.white)
                        .clipShape(Capsule())
                    }

                    Button {
                        showBlockList = true
                    } label: {
                        Label("อ่านทั้งหมด (\(session.blocks.count))", systemImage: "list.bullet.rectangle")
                            .font(.caption.bold())
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .background(Color.black.opacity(0.72))
                            .foregroundColor(.white)
                            .clipShape(Capsule())
                            .overlay(Capsule().stroke(Color.white.opacity(0.25), lineWidth: 1))
                    }

                    Spacer()

                    Button(action: onClose) {
                        Image(systemName: "xmark.circle.fill")
                            .font(.title2)
                            .foregroundColor(.white)
                            .shadow(radius: 4)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 12)

                Spacer()

                Text("ถ่างนิ้วเพื่อซูม • แตะ 2 ครั้งรีเซ็ต • OCR \(session.ocrMs)ms / แปล \(session.translateMs)ms (\(session.providerName))")
                    .font(.caption2)
                    .foregroundColor(.white.opacity(0.85))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(Color.black.opacity(0.65))
                    .clipShape(Capsule())
                    .padding(.bottom, 10)
            }
        }
        .sheet(isPresented: $showBlockList) {
            NavigationStack {
                List(session.blocks) { block in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(block.translatedThai)
                            .font(.body.weight(.semibold))
                        Text(block.sourceEnglish)
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                    .padding(.vertical, 2)
                }
                .navigationTitle("ข้อความทั้งหมด (\(session.blocks.count))")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("ปิด") {
                            showBlockList = false
                        }
                    }
                }
            }
            .presentationDetents([.medium, .large])
        }
    }
}
