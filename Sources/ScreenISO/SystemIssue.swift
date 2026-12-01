import ScreenISOCore

/// Something the panel asks the user to fix. The sudoers rule is optional, so on its own it is not one.
enum SystemIssue: Equatable, Identifiable, Sendable {
    case menuBarIconHidden
    case screenLockNotImmediate(ScreenLockPolicy)
    case lockFunctionUnavailable
    case sleepDisabledWithoutRule
    case saversOutdated

    var id: String {
        switch self {
        case .menuBarIconHidden: "menuBarIconHidden"
        case .screenLockNotImmediate: "screenLockNotImmediate"
        case .lockFunctionUnavailable: "lockFunctionUnavailable"
        case .sleepDisabledWithoutRule: "sleepDisabledWithoutRule"
        case .saversOutdated: "saversOutdated"
        }
    }

    static func all(status: SystemStatus, menuBarIconHidden: Bool, saverNeedsUpdate: Bool) -> [SystemIssue] {
        var issues: [SystemIssue] = []
        if menuBarIconHidden {
            issues.append(.menuBarIconHidden)
        }
        if !status.screenLockCompliant {
            issues.append(.screenLockNotImmediate(status.screenLockPolicy))
        }
        if !status.lockSymbolResolvable {
            issues.append(.lockFunctionUnavailable)
        }
        if status.sleepDisabled && !status.sudoRuleInstalled {
            issues.append(.sleepDisabledWithoutRule)
        }
        if saverNeedsUpdate {
            issues.append(.saversOutdated)
        }
        return issues
    }
}

/// What the closed `Sistema` module says. An operation in progress comes first, then what has to be fixed.
enum SystemSummary: Equatable, Sendable {
    case busy(String)
    case issues(Int)
    case updateAvailable
    case allGood

    init(busyAction: String?, issueCount: Int, updates: UpdateMonitor.State) {
        if let busyAction {
            self = .busy(busyAction)
        } else if issueCount > 0 {
            self = .issues(issueCount)
        } else if case .available = updates {
            self = .updateAvailable
        } else {
            self = .allGood
        }
    }
}
