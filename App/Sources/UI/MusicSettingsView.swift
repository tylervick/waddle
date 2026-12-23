import SwiftUI

/// Settings > Music (#611): the synth that plays games' music, and which of
/// the player's SoundFonts FluidSynth plays it with. Until now only the
/// engine's own Sound menu, inside a game, could choose.
///
/// `woof.cfg` is the one record of the choice (`EngineConfig`): it is read
/// each time this screen appears and written, one line in place, on a tap.
/// The engine reads it at the next session start and writes it when a
/// session ends, so a choice made in its menu shows here next time, and a
/// choice made here is what the next session plays. Settings is not
/// reachable during a session; if it ever is, `MusicSettings.save` refuses.
struct MusicSettingsView: View {
    var presentation: SettingsPresentation?
    var soundFontStore = SoundFontStore()
    var engineConfig = EngineConfig()

    @State private var ownPresentation = SettingsPresentation()
    private var shown: SettingsPresentation { presentation ?? ownPresentation }
    @Environment(\.panelHost) private var host

    @State private var soundFonts: [String] = []
    @State private var selection = MusicSelection(device: .sonivox, note: nil)

    static let builtInTitle = "Synth"
    static let soundFontsTitle = "SoundFonts"
    static let defaultTag = "Default"
    /// Under the SoundFonts when there are none: the one way to add one.
    static let noSoundFontsHint = "Import a .sf2 or .sf3 SoundFont with Add to play music through it."
    static let soundFontsFooter = "SoundFonts play through FluidSynth."
    static let notSavedTitle = "Music not changed"

    var body: some View {
        Form {
            Section {
                ForEach(MusicDevice.builtIn, id: \.self) { device in
                    row(device, detail: device == .sonivox ? Self.defaultTag : nil)
                }
            } header: {
                WaddleSectionHeader(Self.builtInTitle)
            } footer: {
                if let note = selection.note {
                    Text(note)
                        .font(Theme.Typography.caption)
                        .foregroundStyle(Color.appSecondaryText)
                        .accessibilityIdentifier("musicNote")
                }
            }
            .waddleRowSurface()

            Section {
                ForEach(soundFonts, id: \.self) { name in
                    row(.soundFont(name), detail: nil)
                        .waddleRowSurface()
                }
            } header: {
                WaddleSectionHeader(Self.soundFontsTitle)
            } footer: {
                Text(soundFonts.isEmpty ? Self.noSoundFontsHint : Self.soundFontsFooter)
                    .font(Theme.Typography.caption)
                    .foregroundStyle(Color.appSecondaryText)
                    .accessibilityIdentifier("soundFontsHint")
            }
        }
        .waddleScrollSurface()
        .accessibilityIdentifier("musicScreen")
        .navigationTitle("Music")
        .navigationBarTitleDisplayMode(.inline)
        .alert(Self.notSavedTitle, isPresented: host.presented(
            { shown.musicSaveError != nil }, dismiss: { shown.musicSaveError = nil }
        )) {
            Button("OK") { shown.musicSaveError = nil }
        } message: {
            Text(shown.musicSaveError ?? "")
        }
        .onAppear(perform: refresh)
        .onReceive(NotificationCenter.default.publisher(for: .libraryDidChange)) { _ in refresh() }
    }

    private func row(_ device: MusicDevice, detail: String?) -> some View {
        let chosen = device == selection.device
        return Button {
            choose(device)
        } label: {
            HStack(spacing: Theme.Spacing.sm) {
                VStack(alignment: .leading, spacing: Theme.Spacing.xs / 2) {
                    Text(FilesView.wrappingFilename(device.title))
                        .foregroundStyle(Color.primary)
                    if let detail {
                        Text(detail)
                            .font(Theme.Typography.caption)
                            .foregroundStyle(Color.appSecondaryText)
                    }
                }
                Spacer(minLength: 0)
                if chosen {
                    Image(systemName: "checkmark")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(Color.accentColor)
                        .accessibilityHidden(true)
                }
            }
            .contentShape(Rectangle())
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(detail.map { "\(device.title), \($0)" } ?? device.title)
        .accessibilityAddTraits(chosen ? [.isButton, .isSelected] : .isButton)
        .accessibilityIdentifier("musicOption-\(device.engineName)")
    }

    private func choose(_ device: MusicDevice) {
        switch MusicSettings.save(device, config: engineConfig, sessionRunning: EngineSession.isRunning) {
        case .saved: break
        case .refusedWhileRunning: break   // Settings is not reachable then.
        case .unreadable: shown.musicSaveError = MusicSettings.unreadableMessage
        case .failed: shown.musicSaveError = MusicSettings.failedMessage
        }
        refresh()
    }

    private func refresh() {
        soundFonts = soundFontStore.filenames()
        selection = MusicSelection.resolve(saved: engineConfig.midiPlayer(),
                                           migrated: engineConfig.isMigrated(), soundFonts: soundFonts)
    }
}
