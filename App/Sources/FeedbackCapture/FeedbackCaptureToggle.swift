#if DEBUG
import SwiftUI

/// Settings' "Feedback Capture" switch, beside Show Debug Info.
struct FeedbackCaptureToggle: View {
    @AppStorage(FeedbackCapture.userDefaultsKey) private var isOn = false

    var body: some View {
        Toggle(isOn: $isOn) {
            Text("Feedback Capture")
            Text("Taking a screenshot offers to save a report.")
        }
        .accessibilityIdentifier("feedbackCaptureToggle")
        .onChange(of: isOn) { FeedbackCapture.shared.settingDidChange() }
    }
}
#endif
