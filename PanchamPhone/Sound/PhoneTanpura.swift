import SwiftUI

/// The Tanpura mode: the same stage as on the Mac, over the dock.
struct PhoneTanpura: View {
    let session: RiyazSession

    var body: some View {
        TanpuraStage(session: session)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Theme.bg)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                Dock(source: .riyaz(session), playback: session.playback, onPlay: session.togglePlay)
            }
    }
}
