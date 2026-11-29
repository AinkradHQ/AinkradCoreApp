import Foundation

/// The Inbox's tabs: All, what needs an answer, plans to review, and what went wrong (a request nobody answered in time).
enum InboxTab: String, CaseIterable, Sendable {
    case all, answers, reviews, problems

    var title: String {
        switch self {
        case .all: "All"
        case .answers: "Needs an Answer"
        case .reviews: "Reviews"
        case .problems: "Problems"
        }
    }

    /// A plan the agent asks you to approve is a review; any other waiting request needs an answer.
    static func isReview(_ r: ApprovalRequest) -> Bool { r.tool.lowercased() == "exitplanmode" }

    /// The waiting requests this tab shows.
    func pending(_ list: [ApprovalRequest]) -> [ApprovalRequest] {
        switch self {
        case .all: list
        case .answers: list.filter { !Self.isReview($0) }
        case .reviews: list.filter(Self.isReview)
        case .problems: []
        }
    }

    /// The answered or lapsed requests this tab shows: Problems is the lapsed ones, All has every one.
    func decided(_ list: [ApprovalRequest], status: (ApprovalRequest) -> ApprovalRequest.Status) -> [ApprovalRequest] {
        switch self {
        case .all: list
        case .problems: list.filter { status($0) == .expired }
        case .answers, .reviews: []
        }
    }

    /// The number beside each tab: waiting requests for Needs an Answer and Reviews, lapsed ones for Problems, and
    /// everything that needs you for All.
    static func count(
        _ tab: InboxTab, pending: [ApprovalRequest], decided: [ApprovalRequest],
        status: (ApprovalRequest) -> ApprovalRequest.Status
    ) -> Int {
        switch tab {
        case .all: pending.count + InboxTab.problems.decided(decided, status: status).count
        case .problems: tab.decided(decided, status: status).count
        case .answers, .reviews: tab.pending(pending).count
        }
    }

    /// The page's sections for this tab, in order, without the empty ones: waiting questions, plans to review, requests
    /// nobody answered in time, and (on All only) what was answered since this Mac opened.
    func sections(
        pending: [ApprovalRequest], decided: [ApprovalRequest], status: (ApprovalRequest) -> ApprovalRequest.Status
    ) -> [InboxSection] {
        let waiting = self.pending(pending)
        let lapsed = InboxTab.problems.decided(decided, status: status)
        let answered = decided.filter { status($0) != .expired }
        let all: [InboxSection] = [
            InboxSection(kind: .answers, requests: waiting.filter { !Self.isReview($0) }),
            InboxSection(kind: .reviews, requests: waiting.filter(Self.isReview)),
            InboxSection(kind: .problems, requests: self == .all || self == .problems ? lapsed : []),
            InboxSection(kind: .answered, requests: self == .all ? answered : []),
        ]
        return all.filter { !$0.requests.isEmpty }
    }
}

/// One block of the Inbox page.
struct InboxSection: Equatable, Identifiable {
    enum Kind: String { case answers, reviews, problems, answered }
    let kind: Kind
    let requests: [ApprovalRequest]
    var id: String { kind.rawValue }

    var title: String {
        switch kind {
        case .answers: "Needs an answer"
        case .reviews: "Reviews"
        case .problems: "Problems"
        case .answered: "Answered since this Mac opened"
        }
    }
}
