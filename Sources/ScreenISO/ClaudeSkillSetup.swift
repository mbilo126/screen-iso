import Foundation
import ScreenISOCore

/// The Claude Code skill bundled with the app, `Resources/ClaudeSkill/screeniso-salvaschermo`.
struct ClaudeSkillSetup: Sendable {
    static let subdirectory = "ClaudeSkill"

    var bundle: Bundle = .main
    var claudeFolder: URL = ClaudeSkillInstaller.defaultClaudeFolder

    func installer() throws -> ClaudeSkillInstaller {
        guard
            let source = bundle.url(
                forResource: ClaudeSkillInstaller.skillName, withExtension: nil, subdirectory: Self.subdirectory)
        else {
            throw AppError.skillResourceMissing(name: "\(Self.subdirectory)/\(ClaudeSkillInstaller.skillName)")
        }
        return ClaudeSkillInstaller(source: source, claudeFolder: claudeFolder)
    }
}

/// What the panel says about the skill.
enum ClaudeSkillStatus: Equatable, Sendable {
    case unknown
    case ready(ClaudeSkillInstaller.State)
    case failed(DisplayedError)
}
