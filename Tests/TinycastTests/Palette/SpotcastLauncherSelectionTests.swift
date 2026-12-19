import Testing

@testable import Tinycast

@MainActor
struct SpotcastLauncherSelectionTests {
    @Test func installCardAndWebResultsKeepTheirSelectableRows() {
        let install = PackageCandidate(
            requestedName: "blender", index: nil, isFetchingIndex: false, installed: [:])
        let rows = LauncherScreen.makeRows(
            hasWidgets: false, card: .package(install), favorites: [], results: [], files: [],
            web: [.noResults], fallbacks: [])
        #expect(rows.rows == [.package(install), .web(.noResults)])
        #expect(rows.entryStart == 1)
    }
}
