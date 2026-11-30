import SwiftUI
import UIKit
import ReplayKit

/// Wraps Apple's native RPSystemBroadcastPickerView and stretches its internal UIButton
/// across the full bounds so tapping anywhere on the button reliably opens the ReplayKit sheet.
struct BroadcastPickerRepresentable: UIViewRepresentable {
    let preferredExtensionBundleID: String

    func makeUIView(context: Context) -> FullAreaBroadcastPickerView {
        let container = FullAreaBroadcastPickerView()
        container.updatePreferredExtension(preferredExtensionBundleID)
        return container
    }

    func updateUIView(_ uiView: FullAreaBroadcastPickerView, context: Context) {
        uiView.updatePreferredExtension(preferredExtensionBundleID)
    }
}

final class FullAreaBroadcastPickerView: UIView {
    private let picker = RPSystemBroadcastPickerView(frame: .zero)

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        picker.showsMicrophoneButton = false
        addSubview(picker)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func updatePreferredExtension(_ bundleID: String) {
        picker.preferredExtension = bundleID
        picker.showsMicrophoneButton = false
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        picker.frame = bounds
        for subview in picker.subviews {
            subview.frame = picker.bounds
            if let button = subview as? UIButton {
                button.contentHorizontalAlignment = .fill
                button.contentVerticalAlignment = .fill
            }
        }
    }
}

/// Styled button card that embeds the native ReplayKit picker directly on top
/// so tapping anywhere on the button reliably opens iOS's Screen Broadcast sheet.
struct BroadcastActionButton: View {
    let isBroadcastActive: Bool
    let preferredExtensionBundleID: String

    var body: some View {
        ZStack {
            HStack(spacing: 10) {
                Image(systemName: isBroadcastActive ? "record.circle.fill" : "dot.radiowaves.left.and.right")
                    .font(.headline)
                VStack(alignment: .leading, spacing: 2) {
                    Text(isBroadcastActive ? "กำลังแชร์หน้าจอเกม (แตะเพื่อหยุด)" : "2. เริ่มแชร์หน้าจอเกม (Broadcast)")
                        .font(.subheadline.weight(.semibold))
                    Text("เลือก GameTranslate แล้วกด เริ่มถ่ายทอดสด")
                        .font(.caption2)
                        .opacity(0.88)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.bold))
                    .opacity(0.8)
            }
            .foregroundColor(.white)
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .background(isBroadcastActive ? Color.red : Color.green)
            .cornerRadius(14)

            // Nearly transparent native ReplayKit picker covering the full button hit area
            BroadcastPickerRepresentable(preferredExtensionBundleID: preferredExtensionBundleID)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .opacity(0.02)
        }
        .frame(height: 58)
    }
}
