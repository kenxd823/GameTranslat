import SwiftUI
import UIKit
import AVFoundation
import UIKit

/// UIView that cleanly hosts an AVSampleBufferDisplayLayer so iOS PiP
/// has a valid visible source view in the window hierarchy.
final class SampleBufferHostUIView: UIView {
    private let displayLayer: AVSampleBufferDisplayLayer

    init(displayLayer: AVSampleBufferDisplayLayer) {
        self.displayLayer = displayLayer
        super.init(frame: .zero)
        backgroundColor = UIColor(red: 0.06, green: 0.07, blue: 0.10, alpha: 1.0)
        clipsToBounds = true
        layer.cornerRadius = 14
        layer.addSublayer(displayLayer)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        displayLayer.frame = bounds
        CATransaction.commit()
    }
}

struct PiPHostView: UIViewRepresentable {
    let displayLayer: AVSampleBufferDisplayLayer

    func makeUIView(context: Context) -> SampleBufferHostUIView {
        SampleBufferHostUIView(displayLayer: displayLayer)
    }

    func updateUIView(_ uiView: SampleBufferHostUIView, context: Context) {
        uiView.setNeedsLayout()
    }
}
