import SwiftUI
import UIKit
import ReplayKit

/// Wraps Apple's native RPSystemBroadcastPickerView at full visibility so iOS 16-26
/// always handles direct taps AND programmatic `.touchUpInside` triggers reliably.
struct BroadcastPickerRepresentable: UIViewRepresentable {
    @Binding var trigger: Bool
    var preferredExtensionBundleID: String?

    func makeUIView(context: Context) -> RPSystemBroadcastPickerView {
        let picker = RPSystemBroadcastPickerView(frame: CGRect(x: 0, y: 0, width: 44, height: 44))
        picker.preferredExtension = preferredExtensionBundleID
        picker.showsMicrophoneButton = false
        picker.backgroundColor = .clear
        styleInternalButton(in: picker)
        return picker
    }

    func updateUIView(_ uiView: RPSystemBroadcastPickerView, context: Context) {
        uiView.preferredExtension = preferredExtensionBundleID
        uiView.showsMicrophoneButton = false
        styleInternalButton(in: uiView)

        if trigger {
            DispatchQueue.main.async {
                triggerInternalButton(in: uiView)
                trigger = false
            }
        }
    }

    private func styleInternalButton(in view: UIView) {
        for subview in view.subviews {
            if let button = subview as? UIButton {
                button.tintColor = .white
                button.imageView?.tintColor = .white
                button.setTitleColor(.white, for: .normal)
            } else {
                styleInternalButton(in: subview)
            }
        }
    }

    private func triggerInternalButton(in view: UIView) {
        for subview in view.subviews {
            if let button = subview as? UIButton {
                button.sendActions(for: .touchUpInside)
                return
            } else {
                triggerInternalButton(in: subview)
            }
        }
    }
}

/// Reliable Broadcast button for iOS 16-26:
/// - Shows the native ReplayKit icon on the left (directly tappable at opacity 1.0)
/// - Tapping anywhere else on the card programmatically triggers the picker's internal UIButton
struct BroadcastActionButton: View {
    let isBroadcastActive: Bool
    let preferredExtensionBundleID: String?

    @State private var triggerPicker: Bool = false

    var body: some View {
        HStack(spacing: 12) {
            // Visible, real native ReplayKit picker (direct tap always works on every iOS version)
            BroadcastPickerRepresentable(
                trigger: $triggerPicker,
                preferredExtensionBundleID: preferredExtensionBundleID
            )
            .frame(width: 44, height: 44)
            .background(Color.white.opacity(0.18))
            .clipShape(Circle())

            // Tapping the rest of the card triggers the picker programmatically
            Button {
                triggerPicker = true
            } label: {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(isBroadcastActive ? "กำลังแชร์หน้าจอเกม (แตะเพื่อหยุด)" : "ขั้นที่ 2: เริ่มแชร์หน้าจอเกม (Broadcast)")
                            .font(.subheadline.weight(.semibold))
                        Text("แตะที่ปุ่มนี้หรือไอคอนวงกลมด้านซ้าย แล้วกด เริ่มถ่ายทอดสด")
                            .font(.caption2)
                            .opacity(0.9)
                    }
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.bold))
                        .opacity(0.85)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .foregroundColor(.white)
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(isBroadcastActive ? Color.red : Color.green)
        .cornerRadius(14)
    }
}
