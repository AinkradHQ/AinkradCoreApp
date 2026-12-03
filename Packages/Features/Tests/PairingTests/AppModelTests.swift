import Foundation
import LocalAuthentication
import Shell
import Testing

@testable import CoreKit
@testable import Pairing

@MainActor
struct AppModelTests {
    private func app(_ service: FakeService, paired: Bool = true) throws -> AppModel {
        let store = makeMemoryKeyStore()
        if paired {
            try store.saveIdentity(
                PairedIdentity(
                    deviceID: "d_me", coreFingerprint: String(repeating: "A", count: 43),
                    endpoint: URL(string: "http://127.0.0.1:7700")!))
        }
        let m = AppModel(keyStore: store, driver: FakeDriver()) { _ in service }
        m.stepUp.check = { _, _ in }  // never the Mac's real Touch ID
        return m
    }

    @Test func notPairedStartsFirstRun() async throws {
        let m = try app(FakeService(), paired: false)
        await m.start()
        #expect(m.phase == .firstRun && m.service == nil)
    }

    @Test func pairedOpensTheDesktopLive() async throws {
        let s = FakeService()
        s.deviceList = [FakeService.device("d_me", "Mac")]
        let m = try app(s)
        await m.start()
        #expect(m.phase == .desktop && m.shell.coreLink == .live)
        #expect(m.devices.active.map(\.id) == ["d_me"])
    }

    @Test func aboutReadsVersionAndScopesAndAdminKeepsItsPages() async throws {
        let m = try app(FakeService())
        await m.start()
        #expect(m.about.about?.server == "0.47.1" && m.about.about?.apiMinor == 47)
        #expect(m.about.about?.scopes == ["read", "approve", "admin"])
        #expect(m.shell.settings.hidden.isEmpty)
    }

    @Test func aDeviceWithoutAdminLosesTheAdminPagesAndGetsThemBack() async throws {
        let s = FakeService()
        s.scopes = ["read"]
        let m = try app(s)
        await m.start()
        #expect(m.shell.settings.hidden == AppModel.hiddenSettings)
        #expect(m.shell.launcher.entry("lockouts") == nil && m.shell.launcher.entry("admin-ops") == nil)
        #expect(m.shell.launcher.entry("add-device")?.id == "add-machine", "the old id opens Add machine")
        m.showAdminPages(true)
        #expect(m.shell.settings.hidden.isEmpty)
        #expect(m.shell.launcher.entry("lockouts") != nil && m.shell.launcher.entry("admin-ops") != nil)
    }

    @Test func aFailedAboutIsAnErrorNotAnAdmin() async throws {
        let s = FakeService()
        s.aboutError = CoreError.offline("down")
        let m = try app(s)
        await m.start()
        guard case .failed = m.about.state else {
            Issue.record("expected failed")
            return
        }
    }

    @Test func unreachableShowsOfflineNotAStop() async throws {
        let s = FakeService()
        s.connectError = CoreError.offline("refused")
        let m = try app(s)
        await m.start()
        #expect(m.phase == .desktop && m.shell.coreLink == .offline)
    }

    @Test func aWrongCoreStops() async throws {
        let s = FakeService()
        s.connectError = CoreError.coreIdentityMismatch(pinned: "a", served: "b")
        let m = try app(s)
        await m.start()
        #expect(m.phase == .blocked(Failure(kind: .identityMismatch)))
    }

    @Test func revokedByEventForgetsKeys() async throws {
        let m = try app(FakeService())
        await m.start()
        await m.handle(.ended(.revoked))
        #expect(m.phase == .blocked(Failure(kind: .revokedHere)))
    }

    @Test func eventsMoveTheStatus() async throws {
        let m = try app(FakeService())
        await m.start()
        await m.handle(.reconnecting)
        #expect(m.shell.coreLink == .reconnecting)
        await m.handle(.live)
        #expect(m.shell.coreLink == .live)
    }

    @Test func aCancelledTouchIDDoesNotRunTheActionAndSaysSoInline() async throws {
        let s = FakeService()
        s.stepUpError = CoreError.stepUpCancelled
        let m = try app(s)
        await m.start()
        var ran = false
        var refused = false
        do {
            // The Core refuses a danger action until a fresh Touch ID (it runs first now, then asks).
            try await m.elevated("test", done: "renamed") {
                if !refused {
                    refused = true
                    throw CoreError.stepUpRequired
                }
                ran = true
            }
            Issue.record("it ran")
        } catch { #expect(error is StepUpDeclined) }
        #expect(!ran && m.shell.elevatedUntil == nil && m.shell.topDialog == nil, "no modal is left behind")
        let n = try #require(m.stepUpNotice)
        #expect(n.phase == .cancelled && n.title == "Cancelled, nothing was renamed.")
        #expect(n.detail.contains("Your edit is still here"))
    }

    @Test func aFailedTouchIDReadsDifferentlyFromACancel() async throws {
        let s = FakeService()
        s.stepUpError = CoreError.keyStore("sign")
        let m = try app(s)
        await m.start()
        await #expect(throws: StepUpDeclined.self) {
            try await m.elevated("test", done: "revoked") { throw CoreError.stepUpRequired }
        }
        let n = try #require(m.stepUpNotice)
        #expect(n.title == "Touch ID didn't match. Nothing was revoked." && n.phase != .cancelled)
    }

    @Test func tryingAgainAfterACancelElevatesRunsAndClearsTheNotice() async throws {
        let s = FakeService()
        s.stepUpError = CoreError.stepUpCancelled
        let m = try app(s)
        await m.start()
        await #expect(throws: StepUpDeclined.self) {
            try await m.elevated("test", done: "changed") { throw CoreError.stepUpRequired }
        }
        s.stepUpError = nil
        var ran = false
        var refused = false
        try await m.elevated("test", done: "changed") {
            if !refused {
                refused = true
                throw CoreError.stepUpRequired
            }
            ran = true
        }
        #expect(ran && m.isElevated && s.stepUps == 2 && m.stepUpNotice == nil)
        // An action the Core lets through never asks: no Touch ID for a normal write.
        try await m.elevated("again", done: "changed") {}
        #expect(s.stepUps == 2)
    }

    @Test func aNormalWriteNeverAsksForTouchID() async throws {
        let s = FakeService()
        let m = try app(s)
        await m.start()
        var ran = false
        try await m.elevated("test", done: "changed") { ran = true }
        #expect(ran && s.stepUps == 0 && m.shell.topDialog == nil)
    }

    @Test func oneTouchIDOpensTheAppAndTheHeartbeatHoldsIt() async throws {
        let s = FakeService()
        s.unlockSupported = true
        let m = try app(s)
        m.beatEvery = .milliseconds(20)
        await m.start()
        #expect(m.shell.lock == .open && s.unlocks == 1 && m.isUnlocked)
        // Polled, not one fixed sleep: under the parallel run the main actor is shared and a beat can come late.
        for _ in 0..<1000 where s.beats < 2 { try await Task.sleep(for: .milliseconds(5)) }
        #expect(s.beats >= 2, "the unlock is held by heartbeat")
        // The Mac locks or sleeps: the Core is told, the card covers the app.
        m.lockApp()
        for _ in 0..<400 where s.ends == 0 { try await Task.sleep(for: .milliseconds(5)) }
        #expect(m.shell.lock == .locked && s.ends == 1 && !m.isUnlocked)
        // Unlock again: one more Touch ID.
        #expect(await m.unlockApp())
        #expect(m.shell.lock == .open && s.unlocks == 2)
    }

    /// Ahmed, 2026-12-03: the app opens on the lock screen with Touch ID at once, before the Core answers; nothing of the
    /// desktop shows until the scan, and the Core unlock then signs with that scan (one prompt).
    @Test func theAppOpensLockedAndAsksTouchIDBeforeTheCoreAnswers() async throws {
        let s = FakeService()
        s.unlockSupported = true
        s.connectDelay = .milliseconds(800)
        let m = try app(s)
        var askedBeforeConnect: Bool?
        var asks = 0
        m.stepUp.check = { _, _ in
            asks += 1
            askedBeforeConnect = !s.connected
        }
        let started = Task { await m.start() }
        for _ in 0..<200 where askedBeforeConnect == nil { try await Task.sleep(for: .milliseconds(5)) }
        #expect(askedBeforeConnect == true, "Touch ID does not wait for the Core")
        #expect(m.shell.lock != .open, "the desktop stays covered until the unlock")
        await started.value
        #expect(m.shell.lock == .open && s.unlocks == 1 && asks == 1, "one scan opens it")
    }

    @Test func aCancelledLaunchScanLeavesTheLockScreen() async throws {
        let s = FakeService()
        s.unlockSupported = true
        let m = try app(s)
        m.stepUp.check = { _, _ in throw LAError(.userCancel) }
        let started = Task { await m.start() }
        // The miss waits in the sheet for Try again or Cancel; the person cancels.
        for _ in 0..<400 {
            if case .failed = m.stepUp.phase { break }
            try await Task.sleep(for: .milliseconds(5))
        }
        m.stepUp.cancel()
        await started.value
        #expect(m.shell.lock == .locked && s.unlocks == 0)
    }

    @Test func anUnreachableCoreAtLaunchOpensTheAppOfflineAsBefore() async throws {
        let s = FakeService()
        s.unlockSupported = true
        s.connectError = CoreError.offline("refused")
        let m = try app(s)
        await m.start()
        for _ in 0..<200 where m.shell.lock != .open { try await Task.sleep(for: .milliseconds(5)) }
        #expect(m.shell.lock == .open && m.shell.coreLink == .offline)
    }

    @Test func aCoreThatForgotTheUnlockAsksOnceAgain() async throws {
        let s = FakeService()
        s.unlockSupported = true
        let m = try app(s)
        m.beatEvery = .milliseconds(20)
        await m.start()
        s.beatError = CoreError.unlockRequired
        try await Task.sleep(for: .milliseconds(150))
        #expect(s.unlocks == 2 && m.shell.lock == .open, "a Core restart costs one Touch ID, not a lockout")
    }

    @Test func anUnlockRequiredAnswerSignsInAgainEvenWithTheCardDown() async throws {
        let s = FakeService()
        s.unlockSupported = true
        let m = try app(s)
        await m.start()
        var refused = false
        try await m.elevated("open", done: "opened") {
            if !refused {
                refused = true
                throw CoreError.unlockRequired
            }
        }
        #expect(s.unlocks == 2 && s.stepUps == 0 && m.shell.lock == .open, "the unlock, not a danger step-up")
    }

    @Test func aDangerActionAsksFreshEvenWhenTheAppIsUnlocked() async throws {
        let s = FakeService()
        s.unlockSupported = true
        let m = try app(s)
        await m.start()
        var refused = false
        try await m.elevated("revoke", done: "revoked") {
            if !refused {
                refused = true
                throw CoreError.stepUpRequired
            }
        }
        #expect(s.stepUps == 1 && s.unlocks == 1)
    }

    @Test func stepUpFailuresAreToldApart() {
        #expect(StepUpPhase.from(CoreError.stepUpCancelled) == .cancelled)
        #expect(
            StepUpPhase.from(CoreError.stepUpUnavailable("This device has no step-up key, so it cannot elevate."))
                == .noKey)
        if case .failed = StepUpPhase.from(CoreError.keyStore("The Secure Enclave could not sign the step-up.")) {
        } else {
            Issue.record("failed")
        }
        if case .refused = StepUpPhase.from(CoreError.authFailed) {} else { Issue.record("refused") }
    }

    @Test func theOnlyAdminWarningAndFilters() async throws {
        let s = FakeService()
        var admin = FakeService.device("d_me", "Mac", scopes: ["read", "admin"])
        admin.stepup = true
        var runner = FakeService.device("d_r", "linux-01", scopes: ["runner"])
        runner.kind = "runner"
        var odd = FakeService.device("d_x", "Odd", scopes: ["read"])
        odd.kind = "satellite"
        s.deviceList = [admin, runner, odd]
        let m = try app(s)
        await m.start()
        #expect(m.devices.onlyAdmin?.id == "d_me")
        m.devices.filter = .runners
        #expect(m.devices.shown.map(\.id) == ["d_r"])
        m.devices.filter = .devices
        #expect(m.devices.shown.map(\.id) == ["d_me"], "an unknown kind is not a device")
        m.devices.filter = .all
        // Runners have their own page and chip: All is people's devices, and an unknown kind still shows here.
        #expect(m.devices.shown.count == 2 && m.devices.shown.contains { $0.kind == "satellite" })
        #expect(!m.devices.shown.contains { $0.kind == "runner" })
        var second = FakeService.device("d_2", "iPhone", scopes: ["read", "admin"])
        second.stepup = true
        s.deviceList.append(second)
        await m.devices.reload()
        #expect(m.devices.onlyAdmin == nil)
    }

    @Test func renameGoesThroughElevationAndUpdatesTheList() async throws {
        let s = FakeService()
        s.deviceList = [FakeService.device("d_me", "Mac"), FakeService.device("d_2", "iPad")]
        let m = try app(s)
        await m.start()
        s.elevated = Date().addingTimeInterval(300)
        m.shell.elevatedUntil = s.elevated
        let ok = await m.devices.rename(s.deviceList[1], to: " Tablet ")
        #expect(ok && s.renamed == ["Tablet"] && m.devices.items.contains { $0.name == "Tablet" })
        #expect(m.shell.toast != nil)
        #expect(await m.devices.rename(s.deviceList[1], to: "  ") == false && m.devices.dialogError != nil)
    }

    @Test func revokingThisMacReturnsToFirstRun() async throws {
        let s = FakeService()
        s.deviceList = [FakeService.device("d_me", "Mac")]
        let m = try app(s)
        await m.start()
        m.shell.elevatedUntil = Date().addingTimeInterval(300)
        #expect(await m.devices.revoke(s.deviceList[0]))
        #expect(s.revoked == ["d_me"] && m.phase == .firstRun && m.service == nil)
    }

    @Test func scopesNeedAtLeastOne() async throws {
        let s = FakeService()
        s.deviceList = [FakeService.device("d_2", "iPad", scopes: ["read", "approve"])]
        let m = try app(s)
        await m.start()
        #expect(await m.devices.setScopes(s.deviceList[0], []) == false)
    }

    @Test func lockoutWordsAndClear() async throws {
        #expect(LockoutsModel.describe("ip:203.0.113.77") == "address 203.0.113.77")
        #expect(LockoutsModel.describe("ipdev:198.51.100.4:d_9") == "address 198.51.100.4 with device d_9")
        #expect(LockoutsModel.describe("stepup:d_9") == "Touch ID for device d_9")
        let s = FakeService()
        let m = try app(s)
        await m.start()
        m.shell.elevatedUntil = Date().addingTimeInterval(300)
        await m.lockouts.clear(LockoutInfo(key: "ip:1.2.3.4", lockedUntil: Date().addingTimeInterval(60), strikes: 1))
        #expect(s.cleared == ["ip:1.2.3.4"])
    }

    @Test func addDeviceFlowReachesTheCodeAndApproval() async throws {
        let s = FakeService()
        let m = try app(s)
        await m.start()
        m.shell.elevatedUntil = Date().addingTimeInterval(300)
        let add = AddDeviceModel(host: m)
        await add.prepare()
        #expect(add.mine == ["read", "approve", "admin"] && !add.canCreate)
        add.name = "iPhone"
        add.scopes = ["read", "admin"]
        #expect(add.canCreate)
        await add.create()
        guard case .code(let p) = add.stage else {
            Issue.record("no code")
            return
        }
        #expect(p.code == "ABCDEFGHJK")
        await add.refresh()  // the fake says: claimed
        guard case .claimed(let info) = add.stage else {
            Issue.record("not claimed")
            return
        }
        #expect(info.sas == "AAAA-BBBB-CCCC-DDDD")
        // Approving needs the check code typed from the new device's screen, every group of it.
        await add.approve()
        if case .claimed = add.stage {} else { Issue.record("approved without the typed check code") }
        add.typed = "aaaa bbbb"
        #expect(add.typed == "AAAA-BBBB" && add.groupsMatching == 2 && !add.checkMatches && !add.checkMismatch)
        add.typed = "aaaa-bbbx-"
        #expect(add.groupsMatching == 1 && add.checkMismatch)
        add.typed = "AAAA-BBBB-CCCC-DDDD-EEEE"
        #expect(add.typed == "AAAA-BBBB-CCCC-DDDD" && add.checkMatches)
        await add.approve()
        if case .approved = add.stage {} else { Issue.record("not approved") }
    }

    @Test func lockMeterMeasuresAgainstTheNextLengthUp() {
        #expect(LockMeter.total(40) == 60 && LockMeter.total(61) == 120 && LockMeter.total(3000) == 3600)
        #expect(LockMeter.total(5000) == 5000 && LockMeter.total(0) == 60)
        #expect(Countdown.text(272) == "4:32" && Countdown.text(8) == "0:08")
    }

    @Test func aRefusedScopeIsExplainedAndTakenBackNotShownAsABareError() async throws {
        let s = FakeService()
        let m = try app(s)
        await m.start()
        m.shell.elevatedUntil = Date().addingTimeInterval(300)
        let add = AddDeviceModel(host: m)
        await add.prepare()
        add.name = "iPhone"
        add.scopes = ["read", "admin"]
        s.refuseCreate = true
        await add.create()
        #expect(add.stage == .form)
        #expect(add.error?.contains("only hand on the scopes it holds") == true)
        #expect(add.error?.contains("read, approve, admin") == true)
    }

    @Test func quickAddDeviceMakesTheCodeWithTheSheetsDefaults() async throws {
        let s = FakeService()
        let m = try app(s)
        await m.start()
        m.shell.elevatedUntil = Date().addingTimeInterval(300)
        let add = AddDeviceModel(host: m, quickMode: true)
        await add.quick()
        #expect(add.name == AddDeviceModel.quickName && add.kind == "device")
        #expect(add.effectiveScopes == ["read", "approve"])
        guard case .code(let p) = add.stage else {
            Issue.record("no code")
            return
        }
        #expect(p.code == "ABCDEFGHJK" && add.error == nil)
    }

    @Test func quickAddDeviceFallsBackToTheFormWithTheReason() async throws {
        let s = FakeService()
        let m = try app(s)
        await m.start()
        m.shell.elevatedUntil = Date().addingTimeInterval(300)
        s.refuseCreate = true
        let add = AddDeviceModel(host: m, quickMode: true)
        await add.quick()
        #expect(add.stage == .form)
        #expect(add.error?.contains("only hand on the scopes it holds") == true)
    }

    @Test func addDeviceLauncherHasAQuickAndAnAdvancedEntry() async throws {
        let m = try app(FakeService())
        await m.start()
        #expect(m.shell.launcher.entry("add-device")?.isAction == true)
        #expect(m.shell.launcher.entry("add-device-advanced")?.title == "Add machine (advanced)…")
    }

    @Test func aRunnerGetsExactlyRunner() {
        let add = AddDeviceModel(
            host: AppModel(keyStore: makeMemoryKeyStore(), driver: FakeDriver()) { _ in FakeService() })
        add.kind = "runner"
        #expect(add.effectiveScopes == ["runner"])
    }

    @Test func anAuditRowKeepsItsIdsUnderDetails() {
        let claimed: [String: (any Sendable)?] = [
            "action": "pairing.claimed", "entity_kind": "pairing", "details": ["pairing": "p_1", "device": "d_1"],
        ]
        let p = LiveCoreService.flatten(claimed)
        #expect(p["pairing"] as? String == "p_1")
        #expect(p["device"] as? String == "d_1")
        let revoked: [String: (any Sendable)?] = [
            "action": "device.revoked", "entity_kind": "device", "entity_ref": "d_2", "details": [String: String](),
        ]
        #expect(LiveCoreService.flatten(revoked)["device"] as? String == "d_2")
    }

    @Test func anAuditRowRoutesByItsAction() async throws {
        #expect(LiveCoreService.eventKind("audit", ["action": "pairing.claimed"]) == "pairing.claimed")
        #expect(LiveCoreService.eventKind("audit", [:]) == "audit")
        #expect(LiveCoreService.eventKind("audit", ["action": 3]) == "audit")
        #expect(LiveCoreService.eventKind("terminal.opened", ["action": "x"]) == "terminal.opened")

        let s = FakeService()
        s.deviceList = [FakeService.device("d_me", "Mac")]
        let m = try app(s)
        await m.start()
        await m.handle(
            .event(
                kind: LiveCoreService.eventKind("audit", ["action": "pairing.claimed"]), pairingID: "p_1", deviceID: nil
            ))
        #expect(m.shell.bell.items.contains { $0.id == "pairing-p_1" })
        s.deviceList.append(FakeService.device("d_2", "iPhone"))
        await m.handle(
            .event(
                kind: LiveCoreService.eventKind("audit", ["action": "device.revoked"]), pairingID: nil, deviceID: "d_2")
        )
        #expect(m.devices.active.map(\.id).contains("d_2"))
    }

    private func claimed(_ id: String) -> PairingInfo {
        PairingInfo(
            id: id, status: "claimed", name: "iPad", kind: "device", platform: "ipados", keyStorage: "secure_enclave",
            scopes: ["read"], sas: "AAAA", expiresAt: nil, deviceID: "d_x")
    }

    @Test func aPairingClaimedBeforeConnectingReachesTheBellOnce() async throws {
        let s = FakeService()
        s.pending = [claimed("p_old")]
        let m = try app(s)
        await m.start()
        #expect(m.shell.bell.items.filter { $0.id == "pairing-p_old" }.count == 1)
        #expect(m.shell.bell.items.first?.title == "iPad wants to join")
        // The same claim arriving live, and a gap resync, add nothing new.
        await m.handle(.event(kind: "pairing.claimed", pairingID: "p_old", deviceID: nil))
        await m.handle(.gap)
        #expect(m.shell.bell.items.filter { $0.id == "pairing-p_old" }.count == 1)
    }

    @Test func aDeviceThatMayNotListPairingsStillConnects() async throws {
        let s = FakeService()
        s.scopes = ["read"]
        s.pending = [claimed("p_old")]
        let m = try app(s)
        await m.start()
        #expect(m.phase == .desktop && m.shell.bell.items.isEmpty)
    }

    @Test func aCutOffDeviceHasNoLastSeenLine() {
        for (status, cut) in [
            ("active", false), ("revoked", true), ("rejected", true), ("locked", true), ("expired", true),
        ] {
            var d = FakeService.device("d_1", "x")
            d.status = status
            #expect(d.cutOff == cut)
        }
    }
}

struct DeviceRoleTests {
    @Test func scopesReadAsAdminMemberOrViewer() {
        #expect(DeviceRole(scopes: ["read", "admin"]).title == "Admin")
        #expect(DeviceRole(scopes: ["read", "approve", "agent"]).title == "Member")
        #expect(DeviceRole(scopes: ["read", "approve", "agent"]).line == "Can approve AI actions, use your accounts")
        #expect(DeviceRole(scopes: ["read"]).title == "Viewer")
    }

    @Test func makingAnAdminKeepsWhatItHadAndAddsAdminOnce() {
        #expect(DeviceRole.withAdmin(["read", "approve"]) == ["read", "approve", "admin"])
        #expect(DeviceRole.withAdmin(["read", "admin"]) == ["read", "admin"])
    }
}
