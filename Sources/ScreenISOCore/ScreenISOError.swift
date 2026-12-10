import Foundation

public enum ScreenISOError: Error, Equatable, Sendable {
    case commandLaunchFailed(executable: String, message: String)
    case commandFailed(executable: String, exitCode: Int32, stderr: String)
    case pmsetOutputUnparseable(line: String)
    case invalidUsername(String)
    case authorizationCancelled
    case sudoersInstallFailed(stderr: String)
    case sudoersRemovalFailed(stderr: String)
    case lockSymbolUnavailable(detail: String)
    case screenSaverLaunchFailed(message: String)
    case screenSaverStoreUnrecognized(detail: String)
    case screenSaverSelectionNotApplied
    case sessionInfoUnavailable
    case powerAssertionCreateFailed(kind: PowerAssertionKind, ioReturn: Int32)
    case powerAssertionReleaseFailed(kind: PowerAssertionKind, ioReturn: Int32)
    case screenLockNotImmediate(ScreenLockPolicy)
    case sudoRuleMissing
    case powerSourceUnavailable(detail: String)
    case lockNotConfirmed(lockMode: LockMode)
    case lockAlreadyInProgress
    case fileWriteFailed(path: String, message: String)
    case fileReadFailed(path: String, message: String)
    case downloadFailed(url: String, message: String)
    case communityCatalogUnrecognized(detail: String)
    case communitySaverRejected(name: String, detail: String)
    case claudeCodeMissing
    case multipleFailures([ScreenISOError])
    case unexpected(message: String)

    public var code: String {
        switch self {
        case .commandLaunchFailed: "command_launch_failed"
        case .commandFailed: "command_failed"
        case .pmsetOutputUnparseable: "pmset_output_unparseable"
        case .invalidUsername: "invalid_username"
        case .authorizationCancelled: "authorization_cancelled"
        case .sudoersInstallFailed: "sudoers_install_failed"
        case .sudoersRemovalFailed: "sudoers_removal_failed"
        case .lockSymbolUnavailable: "lock_symbol_unavailable"
        case .screenSaverLaunchFailed: "screen_saver_launch_failed"
        case .screenSaverStoreUnrecognized: "screen_saver_store_unrecognized"
        case .screenSaverSelectionNotApplied: "screen_saver_selection_not_applied"
        case .sessionInfoUnavailable: "session_info_unavailable"
        case .powerAssertionCreateFailed: "power_assertion_create_failed"
        case .powerAssertionReleaseFailed: "power_assertion_release_failed"
        case .screenLockNotImmediate: "screen_lock_not_immediate"
        case .sudoRuleMissing: "sudo_rule_missing"
        case .powerSourceUnavailable: "power_source_unavailable"
        case .lockNotConfirmed: "lock_not_confirmed"
        case .lockAlreadyInProgress: "lock_already_in_progress"
        case .fileWriteFailed: "file_write_failed"
        case .fileReadFailed: "file_read_failed"
        case .downloadFailed: "download_failed"
        case .communityCatalogUnrecognized: "community_catalog_unrecognized"
        case .communitySaverRejected: "community_saver_rejected"
        case .claudeCodeMissing: "claude_code_missing"
        case .multipleFailures: "multiple_failures"
        case .unexpected: "unexpected_error"
        }
    }

    public var message: String {
        switch self {
        case .commandLaunchFailed(let executable, let message):
            "Could not launch \(executable): \(message)"
        case .commandFailed(let executable, let exitCode, let stderr):
            "\(executable) exited with status \(exitCode): \(stderr)"
        case .pmsetOutputUnparseable(let line):
            "Unexpected SleepDisabled line in pmset output: \(line)"
        case .invalidUsername(let name):
            "Not a valid POSIX user name: \(name)"
        case .authorizationCancelled:
            "The administrator authorization was cancelled"
        case .sudoersInstallFailed(let stderr):
            "Installing the sudoers rule failed: \(stderr)"
        case .sudoersRemovalFailed(let stderr):
            "Removing the sudoers rule failed: \(stderr)"
        case .lockSymbolUnavailable(let detail):
            "SACLockScreenImmediate is not available: \(detail)"
        case .screenSaverLaunchFailed(let message):
            "Could not start ScreenSaverEngine: \(message)"
        case .screenSaverStoreUnrecognized(let detail):
            "The wallpaper store does not have the expected format: \(detail)"
        case .screenSaverSelectionNotApplied:
            "macOS did not keep the chosen screen saver"
        case .sessionInfoUnavailable:
            "No graphical login session is available"
        case .powerAssertionCreateFailed(let kind, let ioReturn):
            "IOPMAssertionCreateWithName failed for \(kind.assertionType) with IOReturn \(ioReturn)"
        case .powerAssertionReleaseFailed(let kind, let ioReturn):
            "IOPMAssertionRelease failed for \(kind.assertionType) with IOReturn \(ioReturn)"
        case .screenLockNotImmediate(let policy):
            "The screen lock policy is not immediate: \(policy)"
        case .sudoRuleMissing:
            "The sudoers rule for pmset disablesleep is not active"
        case .powerSourceUnavailable(let detail):
            "The power source information is not available: \(detail)"
        case .lockNotConfirmed(let lockMode):
            "The screen lock could not be confirmed (lock mode \(lockMode.rawValue))"
        case .lockAlreadyInProgress:
            "A screen lock requested by ScreenISO is already in progress"
        case .fileWriteFailed(let path, let message):
            "Could not write \(path): \(message)"
        case .fileReadFailed(let path, let message):
            "Could not read \(path): \(message)"
        case .downloadFailed(let url, let message):
            "Could not download \(url): \(message)"
        case .communityCatalogUnrecognized(let detail):
            "The community catalog does not have the expected format: \(detail)"
        case .communitySaverRejected(let name, let detail):
            "The community saver \(name) was rejected: \(detail)"
        case .claudeCodeMissing:
            "Claude Code has never run for this user: ~/.claude does not exist"
        case .multipleFailures(let errors):
            "Several operations failed: " + errors.map(\.code).joined(separator: ", ")
        case .unexpected(let message):
            "Unexpected error: \(message)"
        }
    }
}

extension ScreenISOError: LocalizedError {
    public var errorDescription: String? { message }
}

extension ScreenISOError {
    /// Wraps errors that do not come from ScreenISOCore, such as `CancellationError`, so state stays typed.
    public init(_ error: any Error) {
        if let error = error as? ScreenISOError {
            self = error
        } else {
            self = .unexpected(message: String(describing: error))
        }
    }

    /// Collapses the failures of a batch of operations into one error.
    static func combining(_ errors: [ScreenISOError]) -> ScreenISOError? {
        switch errors.count {
        case 0: nil
        case 1: errors[0]
        default: .multipleFailures(errors)
        }
    }
}
