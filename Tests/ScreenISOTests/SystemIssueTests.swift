import Foundation
import ScreenISOCore
import Testing

@testable import ScreenISO

@Suite("System issues")
struct SystemIssueTests {
    static func status(
        policy: ScreenLockPolicy = .immediate,
        sleepDisabled: Bool = false,
        sudoRuleInstalled: Bool = true,
        lockSymbolResolvable: Bool = true
    ) -> SystemStatus {
        SystemStatus(
            screenLockPolicy: policy,
            screenLockPolicyRaw: "screenLock delay",
            sleepDisabled: sleepDisabled,
            sudoRuleInstalled: sudoRuleInstalled,
            lockSymbolResolvable: lockSymbolResolvable,
            touchIDAvailable: false,
            screenSaverInstalled: true,
            screenSaverSelected: true
        )
    }

    static func issues(
        _ status: SystemStatus, menuBarIconHidden: Bool = false, saverNeedsUpdate: Bool = false
    ) -> [SystemIssue] {
        SystemIssue.all(status: status, menuBarIconHidden: menuBarIconHidden, saverNeedsUpdate: saverNeedsUpdate)
    }

    @Test("a Mac that is set up has none, and the optional sudoers rule is not one")
    func none() {
        #expect(Self.issues(Self.status()).isEmpty)
        #expect(Self.issues(Self.status(sudoRuleInstalled: false)).isEmpty)
    }

    @Test("SleepDisabled that cannot be switched off from here is one")
    func sleepDisabledWithoutRule() {
        let status = Self.status(sleepDisabled: true, sudoRuleInstalled: false)
        #expect(Self.issues(status) == [.sleepDisabledWithoutRule])
        #expect(Self.issues(Self.status(sleepDisabled: true)).isEmpty)
    }

    @Test("every issue is listed, in the order of the panel")
    func all() {
        let status = Self.status(
            policy: .delay(seconds: 300), sleepDisabled: true, sudoRuleInstalled: false, lockSymbolResolvable: false)
        #expect(
            Self.issues(status, menuBarIconHidden: true, saverNeedsUpdate: true) == [
                .menuBarIconHidden, .screenLockNotImmediate(.delay(seconds: 300)), .lockFunctionUnavailable,
                .sleepDisabledWithoutRule, .saversOutdated,
            ])
    }

    @Test("every issue has its own text, and an action unless nothing can be done")
    func labels() {
        let issues: [SystemIssue] = [
            .menuBarIconHidden, .screenLockNotImmediate(.off), .lockFunctionUnavailable, .sleepDisabledWithoutRule,
            .saversOutdated,
        ]
        #expect(Set(issues.map(\.id)).count == issues.count)
        #expect(Set(issues.map { Labels.title(of: $0) }).count == issues.count)
        #expect(issues.allSatisfy { !Labels.detail(of: $0).isEmpty && !Labels.help(of: $0).isEmpty })
        #expect(issues.filter { Labels.action(of: $0) == nil } == [.lockFunctionUnavailable])
        #expect(Labels.detail(of: SystemIssue.screenLockNotImmediate(.delay(seconds: 300))) == "Ora: dopo 300 secondi")
    }
}

@Suite("System summary")
struct SystemSummaryTests {
    static func available() throws -> UpdateMonitor.State {
        .available(try #require(SemanticVersion("0.1.4")))
    }

    @Test("an operation comes before the issues, the issues before an update")
    func precedence() throws {
        let update = try Self.available()
        #expect(SystemSummary(busyAction: "Blocco", issueCount: 2, updates: update) == .busy("Blocco"))
        #expect(SystemSummary(busyAction: nil, issueCount: 2, updates: update) == .issues(2))
        #expect(SystemSummary(busyAction: nil, issueCount: 0, updates: update) == .updateAvailable)
        #expect(SystemSummary(busyAction: nil, issueCount: 0, updates: .upToDate) == .allGood)
        #expect(SystemSummary(busyAction: nil, issueCount: 0, updates: .notManaged) == .allGood)
    }

    @Test("the summary is written in Italian")
    func labels() {
        #expect(Labels.detail(of: SystemSummary.allGood) == "Tutto a posto")
        #expect(Labels.detail(of: SystemSummary.issues(1)) == "1 da sistemare")
        #expect(Labels.detail(of: SystemSummary.busy("Blocco dello schermo")) == "Blocco dello schermo")
    }
}
