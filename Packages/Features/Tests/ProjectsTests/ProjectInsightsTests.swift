import Foundation
import Testing

@testable import Projects

struct InsightsWireTests {
    @Test func codeFactsAreRead() throws {
        let c = try InsightsWire.code(
            Data(
                #"[{"repo":"web","files":214,"branch":"main","ahead":2,"behind":0,"last_commit":{"sha":"abc","author":"Mia","message":"Fix the timer","at":"2026-11-19T10:00:00Z"}},{"repo":"api","files":3,"branch":"dev","ahead":0,"behind":1,"last_commit":null}]"#
                    .utf8))
        #expect(c[0].files == 214 && c[0].ahead == 2 && c[0].last?.author == "Mia" && c[0].last?.at != nil)
        #expect(c[1].last == nil && c[1].behind == 1)
        #expect(throws: RunFailure.self) { try InsightsWire.code(Data("{}".utf8)) }
    }

    @Test func usageAndTrend() throws {
        let u = try InsightsWire.usage(
            Data(
                #"{"week_cost":4200000,"prev_week_cost":3750000,"sessions_week":5,"by_day":[1000000,2000000,3000000,0,0,1000000,2000000],"sessions":[{"id":"a","title":"Fix","state":"running","cost":400000,"spark":[1000000,2000000]},{"id":"b","title":"Done","state":"ended","cost":1100000,"spark":[]}]}"#
                    .utf8))
        #expect(u.sessionsWeek == 5 && u.byDay.count == 7 && u.running == 1)
        // The Core sends USD micros: $4.20 is 4200000, never "$4200000.00".
        #expect(u.weekCost == 4.2 && u.byDay[2] == 3 && u.sessions[0].cost == 0.4 && u.sessions[0].spark == [1, 2])
        #expect(CostWords.money(u.weekCost) == "$4.20")
        #expect(u.trend == "Up 12% on last week")
        #expect(UsageInfo().trend == "No usage yet")
        #expect(UsageInfo(weekCost: 1).trend == "First week with usage")
        #expect(CostWords.money(0.004) == "<$0.01" && CostWords.money(4.2) == "$4.20")
    }

    @Test func changesDocsRecordsAndTuning() throws {
        let c = try InsightsWire.changes(
            Data(
                #"{"by_author":[{"who":"Mia","count":14}],"recent":[{"who":"AI","kind":"session","summary":"Edited login","at":"2026-11-19T10:00:00Z"}]}"#
                    .utf8))
        #expect(c.byAuthor.first?.count == 14 && c.recent[0].kind == "session")
        let d = try InsightsWire.docs(
            Data(
                #"[{"note":"n1","session":"as_1","path":"plan.md","title":"Plan","session_title":"Fix login","project":"7","updated_at":"2026-11-19T10:00:00Z"}]"#
                    .utf8))
        #expect(d[0].project == "7" && d[0].sessionTitle == "Fix login")
        let r = try InsightsWire.records(
            Data(
                #"{"records":[{"id":"r1","room":"room_a","room_name":"Atlas notes","type":"fact","body":"Uses SwiftUI"}],"total":1,"locked_rooms":0}"#
                    .utf8))
        #expect(ProjectKnowledge.records(r, room: "room_a").count == 1)
        #expect(ProjectKnowledge.records(r, room: nil).isEmpty && ProjectKnowledge.records(r, room: "room_x").isEmpty)
        #expect(
            try InsightsWire.tuning(
                Data(
                    #"{"id":1,"fetch_interval_minutes":60,"default_environment":"Staging","room":{"room_id":"room_a","name":"Atlas"}}"#
                        .utf8)) == ProjectTuning(fetchInterval: 60, defaultEnvironment: "Staging", roomID: "room_a", roomName: "Atlas"))
        // An older answer without the fields keeps the Core's real default.
        #expect(
            try InsightsWire.tuning(Data(#"{"id":1}"#.utf8))
                == ProjectTuning(fetchInterval: 15, defaultEnvironment: nil))
    }

    @Test func fetchIntervalWords() {
        #expect(FetchInterval.line(0) == "only when i ask" || FetchInterval.line(0).contains("ask"))
        #expect(FetchInterval.line(60) == "every hour")
        #expect(FetchInterval.line(15) == "every 15 minutes")
    }
}

final class FakeInsights: ProjectInsightsService, @unchecked Sendable {
    private let lock = NSLock()
    private(set) var saved: [String] = []
    var refuse = false
    func code(project: Int64) async throws -> [CodeInfo] { [] }
    func usage(project: Int64) async throws -> UsageInfo { UsageInfo(weekCost: 2) }
    func changes(project: Int64) async throws -> ChangesInfo { ChangesInfo() }
    func area(_ area: String, room: String?) async throws -> [KnownRecord] {
        [
            KnownRecord(id: "1", room: "room_a", roomName: "Demo", kind: "fact", body: "a"),
            KnownRecord(id: "2", room: "room_b", roomName: "Else", kind: "fact", body: "b"),
        ]
    }
    func sessionDocs() async throws -> [SessionDocItem] {
        [
            SessionDocItem(
                note: "n", session: "s", path: "p.md", title: "P", sessionTitle: nil, project: "1", updatedAt: nil),
            SessionDocItem(
                note: "m", session: "s", path: "q.md", title: "Q", sessionTitle: nil, project: "2", updatedAt: nil),
        ]
    }
    func tuning(project: Int64) async throws -> ProjectTuning {
        ProjectTuning(fetchInterval: 10, defaultEnvironment: nil, roomID: "room_a")
    }
    func unarchive(project: Int64) async throws { lock.withLock { saved.append("unarchive \(project)") } }
    func setTuning(project: Int64, fetchInterval: Int?, defaultEnvironment: String?) async throws {
        try lock.withLock {
            if refuse { throw RunFailure(sentence: "no", code: "x") }
            saved.append("\(fetchInterval ?? -1) \(defaultEnvironment ?? "-")")
        }
    }
}

@MainActor
struct ProjectInsightsModelTests {
    private func make() -> (ProjectInsightsModel, FakeInsights) {
        let m = ProjectsModel(host: FakeHost(), defaults: UserDefaults(suiteName: "ins-\(UUID())")!)
        let f = FakeInsights()
        m.insightsService = f
        let p = ProjectItem(
            id: 1, slug: "demo", name: "Demo", description: "", expose: false, repos: [], updatedAt: Date())
        return (ProjectInsightsModel(model: m, project: p), f)
    }

    @Test func knowledgeAndDocsAreThisProjectsOnly() async {
        let (i, _) = make()
        await i.loadKnowledge()
        await i.loadDocs()
        #expect(i.knowledge?.map(\.id) == ["1"] && i.docs?.map(\.note) == ["n"])
    }

    @Test func aTuningChangeShowsAtOnceAndRollsBackOnRefusal() async {
        let (i, f) = make()
        await i.loadTuning()
        #expect(i.tuning.fetchInterval == 10 && i.tuningLoaded)
        await i.set(fetchInterval: 60)
        #expect(i.tuning.fetchInterval == 60 && f.saved == ["60 -"])
        f.refuse = true
        await i.set(fetchInterval: 0)
        #expect(i.tuning.fetchInterval == 60)
    }

    @Test func undoingADeleteAsksTheCoreToUnarchive() async {
        let (i, f) = make()
        let p = ProjectItem(
            id: 1, slug: "demo", name: "Demo", description: "", expose: false, repos: [], updatedAt: Date())
        await i.model.restore(p, f)
        #expect(f.saved == ["unarchive 1"])
    }

    @Test func nothingLoadsOnAnOlderCore() async {
        let (i, _) = make()
        i.model.insightsService = nil
        await i.loadUsage()
        #expect(!i.supported && i.usage == nil)
    }
}

struct BrainRoomStateTests {
    private let rooms = Data(
        #"[{"id":"r1","name":"Ainkrad","kind":"project","state":"active","review_days":30,"sources":412,"open":false},{"id":"r2","name":"Other","kind":"project","state":"active","review_days":30,"sources":3,"open":true}]"#
            .utf8)

    @Test func roomListGivesLeaseAndSize() {
        #expect(InsightsWire.roomState(rooms, room: "r1") == RoomState(open: false, sources: 412))
        #expect(InsightsWire.roomState(rooms, room: "r2") == RoomState(open: true, sources: 3))
        #expect(InsightsWire.roomState(rooms, room: "gone") == nil)
        #expect(InsightsWire.roomState(Data("{}".utf8), room: "r1") == nil)
    }

    @Test func recordsKeepOnlyTheLinkedRoom() throws {
        let page = Data(
            #"{"records":[{"id":"a","room":"r1","room_name":"Ainkrad","type":"fact","body":"One"},{"id":"b","room":"r2","room_name":"Other","type":"fact","body":"Two"}],"total":2,"locked_rooms":1}"#
                .utf8)
        let all = try InsightsWire.records(page)
        #expect(ProjectKnowledge.records(all, room: "r1").map(\.id) == ["a"])
        #expect(ProjectKnowledge.records(all, room: nil).isEmpty)
    }

    @Test func lockedRoomIsNotShownAsEmpty() {
        let c = BrainContent(room: nil, rules: [], knowledge: [], state: RoomState(open: false, sources: 412))
        #expect(c.locked && c.sourceCount == 412 && c.count(.knowledge) == 0)
        let open = BrainContent(room: nil, rules: [], knowledge: [], state: RoomState(open: true, sources: 5))
        #expect(!open.locked && open.sourceCount == 5)
        #expect(!BrainContent(room: nil, rules: nil, knowledge: nil).locked)
    }
}
