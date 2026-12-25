func flutterSchema2BackupFixture(uid: String) -> [String: Any] {
    let timestamp: [String: Any] = ["__ts": 1798070400000]
    func row(_ id: String, _ data: [String: Any]) -> [String: Any] { ["id": id, "data": data] }
    var collections: [String: [[String: Any]]] = [:]
    for name in ["accounts", "transactions", "categories", "budgets", "shortcuts", "asset_profiles",
                 "investment_pnl_logs", "recurring", "recurring_plans", "recurring_executions", "system_notifications"] {
        collections[name] = []
    }
    collections["accounts"] = [
        row("cash", ["name": "Cash", "type": "cash", "tag": "DAILY_USE", "is_liquid": true, "balance": 19.50]),
        row("saving", ["name": "Savings", "type": "bank", "tag": "SAVINGS", "is_liquid": true, "balance": 37.50])
    ]
    collections["categories"] = [
        row("food", ["name": "Food", "type": "expense"]),
        row("salary", ["name": "Salary", "type": "income"])
    ]
    collections["transactions"] = [
        row("expense-1", ["type": "expense", "amount": 5.50, "account_id": "cash",
                          "category_id": "food", "datetime": timestamp, "splits": ["cash": 3.00, "saving": 2.50]]),
        row("transfer-1", ["type": "transfer", "amount": 5.00, "account_id": "cash", "to_account_id": "saving", "datetime": timestamp]),
        row("income-1", ["type": "income", "amount": 5.00, "account_id": "saving", "category_id": "salary", "datetime": timestamp]),
        row("adjustment-1", ["type": "adjustment", "amount": -2.50, "account_id": "cash",
                             "splits": ["cash": -2.50], "datetime": timestamp])
    ]
    collections["budgets"] = [row("2026-12", ["month": "2026-12", "amount": 200])]
    collections["shortcuts"] = [row("coffee", ["type": "expense", "label": "Coffee", "amount": 3.50, "category_id": "food", "use_default_account": false])]
    return ["schema_version": 2, "exported_at": "2026-12-24T12:00:00Z",
        "uid": uid, "user": ["settings": ["app_mode": "lazy", "lazy_allow_savings_fallback": true,
            "allocation_goal": ["enabled": false, "tolerance": 1.25,
                "targets": ["daily_use": 20, "savings": 40, "investment": 40]]]],
        "collections": collections]
}
