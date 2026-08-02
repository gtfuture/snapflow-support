import ReplayKit
import SwiftUI

/// The visible button remains ReplayKit's own UIButton, so every tap is
/// delivered directly to the system broadcast picker.
struct BroadcastPickerView: UIViewRepresentable {
    let title: String

    func makeUIView(context: Context) -> StyledBroadcastPickerView {
        let view = StyledBroadcastPickerView(frame: .zero)
        view.preferredExtension = "com.hanseas.snapflow.screencapture"
        view.showsMicrophoneButton = false
        view.buttonTitle = title
        return view
    }

    func updateUIView(_ uiView: StyledBroadcastPickerView, context: Context) {
        uiView.buttonTitle = title
        uiView.setNeedsLayout()
    }
}

final class StyledBroadcastPickerView: RPSystemBroadcastPickerView {
    var buttonTitle = "" {
        didSet { setNeedsLayout() }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard let button = firstButton(in: self) else { return }
        button.frame = bounds
        button.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        button.setImage(nil, for: .normal)
        button.setTitle(buttonTitle, for: .normal)
        button.setTitleColor(.white, for: .normal)
        button.titleLabel?.font = .preferredFont(forTextStyle: .headline)
        button.backgroundColor = .systemRed
        button.layer.cornerRadius = bounds.height / 2
        button.clipsToBounds = true
    }

    private func firstButton(in view: UIView) -> UIButton? {
        if let button = view as? UIButton { return button }
        for subview in view.subviews {
            if let button = firstButton(in: subview) { return button }
        }
        return nil
    }
}
