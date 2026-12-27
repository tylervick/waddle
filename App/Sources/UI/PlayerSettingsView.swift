import SwiftUI
#if DEBUG
import notify
#endif

/// The gear door (spec §3): everything the Play tab's gear *menu* used to
/// scatter — touch scheme, Control Feel, Show Debug Info, About — as one small
/// sheet. Deliberately player-facing only; file storage and hidden games are
/// pushed from the Library section (spec §3.3); importing is the shelf's Add.
///
/// Both of its destinations were rows in the old gear `Menu`, which could not
/// host the Control Feel sliders at all (see
/// `docs/learnings/swiftui-menu-cannot-host-sliders.md`). They arrive
/// differently here: About is pushed into this sheet's own `NavigationStack`,
/// while Control Feel is presented as a sheet, because `ControlFeelView`
/// carries its own stack and Done button — see the comment on its row.
struct PlayerSettingsView: View {
    let library: LibraryService
    /// Set when Settings is the shelf's panel rather than a sheet (issue
    /// #372): an inspector column is not something `dismiss` closes, so the
    /// panel's owner says how. Nil keeps the sheet's own dismissal.
    var onDone: (() -> Void)?
    /// What Settings has pushed and presented. The panel's trees and the
    /// shelf's sheet pass the panel model's, so Settings redrawn by another
    /// tree after a fold is where it was (`PanelPresentation.swift`).
    var presentation: SettingsPresentation?

    @State private var ownPresentation = SettingsPresentation()
    private var shown: SettingsPresentation { presentation ?? ownPresentation }
    @Environment(\.panelHost) private var host

    @AppStorage(TouchControlScheme.userDefaultsKey) private var touchScheme: TouchControlScheme = .defaultScheme
    @AppStorage(WeaponSelectorStyle.userDefaultsKey) private var weaponSelector: WeaponSelectorStyle = .defaultStyle
    @AppStorage(ControlHintsSetting.userDefaultsKey) private var showControlHints: Bool = ControlHintsSetting.defaultValue
    @AppStorage(debugHUDUserDefaultsKey) private var debugHUD: Bool = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.launcherIsInTwoHalves) private var inTwoHalves
    /// What the Music row says plays (#611).
    @State private var musicTitle = MusicDevice.sonivox.title
    /// Whether the engine draws its minimap, as woof.cfg has it.
    @State private var showsMinimap = false
    @State private var minimapSaveError: String?

    var body: some View {
        // The path is read by every tree and written only by the one on
        // screen: a stack being taken down must not empty it.
        NavigationStack(path: Binding(get: { shown.path },
                                      set: { if host.isCurrent { shown.path = $0 } })) {
            Form {
                Section {
                    Picker("Touch Controls", selection: $touchScheme) {
                        Text("Classic").tag(TouchControlScheme.classic)
                        Text("Modern").tag(TouchControlScheme.modern)
                    }
                    .accessibilityIdentifier("touchSchemePicker")

                    // Read when a session starts, like the scheme above.
                    Picker("Weapon Selector", selection: $weaponSelector) {
                        ForEach(WeaponSelectorStyle.allCases, id: \.self) { style in
                            Text(style.displayLabel).tag(style)
                        }
                    }
                    .accessibilityIdentifier("weaponSelectorPicker")

                    // Names the weapon zone (and, in Modern, the two sides)
                    // after a few seconds without a touch. Read when a
                    // session starts, like the two pickers above.
                    Toggle("Show Control Hints", isOn: $showControlHints)
                        .accessibilityIdentifier("controlHintsToggle")

                    // A sheet, not a push: `ControlFeelView` brings its own
                    // `NavigationStack` and Done button (it was built for this
                    // presentation), and pushing it would nest one stack inside
                    // another for no gain.
                    Button {
                        shown.showControlFeel = true
                        #if DEBUG
                        Self.bendAfterControlFeelForTests()
                        #endif
                    } label: {
                        Label("Control Feel", systemImage: "slider.horizontal.3")
                    }
                    .accessibilityIdentifier("controlFeelButton")
                } header: {
                    WaddleSectionHeader("Controls")
                }
                .waddleRowSurface()

                // The engine's corner minimap. woof.cfg holds it, so the
                // switch is read from there each time Settings shows.
                Section {
                    Toggle(MinimapSetting.title, isOn: Binding(get: { showsMinimap }, set: setShowsMinimap))
                        .accessibilityIdentifier("minimapToggle")
                } header: {
                    WaddleSectionHeader("Map")
                } footer: {
                    Text(MinimapSetting.footer)
                        .font(Theme.Typography.caption)
                        .foregroundStyle(Color.appSecondaryText)
                }
                .waddleRowSurface()

                // The music synth (#611). The row says what plays now, read
                // from woof.cfg each time Settings shows.
                Section {
                    NavigationLink(value: SettingsPresentation.Route.music) {
                        LabeledContent {
                            Text(FilesView.wrappingFilename(musicTitle))
                                .accessibilityLabel(musicTitle)
                        } label: {
                            // Set again here: LabeledContent restyles its
                            // label, and the icon must go at the
                            // accessibility sizes as every other row's does.
                            Label("Music", systemImage: "music.note")
                                .labelStyle(WaddleRowLabelStyle())
                        }
                    }
                    .accessibilityIdentifier("musicButton")
                } header: {
                    WaddleSectionHeader("Sound")
                }
                .waddleRowSurface()

                Section {
                    NavigationLink(value: SettingsPresentation.Route.files) {
                        Label("Files", systemImage: "internaldrive")
                    }
                    .accessibilityIdentifier("filesButton")

                    NavigationLink(value: SettingsPresentation.Route.hiddenGames) {
                        Label("Hidden Games", systemImage: "eye.slash")
                    }
                    .accessibilityIdentifier("hiddenGamesButton")
                } header: {
                    WaddleSectionHeader("Library")
                }
                .waddleRowSurface()

                Section {
                    Toggle("Show Debug Info", isOn: $debugHUD)
                        .accessibilityIdentifier("debugHUDToggle")

                    #if DEBUG
                    FeedbackCaptureToggle()
                    #endif

                    NavigationLink(value: SettingsPresentation.Route.about) {
                        Label("About", systemImage: "info.circle")
                    }
                    .accessibilityIdentifier("aboutButton")
                }
                .waddleRowSurface()
            }
            .labelStyle(WaddleRowLabelStyle())
            .onAppear(perform: refreshEngineSettings)
            .onChange(of: shown.path) { refreshEngineSettings() }
            .alert(MinimapSetting.notSavedTitle, isPresented: host.presented(
                { minimapSaveError != nil }, dismiss: { minimapSaveError = nil }
            )) {
                Button("OK") { minimapSaveError = nil }
            } message: {
                Text(minimapSaveError ?? "")
            }
            .waddleScrollSurface()
            // The list by its own name, for a UI test that scrolls it. Found
            // by a row it holds, it stops being found once that row has
            // scrolled away (docs/learnings/lazy-form-hides-rows-from-uitests.md).
            .accessibilityIdentifier("settingsList")
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { if let onDone { onDone() } else { dismiss() } }
                }
            }
            // In the lower half of a half-open iPhone Duo it is pushed like
            // the other rows' screens: a sheet covers the window, and there
            // that is across the fold (issue #429). Its sheet is on the
            // stack, below.
            .navigationDestination(isPresented: inTwoHalves ? controlFeelShown : .constant(false)) {
                ControlFeelView(presentation: shown, isPushed: true)
            }
            .navigationDestination(for: SettingsPresentation.Route.self) { route in
                switch route {
                case .files: FilesView(library: library, presentation: shown)
                case .music: MusicSettingsView(presentation: shown)
                case .hiddenGames: HiddenGamesView(library: library)
                case .about: AboutView(library: library, presentation: shown)
                case .license(let title, let filename): LicenseTextView(title: title, filename: filename)
                case .usageSummary: UsageSummaryView(presentation: shown)
                #if DEBUG
                case .feedbackReports: FeedbackReportsView()
                #endif
                }
            }
        }
        // On the stack, not on the form inside it (issue #759). A sheet
        // attached inside a `NavigationStack` has its content made again
        // when the app returns to the foreground and when the window
        // changes size, and what that content presents goes down with it:
        // the layout editor left the screen and came back
        // (docs/learnings/a-sheet-attached-inside-a-navigation-stack-is-rebuilt.md).
        .sheet(isPresented: inTwoHalves ? .constant(false) : controlFeelShown) {
            ControlFeelView(presentation: shown)
                .environment(\.panelHost, host)
        }
    }

    #if DEBUG
    /// Test-only seam (issue #472): `WADDLE_TEST_BEND_AFTER_CONTROL_FEEL_MS`
    /// folds the launcher (the `WADDLE_TEST_HALF_OPEN` seam's toggle) that
    /// many milliseconds after Control Feel's row fires, while its sheet is
    /// still arriving. A UI test cannot time this itself: XCUITest's lookup
    /// before the touch varies by a quarter of a second, and `tap()` returns
    /// only once the app has idled
    /// (`docs/learnings/xcuitest-tap-returns-after-the-app-idles.md`).
    /// Never set in production.
    private static func bendAfterControlFeelForTests() {
        guard let value = ProcessInfo.processInfo.environment["WADDLE_TEST_BEND_AFTER_CONTROL_FEEL_MS"],
              let ms = Int(value) else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(ms)) {
            notify_post(TouchOverlayView.testHalfOpenToggleNotification)
        }
    }
    #endif

    /// Saves the switch to woof.cfg and shows what the file then says, so a
    /// save that did not happen leaves the switch where it was.
    private func setShowsMinimap(_ shown: Bool) {
        let config = EngineConfig()
        let result = MinimapSetting.save(shown, config: config, sessionRunning: EngineSession.isRunning)
        minimapSaveError = MinimapSetting.message(for: result)
        showsMinimap = config.showsMinimap()
    }

    private func refreshEngineSettings() {
        let config = EngineConfig()
        showsMinimap = config.showsMinimap()
        musicTitle = MusicSelection.resolve(saved: config.midiPlayer(), migrated: config.isMigrated(),
                                            soundFonts: SoundFontStore().filenames()).device.title
    }

    private var controlFeelShown: Binding<Bool> {
        host.presented({ shown.showControlFeel },
                       dismiss: { shown.showControlFeel = false },
                       present: { shown.showControlFeel = true })
    }
}
