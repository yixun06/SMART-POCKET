import Foundation
/// Shared cloud account selector only. Retain the original rows for historical
/// transaction account names. Server-side gateway remains authoritative.
struct SharedChoiceAccount: Equatable {
    let docID: String
    let storedID: String?
    let label: String
    let tag: String
    let type: String
    let kind: String
    let balanceMinor: Int64
    let archived: Bool
    let virtual: Bool
    var ordinarySource: Bool { type.lowercased() != "investment" && kind.lowercased() != "investment" }
}
struct SharedAccountChoiceProjection: Equatable {
    let active: [SharedChoiceAccount]
    let requiresReview: Bool
    let history: [SharedChoiceAccount]
    var ordinarySources: [SharedChoiceAccount] { active.filter(\.ordinarySource) }
}
enum SharedAccountChoicePolicy {
    private static let known = ["virtual_daily_use_wallet":"daily_use","virtual_savings_pool":"savings",
        "virtual_investment_pool":"investment","lazy_daily_use_primary":"daily_use",
        "lazy_savings_primary":"savings","lazy_investment_primary":"investment"]
    static func choices(_ rows: [SharedChoiceAccount]) -> SharedAccountChoiceProjection {
        var real:[SharedChoiceAccount]=[],legacy:[SharedChoiceAccount]=[],seen=Set<String>()
        func review() -> SharedAccountChoiceProjection { .init(active:[],requiresReview:true,history:rows) }
        for row in rows {
            guard !row.docID.isEmpty,seen.insert(row.docID).inserted,
                  row.storedID == nil || row.storedID == row.docID,row.balanceMinor>=0,
                  !row.archived || row.balanceMinor == 0 else { return review() }
            if let tag=known[row.docID]{
                guard row.tag.trimmingCharacters(in:.whitespacesAndNewlines).lowercased()==tag else{return review()}
                legacy.append(row)
            }else{
                guard !row.virtual,!row.docID.hasPrefix("virtual_"),!row.docID.hasPrefix("lazy_") else{return review()}
                real.append(row)
            }
        }
        guard real.isEmpty || !legacy.contains(where:{$0.balanceMinor != 0}) else{return review()}
        return .init(active:(real.isEmpty ? legacy : real).filter{!$0.archived},requiresReview:false,history:rows)
    }
}