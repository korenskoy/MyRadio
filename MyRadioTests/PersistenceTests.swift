import Foundation
import Testing
@testable import MyRadio

struct PersistenceTests {

    private func makeTempDir() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("MyRadioPersistenceTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    @Test func roundTripAndGenerationOrdering() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let p = Persistence(directory: dir)
        await p.saveFavorites(["a", "b"], generation: 2)
        // Older generation must be ignored so stale state cannot resurrect.
        await p.saveFavorites(["stale"], generation: 1)

        let loaded = try await p.loadFavorites()
        #expect(loaded == ["a", "b"])
    }

    @Test func recoversFromRollingBackupWhenPrimaryCorrupted() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let p = Persistence(directory: dir)
        await p.saveFavorites(["first"], generation: 1)
        await p.saveFavorites(["second"], generation: 2)

        // Corrupt primary file
        let primary = dir.appendingPathComponent("favorites.json")
        try Data("{broken json".utf8).write(to: primary)

        let recovered = try await p.loadFavorites()
        #expect(recovered == ["first"])
    }

    @Test func archivesCorruptPrimaryOnceWithoutDuplicating() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let p = Persistence(directory: dir)
        let primary = dir.appendingPathComponent("favorites.json")
        try Data("not json".utf8).write(to: primary)

        await #expect(throws: PersistenceError.self) {
            _ = try await p.loadFavorites()
        }

        let corruptedDir = dir.appendingPathComponent("corrupted")
        let archived = try FileManager.default.contentsOfDirectory(at: corruptedDir, includingPropertiesForKeys: nil)
        #expect(archived.count == 1)

        // Subsequent load must not throw or create duplicate archives.
        let secondLoad = try await p.loadFavorites()
        #expect(secondLoad.isEmpty)
        let archivedAfter = try FileManager.default.contentsOfDirectory(at: corruptedDir, includingPropertiesForKeys: nil)
        #expect(archivedAfter.count == 1)
    }

    @Test func resetPreferencesDeletesPrimaryAndBackups() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let p = Persistence(directory: dir)
        let prefs1 = Preferences(volume: 0.4, activeTab: .favorites)
        let prefs2 = Preferences(volume: 0.8, activeTab: .map)
        await p.savePreferences(prefs1, generation: 1)
        await p.savePreferences(prefs2, generation: 2)

        await p.resetPreferences(generation: 3)

        // Stale write from before reset must be dropped.
        await p.savePreferences(prefs2, generation: 2)

        let loaded = try await p.loadPreferences()
        #expect(loaded == nil)
    }
}
