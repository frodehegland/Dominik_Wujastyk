import SwiftUI

/// Traces in Space: the Suśrutasaṃhitā's Nepalese version (878) and vulgate (1938),
/// with the text in the xy plane and time along z.
@main
struct TracesApp: App {
    static let immersiveSpaceID = "traces"

    @State private var state = TracesState()

    var body: some Scene {
        WindowGroup(id: "control") {
            ControlPanel()
                .environment(state)
        }
        .defaultSize(width: 1100, height: 760)

        #if os(visionOS)
        ImmersiveSpace(id: Self.immersiveSpaceID) {
            TracesImmersiveView()
                .environment(state)
        }
        .immersionStyle(selection: .constant(.mixed), in: .mixed)
        #endif
    }
}
