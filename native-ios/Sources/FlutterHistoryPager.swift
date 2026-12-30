import Foundation

/// The Firestore SDK adapter supplies a document-ID ordered server query with
/// limit(pageSize+1), and a new generation-qualified request token on navigation.
/// Page rows are verified individually, NOT an atomic full-ledger snapshot.
struct FlutterHistoryPager {
    static let pageSize=100
    enum Availability:Equatable {case waiting,verifiedPage,stalePage,unavailable}
    struct Request:Equatable {
        let generation:UUID
        let token:UUID
        let owner:String
        let after:String?
        let ordinal:Int
    }
    private(set) var request:Request?
    private(set) var availability:Availability = .waiting
    private(set) var rows:[FlutterReadRow]=[]
    private(set) var hasNext=false
    private var trail:[String?]=[]
    private var nextCursor:String?
    var hasPrevious:Bool {trail.count>1}
    var actionsPermitted:Bool {availability == .verifiedPage}
    var ordinal:Int {request?.ordinal ?? 1}
    private static func before(_ a:String,_ b:String)->Bool{a.utf8.lexicographicallyPrecedes(b.utf8)}
    private static func validID(_ id:String)->Bool {!id.isEmpty && id.utf8.count<=512 && !id.contains("/") && id != "." && id != ".."}
    mutating func clear(){request=nil;availability = .waiting;rows=[];trail=[];hasNext=false;nextCursor=nil}
    @discardableResult mutating func start(owner:String)->Request? {
        clear();guard Self.validID(owner) else{return nil}
        trail=[nil]
        request = .init(generation:UUID(),token:UUID(),owner:owner,after:nil,ordinal:1)
        return request
    }
    @discardableResult mutating func navigate(next:Bool)->Request? {
        guard let active=request else{return nil}
        if next {
            guard availability == .verifiedPage,hasNext,let cursor=nextCursor,
                  trail.count<10_000 else{return nil}
            trail.append(cursor)
        }else {
            guard hasPrevious else{return nil}
            trail.removeLast()
        }
        let cursor=trail.last ?? nil
        request = .init(generation:active.generation,token:UUID(),owner:active.owner,after:cursor,ordinal:trail.count)
        availability = .waiting;rows=[];hasNext=false;nextCursor=nil
        return request
    }
    #if SMART_POCKET_DO_AUTHORITY_CANDIDATE
    // DO page has an explicit server cursor rather than an extra 101st row.
    mutating func acceptDO(_ expected:Request,currentOwner:String?,page:DOReadPage?) {
        guard request==expected else{return}
        guard currentOwner==expected.owner else{clear();return}
        guard let page,page.rows.count<=Self.pageSize else{rows=[];availability = .unavailable;hasNext=false;nextCursor=nil;return}
        var prior=expected.after
        for row in page.rows {
            guard row.key.uid==expected.owner,row.key.collection == .transactions,Self.validID(row.key.documentID),
                  prior==nil || Self.before(prior!,row.key.documentID) else{rows=[];availability = .unavailable;hasNext=false;nextCursor=nil;return}
            prior=row.key.documentID
        }
        guard page.nextAfter==nil || (page.rows.count==Self.pageSize && page.nextAfter==page.rows.last?.key.documentID) else{rows=[];availability = .unavailable;hasNext=false;nextCursor=nil;return}
        rows=page.rows;availability = .verifiedPage;nextCursor=page.nextAfter;hasNext=nextCursor != nil
    }
    #endif
    mutating func accept(_ expected:Request, currentOwner:String?, cache:Bool,pending:Bool, observed:[FlutterReadRow]?) {
        guard request==expected else{return} // ignore late page/generation callbacks
        guard currentOwner==expected.owner else{clear();return}
        if cache || pending {
            availability=rows.isEmpty ? .waiting:.stalePage;hasNext=false;nextCursor=nil;return
        }
        guard let observed,observed.count<=Self.pageSize+1 else {
            availability=rows.isEmpty ? .unavailable:.stalePage;hasNext=false;nextCursor=nil;return
        }
        var prior=expected.after
        for row in observed {
            guard row.key.uid==expected.owner,row.key.collection == .transactions,
                  Self.validID(row.key.documentID),
                  prior==nil || Self.before(prior!,row.key.documentID) else {
                rows=[];availability = .unavailable;hasNext=false;nextCursor=nil;return
            }
            prior=row.key.documentID
        }
        rows=Array(observed.prefix(Self.pageSize));availability = .verifiedPage
        nextCursor=observed.count>Self.pageSize ? rows.last?.key.documentID:nil
        hasNext=nextCursor != nil
    }
}
