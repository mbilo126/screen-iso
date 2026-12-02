import Foundation
import Testing

@testable import ScreenISOCore

@Suite("Claude Code skill installer")
struct ClaudeSkillInstallerTests {
    struct Setup {
        let directory: TemporaryDirectory
        let source: URL
        let claudeFolder: URL

        init(claudeCodeInstalled: Bool = true, skillFile: Bool = true) throws {
            directory = try TemporaryDirectory()
            source = directory.file("Bundle/ClaudeSkill/\(ClaudeSkillInstaller.skillName)")
            claudeFolder = directory.file("home/.claude")
            try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
            if skillFile {
                try Data("---\nname: screeniso-salvaschermo\n---\n".utf8)
                    .write(to: source.appendingPathComponent("SKILL.md"))
            }
            if claudeCodeInstalled {
                try FileManager.default.createDirectory(at: claudeFolder, withIntermediateDirectories: true)
            }
        }

        var installer: ClaudeSkillInstaller { ClaudeSkillInstaller(source: source, claudeFolder: claudeFolder) }
    }

    @Test("nothing is installed until asked, then the skill is in ~/.claude/skills")
    func installs() throws {
        let setup = try Setup()
        defer { cleanUp(setup.directory) }
        #expect(setup.installer.state() == .notInstalled)
        #expect(!FileManager.default.fileExists(atPath: setup.claudeFolder.appendingPathComponent("skills").path))

        try setup.installer.install()

        #expect(setup.installer.state() == .installed)
        #expect(setup.installer.destination.path.hasSuffix(".claude/skills/screeniso-salvaschermo"))
        let skills = try FileManager.default.contentsOfDirectory(
            atPath: setup.claudeFolder.appendingPathComponent("skills").path)
        #expect(skills == ["screeniso-salvaschermo"])
    }

    @Test("a skill changed by a new version of the app is outdated, and installing replaces it")
    func outdated() throws {
        let setup = try Setup()
        defer { cleanUp(setup.directory) }
        try setup.installer.install()
        try Data("---\nname: screeniso-salvaschermo\n---\nv2\n".utf8)
            .write(to: setup.source.appendingPathComponent("SKILL.md"))
        #expect(setup.installer.state() == .outdated)

        try setup.installer.install()

        #expect(setup.installer.state() == .installed)
    }

    @Test("without ~/.claude the skill cannot be installed and nothing is created")
    func claudeCodeMissing() throws {
        let setup = try Setup(claudeCodeInstalled: false)
        defer { cleanUp(setup.directory) }
        #expect(setup.installer.state() == .claudeCodeMissing)
        #expect(throws: ScreenISOError.claudeCodeMissing) {
            try setup.installer.install()
        }
        #expect(!FileManager.default.fileExists(atPath: setup.claudeFolder.path))
    }

    @Test("a skill folder without SKILL.md is not installed")
    func missingSkillFile() throws {
        let setup = try Setup(skillFile: false)
        defer { cleanUp(setup.directory) }
        #expect {
            try setup.installer.install()
        } throws: { error in
            (error as? ScreenISOError)?.code == "file_read_failed"
        }
        #expect(setup.installer.state() == .notInstalled)
    }

    @Test("removing moves the skill to the Trash, not to oblivion")
    func remove() throws {
        let setup = try Setup()
        defer { cleanUp(setup.directory) }
        try setup.installer.install()
        let trashed = TrashBin(folder: setup.directory.file("Trash"))
        let installer = ClaudeSkillInstaller(
            source: setup.source, claudeFolder: setup.claudeFolder, trash: trashed.move)

        try installer.remove()

        #expect(installer.state() == .notInstalled)
        #expect(trashed.items() == ["screeniso-salvaschermo"])
    }

    @Test("removing a skill that is not there does nothing")
    func removeAbsent() throws {
        let setup = try Setup()
        defer { cleanUp(setup.directory) }
        try setup.installer.remove()
        #expect(setup.installer.state() == .notInstalled)
    }
}

/// Stands in for the user's Trash, which tests must not touch.
struct TrashBin: Sendable {
    let folder: URL

    func move(_ url: URL) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: url, to: folder.appendingPathComponent(url.lastPathComponent))
    }

    func items() -> [String] {
        (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
    }
}
