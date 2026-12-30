import XCTest
import UIKit

final class PocketCategoryIconCatalogTests: XCTestCase {
    func testFlutterAliasesAndFallbackUseRenderableIcons() {
        XCTAssertEqual(PocketCategoryIconCatalog.symbol(" FoOd "), "fork.knife")
        XCTAssertEqual(PocketCategoryIconCatalog.symbol("shopping_bag"), "bag.fill")
        XCTAssertEqual(PocketCategoryIconCatalog.symbol("directions_car"), "car.fill")
        XCTAssertEqual(PocketCategoryIconCatalog.symbol("receipt_long"), "doc.text.fill")
        XCTAssertEqual(PocketCategoryIconCatalog.symbol("not-a-valid-symbol"), "tag.fill")
        XCTAssertEqual(PocketCategoryIconCatalog.symbol(""), "tag.fill")
        for icon in PocketCategoryIconCatalog.choices {
            XCTAssertNotNil(UIImage(systemName: PocketCategoryIconCatalog.symbol(icon.key)), icon.key)
            XCTAssertFalse(PocketCategoryIconCatalog.title(icon.key).isEmpty)
        }
        XCTAssertEqual(PocketCategoryIconCatalog.brands.count, 6)
        XCTAssertEqual(PocketCategoryIconCatalog.title("shopee"), "Shopee")
    }
}
