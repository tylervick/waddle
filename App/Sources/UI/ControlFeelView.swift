import SwiftUI

/// Touch-control tuning sliders ("Control Feel…" in the Play tab's gear
/// menu). Writes the same @AppStorage keys TouchTuning.current() reads at
/// overlay-install time; values apply when the next engine session starts.
struct ControlFeelView: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage(TouchTuning.turnSpeedKey)
    private var turnSpeed: Double = TouchTuning.default.turnSpeed
    @AppStorage(TouchTuning.stickDeadZoneKey)
    private var stickDeadZone: Double = TouchTuning.default.stickDeadZone
    @AppStorage(TouchTuning.moveSensitivityKey)
    private var moveSensitivity: Double = TouchTuning.default.moveSensitivity
    /// Where the layout editor's presentation is kept when Settings is the
    /// shelf's panel (`PanelPresentation.swift`); nil keeps it here.
    var presentation: SettingsPresentation?
    @State private var ownPresentation = SettingsPresentation()
    private var shown: SettingsPresentation { presentation ?? ownPresentation }
    @Environment(\.panelHost) private var host
    /// Pushed into the stack it is opened from, and not a sheet with a stack
    /// and a Done of its own: Settings in the lower half of a half-open
    /// iPhone Duo (issue #429), where a sheet would lie across the fold.
    var isPushed = false

    var body: some View {
        if isPushed {
            form
        } else {
            NavigationStack {
                form.toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { dismiss() }
                            .accessibilityIdentifier("controlFeelDoneButton")
                    }
                }
            }
        }
    }

    private var form: some View {
        Form {
            Section {
                slider("Turn Speed", value: $turnSpeed,
                       range: TouchTuning.turnSpeedRange,
                       id: "turnSpeedSlider")
            } footer: {
                Text("Scales stick turning (Classic) and drag-to-turn (Modern).")
            }
            .waddleRowSurface()
            Section {
                slider("Stick Dead Zone", value: $stickDeadZone,
                       range: TouchTuning.stickDeadZoneRange,
                       id: "stickDeadZoneSlider")
            } footer: {
                Text("Fraction of the stick radius that ignores small wobbles.")
            }
            .waddleRowSurface()
            Section {
                slider("Move Sensitivity", value: $moveSensitivity,
                       range: TouchTuning.moveSensitivityRange,
                       id: "moveSensitivitySlider")
            } footer: {
                Text("Scales forward/back and strafe output.")
            }
            .waddleRowSurface()
            Section {
                // Full-screen, not a sheet: the editor must have the
                // session's exact bounds for its geometry to be the
                // overlay's (TouchLayoutEditorView).
                Button {
                    shown.openLayoutEditor()
                } label: {
                    Label("Edit Layout…", systemImage: "hand.draw")
                }
                .accessibilityIdentifier("editLayoutButton")
            } footer: {
                Text("Drag the on-screen buttons where your thumbs want them, "
                     + "and make each one bigger or smaller. "
                     + "Applies when the next session starts.")
            }
            .waddleRowSurface()
            Section {
                Button("Reset to Defaults") {
                    turnSpeed = TouchTuning.default.turnSpeed
                    stickDeadZone = TouchTuning.default.stickDeadZone
                    moveSensitivity = TouchTuning.default.moveSensitivity
                }
                .accessibilityIdentifier("controlFeelResetButton")
            } footer: {
                Text("Changes apply when the next session starts. Turn on "
                     + "Show Debug Info to see the effective values in-game.")
            }
            .waddleRowSurface()
        }
        .waddleScrollSurface()
        .navigationTitle("Control Feel")
        .navigationBarTitleDisplayMode(.inline)
        .fullScreenCover(isPresented: host.presented({ shown.showLayoutEditor },
                                                     dismiss: { shown.closeLayoutEditor() })) {
            TouchLayoutEditorView(draft: shown.layoutEditorDraft)
        }
    }

    private func slider(_ title: String, value: Binding<Double>,
                        range: ClosedRange<Double>, id: String) -> some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
            HStack {
                Text(title)
                Spacer()
                Text(String(format: "%.2f", value.wrappedValue))
                    .font(.body.monospacedDigit())
                    .foregroundStyle(Color.appSecondaryText)
                    .accessibilityIdentifier("\(id)Value")
            }
            Slider(value: value, in: range) {
                Text(title)
            } minimumValueLabel: {
                Text(String(format: "%.2f", range.lowerBound))
                    .font(Theme.Typography.caption)
                    .foregroundStyle(Color.appSecondaryText)
            } maximumValueLabel: {
                Text(String(format: "%.2f", range.upperBound))
                    .font(Theme.Typography.caption)
                    .foregroundStyle(Color.appSecondaryText)
            }
            .accessibilityIdentifier(id)
        }
    }
}
