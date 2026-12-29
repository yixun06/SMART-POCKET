import UIKit

// Render-only compatibility for original Flutter category keys.
enum PocketCategoryIconCatalog {
    static let brands = ["shopee", "lazada", "pinduoduo", "temu", "taobao", "aliexpress"]
    static let choices: [(key: String, title: String, symbol: String)] = [
        ("tag", "General", "tag.fill"), ("category", "Category", "square.grid.2x2.fill"),
        ("star", "Star", "star.fill"), ("favorite", "Favorite", "heart.fill"),
        ("bookmark", "Bookmark", "bookmark.fill"), ("food", "Food", "fork.knife"),
        ("coffee", "Coffee", "cup.and.saucer.fill"), ("fastfood", "Fast food", "takeoutbag.and.cup.and.straw.fill"),
        ("cake", "Cake", "birthday.cake.fill"), ("drink", "Drinks", "wineglass.fill"),
        ("transport", "Transport", "car.fill"), ("car", "Car", "car.fill"),
        ("directions_car", "Car", "car.fill"), ("bus", "Bus", "bus.fill"),
        ("train", "Train", "tram.fill"), ("taxi", "Taxi", "car.side.fill"), ("flight", "Flight", "airplane"),
        ("shopping", "Shopping", "bag.fill"), ("shopping_bag", "Shopping bag", "bag.fill"),
        ("cart", "Groceries", "cart.fill"), ("receipt_long", "Receipt", "doc.text.fill"),
        ("bill", "Bills", "doc.text.fill"), ("home", "Home", "house.fill"),
        ("health", "Health", "cross.case.fill"), ("education", "Education", "graduationcap.fill"),
        ("gift", "Gift", "gift.fill"), ("game", "Games", "gamecontroller.fill"), ("phone", "Phone", "iphone"),
        ("salary", "Salary", "banknote.fill"), ("payments", "Payments", "banknote.fill"),
        ("wallet", "Wallet", "wallet.bifold.fill"), ("business", "Business", "briefcase.fill"),
        ("trending_up", "Growth", "chart.line.uptrend.xyaxis"), ("investment", "Investment", "chart.line.uptrend.xyaxis"),
        ("work", "Work", "briefcase.fill"), ("electric", "Electricity", "bolt.fill"),
        ("water", "Water", "drop.fill"), ("wifi", "Internet", "wifi"), ("insurance", "Insurance", "shield.fill")
    ]
    static func normalized(_ key: String) -> String {
        key.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }
    static func title(_ key: String) -> String {
        let value = normalized(key)
        if let known = choices.first(where: { $0.key == value || $0.symbol == value }) { return known.title }
        if brands.contains(value) { return value == "aliexpress" ? "AliExpress" : value.capitalized }
        return "Other icon"
    }
    static func symbol(_ key: String) -> String {
        let value = normalized(key)
        let resolved = choices.first(where: { $0.key == value })?.symbol ?? value
        return UIImage(systemName: resolved) != nil ? resolved : "tag.fill"
    }
}
