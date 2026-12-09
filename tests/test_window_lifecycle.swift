import Foundation

private func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
    if !condition() {
        fputs("FAILED: \(message)\n", stderr)
        exit(1)
    }
}

private func runWindowLifecycleTests() {
    var state = AppWindowLifecycleState()

    // 1. Starts in accessory mode with no regular windows
    expect(!state.shouldUseRegularActivationPolicy, "Initial state should not use regular policy")
    expect(state.preferredWindowIDForReopen() == nil, "No reopen candidate initially")

    // 2. Presenting Sync Edit window activates regular mode (Dock icon visible)
    let staysRegular1 = state.markPresented(id: "sync-edit")
    expect(staysRegular1, "Presenting Sync Edit should enable regular policy")
    expect(state.preferredWindowIDForReopen() == "sync-edit", "Sync Edit should be preferred for reopen")

    // 3. Minimizing Sync Edit MUST keep regular policy active
    let staysRegularMin = state.markMiniaturized(id: "sync-edit")
    expect(staysRegularMin, "Minimizing Sync Edit must preserve regular policy so Dock icon stays visible")
    expect(state.miniaturizedWindowIDs.contains("sync-edit"), "Sync Edit recorded as miniaturized")
    expect(state.preferredWindowIDForReopen() == "sync-edit", "Miniaturized window can be reopened from Dock")

    // 4. Opening Settings alongside minimized Sync Edit, then closing Settings, still keeps regular policy
    _ = state.markPresented(id: "settings")
    expect(state.preferredWindowIDForReopen() == "settings", "Visible Settings preferred over minimized Sync Edit")

    let stillRegularAfterSettingsClose = state.markClosed(id: "settings")
    expect(stillRegularAfterSettingsClose, "Closing Settings while Sync Edit is minimized must keep regular policy")
    expect(state.preferredWindowIDForReopen() == "sync-edit", "Miniaturized Sync Edit becomes reopen target")

    // 5. Deminiaturizing restores visible state
    let regularAfterDeminiaturize = state.markDeminiaturized(id: "sync-edit")
    expect(regularAfterDeminiaturize, "Deminiaturizing keeps regular policy")
    expect(!state.miniaturizedWindowIDs.contains("sync-edit"), "Deminiaturized window leaves miniaturized set")

    // 6. Closing the last window returns to accessory mode
    let regularAfterFinalClose = state.markClosed(id: "sync-edit")
    expect(!regularAfterFinalClose, "Closing last tracked window should return to accessory policy")
    expect(state.trackedWindowIDs.isEmpty, "Tracked window list should be empty")
    expect(state.preferredWindowIDForReopen() == nil, "No reopen candidate after all windows close")

    print("ALL WINDOW LIFECYCLE TESTS PASSED")
}

@main
enum WindowLifecycleTestRunner {
    static func main() {
        runWindowLifecycleTests()
    }
}
