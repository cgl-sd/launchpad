import SwiftUI

struct InlineUpdateControls: View {
    let inLauncher: Bool
    let accent: Color
    private let updates = UpdateChecker.shared

    var body: some View {
        if !inLauncher || updates.showsLauncherStatus {
            if let action = updates.action {
                Button(action) { updates.perform(inLauncher: inLauncher) }
                    .buttonStyle(.plain)
                    .foregroundStyle(accent)
                    .frame(height: 24)
            } else {
                Text(updates.message).monospacedDigit()
            }
        }
    }
}
