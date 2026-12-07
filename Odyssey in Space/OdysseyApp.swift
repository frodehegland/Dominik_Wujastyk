import SwiftUI

/// Odyssey in Space: Butler's prose Odyssey with the text in the xy plane and story time
/// along z: the past of the tale behind the plane, the present on it, prophecy in front.
@main
struct OdysseyApp: App {
    static let immersiveSpaceID = "odyssey"

    @State private var state = StoryState()

    var body: some Scene {
        WindowGroup(id: "control") {
            StoryControlPanel()
                .environment(state)
        }
        .defaultSize(width: 1100, height: 760)

        #if os(visionOS)
        ImmersiveSpace(id: Self.immersiveSpaceID) {
            StoryImmersiveView()
                .environment(state)
        }
        .immersionStyle(selection: .constant(.mixed), in: .mixed)
        #endif
    }
}
