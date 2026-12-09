import SwiftUI
import UIKit

/// The tab list: a picture of each tab's page, the one on screen outlined.
struct TabsView: View {
    @Environment(Browser.self) private var browser
    @Environment(\.dismiss) private var dismiss
    @State private var closingAll = false

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                    ForEach(browser.tabs) { tab in
                        TabCard(tab: tab, current: tab === browser.tab) {
                            browser.select(tab)
                            dismiss()
                        } close: {
                            browser.close(tab)
                        }
                    }
                }
                .padding(16)
            }
            .background(.page)
            .navigationTitle(Text("Tabs (\(browser.tabs.count))"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("New tab", systemImage: "plus") {
                        browser.newTab()
                        dismiss()
                    }
                    .accessibilityIdentifier("tabs.new")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button("Close all tabs", systemImage: "xmark.square", role: .destructive) { closingAll = true }
                    } label: {
                        Image(systemName: "ellipsis")
                    }
                    .accessibilityLabel(Text("More"))
                    .accessibilityIdentifier("tabs.more")
                }
            }
            .alert("Close all tabs", isPresented: $closingAll) {
                Button("Close all tabs", role: .destructive) {
                    browser.closeAll()
                    dismiss()
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Close all \(browser.tabs.count) tabs? A new tab opens on the start page.")
            }
        }
    }
}

/// A tab in the list: its title and Close over a picture of its page.
private struct TabCard: View {
    let tab: BrowserTab
    let current: Bool
    let open: () -> Void
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 4) {
                Text(verbatim: title)
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
                Spacer(minLength: 4)
                Button("Close tab", systemImage: "xmark", action: close)
                    .labelStyle(.iconOnly)
                    .buttonStyle(.plain)
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.muted)
                    .frame(width: 32, height: 32)
                    .contentShape(.rect)
                    .accessibilityIdentifier("tabs.close")
            }
            .padding(.leading, 12)
            .padding(.trailing, 2)
            Button(action: open) {
                Group {
                    if let picture = tab.picture, !tab.onStart {
                        Image(uiImage: picture)
                            .resizable()
                            .scaledToFill()
                    } else {
                        ZStack {
                            Color.field
                            AppMark(size: 40)
                        }
                    }
                }
                .frame(maxWidth: .infinity)
                .frame(height: 180, alignment: .top)
                .clipped()
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(verbatim: title))
            .accessibilityIdentifier("tabs.tab")
        }
        .background(.surface)
        .clipShape(.rect(cornerRadius: 16))
        .overlay {
            RoundedRectangle(cornerRadius: 16)
                .strokeBorder(current ? Color.tangerine : Color.hairline, lineWidth: current ? 2 : 1)
        }
    }

    private var title: String {
        if tab.onStart { return String(localized: "Start page") }
        if !tab.title.isEmpty { return tab.title }
        return tab.address?.host() ?? tab.address?.absoluteString ?? ""
    }
}

/// The pages visited, newest first, by day; search, remove one or clear all.
struct HistoryView: View {
    @Environment(Browser.self) private var browser
    @Environment(\.dismiss) private var dismiss
    /// Opens a page in the tab on screen.
    let open: (String) -> Void
    @State private var query = ""
    @State private var clearing = false

    init(open: @escaping (String) -> Void) {
        self.open = open
    }

    private struct Day: Identifiable {
        let id: Date
        var visits: [Visit]

        var name: String {
            if Calendar.current.isDateInToday(id) { return String(localized: "Today") }
            if Calendar.current.isDateInYesterday(id) { return String(localized: "Yesterday") }
            return id.formatted(date: .complete, time: .omitted)
        }
    }

    private var days: [Day] {
        var days: [Day] = []
        for visit in History.search(browser.history, query) {
            let day = Calendar.current.startOfDay(for: visit.at)
            if days.last?.id == day {
                days[days.count - 1].visits.append(visit)
            } else {
                days.append(Day(id: day, visits: [visit]))
            }
        }
        return days
    }

    var body: some View {
        NavigationStack {
            List {
                ForEach(days) { day in
                    Section {
                        ForEach(day.visits, id: \.self) { visit in
                            Button {
                                open(visit.url)
                                dismiss()
                            } label: {
                                VisitRow(visit: visit)
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("history.visit")
                            .listRowBackground(Color.surface)
                            .swipeActions {
                                Button("Remove from history", systemImage: "trash", role: .destructive) {
                                    browser.forget(visit.url)
                                }
                            }
                            .contextMenu {
                                Button("Open in new tab", systemImage: "plus.square.on.square") {
                                    browser.newTab(URL(string: visit.url))
                                    dismiss()
                                }
                                Button("Copy link", systemImage: "doc.on.doc") {
                                    UIPasteboard.general.string = visit.url
                                }
                                Button("Remove from history", systemImage: "trash", role: .destructive) {
                                    browser.forget(visit.url)
                                }
                            }
                        }
                    } header: {
                        Text(verbatim: day.name)
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(.page)
            .overlay {
                if browser.history.isEmpty {
                    ContentUnavailableView {
                        Label("History", systemImage: "clock.arrow.circlepath")
                    } description: {
                        Text("No history yet. Pages you visit show up here, so you can go back to them.")
                    }
                } else if days.isEmpty {
                    ContentUnavailableView.search(text: query)
                }
            }
            .searchable(text: $query)
            .navigationTitle("History")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
                ToolbarItem(placement: .topBarLeading) {
                    Button("Clear all") { clearing = true }
                        .disabled(browser.history.isEmpty)
                }
            }
            .alert("Clear history", isPresented: $clearing) {
                Button("Clear all", role: .destructive) { browser.clearHistory() }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Remove every page from the browser history?")
            }
        }
    }
}

/// A visited page: its title and its site.
struct VisitRow: View {
    let visit: Visit

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "clock")
                .foregroundStyle(.faint)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: visit.title.isEmpty ? visit.url : visit.title)
                    .font(.subheadline)
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Text(verbatim: URL(string: visit.url)?.host() ?? visit.url)
                    .font(.caption)
                    .foregroundStyle(.muted)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .frame(minHeight: 44)
        .contentShape(.rect)
    }
}

/// A start-page site being added or changed.
struct SiteEdit: Identifiable {
    let id = UUID()
    /// The site being changed; nil adds one.
    var old: Site?
    var name: String
    var address: String
    /// Add to start page, from the menu: says so when saved.
    var fromPage = false
}

/// Add site and Edit site: a name and a web address.
struct SiteForm: View {
    @Environment(Browser.self) private var browser
    @Environment(\.dismiss) private var dismiss
    let edit: SiteEdit
    @State private var name: String
    @State private var address: String
    /// Save was tapped with an address that isn't one.
    @State private var tried = false

    init(edit: SiteEdit) {
        self.edit = edit
        _name = State(initialValue: edit.name)
        _address = State(initialValue: edit.address)
    }

    private var title: LocalizedStringKey { edit.old == nil ? "Add site" : "Edit site" }

    var body: some View {
        NavigationStack {
            Form {
                TextField("Name", text: $name)
                    .accessibilityIdentifier("site.name")
                Section {
                    TextField("Web address", text: $address)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .submitLabel(.done)
                        .onSubmit(save)
                        .accessibilityIdentifier("site.address")
                } footer: {
                    if tried, Sites.address(address) == nil {
                        Text("Enter a web address like example.com")
                            .foregroundStyle(.statusRed)
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(.page)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save)
                        .accessibilityIdentifier("site.save")
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func save() {
        guard let url = Sites.address(address) else {
            tried = true
            return
        }
        let typed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let site = Site(name: typed.isEmpty ? Sites.defaultName(url.absoluteString) : typed, url: url.absoluteString)
        if let old = edit.old {
            browser.replace(old, with: site)
        } else {
            browser.addSite(site)
        }
        if edit.fromPage { browser.toast = Browser.Toast(text: String(localized: "Added to the start page")) }
        dismiss()
    }
}
