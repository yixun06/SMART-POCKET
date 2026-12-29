import SwiftUI

/// An editor selection is local draft state: pushing, searching and going back
/// never writes to the ledger. Commit only from the parent editor's Save.
struct PocketEditorChoice: Identifiable {
    let id: String
    let title: String
    let group: String
    let provider: String
    let type: String
    let logo: Data?
    var glyph: String? = nil
    var testName: String? = nil

    static func account(_ a: Stage1Account) -> Self {
        Self(id: a.id.uuidString, title: a.name, group: a.type, provider: a.provider, type: a.type, logo: a.providerLogoPNG)
    }
    static func category(_ c: Stage1Category) -> Self {
        Self(id: c.id.uuidString, title: c.name, group: c.kind.rawValue, provider: "", type: c.kind.rawValue, logo: c.customIconPNG, glyph: c.icon, testName: c.name)
    }
}

struct PocketEditorPicker: View {
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    let title: String
    let prompt: String
    let options: [PocketEditorChoice]
    let selectedID: String
    let prefix: String
    let select: (PocketEditorChoice) -> Void

    private var visibleGroups: [(key: String, rows: [PocketEditorChoice])] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let visible = options.filter { row in
            term.isEmpty || [row.title, row.provider, row.type].contains { $0.localizedCaseInsensitiveContains(term) }
        }
        return Dictionary(grouping: visible, by: \.group)
            .map { (key: $0.key, rows: $0.value.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }) }
            .sorted { $0.key.localizedStandardCompare($1.key) == .orderedAscending }
    }
    var body: some View {
        let groups = visibleGroups
        List {
            ForEach(groups, id: \.key) { group in
                Section(group.key) {
                    ForEach(group.rows) { option in
                        Button {
                            select(option)
                            dismiss()
                        } label: {
                            HStack(spacing: 12) {
                                if let glyph = option.glyph {
                                    PocketCategoryGlyph(key: glyph, custom: option.logo)
                                        .frame(width: 36, height: 36)
                                } else {
                                    PocketProviderAvatar(provider: option.provider, type: option.type, custom: option.logo)
                                }
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(option.title).foregroundStyle(.primary)
                                    if !option.provider.isEmpty && option.title != option.provider {
                                        Text(option.provider).font(.footnote).foregroundStyle(.secondary)
                                    }
                                }.fixedSize(horizontal: false, vertical: true)
                                Spacer(minLength: 8)
                                if option.id == selectedID {
                                    Image(systemName: "checkmark").foregroundStyle(.tint).accessibilityHidden(true)
                                }
                            }
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                        }.buttonStyle(.plain)
                        .accessibilityLabel(option.title)
                        .accessibilityAddTraits(option.id == selectedID ? .isSelected : [])
                        .accessibilityIdentifier(prefix + (option.testName ?? option.id))
                    }
                }
            }
        }
        .overlay { if groups.isEmpty { ContentUnavailableView.search(text: query) } }
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: Text(prompt))
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(Color(uiColor: .systemGroupedBackground), for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
    }
}

/// Segments are convenient at ordinary text sizes; a native menu keeps every
/// option readable and selectable at accessibility sizes.
struct PocketEditorAdaptivePicker: ViewModifier {
    @Environment(\.dynamicTypeSize) private var size
    @ViewBuilder func body(content: Content) -> some View {
        if size.isAccessibilitySize { content.pickerStyle(.menu) }
        else { content.pickerStyle(.segmented) }
    }
}

/// Standard full-list entry point inside a Form. The current value wraps below
/// the field label when larger type makes a single row too narrow.
struct PocketChoiceLink: View {
    let title: String
    let options: [PocketEditorChoice]
    let selected: UUID?
    let identifier: String
    let set: (UUID?) -> Void
    var allowClear = true

    @ViewBuilder var body: some View {
        let current = options.first { $0.id == selected?.uuidString }
        PocketBoundedChoice {
            PocketEditorPicker(title: title, prompt: "Search " + title.lowercased(), options: options,
                               selectedID: selected?.uuidString ?? "", prefix: identifier + ".option.") { option in
                if let id = UUID(uuidString: option.id) { set(id) }
            }
            .toolbar {
                if allowClear && selected != nil {
                    ToolbarItem(placement: .primaryAction) { PocketChoiceClear { set(nil) } }
                }
            }
        } label: {
            ViewThatFits(in: .horizontal) {
                HStack { Text(title); Spacer(minLength: 12); Text(current?.title ?? "Select").foregroundStyle(.secondary) }
                VStack(alignment: .leading) { Text(title); Text(current?.title ?? "Select").foregroundStyle(.secondary) }
            }.frame(minHeight: 44)
        }.accessibilityIdentifier(identifier)
    }
}
private struct PocketChoiceClear: View {
    @Environment(\.dismiss) private var dismiss
    let clear: () -> Void
    var body: some View { Button("Clear") { clear(); dismiss() } }
}

/// The list scrolls inside one detent. Adding accounts never grows the sheet.
/// Respect the device's available height (e.g. smaller screens or keyboard)
/// while capping its height on large devices.
struct PocketPickerHeight: CustomPresentationDetent {
    static func height(in context: Context) -> CGFloat? {
        min(context.dynamicTypeSize.isAccessibilitySize ? 600 : 500,
            context.maxDetentValue * (context.dynamicTypeSize.isAccessibilitySize ? 0.76 : 0.65))
    }
}
struct PocketPickerViewport<Content: View>: View {
    @Environment(\.dismiss) private var dismiss
    @ViewBuilder let content: Content
    var body: some View {
        NavigationStack {
            content.toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
            }
        }
        .presentationDetents([.custom(PocketPickerHeight.self)])
        .presentationContentInteraction(.scrolls)
        .presentationCompactAdaptation(.sheet)
        .presentationDragIndicator(.visible)
    }
}
struct PocketBoundedChoice<Destination: View, Label: View>: View {
    @State private var open = false
    @ViewBuilder let destination: () -> Destination
    @ViewBuilder let label: () -> Label
    var body: some View {
        Button { open = true } label: { label() }
            .sheet(isPresented: $open) { PocketPickerViewport { destination() } }
    }
}
struct PocketFormAction {
    var title = "Save"
    let identifier: String
    let valid: Bool
    let perform: () -> Void
}
private enum PocketDraftPrompt { case save, cancel }

/// Only the affirmative alert callback can invoke perform/cancel; the first
/// tap only sets presentation state. The editor cannot be swiped away.
struct PocketDraftActions: ViewModifier {
    @State private var prompt: PocketDraftPrompt?
    let action: PocketFormAction?
    let cancel: () -> Void

    @ViewBuilder func body(content: Content) -> some View {
        if let action {
            content
                .interactiveDismissDisabled()
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { prompt = .cancel }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button(action.title) { prompt = .save }
                            .disabled(!action.valid)
                            .accessibilityIdentifier(action.identifier)
                    }
                }
                .alert(prompt == .cancel ? "Discard this draft?" :
                    (action.title == "Review" ? "Review this update?" : "Save this draft?"),
                    isPresented: Binding(get: { prompt != nil }, set: { if !$0 { prompt = nil } }),
                    presenting: prompt) { intent in
                        if intent == .cancel {
                            Button("Discard Changes", role: .destructive, action: cancel)
                        } else {
                            Button(action.title == "Review" ? "Continue to Review" : "Confirm Save") {
                                if action.valid { action.perform() }
                            }
                        }
                        Button("Keep Editing", role: .cancel) {}
                    } message: { intent in
                        if intent == .cancel { Text("Close this editor without saving your changes.") }
                        else if action.title == "Review" { Text("Continue to the investment update review. No value has been changed.") }
                        else { Text("Confirm to submit this edit. Keep Editing leaves it unchanged.") }
                    }
        } else { content }
    }
}
