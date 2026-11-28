import Foundation
import MFCCore
import Testing

@Suite struct ProfileStoreTests {
    @Test func jsonRoundTrip() throws {
        let profile = ScanProfile(
            id: "custom.one", name: "Receipts", source: .feeder, color: .color, resolution: 150, paper: .a5,
            transfer: .png, output: .jpeg,
            adjustments: Adjustments(brightness: 0.1, contrast: 1.2, threshold: 0.4, rotation: 90,
                                     crop: ScanRegion(x: 1, y: 2, width: 3, height: 4)),
            document: DocumentOptions(searchable: true, languages: ["en-US"], jpegQuality: 0.8),
            nameTemplate: "{profile}-{counter}", destinationPath: "~/Scans/Receipts"
        )
        let data = try JSONEncoder().encode(profile)
        #expect(try JSONDecoder().decode(ScanProfile.self, from: data) == profile)
    }

    @Test func storePersistsUserProfilesAndBuiltIns() async throws {
        let directory = Fixtures.temporaryDirectory()
        let store = ProfileStore(directory: directory)
        let initial = try await store.profiles()
        #expect(initial.map(\.id) == ScanProfile.builtIn.map(\.id))

        let custom = ScanProfile(id: "custom.one", name: "Receipts", resolution: 200)
        try await store.save(custom)
        var edited = ScanProfile.builtIn[0]
        edited.resolution = 600
        try await store.save(edited)

        let reloaded = try await ProfileStore(directory: directory).profiles()
        #expect(reloaded.count == ScanProfile.builtIn.count + 1)
        #expect(reloaded.first { $0.id == ScanProfile.documentID }?.resolution == 600)
        #expect(reloaded.last == custom)

        try await store.delete(id: "custom.one")
        try await store.delete(id: ScanProfile.documentID)
        let afterDelete = try await store.profiles()
        #expect(afterDelete == ScanProfile.builtIn)
    }

    @Test func corruptFileThrows() async throws {
        let directory = Fixtures.temporaryDirectory()
        try Data("not json".utf8).write(to: directory.appendingPathComponent("profiles.json"))
        await #expect(throws: (any Error).self) { try await ProfileStore(directory: directory).profiles() }
    }

    @Test func builtInProfilesMatchTheMVPList() {
        let byID = Dictionary(uniqueKeysWithValues: ScanProfile.builtIn.map { ($0.id, $0) })
        let document = byID[ScanProfile.documentID]
        #expect(document?.color == .gray && document?.resolution == 300 && document?.output == .pdf)
        #expect(document?.document.searchable == true)
        let text = byID[ScanProfile.textID]
        #expect(text?.resolution == 300 && text?.adjustments.threshold != nil)
        let color = byID[ScanProfile.colorDocumentID]
        #expect(color?.color == .color && color?.resolution == 200 && color?.output == .pdf)
        let photo = byID[ScanProfile.photoID]
        #expect(photo?.color == .color && photo?.resolution == 600 && photo?.output == .jpeg)
        #expect(ScanProfile.builtIn.allSatisfy { $0.isBuiltIn })
    }

    @Test func requestClampsPaperToCapabilities() {
        let capabilities = SourceCapabilities(maxWidth: 2469, maxHeight: 3425, resolutions: [300], colors: [.gray],
                                              formats: ["image/jpeg"])
        let request = ScanProfile.builtIn[0].request(capabilities: capabilities)
        #expect(request.region == ScanRegion(x: 0, y: 0, width: 2469, height: 3425))
        #expect(ScanProfile.builtIn[3].request(capabilities: capabilities).region == nil)
    }
}
