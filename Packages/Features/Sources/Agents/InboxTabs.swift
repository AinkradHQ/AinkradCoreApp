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

    /// The number beside each tab: waiting requests for the first three, lapsed ones for Problems.
    static func count(
        _ tab: InboxTab, pending: [ApprovalRequest], decided: [ApprovalRequest],
        status: (ApprovalRequest) -> ApprovalRequest.Status
    ) -> Int {
        tab == .problems ? tab.decided(decided, status: status).count : tab.pending(pending).count
    }
}
