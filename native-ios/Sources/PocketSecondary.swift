import SwiftUI
import Charts
import UIKit
import UniformTypeIdentifiers
import ImageIO
import PhotosUI

// Reuse the original Flutter assets from the bundled resource directories.
enum PocketProviderCatalog {
    static let entries: [(name: String, file: String, type: String)] = [
        ("Maybank", "maybank.png", "bank"),
        ("CIMB Bank", "cimb.png", "bank"),
        ("Public Bank", "public_bank.webp", "bank"),
        ("RHB Bank", "rhb.jpg", "bank"),
        ("Hong Leong Bank", "hongleong.png", "bank"),
        ("AmBank", "ambank.webp", "bank"),
        ("Bank Islam", "bank_islam.png", "bank"),
        ("Bank Muamalat", "bank_muamalat.webp", "bank"),
        ("Bank Rakyat", "bank_rakyat.jpg", "bank"),
        ("Affin Bank", "affin_bank.webp", "bank"),
        ("Alliance Bank", "alliance_bank.jpg", "bank"),
        ("OCBC Bank", "ocbc.jpg", "bank"),
        ("UOB Bank", "uob.png", "bank"),
        ("HSBC Malaysia", "hsbc.png", "bank"),
        ("Standard Chartered Malaysia", "standard_charted.jpg", "bank"),
        ("BSN (Bank Simpanan Nasional)", "bsn.webp", "bank"),
        ("GXBank", "gxbank.webp", "bank"),
        ("RYT Bank", "ryt.webp", "bank"),
        ("Touch 'n Go eWallet", "tng.png", "ewallet"),
        ("Boost", "boost.webp", "ewallet"),
        ("GrabPay", "grabpay.webp", "ewallet"),
        ("ShopeePay", "shopee_pay.webp", "ewallet"),
        ("MAE Wallet", "mae.webp", "ewallet"),
        ("BigPay", "bigpay.webp", "ewallet"),
        ("Setel", "setel.png", "ewallet"),
        ("Wise", "wise.jpg", "ewallet"),
        ("PayPal", "paypal.png", "ewallet"),
        ("ASNB", "asnb.jpg", "investment"),
        ("Versa", "versa.png", "investment"),
        ("Moomoo Malaysia", "moomoo.png", "investment"),
        ("FSMOne", "fsmone.jpg", "investment"),
        ("Tabung Haji", "tabung_haji.jpg", "investment"),
        ("SSPN", "sspn.webp", "investment"),
        ("KWSP / EPF", "kwsp.png", "investment"),
        ("Hotlink", "hotlink.png", "ewallet"),
        ("XOX", "xox.png", "ewallet"),
    ]
    static func key(_ name: String) -> String {
        name.lowercased().replacingOccurrences(of: "’", with: "'").filter { $0.isLetter || $0.isNumber }
    }
    static func file(_ provider: String) -> String? {
        entries.first { key($0.name) == key(provider) }?.file
    }
    static func names(for type: String) -> [String] {
        entries.filter { $0.type == type.lowercased() }.map { $0.name }
    }
}

private func pocketBundledImage(_ file: String, directory: String) -> UIImage? {
    let name = (file as NSString).deletingPathExtension
    let ext = (file as NSString).pathExtension
    guard let url = Bundle.main.url(forResource: name, withExtension: ext, subdirectory: directory),
          let src = CGImageSourceCreateWithURL(url as CFURL, nil),
          let image = CGImageSourceCreateThumbnailAtIndex(src, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 192
          ] as CFDictionary) else { return nil }
    return UIImage(cgImage: image)
}

struct PocketProviderAvatar: View {
    let provider: String
    let type: String
    var custom: Data? = nil
    var size: CGFloat = 36
    private var icon: String {
        switch type.lowercased() {
        case "cash": return "banknote.fill"
        case "ewallet": return "wallet.bifold.fill"
        case "investment": return "chart.line.uptrend.xyaxis"
        default: return "building.columns.fill"
        }
    }
    var body: some View {
        Group {
            if let custom, let image = UIImage(data: custom) {
                Image(uiImage: image).resizable().scaledToFit()
            } else if let file = PocketProviderCatalog.file(provider),
                      let image = pocketBundledImage(file, directory: "provider_logo") {
                Image(uiImage: image).resizable().scaledToFit()
            } else {
                Image(systemName: icon).font(.system(size: size * 0.52, weight: .semibold))
                    .foregroundStyle(type.lowercased() == "cash" ? Color.orange : PocketPalette.blue)
            }
        }.frame(width: size, height: size).clipShape(RoundedRectangle(cornerRadius: 7))
            .accessibilityHidden(true)
    }
}

struct PocketCategoryGlyph: View {
    let key: String
    var custom: Data? = nil
    var tint: Color = PocketPalette.blue
    var size: CGFloat = 22
    var body: some View {
        Group {
            if let custom, let image = UIImage(data: custom) {
                Image(uiImage: image).resizable().scaledToFit()
            } else if PocketCategoryIconCatalog.brands.contains(PocketCategoryIconCatalog.normalized(key)),
                      let image = pocketBundledImage(PocketCategoryIconCatalog.normalized(key) + ".png", directory: "category_icons") {
                Image(uiImage: image).resizable().scaledToFit()
            } else {
                Image(systemName: PocketCategoryIconCatalog.symbol(key)).font(.system(size: size * 0.8, weight: .semibold)).foregroundStyle(tint)
            }
        }.frame(width: size, height: size).accessibilityHidden(true)
    }
}

private struct PocketIconUpload: View {
    let title: String
    @Binding var data: Data?
    @State private var selection: PhotosPickerItem?
    @State private var error: String?
    @State private var working = false
    @State private var importingFile = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                if let data, let icon = UIImage(data: data) {
                    Image(uiImage: icon).resizable().scaledToFit().frame(width: 36, height: 36)
                }
                Text(title).font(.subheadline.weight(.semibold))
                Spacer()
            }
            PhotosPicker(selection: $selection, matching: .images) { Label("Choose from Photos", systemImage: "photo") }
                .disabled(working)
            Button { importingFile = true } label: { Label("Choose PNG or JPG from Files", systemImage: "folder") }
                .disabled(working)
            if data != nil {
                Button("Use default icon", role: .destructive) { selection = nil; data = nil }
                    .disabled(working)
            }
            if working { ProgressView() }
            if let error { Text(error).font(.caption).foregroundStyle(.red) }
            Text("PNG thumbnail, up to 256 px and 64 KiB. Original photos are not stored.").font(.caption2).foregroundStyle(.secondary)
        }
        .fileImporter(isPresented: $importingFile, allowedContentTypes: [.png, .jpeg]) { result in
            do {
                let url = try result.get()
                let active = url.startAccessingSecurityScopedResource()
                defer { if active { url.stopAccessingSecurityScopedResource() } }
                let info = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
                guard info.isRegularFile == true, let size = info.fileSize, size <= 10 * 1024 * 1024 else { throw Stage1Error.corruptData }
                data = try Self.thumbnail(Data(contentsOf: url))
                error = nil
                selection = nil
            } catch { self.error = "Image could not be prepared. Choose a PNG or JPG under 10 MB." }
        }
        .task(id: selection) {
            guard let selection else { return }
            working = true; error = nil
            defer { working = false }
            do {
                guard let raw = try await selection.loadTransferable(type: Data.self) else { throw Stage1Error.corruptData }
                let result = try Self.thumbnail(raw)
                try Task.checkCancellation()
                data = result
            } catch is CancellationError { }
            catch { self.error = "Image could not be prepared. Choose an image under 10 MB." }
        }
    }

    private static func thumbnail(_ raw: Data) throws -> Data {
        guard raw.count <= 10 * 1024 * 1024,
              let source = CGImageSourceCreateWithData(raw as CFData, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = props[kCGImagePropertyPixelWidth] as? Int,
              let height = props[kCGImagePropertyPixelHeight] as? Int,
              width > 0, height > 0, width <= 8192, height <= 8192,
              Int64(width) * Int64(height) <= 40_000_000 else { throw Stage1Error.corruptData }
        for dimension in [256, 192, 160, 128, 96, 64] {
            guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: dimension
            ] as CFDictionary) else { continue }
            if let bytes = UIImage(cgImage: image).pngData(), Stage1CustomIcon.valid(bytes) { return bytes }
        }
        throw Stage1Error.corruptData
    }
}

struct PocketSecondaryAccount: Identifiable {
    var id = UUID()
    var name: String
    var provider: String
    var type: String
    var bucket: String
    var balance: Double
    var liquid = true
    var currentMinor: Int64? = nil
    var enteredMinor: Int64? = nil
    var isPrimary = false
    var providerLogoPNG: Data? = nil

    static let sample: [Self] = [
        .init(name: "Cash", provider: "Cash", type: "Cash", bucket: "Daily Use", balance: 0),
        .init(name: "OCBC Bank", provider: "OCBC Bank", type: "Bank", bucket: "Daily Use", balance: 2125.10),
        .init(name: "Bank Islam", provider: "Bank Islam", type: "Bank", bucket: "Savings", balance: 2530.10),
        .init(name: "Daily wallet", provider: "Touch 'n Go eWallet", type: "Ewallet", bucket: "Daily Use", balance: 1234.40),
        .init(name: "Investment", provider: "Investment", type: "Investment", bucket: "Investment", balance: 6100, liquid: false)
    ]

    var icon: String {
        switch type {
        case "Cash": "banknote"
        case "Ewallet": "wallet.bifold"
        case "Investment": "chart.line.uptrend.xyaxis"
        default: "building.columns"
        }
    }

    var hue: Color {
        switch provider {
        case "Cash": .orange
        case "OCBC Bank": .red
        case "Bank Islam": .pink
        case "Touch 'n Go eWallet": .cyan
        default: SecondaryPalette.indigo
        }
    }
}

struct PocketSecondaryEntry: Identifiable {
    var id = UUID()
    var date: Date
    var category: String
    var amount: Double
    var isIncome: Bool

    static let sample: [Self] = {
        let start = Calendar.current.dateInterval(of: .month, for: .now)?.start ?? .now
        let demo: [(Int, String, Double, Bool)] = [
            (0, "Business", 4800, true), (2, "Food", 28.90, false),
            (3, "Transport", 14, false), (5, "Bills", 285, false),
            (5, "Misc", 25, false), (8, "Food", 36, false)
        ]
        return demo.compactMap { day, category, amount, income in
            Calendar.current.date(byAdding: .day, value: day, to: start).map {
                Self(date: $0, category: category, amount: amount, isIncome: income)
            }
        }
    }()
}

private enum SecondaryPalette {
    static let indigo = PocketPalette.adaptive(0x435592, 0xA9B9FF)
    static let ink = PocketPalette.ink
    static let green = PocketPalette.positive
    static let chart: [Color] = [indigo, .red, .blue, .purple, .gray, .orange]
    static let buckets = ["Daily Use", "Savings", "Investment"]
    static let types = ["Bank", "Ewallet", "Investment", "Cash"]
}

private struct SecondarySurface: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    var lavender = false

    func body(content: Content) -> some View {
        let color = scheme == .dark ? Color.white.opacity(0.075) :
            (lavender ? Color(red: 0.966, green: 0.957, blue: 0.982) : Color.white)
        return content
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(color, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(.primary.opacity(0.075)))
    }
}

private extension View {
    func pocketSecondaryCard(tint: Bool = false) -> some View {
        modifier(SecondarySurface(lavender: tint))
    }
}

private func secondaryMoney(_ amount: Double, _ currency: String) -> String {
    currency + " " + amount.formatted(.number.precision(.fractionLength(2)))
}

private struct SecondaryIcon: View {
    var name: String
    var tint = SecondaryPalette.indigo
    var body: some View {
        Image(systemName: name)
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(tint)
            .frame(width: 34, height: 34)
            .background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
            .accessibilityHidden(true)
    }
}

private struct SecondaryHeading: View {
    var title: String
    var trailing: String? = nil
    var action: () -> Void = {}
    var body: some View {
        HStack {
            Text(title).font(.title2.weight(.semibold)).accessibilityAddTraits(.isHeader)
            Spacer()
            if let trailing { Button(trailing, action: action).buttonStyle(.glass) }
        }
    }
}

struct PocketAccountsScreen: View {
    private var external: Binding<[PocketSecondaryAccount]>?
    var currency: String
    var lazyMode: Bool
    var onAdjust: ((UUID, Int64, String, Date) -> String?)?
    var onInvestment: ((UUID, Int64, String, Date) -> String?)?
    var shared:UnifiedPocketCoordinator?
    @State private var local = PocketSecondaryAccount.sample
    @State private var sheet: Route?
    var allocationGoal: Stage1AllocationGoal?
    var onGoalSave: ((Stage1AllocationGoal) -> String?)?
    @State private var localGoal = Stage1AllocationGoal.standard
    @State private var showAllocationDetails = false
    private var goal: Stage1AllocationGoal { allocationGoal ?? localGoal }
    private var goals: [Double] { goal.percentages }
    private var goalEnabled: Bool { goal.enabled }

    init(accounts: Binding<[PocketSecondaryAccount]>? = nil, currency: String = "RM", lazyMode: Bool = false, onAdjust: ((UUID, Int64, String, Date) -> String?)? = nil, onInvestment: ((UUID, Int64, String, Date) -> String?)? = nil, allocationGoal: Stage1AllocationGoal? = nil, onGoalSave: ((Stage1AllocationGoal) -> String?)? = nil, shared:UnifiedPocketCoordinator?=nil) {
        external = accounts
        self.currency = currency
        self.lazyMode = lazyMode
        self.onAdjust = onAdjust
        self.onInvestment = onInvestment
        self.allocationGoal = allocationGoal
        self.onGoalSave = onGoalSave
        self.shared=shared
    }

    private var accounts: Binding<[PocketSecondaryAccount]> { external ?? $local }
    private var rows: [PocketSecondaryAccount] { accounts.wrappedValue }
    @State private var filter = "All"
    private let filters = [
        (key: "All", title: "All accounts"), (key: "Bank", title: "Banks"),
        (key: "Ewallet", title: "E-wallets"), (key: "Cash", title: "Cash"),
        (key: "Investment", title: "Investments")
    ]
    private var visibleAccounts: [PocketSecondaryAccount] {
        filter == "All" ? rows : rows.filter { $0.type.caseInsensitiveCompare(filter) == .orderedSame }
    }
    private func newAccount() {
        sheet = .edit(.init(name: "", provider: "Maybank", type: "Bank", bucket: "Daily Use", balance: 0))
    }
    private var total: Double { rows.reduce(0) { $0 + $1.balance } }
    private var liquid: Double { rows.filter(\.liquid).reduce(0) { $0 + $1.balance } }
    private enum Route: Identifiable {
        case edit(PocketSecondaryAccount), goals, bucket(String)
        var id: String {
            switch self {
            case .edit(let a): a.id.uuidString
            case .goals: "goals"
            case .bucket(let b): b
            }
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 13) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(lazyMode ? "Assets" : "My Accounts").font(.largeTitle.bold()).accessibilityAddTraits(.isHeader)
                    Text("Manage your money").font(.subheadline).foregroundStyle(.secondary)
                }
                summary
                allocation
                if lazyMode {
                    ForEach(SecondaryPalette.buckets, id: \.self) { name in
                        VStack(alignment: .leading, spacing: 7) {
                            HStack {
                                Text(name).font(.headline)
                                Spacer()
                                Text(share(name).formatted(.percent.precision(.fractionLength(0))))
                                    .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                            }
                            Text(secondaryMoney(balance(name), currency)).font(.title3.bold())
                            Button("View Details") { sheet = .bucket(name) }.buttonStyle(.glass)
                        }.pocketSecondaryCard()
                    }
                } else {
                    HStack {
                        Text("Your Accounts").font(.headline)
                        Spacer()
                        Button("Add Account", systemImage: "plus", action: newAccount)
                            .font(.subheadline.weight(.semibold))
                            .buttonStyle(.glass)
                    }
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 7) {
                            ForEach(filters, id: \.key) { item in
                                Button(item.title) { filter = item.key }
                                    .font(.caption.weight(.semibold))
                                    .padding(.horizontal, 14).frame(minHeight: 44)
                                    .background(filter == item.key ? SecondaryPalette.indigo.opacity(0.14) : Color.secondary.opacity(0.07), in: Capsule())
                                    .foregroundStyle(.primary)
                                    .accessibilityAddTraits(filter == item.key ? [.isSelected] : [])
                                    .accessibilityIdentifier("accounts.filter." + item.key)
                            }
                        }
                    }
                    if visibleAccounts.isEmpty {
                        Text(rows.isEmpty ? "No accounts yet. Select Add Account to get started." : "No accounts in this category yet.")
                            .font(.subheadline).foregroundStyle(.secondary).pocketSecondaryCard()
                    }
                    VStack(spacing: 0) {
                        ForEach(visibleAccounts) { account in
                            Button { sheet = .edit(account) } label: { accountRow(account, actionable: true) }
                                .buttonStyle(PocketRowButtonStyle())
                                .accessibilityIdentifier("accounts.row." + account.id.uuidString)
                            if account.id != visibleAccounts.last?.id { Divider().padding(.leading, 61) }
                        }
                    }
                    .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18))
                    .clipShape(RoundedRectangle(cornerRadius: 18))
                }
            }.padding(.horizontal, 20).padding(.top, 8).padding(.bottom, 24)
        }.background(PocketPalette.canvas)
        .sheet(item: $sheet) { route in
            switch route {
            case .edit(let account):
                SecondaryAccountEditor(account: account, exists: rows.contains { $0.id == account.id }, currency: currency, onAdjust: onAdjust, onInvestment: onInvestment,shared:shared) { result in
                    if let index = accounts.wrappedValue.firstIndex(where: { $0.id == result.id }) {
                        accounts.wrappedValue[index] = result
                    } else {
                        accounts.wrappedValue.append(result)
                    }
                }
            case .goals:
                SecondaryGoalsEditor(goal: goal, shares: SecondaryPalette.buckets.map { share($0) }, onSave: { updated in
                    if let onGoalSave { return onGoalSave(updated) }
                    localGoal = updated; return nil
                })
            case .bucket(let bucket):
                SecondarySheet(title: bucket) {
                    ScrollView {
                        VStack(spacing: 10) {
                            let matches = rows.filter { $0.bucket == bucket }
                            if matches.isEmpty { Text("No account in this bucket yet.").foregroundStyle(.secondary) }
                            ForEach(matches) { account in
                                Button { sheet = .edit(account) } label: { accountRow(account, actionable: true) }
                            }
                        }.padding()
                    }
                }
            }
        }
    }

    private var summary: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Total assets").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
            Text(secondaryMoney(total, currency)).font(.system(.largeTitle, weight: .bold)).monospacedDigit()
                .minimumScaleFactor(0.65).lineLimit(1)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 18) {
                    Text("Liquid assets " + secondaryMoney(liquid, currency))
                    Text("\(rows.count) accounts")
                }
                VStack(alignment: .leading) {
                    Text("Liquid assets " + secondaryMoney(liquid, currency))
                    Text("\(rows.count) accounts")
                }
            }.font(.subheadline).foregroundStyle(.secondary)
        }.frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 16)
    }

    private var allocation: some View {
        let allocationBuckets = ["Savings", "Investment", "Daily Use"]
        let colors: [Color] = [Color(red: 0.72, green: 0.77, blue: 0.95), Color(red: 0.49, green: 0.59, blue: 0.85), Color(red: 0.86, green: 0.71, blue: 0.55)]
        let positiveTotal = allocationBuckets.reduce(0.0) { $0 + max(0, balance($1)) }
        return VStack(alignment: .leading, spacing: 15) {
            HStack {
                Text("Allocation").font(.headline)
                Spacer()
                Button("Edit goals") { sheet = .goals }.font(.subheadline).foregroundStyle(.white)
                    .accessibilityIdentifier("Set Goals")
            }
            GeometryReader { geo in
                HStack(spacing: 0) {
                    ForEach(Array(allocationBuckets.enumerated()), id: \.offset) { idx, item in
                        colors[idx].frame(width: (positiveTotal > 0 ? max(0, balance(item)) / positiveTotal : 0) * geo.size.width)
                    }
                }.clipShape(RoundedRectangle(cornerRadius: 4))
            }.frame(height: 12).background(Color.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 4))
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) {
                    ForEach(Array(allocationBuckets.enumerated()), id: \.offset) { idx, item in
                        Label(item + " " + share(item).formatted(.percent.precision(.fractionLength(0))), systemImage: "circle.fill")
                            .font(.caption.weight(.semibold)).foregroundStyle(colors[idx])
                    }
                }
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(Array(allocationBuckets.enumerated()), id: \.offset) { idx, item in
                        Label(item + " " + share(item).formatted(.percent.precision(.fractionLength(0))), systemImage: "circle.fill")
                            .font(.caption.weight(.semibold)).foregroundStyle(colors[idx])
                    }
                }
            }
            if goalEnabled {
                DisclosureGroup("Allocation goals", isExpanded: $showAllocationDetails) {
                    VStack(alignment: .leading, spacing: 5) {
                        ForEach(Array(SecondaryPalette.buckets.enumerated()), id: \.offset) { idx, name in
                            let actual = share(name) * 100
                            let delta = actual - goals[idx]
                            HStack {
                                Text(name)
                                Spacer()
                                Text(String(format: "%.0f%% / %.0f%%", actual, goals[idx]))
                            }.font(.caption)
                            if abs(delta) > goal.tolerance {
                                Text(String(format: "%.1f%% %@", abs(delta), delta > 0 ? "above target" : "below target"))
                                    .font(.caption2).foregroundStyle(.white.opacity(0.8))
                            }
                        }
                    }.padding(.vertical, 5)
                }.font(.caption).tint(.white)
            }
        }.foregroundStyle(.white).padding(19)
            .background(Color(red: 0.10, green: 0.16, blue: 0.30), in: RoundedRectangle(cornerRadius: 21))
    }

    private func balance(_ bucket: String) -> Double { rows.filter { $0.bucket == bucket }.reduce(0) { $0 + $1.balance } }
    private func share(_ bucket: String) -> Double { total > 0 ? balance(bucket) / total : 0 }

    private func accountRow(_ account: PocketSecondaryAccount, actionable: Bool = false) -> some View {
        HStack(alignment: .top, spacing: 11) {
            PocketProviderAvatar(provider: account.provider, type: account.type, custom: account.providerLogoPNG, size: 40)
            VStack(alignment: .leading, spacing: 4) {
                Text(account.name).font(.subheadline.bold())
                if account.provider != account.name { Text(account.provider).font(.caption).foregroundStyle(.secondary) }
                HStack(spacing: 5) {
                    Text(account.type).foregroundStyle(SecondaryPalette.indigo)
                    if account.liquid { Text("Liquid").foregroundStyle(SecondaryPalette.green) }
                }.font(.caption2.weight(.medium))
                Text(account.bucket + (account.isPrimary ? " \u{00B7} Primary" : "")).font(.caption2).foregroundStyle(.secondary)
            }
            Spacer(minLength: 4)
            VStack(alignment: .trailing, spacing: 7) {
                Text(secondaryMoney(account.balance, currency)).font(.subheadline.weight(.semibold)).monospacedDigit()
                if actionable { Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.secondary) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .contentShape(Rectangle())
    }
}

private struct SecondarySheet<Content: View>: View {
    @Environment(\.dismiss) private var dismiss
    let title: String
    var onKeyboardDone: (() -> Void)? = nil
    @ViewBuilder var content: Content

    var body: some View {
        NavigationStack {
            content
                .navigationTitle(title)
                .navigationBarTitleDisplayMode(.inline)
                .scrollDismissesKeyboard(.interactively)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Close", systemImage: "xmark") { dismiss() }.labelStyle(.iconOnly)
                    }
                    ToolbarItemGroup(placement: .keyboard) {
                        Spacer()
                        Button("Done") {
                            if let onKeyboardDone { onKeyboardDone() }
                            else { UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil) }
                        }
                    }
                }
        }
    }
}

private struct SecondaryAccountEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State var account: PocketSecondaryAccount
    var exists: Bool
    var currency: String
    var onAdjust: ((UUID, Int64, String, Date) -> String?)?
    var onInvestment: ((UUID, Int64, String, Date) -> String?)?
    var shared:UnifiedPocketCoordinator?=nil
    var onSave: (PocketSecondaryAccount) -> Void
    @State private var originalMetadata:PocketSecondaryAccount?
    @State private var metadataReview:UnifiedPocketReview?
    @State private var metadataError:String?
    @State private var metadataBusy=false
    @State private var openingNote=""
    @State private var showingAdjustment = false
    @State private var showingInvestment = false
    @State private var amount = ""
    @State private var customProvider = ""
    private enum Field: Hashable { case name, balance }
    @FocusState private var focusedField: Field?
    private var candidates: [String] {
        switch account.type {
        case "Cash": ["Cash"]
        case "Ewallet": PocketProviderCatalog.names(for: "ewallet") + ["Other"]
        case "Investment": PocketProviderCatalog.names(for: "investment") + ["Other"]
        default: PocketProviderCatalog.names(for: "bank") + ["Other"]
        }
    }
    var body: some View {
        SecondarySheet(title: exists ? "Edit Account" : "Add Account", onKeyboardDone: { focusedField = nil }) {
            Form {
                Picker("Type", selection: $account.type) {
                    ForEach(SecondaryPalette.types, id: \.self) { Text($0) }
                }.pickerStyle(.segmented).disabled(shared != nil && exists).onChange(of: account.type) {
                    account.provider = candidates.first ?? ""
                    account.providerLogoPNG = nil
                    customProvider = ""
                    account.liquid = account.type != "Investment"
                }
                Section("Account Details") {
                    TextField("Account Name", text: $account.name)
                        .focused($focusedField, equals: .name)
                        .onSubmit { focusedField = nil }
                    HStack {
                        Text(currency).foregroundStyle(.secondary)
                        TextField("Balance", text: $amount).keyboardType(.decimalPad).monospacedDigit().disabled(exists)
                            .focused($focusedField, equals: .balance)
                    }.font(.title3.weight(.semibold))
                    if shared != nil {Text(exists ? "Detailed-mode name and provider only. Allocation fields stay unchanged.":"Opening creates a server adjustment trace, even at zero. Enter a note.").font(.caption);if !exists{TextField("Opening note",text:$openingNote)}}
                    if exists, account.type.lowercased() == "investment", onInvestment != nil { Button("Update Value") { showingInvestment = true } }
                    if exists, onAdjust != nil { Button("Adjust Balance") { showingAdjustment = true } }
                    Picker("Allocation Tag", selection: $account.bucket) {
                        ForEach(SecondaryPalette.buckets, id: \.self) { Text($0) }
                    }
                    .disabled(shared != nil && exists)
                    Toggle("Liquid asset", isOn: $account.liquid).disabled(shared != nil && exists)
                    Toggle("Primary account for this tag", isOn: $account.isPrimary).disabled(shared != nil)
                }
                Section(account.type == "Bank" ? "Malaysia Provider" : "Provider") {
                    ForEach(candidates, id: \.self) { provider in
                        Button {
                            if account.provider != provider { account.providerLogoPNG = nil }
                            account.provider = provider
                            customProvider = ""
                        } label: {
                            HStack(spacing: 10) {
                                PocketProviderAvatar(provider: provider, type: account.type)
                                Text(provider).foregroundStyle(.primary)
                                Spacer()
                                Image(systemName: account.provider == provider ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(SecondaryPalette.indigo)
                            }
                        }.buttonStyle(.plain)
                    }
                    if account.provider == "Other" || !candidates.contains(account.provider) {
                        TextField("Custom Provider Name", text: $customProvider)
                            .textInputAutocapitalization(.words)
                    }
                    PocketIconUpload(title: "Custom provider logo", data: $account.providerLogoPNG).disabled(shared != nil)
                }
                Button("Save Account") {
                    if account.provider == "Other" || !candidates.contains(account.provider) {
                        account.provider = customProvider.trimmingCharacters(in: .whitespacesAndNewlines)
                    }
                    account.enteredMinor = Stage1Ledger.parseMinor(amount.isEmpty ? "0" : amount)
                    account.balance = Double(account.enteredMinor ?? 0) / 100
                    if let shared {metadataBusy=true;Task{@MainActor in let result:Result<UnifiedPocketReview,UnifiedPocketFailure>;if exists,let originalMetadata{result=await shared.prepareAccountMetadata(account,original:originalMetadata)}else if !exists{result=await shared.prepareAccountOpening(account,note:openingNote)}else{result = .failure(.init("Account original revision unavailable."))};switch result{case .success(let review):metadataReview=review;case .failure(let failure):metadataError=failure.message};metadataBusy=false};return}
                    onSave(account)
                    dismiss()
                }.frame(maxWidth: .infinity)
                    .buttonStyle(.glassProminent)
                    .tint(SecondaryPalette.indigo)
                    .disabled(metadataBusy || (shared != nil && !exists && openingNote.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty) || account.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || (!exists && Stage1Ledger.parseMinor(amount.isEmpty ? "0" : amount) == nil) || ((account.provider == "Other" || !candidates.contains(account.provider)) && customProvider.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty))
            }
            .sheet(item:$metadataReview){review in UnifiedPocketReviewSheet(review:review,onFinish:{problem in if let problem{metadataError=problem}else{dismiss()}})}
            .alert("Account metadata",isPresented:Binding(get:{metadataError != nil},set:{if !$0{metadataError=nil}})){Button("OK",role:.cancel){} }message:{Text(metadataError ?? "")}
            .sheet(isPresented: $showingAdjustment) {
                SecondaryAdjustmentForm(account:account,shared:shared,onAdjust: { id, target, note, date in
                    guard let onAdjust else { return "Ledger is unavailable." }
                    if let error = onAdjust(id, target, note, date) { return error }
                    account.currentMinor = target
                    account.balance = Double(target) / 100
                    amount = account.balance.formatted(.number.grouping(.never).precision(.fractionLength(2)))
                    return nil
                })
            }
            .sheet(isPresented: $showingInvestment) {
                SecondaryInvestmentForm(account:account,shared:shared) { id, target, note, date in
                    guard let onInvestment else { return "Ledger is unavailable." }
                    if let error = onInvestment(id, target, note, date) { return error }
                    account.currentMinor = target
                    account.balance = Double(target) / 100
                    amount = account.balance.formatted(.number.grouping(.never).precision(.fractionLength(2)))
                    return nil
                }
            }
            .onAppear {
                if originalMetadata==nil {originalMetadata=account}
                if exists {
                    amount = account.balance.formatted(.number.grouping(.never).precision(.fractionLength(2)))
                    if !candidates.contains(account.provider) { customProvider = account.provider }
                }
            }
        }
    }

    private var parsedAmount: Double? { try? Double(amount, format: .number) }
}

private struct SecondaryInvestmentForm: View {
    @Environment(\.dismiss) private var dismiss
    let account:PocketSecondaryAccount
    var shared:UnifiedPocketCoordinator?=nil
    @State private var cloudReview:UnifiedPocketReview?
    @State private var cloudBusy=false
    let onSave: (UUID, Int64, String, Date) -> String?
    @State private var target = ""
    @State private var note = ""
    @State private var date = Date()
    @State private var error: String?
    @State private var confirming = false
    var body: some View {
        SecondarySheet(title: "Update Investment Value") {
            Form {
                Text("Current value: " + ringgit(Int(account.currentMinor ?? 0)))
                TextField("New value", text: $target).keyboardType(.decimalPad)
                TextField("Note (optional)", text: $note)
                DatePicker("Date", selection: $date)
                Text("Performance is the change from the current account value.").font(.caption)
                if let error { Text(error).foregroundStyle(.red) }
                Button("Review Update") {
                    guard Stage1Ledger.parseMinor(target) != nil else { error = "Enter a valid nonnegative value."; return }
                    if let shared,let value=Stage1Ledger.parseMinor(target){
                        cloudBusy=true;Task{@MainActor in
                            defer{cloudBusy=false}
                            switch await shared.prepareBalance(id:account.id,target:value,note:note,date:date,investment:true){
                            case .success(let result):cloudReview=result
                            case .failure(let failure):error=failure.message
                            }
                        }
                    }else{confirming=true}
                }.accessibilityIdentifier("investment.review")
            }
            .alert("Confirm shared investment",isPresented:Binding(get:{cloudReview != nil},set:{if !$0{cloudReview=nil}}),presenting:cloudReview){review in
                Button("Confirm online"){cloudBusy=true;Task{@MainActor in defer{cloudBusy=false};if let message=await review.confirm(){error=message}else{dismiss()}}}
                Button("Cancel",role:.cancel){}
            } message:{review in Text(review.detail)}
            .disabled(cloudBusy)
            .confirmationDialog("Update the actual investment value?", isPresented: $confirming, titleVisibility: .visible) {
                Button("Confirm Update") {
                    guard let value = Stage1Ledger.parseMinor(target) else { return }
                    if let message = onSave(account.id, value, note, date) { error = message } else { dismiss() }
                }
            } message: { Text("The change in value will be recorded as investment performance.") }
        }
    }
}

private struct SecondaryAdjustmentForm: View {
    @Environment(\.dismiss) private var dismiss
    let account:PocketSecondaryAccount
    var shared:UnifiedPocketCoordinator?=nil
    @State private var cloudReview:UnifiedPocketReview?
    @State private var cloudBusy=false
    let onAdjust: ((UUID, Int64, String, Date) -> String?)?
    @State private var target = ""
    @State private var note = ""
    @State private var date = Date()
    @State private var error: String?
    var body: some View {
        SecondarySheet(title: "Adjust Balance") {
            Form {
                Text("Current balance: " + secondaryMoney(account.balance, "RM"))
                TextField("Target balance", text: $target).keyboardType(.decimalPad)
                TextField("Note (optional)", text: $note)
                DatePicker("Date", selection: $date)
                if account.type.lowercased() == "investment" {
                    Text("This manual correction does not affect investment performance.").font(.caption)
                }
                if let error { Text(error).foregroundStyle(.red) }
                Button("Save Adjustment") {
                    guard let value = Stage1Ledger.parseMinor(target), value >= 0 else {
                        error = "Enter a valid nonnegative balance."
                        return
                    }
                    if let shared {
                        cloudBusy=true;Task{@MainActor in
                            defer{cloudBusy=false}
                            switch await shared.prepareBalance(id:account.id,target:value,note:note,date:date,investment:false){
                            case .success(let result):cloudReview=result
                            case .failure(let failure):error=failure.message
                            }
                        }
                    }else if let message=onAdjust?(account.id,value,note,date){error=message}
                    else{dismiss()}
                }.accessibilityIdentifier("adjustment.save")
            }
            .alert("Confirm shared adjustment",isPresented:Binding(get:{cloudReview != nil},set:{if !$0{cloudReview=nil}}),presenting:cloudReview){review in
                Button("Confirm online"){cloudBusy=true;Task{@MainActor in defer{cloudBusy=false};if let message=await review.confirm(){error=message}else{dismiss()}}}
                Button("Cancel",role:.cancel){}
            } message:{review in Text(review.detail)}
            .disabled(cloudBusy)
        }
    }
}

private struct SecondaryGoalsEditor: View {
    @Environment(\.dismiss) private var dismiss
    let goal: Stage1AllocationGoal
    var shares: [Double]
    let onSave: (Stage1AllocationGoal) -> String?
    @State private var draft: [Double] = [40, 30, 30]
    @State private var active = true
    @State private var error: String?
    private let presets = [("Conservative", [20.0, 60.0, 20.0]), ("Balanced", [20.0, 40.0, 40.0]), ("Aggressive", [10.0, 20.0, 70.0])]
    private var total: Double { draft.reduce(0, +) }
    private var candidate: Stage1AllocationGoal? {
        try? Stage1AllocationGoal.make(enabled: active, percentages: draft, tolerance: goal.tolerance)
    }

    var body: some View {
        SecondarySheet(title: "Asset Allocation Goals") {
            ScrollView {
                VStack(alignment: .leading, spacing: 15) {
                    Toggle("Enable Allocation Goal", isOn: $active)
                        .padding(16)
                        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
                    Text("Choose a starting point").font(.headline)
                    VStack(spacing: 8) {
                        ForEach(presets, id: \.0) { preset in
                            Button { draft = preset.1 } label: {
                                HStack {
                                    Text(preset.0).font(.subheadline.weight(.semibold))
                                    Spacer()
                                    if draft == preset.1 { Image(systemName: "checkmark.circle.fill") }
                                }.foregroundStyle(.primary).frame(maxWidth: .infinity, minHeight: 44)
                                    .padding(.horizontal, 14)
                                    .background(draft == preset.1 ? SecondaryPalette.indigo.opacity(0.15) : Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12))
                            }.buttonStyle(.plain)
                                .accessibilityAddTraits(draft == preset.1 ? [.isSelected] : [])
                        }
                    }
                    Text("Target allocation").font(.headline)
                    VStack(spacing: 0) {
                        ForEach(SecondaryPalette.buckets.indices, id: \.self) { index in
                            HStack {
                                Text(SecondaryPalette.buckets[index]).font(.subheadline.weight(.medium))
                                Spacer()
                                TextField("0", value: $draft[index], format: .number)
                                    .keyboardType(.decimalPad).multilineTextAlignment(.trailing)
                                    .monospacedDigit().frame(width: 72)
                                    .accessibilityLabel(SecondaryPalette.buckets[index] + " percentage")
                                Text("%").foregroundStyle(.secondary)
                            }.padding(.vertical, 12)
                            if index < SecondaryPalette.buckets.count - 1 { Divider() }
                        }
                    }.padding(.horizontal, 16)
                        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
                    Text("Total: " + total.formatted(.number.precision(.fractionLength(1))) + "%")
                        .font(.subheadline.bold())
                        .foregroundStyle(candidate != nil ? SecondaryPalette.green : .red)
                        .accessibilityIdentifier("allocation.total")
                    Text("Must total exactly 100%").font(.caption).foregroundStyle(.secondary)
                    VStack(alignment: .leading, spacing: 9) {
                        Text("Current vs Target").font(.headline)
                        ForEach(SecondaryPalette.buckets.indices, id: \.self) { index in
                            VStack(alignment: .leading, spacing: 3) {
                                Text(SecondaryPalette.buckets[index]).font(.subheadline.weight(.medium))
                                Text("Actual " + shares[index].formatted(.percent.precision(.fractionLength(1))) + " · Target " + (draft[index] / 100).formatted(.percent))
                                    .font(.caption).foregroundStyle(.secondary).monospacedDigit()
                            }
                            ProgressView(value: min(1, max(0, shares[index]))).tint(SecondaryPalette.indigo)
                        }
                    }.pocketSecondaryCard()
                    if let error { Text(error).font(.footnote).foregroundStyle(.red) }
                    Button("Save Goals") {
                        guard let candidate else { return }
                        if let problem = onSave(candidate) { error = problem } else { dismiss() }
                    }.frame(maxWidth: .infinity).buttonStyle(.glassProminent).tint(SecondaryPalette.indigo)
                        .disabled(candidate == nil)
                }.padding(20)
            }
            .onAppear { draft = goal.percentages; active = goal.enabled }
        }
    }
}



private struct SecondaryReportDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.pdf] }
    var data: Data
    init(data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws {
        guard let bytes = configuration.file.regularFileContents else { throw Stage1Error.corruptData }
        data = bytes
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}


struct PocketStatsScreen: View {
    var entries: [PocketSecondaryEntry] = PocketSecondaryEntry.sample
    var investmentEntries: [Stage1Entry] = []
    var currency = "RM"
    var monthlyBudgets: [String: Int64] = [:]
    var onBudget: ((Date, Int64) -> String?)? = nil
    var onReport: ((Date) throws -> Stage1MonthlyReport)? = nil
    @State private var reportDocument: SecondaryReportDocument?
    @State private var showReportExporter = false
    @State private var reportFilename = "Smart-Pocket-Report"
    @State private var reportNotice: String?
    private var budget: Double { Double(monthlyBudgets[Stage1Ledger.budgetMonth(month)] ?? 0) / 100 }
    @State private var budgetDraft = ""
    @State private var showBudgetEditor = false
    @State private var budgetError: String?
    private var parsedBudget: Int64? { Stage1Ledger.parseMinor(budgetDraft.trimmingCharacters(in: .whitespacesAndNewlines)) }
    var onBack: (() -> Void)? = nil
    @State private var month = Calendar.current.dateInterval(of: .month, for: .now)?.start ?? .now
    @State private var day: Date? = nil
    @State private var showMonths = false
    @State private var monthly = false

    private struct Slice: Identifiable {
        var category: String
        var total: Double
        var id: String { category }
    }

    private var selectedEntries: [PocketSecondaryEntry] { entries.filter { Calendar.current.isDate($0.date, equalTo: month, toGranularity: .month) } }
    private var expense: Double { selectedEntries.filter { !$0.isIncome }.reduce(0) { $0 + abs($1.amount) } }
    private var groups: [Slice] {
        Dictionary(grouping: selectedEntries.filter { !$0.isIncome }, by: \.category)
            .map { Slice(category: $0.key, total: $0.value.reduce(0) { $0 + abs($1.amount) }) }
            .filter { $0.total > 0 }
            .sorted { $0.total == $1.total ? $0.category < $1.category : $0.total > $1.total }
    }
    private var ratio: Double { budget > 0 ? expense / budget : 0 }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                SecondaryHeading(title: "Analytics", trailing: onBack == nil ? nil : "Back") { onBack?() }
                HStack {
                    Button { advance(-1) } label: { Image(systemName: "chevron.left") }
                        .buttonStyle(.glass).accessibilityLabel("Previous month")
                    Spacer()
                    Button(month.formatted(.dateTime.month(.wide).year())) { showMonths = true }
                        .buttonStyle(.plain).font(.subheadline.bold())
                    Spacer()
                    Button { advance(1) } label: { Image(systemName: "chevron.right") }
                        .buttonStyle(.glass).accessibilityLabel("Next month")
                }.pocketSecondaryCard()
                budgetCard
                spendingCard
                calendarCard
                investmentCard
                reportButton
                if let reportNotice {
                    Text(reportNotice).font(.caption).foregroundStyle(.secondary)
                        .accessibilityIdentifier("report.notice")
                }
            }.padding(.horizontal, 18).padding(.top, 8).padding(.bottom, 24)
        }
        .fileExporter(isPresented: $showReportExporter, document: reportDocument, contentType: .pdf, defaultFilename: reportFilename) { result in
            switch result {
            case .success: reportNotice = "PDF report exported."
            case .failure: reportNotice = "PDF report not exported."
            }
            reportDocument = nil
        }
        .alert("Monthly Budget", isPresented: $showBudgetEditor) {
            TextField("Monthly Budget", text: $budgetDraft).keyboardType(.decimalPad)
            Button("Cancel", role: .cancel) {}
            Button("Save") {
                guard let value = parsedBudget else { return }
                budgetError = onBudget?(month, value)
            }.disabled(parsedBudget == nil)
        } message: { Text("Set the budget for this selected month. Enter 0 to remove it.") }
        .alert("Unable to save budget", isPresented: Binding(get: { budgetError != nil }, set: { if !$0 { budgetError = nil } })) {
            Button("OK", role: .cancel) { budgetError = nil }
        } message: { Text(budgetError ?? "") }
        .sheet(isPresented: $showMonths) {
            SecondarySheet(title: "Select Month") {
                Form {
                    DatePicker("Report month", selection: $month, displayedComponents: .date).datePickerStyle(.graphical)
                    Button("Use This Month") { day = nil; showMonths = false }
                        .frame(maxWidth: .infinity)
                        .buttonStyle(.glassProminent).tint(SecondaryPalette.indigo)
                }
            }
        }
    }

    private var reportButton: some View {
        Button {
            guard let onReport else { reportNotice = "Ledger is unavailable."; return }
            do {
                let report = try onReport(month)
                reportDocument = SecondaryReportDocument(data: SecondaryMonthlyPDF.render(report))
                reportFilename = "Smart-Pocket-Report-" + report.monthKey
                showReportExporter = true
            } catch { reportNotice = "Unable to generate this month's report." }
        } label: {
            Label("Export PDF Report", systemImage: "arrow.down.doc")
                .font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity)
                .pocketSecondaryCard()
        }.buttonStyle(.plain).disabled(onReport == nil)
            .accessibilityIdentifier("report.export")
    }

    private var budgetCard: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text("Monthly Budget").font(.headline)
                Spacer()
                Button("Edit Budget") {
                    let value = monthlyBudgets[Stage1Ledger.budgetMonth(month)] ?? 0
                    budgetDraft = (Decimal(value) / 100).description
                    showBudgetEditor = true
                }.buttonStyle(.glass).disabled(onBudget == nil)
            }
            ZStack {
                Circle().stroke(.primary.opacity(0.075), lineWidth: 20)
                Circle().trim(from: 0, to: min(1, max(0, ratio)))
                    .stroke(ratio >= 1 ? .red : SecondaryPalette.indigo, style: StrokeStyle(lineWidth: 20, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                VStack(spacing: 2) {
                    Text(budget > 0 ? ratio.formatted(.percent.precision(.fractionLength(0))) : "-").font(.title3.bold())
                    Text("Used").font(.caption2).foregroundStyle(.secondary)
                }
            }.frame(width: 119, height: 119)
                .frame(maxWidth: .infinity).padding(.vertical, 12)
                .accessibilityElement(children: .combine)
            Text(budget > 0 ? "\(secondaryMoney(expense, currency)) / \(secondaryMoney(budget, currency))" : "No monthly budget set")
                .font(.caption.weight(.semibold)).frame(maxWidth: .infinity)
            if ratio > 1 {
                Label("Budget exceeded by \(secondaryMoney(expense - budget, currency))", systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.yellow.opacity(0.22), in: RoundedRectangle(cornerRadius: 8))
            }
        }.pocketSecondaryCard(tint: true)
    }

    private var spendingCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Spending by Category").font(.headline)
            if groups.isEmpty {
                ContentUnavailableView("No expenses this month", systemImage: "chart.pie").frame(minHeight: 135)
            } else {
                ZStack {
                    Chart(Array(groups.enumerated()), id: \.offset) { item in
                        SectorMark(angle: .value("Spending", item.element.total),
                                   innerRadius: .ratio(0.61), angularInset: 1.4)
                            .foregroundStyle(SecondaryPalette.chart[item.offset % SecondaryPalette.chart.count])
                    }.frame(height: 148).accessibilityHidden(true)
                    VStack(spacing: 3) {
                        Text("Total").font(.caption2).foregroundStyle(.secondary)
                        Text(secondaryMoney(expense, currency)).font(.caption.bold())
                    }
                }.padding(.vertical, 3)
                ForEach(Array(groups.enumerated()), id: \.offset) { item in
                    VStack(spacing: 4) {
                        HStack(spacing: 6) {
                            Circle().fill(SecondaryPalette.chart[item.offset % SecondaryPalette.chart.count]).frame(width: 7, height: 7)
                            Text(item.element.category).fontWeight(.semibold)
                            Spacer()
                            Text(secondaryMoney(item.element.total, currency)).fontWeight(.semibold).monospacedDigit()
                            Text((item.element.total / expense).formatted(.percent.precision(.fractionLength(1)))).foregroundStyle(.secondary)
                        }.font(.caption)
                        ProgressView(value: item.element.total / expense).tint(SecondaryPalette.chart[item.offset % SecondaryPalette.chart.count])
                    }.padding(.vertical, 6)
                }
            }
        }.pocketSecondaryCard(tint: true)
    }

    private var monthDays: [Date] {
        let calendar = Calendar.current
        guard let interval = calendar.dateInterval(of: .month, for: month),
              let days = calendar.range(of: .day, in: .month, for: month) else { return [] }
        return days.compactMap { calendar.date(byAdding: .day, value: $0 - 1, to: interval.start) }
    }

    private var calendarCard: some View {
        VStack(alignment: .leading, spacing: 9) {
            Label("Cash Flow Calendar", systemImage: "calendar").font(.headline)
            let calendar = Calendar.current
            let columns = Array(repeating: GridItem(.flexible(), spacing: 1), count: 7)
            let offset = monthDays.first.map { calendar.component(.weekday, from: $0) - 1 } ?? 0
            LazyVGrid(columns: columns, spacing: 5) {
                ForEach(Array(calendar.veryShortStandaloneWeekdaySymbols.enumerated()), id: \.offset) { value in
                    Text(value.element).font(.caption2.bold()).foregroundStyle(.secondary)
                }
                ForEach(0..<offset, id: \.self) { _ in Color.clear.frame(height: 27) }
                ForEach(monthDays, id: \.self) { date in
                    let net = daily(date).reduce(0) { $0 + ($1.isIncome ? abs($1.amount) : -abs($1.amount)) }
                    Button { day = date } label: {
                        VStack(spacing: 2) {
                            Text(date.formatted(.dateTime.day())).font(.caption2.weight(.semibold))
                            Circle().fill(net == 0 ? .clear : (net > 0 ? SecondaryPalette.green : .red)).frame(width: 4, height: 4)
                        }.frame(maxWidth: .infinity).frame(minHeight: 32)
                            .background(day == date ? SecondaryPalette.indigo.opacity(0.18) : .clear, in: RoundedRectangle(cornerRadius: 6))
                    }.buttonStyle(.plain)
                        .accessibilityLabel(date.formatted(.dateTime.month().day()))
                        .accessibilityValue(net == 0 ? "No net change" : secondaryMoney(net, currency))
                }
            }
            if let day {
                let items = daily(day)
                let income = items.filter(\.isIncome).reduce(0) { $0 + abs($1.amount) }
                let out = items.filter { !$0.isIncome }.reduce(0) { $0 + abs($1.amount) }
                VStack(alignment: .leading, spacing: 5) {
                    Text("Day \(day.formatted(.dateTime.day())) details").font(.caption.bold())
                    dayLine("Income", income, color: SecondaryPalette.green)
                    dayLine("Expense", out, color: .red)
                    dayLine("Net", income - out, color: .primary)
                }.padding(9).background(.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
            }
        }.pocketSecondaryCard(tint: true)
    }

    private func dayLine(_ title: String, _ amount: Double, color: Color) -> some View {
        HStack { Text(title); Spacer(); Text(secondaryMoney(amount, currency)).foregroundStyle(color) }.font(.caption2)
    }

    private var investmentCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Investment Performance", systemImage: "chart.line.uptrend.xyaxis").font(.headline)
            Picker("Investment period", selection: $monthly) {
                Text("Daily").tag(false)
                Text("Monthly").tag(true)
            }.pickerStyle(.segmented)
            let relevant = investmentEntries.filter { Calendar.current.isDate($0.date, equalTo: month, toGranularity: monthly ? .year : .month) }
            if relevant.isEmpty {
                Text("No investment P/L data").font(.subheadline).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 105)
            } else {
                let grouped = Dictionary(grouping: relevant) { Calendar.current.component(monthly ? .month : .day, from: $0.date) }
                ForEach(grouped.keys.sorted(), id: \.self) { period in
                    let total = grouped[period, default: []].reduce(Decimal.zero) { $0 + Decimal($1.minor) } / 100
                    HStack {
                        Text(monthly ? "Month \(period)" : "Day \(period)")
                        Spacer()
                        Text(currency + " " + total.formatted(.number.precision(.fractionLength(2)))).monospacedDigit()
                    }.font(.subheadline)
                }
            }
        }.pocketSecondaryCard(tint: true)
    }

    private func daily(_ date: Date) -> [PocketSecondaryEntry] {
        selectedEntries.filter { Calendar.current.isDate($0.date, inSameDayAs: date) }
    }

    private func advance(_ direction: Int) {
        guard let start = Calendar.current.dateInterval(of: .month, for: month)?.start,
              let next = Calendar.current.date(byAdding: .month, value: direction, to: start) else { return }
        month = next
        day = nil
    }
}



private struct SecondaryBackupFilePanel: View {
    let isRestore: Bool
    var isFlutterMigration = false
    let onSnapshot: () -> Stage1Ledger?
    let onRestore: (Stage1NativeBackup, Stage1Ledger) -> String?

    @State private var document: SecondaryNativeBackupDocument?
    @State private var showExporter = false
    @State private var exportFilename = "Smart-Pocket-Backup"
    @State private var showImporter = false
    @State private var selected: Stage1NativeBackup?
    @State private var expected: Stage1Ledger?
    @State private var summary: Stage1BackupPreview?
    @State private var confirmReplace = false
    @State private var notice: String?

    private var title: String {
        if isFlutterMigration { return "Import Flutter Backup" }
        return isRestore ? "Restore From JSON File" : "Export JSON Backup"
    }

    private func createExport() {
        guard let ledger = onSnapshot() else { notice = "Ledger is unavailable."; return }
        do {
            let backup = Stage1NativeBackup(ledger: ledger)
            exportFilename = "Smart-Pocket-Backup"
            document = SecondaryNativeBackupDocument(data: try backup.encoded())
            summary = try backup.preview()
            showExporter = true
        } catch { notice = "Unable to export this ledger." }
    }

    #if DEBUG
    // The XCTest-only fixture is staged by the real Files exporter. It is
    // never read from a user's ledger and cannot appear in a release build.
    private var allowsSyntheticFlutterFixture: Bool {
        let args = ProcessInfo.processInfo.arguments
        guard args.contains("-stage2g-flutter-fixture"),
              let index = args.firstIndex(of: "-stage1-test-suite"),
              args.indices.contains(index + 1) else { return false }
        return args[index + 1].hasPrefix("Stage2G.")
    }

    private func exportSyntheticFlutterFixture() {
        let json = """
        {"schema_version":2,"exported_at":"2026-12-24T12:00:00Z","uid":"synthetic-test","user":{"settings":{"app_mode":"lazy","lazy_allow_savings_fallback":true}},"collections":{"accounts":[{"id":"cash","data":{"name":"Cash","type":"cash","tag":"DAILY_USE","is_liquid":true,"balance":19.5}},{"id":"saving","data":{"name":"Savings","type":"bank","tag":"SAVINGS","is_liquid":true,"balance":37.5}}],"transactions":[{"id":"expense-1","data":{"type":"expense","amount":5.5,"account_id":"cash","category_id":"food","datetime":{"__ts":1798070400000},"splits":{"cash":3,"saving":2.5},"note":"Fixture Groceries"}},{"id":"transfer-1","data":{"type":"transfer","amount":5,"account_id":"cash","to_account_id":"saving","datetime":{"__ts":1798070400000}}},{"id":"income-1","data":{"type":"income","amount":5,"account_id":"saving","category_id":"salary","datetime":{"__ts":1798070400000}}},{"id":"adjustment-1","data":{"type":"adjustment","amount":-2.5,"account_id":"cash","splits":{"cash":-2.5},"datetime":{"__ts":1798070400000}}}],"categories":[{"id":"food","data":{"name":"Food","type":"expense"}},{"id":"salary","data":{"name":"Salary","type":"income"}}],"budgets":[{"id":"2026-12","data":{"month":"2026-12","amount":200}}],"shortcuts":[{"id":"coffee","data":{"type":"expense","label":"Coffee","amount":3.5,"category_id":"food","use_default_account":false}}],"asset_profiles":[],"investment_pnl_logs":[],"recurring":[],"recurring_plans":[],"recurring_executions":[],"system_notifications":[]}}
        """
        exportFilename = "Smart-Pocket-Flutter-Fixture"
        document = SecondaryNativeBackupDocument(data: Data(json.utf8))
        showExporter = true
    }
    #endif

    private func inspect(_ result: Result<URL, Error>) {
        selected = nil; expected = nil; summary = nil
        do {
            let url = try result.get()
            let backup = try SecondaryNativeBackupDocument.readBackup(at: url, flutter: isFlutterMigration)
            guard let current = onSnapshot() else { notice = "Ledger is unavailable."; return }
            let preview = try backup.preview()
            selected = backup; expected = current; summary = preview; notice = nil
        } catch let issue as Stage1FlutterMigrationError {
            switch issue {
            case .invalid(let field): notice = "Migration stopped: invalid " + field + ". No data was changed."
            case .unsupported(let field): notice = "Migration stopped: " + field + ". No data was changed."
            }
        } catch { notice = "This is not a valid supported JSON backup. No data was changed." }
    }

    private func restore() {
        guard let selected, let expected else { return }
        if let problem = onRestore(selected, expected) { notice = problem }
        else {
            notice = isFlutterMigration ? "Flutter ledger imported. Recurring plans remain paused. Previous ledger retained for recovery." : "Backup restored. The previous ledger was retained for recovery."
            self.selected = nil; self.expected = nil; summary = nil
        }
    }

    private var previewCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let summary {
                Text("Backup preview").font(.headline)
                LabeledContent("Accounts", value: String(summary.accountCount))
                LabeledContent("Transactions", value: String(summary.transactionCount))
                LabeledContent("Total balance", value: ringgit(Int(summary.totalMinor)))
                LabeledContent("Created", value: summary.exportedAt.formatted(date: .abbreviated, time: .shortened))
            }
        }.pocketSecondaryCard()
    }

    var body: some View {
        SecondarySheet(title: title) {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if isRestore {
                        Text(isFlutterMigration ?
                             "Select a Flutter schema 2 JSON backup. Its current balances will be reconciled against the transaction history. Imported recurring plans are paused. Source timezone: " + TimeZone.current.identifier + "." :
                             "Select a native Smart Pocket JSON backup. Review its accounts, transactions and balance before replacing the local ledger. Flutter backups require the separate migration flow.")
                            .foregroundStyle(.secondary).font(.subheadline)
                        Button("Choose JSON File") { showImporter = true }
                            .buttonStyle(.glassProminent)
                            .accessibilityIdentifier("backup.chooseFile")
                        #if DEBUG
                        if isFlutterMigration && allowsSyntheticFlutterFixture {
                            Button("Export synthetic Flutter fixture") { exportSyntheticFlutterFixture() }
                                .buttonStyle(.glass)
                        }
                        #endif

                        if summary != nil { previewCard }
                        if isFlutterMigration, let archive = selected?.ledger.flutterMigrationArchive {
                            VStack(alignment: .leading, spacing: 5) {
                                Text("Source records").font(.headline)
                                ForEach(archive.counts.keys.sorted(), id: \.self) { key in
                                    LabeledContent(key.replacingOccurrences(of: "_", with: " "), value: String(archive.counts[key] ?? 0))
                                }
                                Text("Original source retained. Cloud credentials are not migrated.").font(.caption).foregroundStyle(.secondary)
                            }.pocketSecondaryCard()
                        }
                        if selected != nil {
                            Button("Restore Backup", role: .destructive) { confirmReplace = true }
                                .buttonStyle(.glass).accessibilityIdentifier("backup.restore")
                        }
                    } else {
                        Text("Export a copy of your local ledger, budgets, shortcuts and recurring plans to Files. The file contains financial information; keep it private.")
                            .foregroundStyle(.secondary).font(.subheadline)
                        Button("Export Backup to Files") { createExport() }
                            .buttonStyle(.glassProminent)
                            .accessibilityIdentifier("backup.export")
                        if summary != nil { previewCard }
                    }
                    if let notice { Text(notice).font(.footnote).accessibilityIdentifier("backup.notice") }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(18)
            }
        }
        .fileExporter(isPresented: $showExporter, document: document, contentType: .json, defaultFilename: exportFilename) { result in
            switch result {
            case .success: notice = exportFilename == "Smart-Pocket-Flutter-Fixture" ? "Synthetic Flutter fixture exported." : "Backup exported."
            case .failure: notice = "The backup was not exported."
            }
            document = nil
        }
        .fileImporter(isPresented: $showImporter, allowedContentTypes: [.json]) { result in inspect(result) }
        .alert("Replace the local ledger?", isPresented: $confirmReplace) {
            Button("Replace Ledger", role: .destructive) { restore() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The current ledger will be replaced with the reviewed file. A recovery copy of the current ledger will be retained.")
        }
    }
}

// An explicitly labelled in-memory sandbox, not a login or cloud connection.
// Both fixture ledgers are built here; the actual local ledger is never passed in.
private struct SecondaryCloudFixturePanel: View {
    @State private var service = Stage1FixtureCloudBackupService()
    @State private var session: Stage1CloudSession?
    @State private var ledgers: [String: Stage1Ledger] = [:]
    @State private var knownVersions: [String: Int] = [:]
    @State private var pending: Stage1CloudBackupRecord?
    @State private var message = "No fixture session."
    @State private var online = true
    @State private var confirm = false

    private func choose(_ owner: String) {
        if let session { service.revoke(session: session) }
        session = nil; pending = nil
        do {
            let next = try service.openFixtureSession(ownerID: owner)
            if ledgers[owner] == nil {
                var ledger = Stage1Ledger(accounts: [
                    .init(id: UUID(), name: "Fixture Cash", liquid: true,
                          openingMinor: owner == "fixture-a" ? 12500 : 3400)
                ], entries: [])
                try ledger.initializeCategories()
                try ledger.initializeShortcuts()
                try ledger.initializeBudgets()
                try ledger.initializeRecurrences()
                ledgers[owner] = ledger
            }
            session = next
            message = "Fixture session: " + owner
        } catch { message = "Fixture session could not open." }
    }

    private func report(_ error: Error) {
        switch error as? Stage1CloudBackupError {
        case .offline: message = "Offline: no backup changed."
        case .missing: message = "No backup for this fixture."
        case .conflict: message = "Version conflict: review latest first."
        default: message = "Fixture operation rejected."
        }
    }

    private func upload() {
        guard let session, let local = ledgers[session.ownerID] else { return }
        pending = nil
        do {
            let record = try service.upload(Stage1NativeBackup(ledger: local), session: session,
                operationID: UUID(), expectedVersion: knownVersions[session.ownerID])
            knownVersions[session.ownerID] = record.version
            message = "Fixture backup saved: v" + String(record.version)
        } catch { report(error) }
    }

    private func fetch() {
        guard let session else { return }
        pending = nil
        do {
            let record = try service.latest(session: session)
            guard record.ownerID == session.ownerID else { throw Stage1CloudBackupError.ownerMismatch }
            pending = record; knownVersions[session.ownerID] = record.version
            message = "Fixture backup ready: v" + String(record.version)
        } catch { report(error) }
    }

    private func spend() {
        guard let session, var local = ledgers[session.ownerID],
              let account = local.accounts.first,
              let category = local.categories?.first(where: { $0.kind == .expense }) else { return }
        pending = nil
        do {
            try local.upsert(.init(id: UUID(), title: "Fixture expense", minor: 500, kind: .expense,
                                   accountID: account.id, targetID: nil, category: category.name,
                                   date: .now, categoryID: category.id))
            ledgers[session.ownerID] = local
            message = "Fixture expense recorded."
        } catch { report(error) }
    }

    private func restore() {
        guard let session, let pending, pending.ownerID == session.ownerID else { return }
        do {
            let record = try service.latest(session: session)
            guard record == pending else { throw Stage1CloudBackupError.conflict }
            ledgers[session.ownerID] = try pending.backup.validated().ledger
            message = "Fixture backup restored."
            self.pending = nil
        } catch { self.pending = nil; report(error) }
    }

    var body: some View {
        SecondarySheet(title: "Cloud Backup Sandbox") {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Synthetic sandbox only").font(.headline)
                    Text("No real login, Firebase, network upload or personal ledger access. This in-memory session resets when the panel closes.")
                        .font(.subheadline).foregroundStyle(.secondary)
                    HStack {
                        Button("Fixture A") { choose("fixture-a") }.buttonStyle(.glass)
                        Button("Fixture B") { choose("fixture-b") }.buttonStyle(.glass)
                    }
                    if let session, let local = ledgers[session.ownerID],
                       let total = try? Stage1NativeBackup(ledger: local).preview().totalMinor {
                        Text("Owner: " + session.ownerID).accessibilityIdentifier("cloud.owner")
                        Text(ringgit(Int(total))).font(.title2.bold()).accessibilityIdentifier("cloud.balance")
                        Toggle("Simulated network online", isOn: $online)
                            .onChange(of: online) { _, value in service.online = value; pending = nil }
                        Button("Record fixture RM5 expense") { spend() }.buttonStyle(.glass)
                        Button("Save fixture backup") { upload() }.buttonStyle(.glassProminent)
                        Button("Review latest fixture backup") { fetch() }.buttonStyle(.glass)
                        if let pending, let preview = try? pending.backup.preview() {
                            LabeledContent("Backup balance", value: ringgit(Int(preview.totalMinor)))
                            Button("Restore fixture backup") { confirm = true }.buttonStyle(.glass)
                        }
                        Button("End fixture session") {
                            service.revoke(session: session)
                            self.session = nil; pending = nil; message = "No fixture session."
                        }.buttonStyle(.glass)
                    }
                    Text(message).font(.footnote).accessibilityIdentifier("cloud.message")
                }.frame(maxWidth: .infinity, alignment: .leading).padding(18)
            }
        }
        .alert("Restore synthetic backup?", isPresented: $confirm) {
            Button("Restore") { restore() }
            Button("Cancel", role: .cancel) {}
        } message: { Text("Only this fixture ledger will change.") }
    }
}

struct PocketSettingsScreen: View {
    var currency = "RM"
    var mode: Binding<Bool> = .constant(false)
    var onMode: ((Bool) -> String?)? = nil
    var monthlyBudgetMinor: Int64 = 0
    var onBudget: ((Date, Int64) -> String?)? = nil
    var onBack: (() -> Void)? = nil
    var savingsFallback: Binding<Bool> = .constant(false)
    var categories: Binding<[Stage1Category]> = .constant([])
    var onCategorySave: ((Stage1Category) -> String?)? = nil
    var onCategoryDelete: ((UUID, UUID?) -> String?)? = nil
    var recurringPlans: Binding<[Stage1RecurringPlan]> = .constant([])
    var recurringReceipts: Binding<[Stage1RecurringReceipt]> = .constant([])
    var recurringAccounts: [Stage1Account] = []
    var onRecurringSave: ((Stage1RecurringPlan) -> String?)? = nil
    var onRecurringActive: ((UUID, Bool) -> String?)? = nil
    var onRecurringDelete: ((UUID) -> String?)? = nil
    var onRecurringRun: (() -> String)? = nil
    var onBackupSnapshot: (() -> Stage1Ledger?)? = nil
    var onBackupRestore: ((Stage1NativeBackup, Stage1Ledger) -> String?)? = nil
    var personalMode = false
    var onPersonalSignOut: (() -> Void)? = nil
    var onOpenLiveLedger: (() -> Void)? = nil
    var onUploadIcons: (() async -> String)? = nil
    var onDownloadIcons: (() async -> String)? = nil
    @State private var iconSyncMessage: String?
    @State private var iconSyncBusy = false
    @State private var confirmIconUpload = false

    var profileName: String? = nil
    var onProfileSave: ((String) -> String?)? = nil
    var shared:UnifiedPocketCoordinator?=nil
    @State private var sharedBudgetReview:UnifiedPocketReview?
    @State private var originalSharedBudget:Int64?
    @State private var originalSharedBudgetMonth=Date()
    @State private var localProfileName = "Smart Pocket"
    private var displayName: String { profileName ?? localProfileName }
    @AppStorage("smart-pocket-appearance") private var appearance = PocketAppearance.system
    private var lazy: Bool { mode.wrappedValue }
    private var monthlyBudget: Double { Double(monthlyBudgetMinor) / 100 }
    @State private var budgetError: String?
    @State private var budgetDraft = ""
    @State private var showBudget = false
    @State private var notice: String? = nil
    @State private var path: Route?

    private enum Route: String, Identifiable {
        case profile = "Edit Profile", categories = "Manage Categories"
        case recurring = "Recurring Transactions", mode = "Operating Mode"
        case backupExport = "Export JSON Backup", backupRestore = "Restore From JSON File"
        case flutterImport = "Import Flutter Backup"
        case cloudFixture = "Cloud Backup Sandbox"
        #if SMART_POCKET_FIREBASE_BACKUP
        case flutterCloud = "Flutter Cloud Backup"
        #endif
        var id: String { rawValue }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                SecondaryHeading(title: "Settings", trailing: onBack == nil ? nil : "Back") { onBack?() }
                Button { path = .profile } label: {
                    HStack(spacing: 12) {
                        SecondaryIcon(name: "person.crop.circle.fill")
                        VStack(alignment: .leading, spacing: 4) {
                            Text(displayName).font(.headline)
                            Text(personalMode ? "Personal account" : "Preview account").font(.caption).foregroundStyle(.secondary)
                            Text(lazy ? "Lazy Mode" : "Detailed Mode").font(.caption2.weight(.semibold))
                                .foregroundStyle(SecondaryPalette.indigo)
                        }
                        Spacer()
                        Image(systemName: "pencil").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                    }.pocketSecondaryCard(tint: true)
                }.buttonStyle(.plain).accessibilityIdentifier("settings.profile")
                section("Account Settings") {
                    row("Change Email", "envelope", unavailable: true)
                    Divider()
                    row("Change Password", "lock", unavailable: true)
                    Divider()
                    row("Biometric Authentication", "lock.shield", detail: "Requires a signed build", unavailable: true)
                }
                section("Customize Settings") {
                    row("Manage Categories", "square.grid.2x2", route: .categories)
                    Divider()
                    row("Monthly Budget", "creditcard", detail: shared != nil && shared?.presentation?.budgetMinor == nil ? "Unavailable":secondaryMoney(monthlyBudget, currency)) {
                        guard shared == nil || shared?.presentation?.budgetMinor != nil else {budgetError="Verified monthly budget unavailable.";return}
                        originalSharedBudget=shared?.presentation?.budgetMinor;originalSharedBudgetMonth = .now
                        budgetDraft = (Decimal(monthlyBudgetMinor) / 100).description
                        showBudget = true
                    }
                    Divider()
                    row("Recurring Transactions", "repeat", route: .recurring)
                }
                section("App Settings") {
                    row("Operating Mode", "slider.horizontal.3", detail: lazy ? "Lazy Mode" : "Detailed Mode", route: .mode)
                    Divider()
                    HStack {
                        Text("Allow Savings fallback").accessibilityHidden(true)
                        Spacer()
                        Toggle("Allow Savings fallback", isOn: savingsFallback)
                            .labelsHidden()
                            .accessibilityIdentifier("settings.savingsFallback")
                    }
                    Text("Lazy expenses can use Savings when Daily Use is insufficient.")
                        .font(.caption).foregroundStyle(.secondary)
                    Divider()
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 12) {
                            SecondaryIcon(name: "circle.lefthalf.filled")
                            Text("Appearance").font(.subheadline.weight(.semibold))
                            Spacer()
                        }
                        Picker("Appearance", selection: $appearance) {
                            ForEach(PocketAppearance.allCases) { option in
                                Text(option.title).tag(option)
                            }
                        }.pickerStyle(.segmented).accessibilityIdentifier("settings.appearance")
                        Text("System follows your iPhone settings.").font(.caption).foregroundStyle(.secondary)
                    }
                }
                if personalMode {
                    section("Backup & Sync") {
                        if let onOpenLiveLedger {
                            Button("Open live Flutter ledger", systemImage: "icloud", action: onOpenLiveLedger)
                            Divider()
                        }
                        Text("Personal ledger stored on this device. Flutter cloud backup remains read-only.").font(.caption).foregroundStyle(.secondary)
                        Divider()
                        row("Export JSON Backup", "arrow.down.document", route: .backupExport)
                    }
                    if let onUploadIcons, let onDownloadIcons {
                        section("Custom icon sync") {
                            Text("Only selected custom PNG images are synced, not balances, transactions, names or Flutter backups.").font(.caption).foregroundStyle(.secondary)
                            Button("Upload custom icons", systemImage: "icloud.and.arrow.up") { confirmIconUpload = true }
                                .disabled(iconSyncBusy)
                            Button("Restore missing icons", systemImage: "icloud.and.arrow.down") {
                                iconSyncBusy = true
                                Task { @MainActor in
                                    iconSyncMessage = await onDownloadIcons()
                                    iconSyncBusy = false
                                }
                            }.disabled(iconSyncBusy)
                            if iconSyncBusy { ProgressView() }
                            if let iconSyncMessage { Text(iconSyncMessage).font(.caption) }
                        }
                        .confirmationDialog("Upload local custom icons?", isPresented: $confirmIconUpload, titleVisibility: .visible) {
                            Button("Upload icons") {
                                iconSyncBusy = true
                                Task { @MainActor in
                                    iconSyncMessage = await onUploadIcons()
                                    iconSyncBusy = false
                                }
                            }
                            Button("Cancel", role: .cancel) {}
                        } message: {
                            Text("This updates the cloud copy for the icons you currently use. Local default icons are not uploaded or deleted from the cloud.")
                        }
                    }
                    if onUploadIcons == nil || onDownloadIcons == nil {
                        section("Custom icon sync") {
                            Text("Cloud icon sync has not been enabled for this signed configuration. Custom images stay on this device.").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    section("Account actions") {
                        Button("Sign out", role: .destructive) { onPersonalSignOut?() }.disabled(iconSyncBusy)
                    }
                } else {
                section("Backup & Sync") {
                    row("Cloud Backup Now", "icloud.and.arrow.up", unavailable: true)
                    Divider()
                    row("Cloud Backup Sandbox", "icloud", detail: "Synthetic only", route: .cloudFixture)
                    Divider()
                    row("Export JSON Backup", "arrow.down.document", route: .backupExport)
                    Divider()
                    row("Restore Latest Cloud Backup", "icloud.and.arrow.down", unavailable: true)
                    Divider()
                    row("Restore From JSON File", "arrow.up.document", route: .backupRestore)
                    Divider()
                    row("Import Flutter Backup", "arrow.trianglehead.clockwise", route: .flutterImport)
                    #if SMART_POCKET_FIREBASE_BACKUP
                    if FirebaseFlutterBackupSource.isAvailable {
                        Divider()
                        row("Flutter Cloud Backup", "icloud.and.arrow.down", route: .flutterCloud)
                    }
                    #endif
                }
                section("Account actions") {
                    row("Reset All Data", "trash", unavailable: true)
                    Divider()
                    row("Logout", "rectangle.portrait.and.arrow.right", unavailable: true)
                }
                }
            }.padding(.horizontal, 20).padding(.top, 8).padding(.bottom, 24)
        }
        .alert("Unavailable in Preview", isPresented: Binding(get: { notice != nil }, set: { if !$0 { notice = nil } })) {
            Button("OK") { notice = nil }
        } message: { Text(notice ?? "") }
        .alert("Monthly Budget", isPresented: $showBudget) {
            TextField("Monthly Budget", text: $budgetDraft).keyboardType(.decimalPad)
            Button("Cancel", role: .cancel) {}
            Button("Save") {
                guard let value = parsedBudget else { return }
                if let shared {Task{@MainActor in switch await shared.prepareBudget(month:originalSharedBudgetMonth,minor:value,original:originalSharedBudget){case .success(let review):sharedBudgetReview=review;case .failure(let failure):budgetError=failure.message}}}else{budgetError = onBudget?(.now, value)}
            }.disabled(parsedBudget == nil)
        } message: {
            Text("Enter your monthly spending budget in \(currency).")
        }
        .alert("Unable to save budget", isPresented: Binding(get: { budgetError != nil }, set: { if !$0 { budgetError = nil } })) {
            Button("OK", role: .cancel) { budgetError = nil }
        } message: { Text(budgetError ?? "") }
        .sheet(item:$sharedBudgetReview){review in UnifiedPocketReviewSheet(review:review,onFinish:{budgetError=$0})}
        .sheet(item: $path) { route in
            switch route {
            case .profile:
                SecondaryProfileEditor(name: displayName, onSave: { updated in
                    if let onProfileSave { return onProfileSave(updated) }
                    localProfileName = updated; return nil
                })
            case .categories:
                SecondaryCategoriesEditor(categories: categories, onSave: { category in
                    guard let onCategorySave else { return "Ledger is unavailable." }
                    return onCategorySave(category)
                }, onDelete: { id, replacement in
                    guard let onCategoryDelete else { return "Ledger is unavailable." }
                    return onCategoryDelete(id, replacement)
                },shared:shared)
            case .recurring:
                SecondaryRecurringEditor(
                    plans: recurringPlans, receipts: recurringReceipts, accounts: recurringAccounts, categories: categories.wrappedValue,
                    onSave: { plan in guard let onRecurringSave else { return "Ledger is unavailable." }; return onRecurringSave(plan) },
                    onActive: { id, active in guard let onRecurringActive else { return "Ledger is unavailable." }; return onRecurringActive(id, active) },
                    onDelete: { id in guard let onRecurringDelete else { return "Ledger is unavailable." }; return onRecurringDelete(id) },
                    onRun: { onRecurringRun?() ?? "Ledger is unavailable." },shared:shared)
            case .mode:
                SecondaryModeEditor(lazy: mode, onChange: onMode)
            case .cloudFixture:
                SecondaryCloudFixturePanel()
            #if SMART_POCKET_FIREBASE_BACKUP
            case .flutterCloud:
                FlutterCloudBackupPanel(snapshot: { onBackupSnapshot?() }, restore: { backup, current in
                    guard let onBackupRestore else { return "Ledger is unavailable." }
                    return onBackupRestore(backup, current)
                })
            #endif
            case .backupExport, .backupRestore, .flutterImport:
                SecondaryBackupFilePanel(isRestore: route != .backupExport, isFlutterMigration: route == .flutterImport,
                    onSnapshot: { onBackupSnapshot?() },
                    onRestore: { backup, current in
                        guard let onBackupRestore else { return "Ledger is unavailable." }
                        return onBackupRestore(backup, current)
                    })
            }
        }
    }

    private var parsedBudget: Int64? {
        Stage1Ledger.parseMinor(budgetDraft.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title).font(.subheadline.bold()).accessibilityAddTraits(.isHeader)
            VStack(spacing: 6, content: content).pocketSecondaryCard()
        }
    }

    private func row(_ title: String, _ icon: String, detail: String? = nil, route: Route? = nil, unavailable: Bool = false, action: (() -> Void)? = nil) -> some View {
        Button {
            if unavailable {
                notice = "\(title) is not connected in this simulator preview. No account, device, cloud or backup data was changed."
            } else if let action {
                action()
            } else {
                path = route
            }
        } label: {
            HStack(spacing: 10) {
                SecondaryIcon(name: icon)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.subheadline.weight(.medium))
                    if let detail { Text(detail).font(.caption).foregroundStyle(.secondary) }
                }.foregroundStyle(.primary)
                Spacer()
                Image(systemName: "chevron.right").font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
            }.frame(minHeight: 44).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityIdentifier("settings." + title)
    }
}

private struct SecondaryProfileEditor: View {
    @Environment(\.dismiss) private var dismiss
    let name: String
    let onSave: (String) -> String?
    @State private var draft = ""
    @State private var error: String?
    @FocusState private var focused: Bool

    var body: some View {
        SecondarySheet(title: "Edit Profile", onKeyboardDone: { focused = false }) {
            Form {
                Section("Profile") {
                    TextField("Display Name", text: $draft).textContentType(.nickname).focused($focused)
                }
                if let error { Text(error).foregroundStyle(.red).font(.footnote) }
                Button("Save") {
                    let updated = draft.trimmingCharacters(in: .whitespacesAndNewlines)
                    if let problem = onSave(updated) { error = problem } else { dismiss() }
                }.frame(maxWidth: .infinity).buttonStyle(.glassProminent).tint(SecondaryPalette.indigo)
                    .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || draft.count > 100)
            }.onAppear { draft = name }
        }
    }
}

private struct SecondaryCategoriesEditor: View {
    @Environment(\.dismiss) private var dismiss
    @Binding var categories: [Stage1Category]
    let onSave: (Stage1Category) -> String?
    let onDelete: (UUID, UUID?) -> String?
    var shared:UnifiedPocketCoordinator?=nil
    @State private var search = ""
    @State private var filter = "All"
    @State private var editTarget: Stage1Category?
    @State private var deleteTarget: Stage1Category?
    @State private var error: String?

    private var filtered: [Stage1Category] {
        categories.filter { category in
            (filter == "All" || category.kind.rawValue.lowercased() == filter.lowercased()) &&
            (search.isEmpty || category.name.localizedCaseInsensitiveContains(search))
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Picker("Category type", selection: $filter) {
                        ForEach(["All", "Expense", "Income"], id: \.self) { Text($0).tag($0) }
                    }.pickerStyle(.segmented).accessibilityIdentifier("categories.filter")
                    Text("\(filtered.count) of \(categories.count) categories")
                        .font(.caption).foregroundStyle(.secondary)
                }
                if filtered.isEmpty {
                    ContentUnavailableView("No categories found", systemImage: "magnifyingglass", description: Text("Try a different search or add a category."))
                }
                ForEach([Stage1Kind.expense, Stage1Kind.income], id: \.self) { kind in
                    let matching = filtered.filter { $0.kind == kind }
                    if !matching.isEmpty {
                        Section(kind.rawValue.capitalized) {
                            ForEach(matching) { category in
                                HStack(spacing: 10) {
                                    Button {
                                        editTarget = category
                                    } label: {
                                        HStack(spacing: 12) {
                                            PocketCategoryGlyph(key: category.icon, custom: category.customIconPNG, size: 29)
                                                .frame(width: 44, height: 44)
                                                .background(PocketPalette.lavender, in: RoundedRectangle(cornerRadius: 12))
                                            VStack(alignment: .leading, spacing: 3) {
                                                Text(category.name).font(.body.weight(.medium)).foregroundStyle(.primary)
                                                Text(category.kind.rawValue.capitalized).font(.caption).foregroundStyle(.secondary)
                                            }
                                            Spacer(minLength: 0)
                                        }.contentShape(Rectangle())
                                    }.buttonStyle(.borderless)
                                        .accessibilityLabel("Edit \(category.name)")
                                    Button("Delete \(category.name)", systemImage: "trash") {
                                        deleteTarget = category
                                    }.labelStyle(.iconOnly).buttonStyle(.borderless)
                                        .foregroundStyle(PocketPalette.negative).frame(minWidth: 44, minHeight: 44)
                                    Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary).accessibilityHidden(true)
                                }.padding(.vertical, 2)
                            }
                        }
                    }
                }
            }
            .navigationTitle("Manage Categories")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search categories")
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close", systemImage: "xmark") { dismiss() }.labelStyle(.iconOnly)
                }
                ToolbarItem(placement: .primaryAction) {
                    Button("Add Category", systemImage: "plus") {
                        editTarget = Stage1Category(id: UUID(), name: "", kind: .expense, icon: "tag")
                    }.accessibilityIdentifier("categories.add")
                }
            }
        }
        .sheet(item: $editTarget) { item in
            SecondaryCategoryForm(draft: item, editing: categories.contains(where: { $0.id == item.id }), onSave: onSave,shared:shared)
        }
        .confirmationDialog("Delete category?", isPresented: Binding(get: { deleteTarget != nil }, set: { if !$0 { deleteTarget = nil } }), titleVisibility: .visible, presenting: deleteTarget) { target in
            Button("Delete unused category", role: .destructive) { removeCategory(target.id, replacement: nil) }.disabled(shared != nil)
            ForEach(categories.filter { $0.kind == target.kind && $0.id != target.id }) { replacement in
                Button("Reassign to \(replacement.name) and delete") { removeCategory(target.id, replacement: replacement.id) }.disabled(shared != nil)
            }
            Button("Cancel", role: .cancel) { deleteTarget = nil }
        } message: { target in
            Text(shared != nil ? "Shared destructive category maintenance needs revision-fenced server review and archive semantics. No change can be posted here yet.":"Delete \(target.name)? Existing transactions are preserved. Choose a category of the same type to reassign history.")
        }
        .alert("Category not deleted", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK", role: .cancel) { error = nil }
        } message: { Text(error ?? "") }
    }

    private func removeCategory(_ id: UUID, replacement: UUID?) {
        deleteTarget = nil
        error = onDelete(id, replacement)
    }
}

private struct SecondaryCategoryForm: View {
    @Environment(\.dismiss) private var dismiss
    @State var draft: Stage1Category
    let editing: Bool
    let onSave: (Stage1Category) -> String?
    var shared:UnifiedPocketCoordinator?=nil
    @State private var review:UnifiedPocketReview?
    @State private var reviewing=false
    @State private var originalCategory:Stage1Category?
    @FocusState private var nameFocused: Bool
    @State private var error: String?
    private var iconKeys: [String] {
        let options = PocketCategoryIconCatalog.choices.map { $0.key } + PocketCategoryIconCatalog.brands
        return options.contains(draft.icon) ? options : [draft.icon] + options
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack(spacing: 12) {
                        PocketCategoryGlyph(key: draft.icon, custom: draft.customIconPNG, size: 36)
                            .frame(width: 60, height: 60)
                            .background(PocketPalette.lavender, in: RoundedRectangle(cornerRadius: 16))
                        VStack(alignment: .leading) {
                            Text(draft.name.isEmpty ? "Category preview" : draft.name).font(.headline)
                            Text(draft.kind.rawValue.capitalized).font(.caption).foregroundStyle(.secondary)
                        }
                    }.padding(.vertical, 5)
                    TextField("Category Name", text: $draft.name).focused($nameFocused)
                    Picker("Type", selection: $draft.kind) {
                        Text("Expense").tag(Stage1Kind.expense)
                        Text("Income").tag(Stage1Kind.income)
                    }
                }
                Section("Icon") {
                    NavigationLink {
                        ScrollView {
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 70), spacing: 12)], spacing: 12) {
                                ForEach(iconKeys, id: \.self) { icon in
                                    Button {
                                        draft.icon = icon
                                        draft.customIconPNG = nil
                                    } label: {
                                        VStack(spacing: 6) {
                                            PocketCategoryGlyph(key: icon, size: 28)
                                            Text(PocketCategoryIconCatalog.title(icon)).font(.caption2).foregroundStyle(.primary)
                                                .multilineTextAlignment(.center)
                                        }.frame(maxWidth: .infinity, minHeight: 68)
                                            .background(draft.icon == icon && draft.customIconPNG == nil ? PocketPalette.lavender : Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 10))
                                            .overlay(alignment: .topTrailing) {
                                                if draft.icon == icon && draft.customIconPNG == nil {
                                                    Image(systemName: "checkmark.circle.fill").foregroundStyle(PocketPalette.blue).font(.caption)
                                                }
                                            }
                                    }.buttonStyle(.plain)
                                        .accessibilityLabel(PocketCategoryIconCatalog.title(icon))
                                        .accessibilityAddTraits(draft.icon == icon && draft.customIconPNG == nil ? .isSelected : [])
                                }
                            }.padding(16)
                        }.navigationTitle("Choose an icon").navigationBarTitleDisplayMode(.inline)
                            .background(PocketPalette.canvas)
                    } label: {
                        HStack {
                            Text("Default icon")
                            Spacer()
                            Text(draft.customIconPNG != nil ? "Custom image" : PocketCategoryIconCatalog.title(draft.icon))
                                .foregroundStyle(.secondary)
                        }
                    }
                    PocketIconUpload(title: "Custom category icon", data: $draft.customIconPNG)
                }
            }
            .onAppear{if originalCategory==nil{originalCategory=draft}}
            .navigationTitle(editing ? "Edit category" : "New category")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        nameFocused = false
                        draft.name = draft.name.trimmingCharacters(in: .whitespacesAndNewlines)
                        if let shared {reviewing=true;Task{@MainActor in switch await shared.prepareCategory(draft,editing:editing,original:originalCategory){case .success(let result):review=result;case .failure(let failure):error=failure.message};reviewing=false}}
                        else if let problem = onSave(draft) { error = problem }
                        else { dismiss() }
                    }
                    .disabled(reviewing || draft.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .accessibilityIdentifier("categories.save")
                }
                ToolbarItemGroup(placement: .keyboard) { Spacer(); Button("Done") { nameFocused = false } }
            }
            .sheet(item:$review){review in UnifiedPocketReviewSheet(review:review,onFinish:{problem in if let problem{error=problem}else{dismiss()}})}
            .alert("Category not saved", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button("OK", role: .cancel) { error = nil }
            } message: { Text(error ?? "") }
        }
    }
}

private struct SecondaryRecurringDraft: Identifiable {
    var id: UUID
    var existing: Stage1RecurringPlan?
    init(_ plan: Stage1RecurringPlan? = nil) { id = plan?.id ?? UUID(); existing = plan }
}

private struct SecondaryRecurringEditor: View {
    var plans: Binding<[Stage1RecurringPlan]>
    var receipts: Binding<[Stage1RecurringReceipt]>
    var accounts: [Stage1Account]
    var categories: [Stage1Category]
    var onSave: (Stage1RecurringPlan) -> String?
    var onActive: (UUID, Bool) -> String?
    var onDelete: (UUID) -> String?
    var onRun: () -> String
    var shared:UnifiedPocketCoordinator?=nil
    @State private var review:UnifiedPocketReview?
    @State private var edit: SecondaryRecurringDraft?
    @State private var pendingDelete: Stage1RecurringPlan?
    @State private var notice: String?

    private func failure(for plan: Stage1RecurringPlan) -> String? {
        receipts.wrappedValue.first(where: { $0.planID == plan.id && $0.day == plan.nextDay })?.failure
    }
    private func toggle(_ plan: Stage1RecurringPlan) { if let shared{Task{@MainActor in switch await shared.prepareRecurring(plan,editing:true,activeOverride:!plan.active){case .success(let result):review=result;case .failure(let failure):notice=failure.message}}}else{notice=onActive(plan.id,!plan.active)} }
    private var orderedPlans: [Stage1RecurringPlan] {
        plans.wrappedValue.sorted {
            $0.nextDay == $1.nextDay ? $0.label < $1.label : $0.nextDay < $1.nextDay
        }
    }

    var body: some View {
        SecondarySheet(title: "Recurring Transactions") {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if orderedPlans.isEmpty {
                        ContentUnavailableView("No recurring transactions", systemImage: "repeat")
                    }
                    ForEach(orderedPlans) { plan in
                        SecondaryRecurringRow(plan: plan, account: accounts.first(where: { $0.id == plan.accountID })?.name ?? "Unavailable", failure: failure(for: plan),
                            onEdit: { edit = .init(plan) }, onToggle: { toggle(plan) }, onDelete: { pendingDelete = plan })
                    }
                    Button("Add Recurring Transaction", systemImage: "plus") { edit = .init() }
                        .frame(maxWidth: .infinity).buttonStyle(.glass)
                    Button("Run Due Now") { notice = onRun() }.disabled(shared != nil)
                        .frame(maxWidth: .infinity).buttonStyle(.glassProminent)
                    if let notice { Text(notice).font(.footnote).accessibilityIdentifier("recurring.result") }
                    Text(shared != nil ? "Shared schedules require a trusted server executor. No device execution; historical receipts are not available here yet.":"Due transactions are checked when you open or return to the app. You can also run them now. They use the selected account and never post the same scheduled day twice.")
                        .font(.caption).foregroundStyle(.secondary)
                }.padding(18)
            }
        }
        .sheet(item: $edit) { draft in
            SecondaryRecurringForm(draft: draft, accounts: accounts, categories: categories, onSave: onSave,shared:shared) { edit = nil }
        }
        .sheet(item:$review){review in UnifiedPocketReviewSheet(review:review,onFinish:{notice=$0})}
        .confirmationDialog("Remove recurring plan?", isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }), titleVisibility: .visible, presenting: pendingDelete) { plan in
            Button("Remove Plan", role: .destructive) { notice = onDelete(plan.id); pendingDelete = nil }.disabled(shared != nil)
            Button("Cancel", role: .cancel) { pendingDelete = nil }
        } message: { _ in Text("Existing transactions and execution history will be retained.") }
    }
}

private struct SecondaryRecurringRow: View {
    let plan: Stage1RecurringPlan
    let account: String
    let failure: String?
    let onEdit: () -> Void
    let onToggle: () -> Void
    let onDelete: () -> Void
    private var status: String {
        if plan.nextDay > plan.endDay { return "Completed" }
        if !plan.active { return "Paused" }
        return "Next: " + plan.nextDay
    }
    private var subtitle: String {
        [plan.kind.rawValue, account, "Every \(plan.intervalDays) day(s)"].joined(separator: " · ")
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                SecondaryIcon(name: "repeat")
                VStack(alignment: .leading, spacing: 4) {
                    Text(plan.label).font(.subheadline.bold())
                    Text(subtitle).font(.caption).foregroundStyle(.secondary)
                    Text(status).font(.caption)
                }
                Spacer()
                Text(ringgit(Int(plan.minor))).font(.subheadline.bold()).monospacedDigit()
            }
            if let failure { Label(failure, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.red) }
            HStack {
                Button("Edit", action: onEdit).accessibilityLabel("Edit " + plan.label)
                Spacer()
                Button(plan.active ? "Pause" : "Resume", action: onToggle)
                    .disabled(plan.nextDay > plan.endDay)
                    .accessibilityLabel((plan.active ? "Pause " : "Resume ") + plan.label)
                Spacer()
                Button("Remove", role: .destructive, action: onDelete).accessibilityLabel("Remove " + plan.label)
            }.buttonStyle(.glass)
        }.pocketSecondaryCard(tint: true)
    }
}

private struct SecondaryRecurringForm: View {
    let draft: SecondaryRecurringDraft
    let accounts: [Stage1Account]
    let categories: [Stage1Category]
    let onSave: (Stage1RecurringPlan) -> String?
    let shared:UnifiedPocketCoordinator?
    @State private var review:UnifiedPocketReview?
    @State private var reviewing=false
    let onClose: () -> Void
    @State private var label: String
    @State private var amount: String
    @State private var kind: Stage1Kind
    @State private var accountID: UUID?
    @State private var targetID: UUID?
    @State private var categoryID: UUID?
    @State private var note: String
    @State private var interval: String
    @State private var start: Date
    @State private var end: Date
    @State private var error: String?
    private enum Field: Hashable { case label, amount, note, interval }
    @FocusState private var focused: Field?

    init(draft: SecondaryRecurringDraft, accounts: [Stage1Account], categories: [Stage1Category], onSave: @escaping (Stage1RecurringPlan) -> String?, shared:UnifiedPocketCoordinator?=nil,onClose: @escaping () -> Void) {
        self.draft = draft; self.accounts = accounts; self.categories = categories; self.onSave = onSave; self.onClose = onClose;self.shared=shared
        let existing = draft.existing
        let date = Date()
        var calendar=Calendar(identifier:.gregorian);if shared != nil{calendar.timeZone=TimeZone(identifier:"Asia/Kuala_Lumpur")!}
        _label = State(initialValue: existing?.label ?? "")
        _amount = State(initialValue: existing.map { (Decimal($0.minor) / 100).description } ?? "")
        _kind = State(initialValue: existing?.kind ?? .expense)
        _accountID = State(initialValue: existing?.accountID)
        _targetID = State(initialValue: existing?.targetID)
        _categoryID = State(initialValue: existing?.categoryID)
        _note = State(initialValue: existing?.note ?? "")
        _interval = State(initialValue: String(existing?.intervalDays ?? 30))
        _start = State(initialValue: existing.flatMap { Stage1Ledger.recurringDate($0.startDay,calendar:calendar) } ?? date)
        _end = State(initialValue: existing.flatMap { Stage1Ledger.recurringDate($0.endDay,calendar:calendar) } ?? Calendar.current.date(byAdding: .day, value: 30, to: date) ?? date)
    }
    private var accountOptions: [Stage1Account] {
        accounts.filter { kind != .expense || $0.type.lowercased() != "investment" }
    }
    private var categoryOptions: [Stage1Category] { categories.filter { $0.kind == kind } }
    private var reviewCalendar:Calendar{var c=Calendar(identifier:.gregorian);if shared != nil{c.timeZone=TimeZone(identifier:"Asia/Kuala_Lumpur")!};return c}
    private var draftPlan: Stage1RecurringPlan? {
        let name = label.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, let cents = Stage1Ledger.parseMinor(amount), cents > 0,
              let days = Int(interval), (1...36500).contains(days),
              let accountID, accountOptions.contains(where: { $0.id == accountID }),
              Stage1Ledger.recurringDay(start,calendar:reviewCalendar) <= Stage1Ledger.recurringDay(end,calendar:reviewCalendar) else { return nil }
        if kind == .transfer {
            guard let targetID, targetID != accountID, accounts.contains(where: { $0.id == targetID }) else { return nil }
        } else {
            guard let categoryID, categoryOptions.contains(where: { $0.id == categoryID }) else { return nil }
        }
        let from = Stage1Ledger.recurringDay(start,calendar:reviewCalendar)
        return Stage1RecurringPlan(id: draft.id, label: name, minor: cents, kind: kind, accountID: accountID, targetID: kind == .transfer ? targetID : nil, categoryID: kind == .transfer ? nil : categoryID, note: note, intervalDays: days, startDay: from, endDay: Stage1Ledger.recurringDay(end,calendar:reviewCalendar), nextDay: from)
    }
    private func save(resume:Bool=false) {
        guard var plan = draftPlan else { return }
        if let shared {
            plan.version=draft.existing?.version ?? 1
            plan.active=draft.existing?.active ?? true
            // An inactive plan can only resume through its explicit toggle;
            // editing an inactive plan must not silently reactivate it.
            reviewing=true
            Task{@MainActor in switch await shared.prepareRecurring(plan,editing:draft.existing != nil,activeOverride:resume ? true:nil){case .success(let result):review=result;case .failure(let failure):error=failure.message};reviewing=false}
            return
        }
        if let problem = onSave(plan) { error = problem } else { onClose() }
    }
    private var transactionSection: some View {
        Section("Transaction") {
            TextField("Name", text: $label).focused($focused, equals: .label)
            TextField("Amount (MYR)", text: $amount).keyboardType(.decimalPad).focused($focused, equals: .amount)
            Picker("Type", selection: $kind) {
                Text("Expense").tag(Stage1Kind.expense)
                Text("Income").tag(Stage1Kind.income)
                Text("Transfer").tag(Stage1Kind.transfer)
            }
            TextField("Note (optional)", text: $note).focused($focused, equals: .note)
        }
    }
    private var accountSection: some View {
        Section("Account and category") {
            Picker("Account", selection: $accountID) {
                Text("Select account").tag(Optional<UUID>.none)
                ForEach(accountOptions) { Text($0.name).tag(Optional($0.id)) }
            }.accessibilityIdentifier("recurring.account")
            if kind == .transfer {
                Picker("Destination", selection: $targetID) {
                    Text("Select destination").tag(Optional<UUID>.none)
                    ForEach(accounts.filter { $0.id != accountID }) { Text($0.name).tag(Optional($0.id)) }
                }
            } else {
                Picker("Category", selection: $categoryID) {
                    Text("Select category").tag(Optional<UUID>.none)
                    ForEach(categoryOptions) { Text($0.name).tag(Optional($0.id)) }
                }.accessibilityIdentifier("recurring.category")
            }
        }
    }
    private var scheduleSection: some View {
        Section("Schedule") {
            TextField("Repeat every (days)", text: $interval).keyboardType(.numberPad).focused($focused, equals: .interval)
            DatePicker("Start date", selection: $start, displayedComponents: .date)
            DatePicker("End date", selection: $end, displayedComponents: .date)
            if shared != nil{Text("Business dates: Asia/Kuala_Lumpur").font(.caption)}
        }.environment(\.calendar,reviewCalendar).environment(\.timeZone,reviewCalendar.timeZone)
    }
    var body: some View {
        SecondarySheet(title: draft.existing == nil ? "Add Recurring Transaction" : "Edit Recurring Transaction") {
            Form {
                transactionSection
                accountSection
                scheduleSection
                Button("Save Recurring Plan"){save()}.frame(maxWidth: .infinity)
                    .buttonStyle(.glassProminent).disabled(draftPlan == nil || reviewing)
                if shared != nil,draft.existing?.active==false{Button("Review future-only resume"){save(resume:true)}.disabled(draftPlan==nil || reviewing)}
            }
            .scrollDismissesKeyboard(.interactively)
            .toolbar { ToolbarItemGroup(placement: .keyboard) { Spacer(); Button("Done") { focused = nil } } }
            .sheet(item:$review){review in UnifiedPocketReviewSheet(review:review,onFinish:{problem in if let problem{error=problem}else{onClose()}})}
            .alert("Unable to save recurring plan", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button("OK", role: .cancel) { error = nil }
            } message: { Text(error ?? "") }
        }
    }
}

struct SecondaryModeEditor: View {
    @Binding var lazy: Bool
    var onChange: ((Bool) -> String?)?
    @State private var proposed: Bool?
    @State private var result: String?

    var body: some View {
        SecondarySheet(title: "Operating Mode") {
            VStack(alignment: .leading, spacing: 12) {
                Label(lazy ? "Current: Lazy Mode" : "Current: Detailed Mode", systemImage: "slider.horizontal.3")
                    .font(.subheadline.bold()).foregroundStyle(.white)
                    .padding(13)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(LinearGradient(colors: [.blue, .purple], startPoint: .leading, endPoint: .trailing), in: RoundedRectangle(cornerRadius: 13))
                modeOption(true, title: "Lazy Mode", message: "Quick asset tracking with total balance only", icon: "bolt.fill")
                modeOption(false, title: "Detailed Mode", message: "Manage individual accounts and allocation", icon: "rectangle.3.group")
                Spacer()
            }.padding(18)
        }
        .alert("Operating Mode", isPresented: Binding(get: { result != nil }, set: { if !$0 { result = nil } })) {
            Button("OK") { result = nil }
        } message: { Text(result ?? "") }
        .confirmationDialog("Confirm mode switch", isPresented: Binding(get: { proposed != nil }, set: { if !$0 { proposed = nil } }), titleVisibility: .visible) {
            Button(proposed == true ? "Switch to Lazy Mode" : "Switch to Detailed Mode") {
                if let proposed {
                    if let onChange {
                        result = onChange(proposed) ?? "Switched to \(proposed ? "Lazy" : "Detailed") Mode"
                    } else {
                        lazy = proposed
                    }
                }
                proposed = nil
            }
            Button("Cancel", role: .cancel) { proposed = nil }
        }
    }

    private func modeOption(_ mode: Bool, title: String, message: String, icon: String) -> some View {
        Button { if lazy != mode { proposed = mode } } label: {
            HStack {
                SecondaryIcon(name: icon)
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.subheadline.bold())
                    Text(message).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if lazy == mode {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(SecondaryPalette.indigo)
                }
            }.pocketSecondaryCard(tint: true)
        }.buttonStyle(.plain)
            .accessibilityIdentifier(mode ? "mode.option.lazy" : "mode.option.detailed")
    }
}

