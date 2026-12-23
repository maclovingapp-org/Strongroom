import AppKit
import QuickLook
import StrongroomVault
import SwiftUI
import UniformTypeIdentifiers

extension UTType {
    /// An item dragged inside Strongroom (its vault path), for moving onto folders.
    static let strongroomItem = UTType(exportedAs: "com.macloving.strongroom.item")
}

/// An unlocked vault: top strip, messages, the folder in list or icon view, and the status bar.
struct BrowserView: View {
    @Bindable var session: VaultSession
    @Environment(AppModel.self) private var model
    @FocusState private var searchFocused: Bool
    @FocusState private var listFocused: Bool
    @State private var dropTargeted = false
    @State private var confirmDelete: [VaultPath]?
    @Environment(\.undoManager) private var undoManager

    var body: some View {
        VStack(spacing: 0) {
            BrowserStrip(session: session, searchFocused: $searchFocused)
            Hairline()
            Banners(session: session)
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(dropTargeted ? Palette.selection.opacity(0.5) : Palette.ground)
                .overlay {
                    if dropTargeted {
                        RoundedRectangle(cornerRadius: Radius.panel).strokeBorder(Palette.brass, lineWidth: 2).padding(Space.xs)
                            .allowsHitTesting(false)
                    }
                }
                .onDrop(of: [.fileURL], isTargeted: $dropTargeted) { providers in
                    Task { session.importItems(await DropLoader.urls(providers)) }
                    return true
                }
            Hairline()
            StatusBar(session: session)
        }
        .quickLookPreview($session.previewURL)
        .sheet(item: Binding(get: { session.trashPrompt.map(TrashPrompt.init) }, set: { if $0 == nil { session.trashPrompt = nil } })) { prompt in
            TrashOriginalsSheet(session: session, urls: prompt.urls).environment(\.textScale, model.settings.textSize.scale)
        }
        .sheet(isPresented: $session.showingIntegrity) {
            IntegritySheet(session: session).environment(\.textScale, model.settings.textSize.scale)
        }
        .confirmationDialog(deleteTitle, isPresented: Binding(get: { confirmDelete != nil }, set: { if !$0 { confirmDelete = nil } }),
                            titleVisibility: .visible) {
            Button("Delete", role: .destructive) { if let p = confirmDelete { session.delete(p) }; confirmDelete = nil }
            Button("Cancel", role: .cancel) { confirmDelete = nil }
        } message: {
            Text("Deleted items are removed from the vault straight away. They do not go to the Trash.")
        }
        .onAppear { session.undoManager = undoManager }
        .onChange(of: undoManager) { session.undoManager = undoManager }
        .onReceive(NotificationCenter.default.publisher(for: .strongroomCommand)) { note in
            guard let command = note.object as? BrowserCommand else { return }
            handle(command)
        }
    }

    private var deleteTitle: String {
        guard let p = confirmDelete else { return "" }
        return p.count == 1 ? "Delete “\(p[0].name)” from the vault?" : "Delete \(p.count) items from the vault?"
    }

    @ViewBuilder private var content: some View {
        switch session.loadState {
        case .loading where session.items.isEmpty:
            VStack(spacing: Space.m) {
                SRProgressBar(fraction: 0.3).frame(width: 120).redacted(reason: .placeholder)
                Text("Opening folder…").textStyle(.label).foregroundStyle(Palette.ink2)
            }
        case .failed(let message):
            VStack(alignment: .leading, spacing: Space.m) {
                Notice(tone: .error, text: message)
                HStack {
                    Button("Try Again") { Task { await session.load() } }.buttonStyle(SRButtonStyle())
                    Button("Check Integrity…") { session.checkIntegrity() }.buttonStyle(SRButtonStyle(kind: .quiet))
                }
            }
            .frame(maxWidth: 420)
        default:
            if session.displayedItems.isEmpty {
                emptyState
            } else if model.settings.viewMode == .icons {
                IconGrid(session: session, onDelete: { confirmDelete = $0 })
                    .focused($listFocused)
            } else {
                FileList(session: session, onDelete: { confirmDelete = $0 })
                    .focused($listFocused)
            }
        }
    }

    @ViewBuilder private var emptyState: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            if session.searchResults != nil {
                Text("Nothing called “\(session.searchText)”").textStyle(.heading).foregroundStyle(Palette.ink)
                Text("Strongroom searched the names in this folder and every folder inside it.").textStyle(.body).foregroundStyle(Palette.ink2)
            } else if session.isSearching {
                Text("Searching…").textStyle(.label).foregroundStyle(Palette.ink2)
            } else {
                Text(session.folder.isRoot ? "This vault is empty" : "This folder is empty").textStyle(.heading).foregroundStyle(Palette.ink)
                Text("Drag files and folders here, or use Add Files. They are encrypted as they come in.")
                    .textStyle(.body).foregroundStyle(Palette.ink2).fixedSize(horizontal: false, vertical: true)
                Button("Add Files…") { chooseFilesToAdd() }.buttonStyle(SRButtonStyle(kind: .primary)).padding(.top, Space.s)
            }
        }
        .frame(maxWidth: 380, alignment: .leading)
    }

    private func chooseFilesToAdd() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.prompt = "Add to Vault"
        panel.message = "Files and folders you choose are encrypted into “\(session.folder.isRoot ? session.record.name : session.folder.name)”."
        panel.begin { response in
            guard response == .OK else { return }
            let urls = panel.urls
            MainActor.assumeIsolated { session.importItems(urls) }
        }
    }

    private func chooseExportFolder() {
        let chosen = session.selectedItems
        guard !chosen.isEmpty else { return }
        model.chooseFolder(prompt: "Save Here", message: "Decrypted copies are ordinary files: anyone with access to this folder can read them.") { url in
            session.export(chosen, to: url)
        }
    }

    private func handle(_ command: BrowserCommand) {
        guard model.selectedSession === session else { return }
        switch command {
        case .addFiles: chooseFilesToAdd()
        case .newFolder: session.newFolder()
        case .open: session.openSelection()
        case .quickLook: session.quickLook()
        case .rename: if let p = session.selection.first, session.selection.count == 1 { session.renaming = p }
        case .delete: if !session.selection.isEmpty { confirmDelete = Array(session.selection) }
        case .export: chooseExportFolder()
        case .moveTo: if !session.selection.isEmpty { model.sheet = .moveTo(session.id, Array(session.selection)) }
        case .find: searchFocused = true
        case .selectAll: session.selection = Set(session.displayedItems.map(\.path))
        case .back: session.goBack()
        case .forward: session.goForward()
        case .up: session.goUp()
        }
    }
}

/// Commands from the menu bar to the visible browser.
enum BrowserCommand { case addFiles, newFolder, open, quickLook, rename, delete, export, moveTo, find, selectAll, back, forward, up }

extension Notification.Name {
    static let strongroomCommand = Notification.Name("com.macloving.strongroom.command")
}

@MainActor func sendBrowserCommand(_ c: BrowserCommand) {
    NotificationCenter.default.post(name: .strongroomCommand, object: c)
}

private struct TrashPrompt: Identifiable { let urls: [URL]; var id: String { urls.map(\.path).joined() } }

// MARK: - Strip

private struct BrowserStrip: View {
    @Bindable var session: VaultSession
    var searchFocused: FocusState<Bool>.Binding
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(spacing: Space.xs) {
            GlyphButton(glyph: .chevronLeft, label: "Back") { session.goBack() }.disabled(!session.canGoBack)
            GlyphButton(glyph: .chevronRight, label: "Forward") { session.goForward() }.disabled(!session.canGoForward)
            Breadcrumbs(session: session).padding(.leading, Space.xs)
            Spacer(minLength: Space.s)
            // Full labels when there is room, glyph-only buttons in narrow windows.
            ViewThatFits(in: .horizontal) {
                trailing(compact: false)
                trailing(compact: true)
            }
            .layoutPriority(1)
        }
        .padding(.leading, Space.m)
        .padding(.trailing, Space.l)
        .frame(height: Metrics.stripHeight)
        .background(Palette.ground)
    }
}

extension BrowserStrip {
    @ViewBuilder
    func trailing(compact: Bool) -> some View {
        @Bindable var settings = model.settings
        HStack(spacing: Space.xs) {
            SearchBox(text: $session.searchText, focused: searchFocused)
                .frame(width: compact ? 140 : 210)
            SRSegmented(label: "View", options: [(AppSettings.ViewMode.list, "As List", Glyph.list), (.icons, "As Icons", Glyph.grid)],
                        selection: $settings.viewMode)
            GlyphButton(glyph: .newFolder, label: "New Folder (⇧⌘N)") { session.newFolder() }
            Button { sendBrowserCommand(.addFiles) } label: {
                HStack(spacing: Space.xs) {
                    GlyphView(glyph: .addFiles, size: 14, color: Palette.onBrass)
                    if !compact { Text("Add Files") }
                }
            }
            .buttonStyle(SRButtonStyle(kind: .primary, compact: compact))
            .disabled(session.isBusy)
            .help("Add files and folders (⇧⌘A)")
            .accessibilityLabel("Add Files")
            Button { Task { await model.lock(session.id) } } label: {
                HStack(spacing: Space.xs) {
                    GlyphView(glyph: .lock, size: 14, color: Palette.ink)
                    if !compact { Text("Lock") }
                }
            }
            .buttonStyle(SRButtonStyle(kind: .secondary, compact: compact))
            .help("Lock “\(session.record.name)” (⌘L)")
            .accessibilityLabel("Lock")
        }
        .fixedSize()
    }
}

private struct Breadcrumbs: View {
    let session: VaultSession

    var body: some View {
        let parts = session.folder.components
        HStack(spacing: 2) {
            crumb(session.record.name, path: .root, isLast: parts.isEmpty, wide: true)
            ForEach(parts.indices, id: \.self) { i in
                GlyphView(glyph: .chevronRight, size: 10, color: Palette.ink3)
                crumb(parts[i], path: VaultPath(components: Array(parts[...i])), isLast: i == parts.count - 1, wide: false)
            }
        }
        .lineLimit(1)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Location")
    }

    private func crumb(_ title: String, path: VaultPath, isLast: Bool, wide: Bool) -> some View {
        Button { session.navigate(to: path) } label: {
            Text(title)
                .textStyle(wide ? .heading : (isLast ? .bodyStrong : .label))
                .foregroundStyle(isLast ? Palette.ink : Palette.ink2)
                .truncationMode(.middle)
                .padding(.horizontal, Space.xs)
                .frame(height: 26)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .allowsHitTesting(!(isLast && session.searchResults == nil))
        .dropDestination(for: VaultDragItem.self) { dragged, _ in
            session.move(dragged.map(\.path), to: path)
            return true
        }
    }
}

private struct SearchBox: View {
    @Binding var text: String
    var focused: FocusState<Bool>.Binding

    var body: some View {
        HStack(spacing: Space.xs) {
            GlyphView(glyph: .search, size: 13, color: Palette.ink2)
            TextField("Search by name", text: $text, prompt: Text("Search names").foregroundStyle(Palette.ink3))
                .textFieldStyle(.plain)
                .textStyle(.body)
                .foregroundStyle(Palette.ink)
                .focused(focused)
                .onExitCommand { text = "" }
            if !text.isEmpty {
                Button { text = "" } label: { GlyphView(glyph: .close, size: 10, color: Palette.ink2).frame(width: 16, height: 16) }
                    .buttonStyle(.plain).accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, Space.s)
        .frame(height: Metrics.controlHeight)
        .background(RoundedRectangle(cornerRadius: Radius.control).fill(Palette.field))
        .overlay(RoundedRectangle(cornerRadius: Radius.control)
            .strokeBorder(focused.wrappedValue ? Palette.focus : Palette.control, lineWidth: focused.wrappedValue ? Metrics.focusRing : Metrics.hairline))
    }
}

// MARK: - Banners

private struct Banners: View {
    @Bindable var session: VaultSession
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(spacing: 0) {
            if let error = session.errorMessage {
                banner(tone: .error, text: error) { session.errorMessage = nil }
            }
            if let r = session.resumable {
                HStack(spacing: Space.m) {
                    Notice(tone: .warning, text: "Adding was stopped with \(Format.count(r.journal.completed.count, "file")) done. Resume adds only what is missing.")
                    Spacer()
                    Button("Resume") { session.resumeImport() }.buttonStyle(SRButtonStyle(kind: .primary, compact: true))
                    Button("Discard") { session.discardResumable() }.buttonStyle(SRButtonStyle(kind: .quiet, compact: true))
                }
                .bannerFrame()
            } else if let message = session.message {
                banner(tone: .ok, text: message) { session.message = nil }
            }
            if session.unreadableCount > 0, session.searchResults == nil {
                HStack(spacing: Space.m) {
                    Notice(tone: .warning, text: "\(Format.count(session.unreadableCount, "item")) in this folder can’t be read: the encrypted name is damaged or comes from another vault.")
                    Spacer()
                    Button("Check Integrity…") { session.checkIntegrity() }.buttonStyle(SRButtonStyle(kind: .secondary, compact: true))
                }
                .bannerFrame()
            }
        }
    }

    private func banner(tone: Notice.Tone, text: String, dismiss: @escaping () -> Void) -> some View {
        HStack(spacing: Space.m) {
            Notice(tone: tone, text: text)
            Spacer()
            GlyphButton(glyph: .close, label: "Dismiss", action: dismiss)
        }
        .bannerFrame()
    }
}

private extension View {
    func bannerFrame() -> some View {
        self.padding(.horizontal, Space.l).padding(.vertical, Space.xs + 2)
            .background(Palette.panel)
            .overlay(alignment: .bottom) { Hairline() }
    }
}

// MARK: - Items: shared behaviour

/// What an item carries when dragged inside Strongroom.
struct VaultDragItem: Codable, Transferable {
    let path: VaultPath
    static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(contentType: .strongroomItem)
    }
}

/// Click, ⌘-click and ⇧-click selection, shared by list and grid.
@MainActor
struct SelectionLogic {
    static func click(_ item: VaultItem, session: VaultSession, anchor: inout VaultPath?) {
        let flags = NSEvent.modifierFlags
        let all = session.displayedItems.map(\.path)
        if flags.contains(.command) {
            if session.selection.contains(item.path) { session.selection.remove(item.path) } else { session.selection.insert(item.path) }
            anchor = item.path
        } else if flags.contains(.shift), let a = anchor, let i = all.firstIndex(of: a), let j = all.firstIndex(of: item.path) {
            session.selection = Set(all[min(i, j)...max(i, j)])
        } else {
            session.selection = [item.path]
            anchor = item.path
        }
    }

    /// Arrow keys move the selection; returns whether the key was used.
    static func arrow(_ delta: Int, session: VaultSession, anchor: inout VaultPath?, extend: Bool) -> VaultPath? {
        let all = session.displayedItems.map(\.path)
        guard !all.isEmpty else { return nil }
        let current = anchor.flatMap { all.firstIndex(of: $0) } ?? (delta > 0 ? -1 : all.count)
        let next = max(0, min(all.count - 1, current + delta))
        if extend { session.selection.insert(all[next]) } else { session.selection = [all[next]] }
        anchor = all[next]
        return all[next]
    }
}

/// The right-click menu for items.
struct ItemMenu: View {
    let item: VaultItem
    let session: VaultSession
    let onDelete: ([VaultPath]) -> Void
    @Environment(AppModel.self) private var model

    var body: some View {
        let targets = session.selection.contains(item.path) ? Array(session.selection) : [item.path]
        Button(item.isFolder ? "Open" : "Open in Its App") { session.selection = Set(targets); session.openSelection() }
        if item.kind == .file { Button("Quick Look") { session.selection = [item.path]; session.quickLook() } }
        Divider()
        Button("Rename") { session.selection = [item.path]; session.renaming = item.path }
        Button("Move To…") { model.sheet = .moveTo(session.id, targets) }
        Button("Save Decrypted Copy…") { session.selection = Set(targets); sendBrowserCommand(.export) }
        Divider()
        Button("Delete…") { onDelete(targets) }
    }
}

/// Builds the drag payload: a lazily decrypted file for Finder and other apps, and the vault path for moves.
@MainActor
func dragProvider(for item: VaultItem, session: VaultSession) -> NSItemProvider {
    let provider = NSItemProvider()
    let ext = (item.name as NSString).pathExtension
    let known = item.isFolder ? nil : UTType(filenameExtension: ext)
    let type: UTType = item.isFolder ? .folder : (known ?? .data)
    // The receiver adds the type's extension itself, so a known type's name goes without it ("Will.pdf", not "Will.pdf.pdf").
    provider.suggestedName = known != nil && !ext.isEmpty ? (item.name as NSString).deletingPathExtension : item.name
    provider.registerFileRepresentation(forTypeIdentifier: type.identifier, fileOptions: [], visibility: .all) { completion in
        Task.detached {
            do { completion(try session.dragCopy(of: item), false, nil) }
            catch { completion(nil, false, error) }
        }
        return nil
    }
    if let data = try? JSONEncoder().encode(VaultDragItem(path: item.path)) {
        provider.registerDataRepresentation(forTypeIdentifier: UTType.strongroomItem.identifier, visibility: .ownProcess) { completion in
            completion(data, nil)
            return nil
        }
    }
    return provider
}

@MainActor
enum DropLoader {
    static func urls(_ providers: [NSItemProvider]) async -> [URL] {
        var out: [URL] = []
        for p in providers where p.canLoadObject(ofClass: URL.self) {
            let url: URL? = await withCheckedContinuation { c in
                _ = p.loadObject(ofClass: URL.self) { url, _ in c.resume(returning: url) }
            }
            if let url, url.isFileURL { out.append(url) }
        }
        return out
    }

    static func vaultPaths(_ providers: [NSItemProvider]) async -> [VaultPath] {
        var out: [VaultPath] = []
        for p in providers where p.hasItemConformingToTypeIdentifier(UTType.strongroomItem.identifier) {
            let data: Data? = await withCheckedContinuation { c in
                _ = p.loadDataRepresentation(forTypeIdentifier: UTType.strongroomItem.identifier) { d, _ in c.resume(returning: d) }
            }
            if let data, let item = try? JSONDecoder().decode(VaultDragItem.self, from: data) { out.append(item.path) }
        }
        return out
    }

    /// A drop on a folder: moves Strongroom items, imports files from elsewhere.
    static func dropOnFolder(_ providers: [NSItemProvider], folder: VaultPath, session: VaultSession) {
        Task {
            let moved = await vaultPaths(providers)
            if !moved.isEmpty { session.move(moved, to: folder); return }
            let urls = await urls(providers)
            session.importItems(urls, into: folder)
        }
    }
}

/// The glyph for an item.
func glyph(for item: VaultItem) -> Glyph {
    switch item.kind { case .folder: .folder; case .file: .file; case .symlink: .alias }
}

// MARK: - List

private struct FileList: View {
    @Bindable var session: VaultSession
    let onDelete: ([VaultPath]) -> Void
    @State private var anchor: VaultPath?
    @Environment(\.textScale) private var scale

    var body: some View {
        GeometryReader { geo in
            let wide = geo.size.width > 640
            VStack(spacing: 0) {
                header(wide: wide)
                Hairline()
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(session.displayedItems) { item in
                                FileRow(item: item, session: session, wide: wide, showPath: session.searchResults != nil, onDelete: onDelete) {
                                    SelectionLogic.click(item, session: session, anchor: &anchor)
                                }
                                .id(item.path)
                            }
                        }
                        .padding(.bottom, Space.xl)
                    }
                    .focusable()
                    .focusEffectDisabled()
                    .onKeyPress(.downArrow, phases: .down) { press in
                        if let p = SelectionLogic.arrow(1, session: session, anchor: &anchor, extend: press.modifiers.contains(.shift)) { proxy.scrollTo(p) }
                        return .handled
                    }
                    .onKeyPress(.upArrow, phases: .down) { press in
                        if let p = SelectionLogic.arrow(-1, session: session, anchor: &anchor, extend: press.modifiers.contains(.shift)) { proxy.scrollTo(p) }
                        return .handled
                    }
                    .onKeyPress(.return) {
                        guard session.renaming == nil else { return .ignored }
                        session.openSelection()
                        return .handled
                    }
                    .onKeyPress(.space) { session.quickLook(); return .handled }
                    .onKeyPress(.escape) { session.selection = []; return .handled }
                }
            }
        }
    }

    private func header(wide: Bool) -> some View {
        HStack(spacing: 0) {
            sortButton("Name", .name).frame(maxWidth: .infinity, alignment: .leading).padding(.leading, Space.l + 22)
            if wide { sortButton("Kind", .kind).frame(width: 150 * scale, alignment: .leading) }
            sortButton("Size", .size).frame(width: 90 * scale, alignment: .trailing)
            if wide { sortButton("Modified", .modified).frame(width: 170 * scale, alignment: .leading).padding(.leading, Space.l) }
        }
        .padding(.trailing, Space.l)
        .frame(height: 26)
        .background(Palette.ground)
    }

    private func sortButton(_ title: String, _ key: VaultSession.SortKey) -> some View {
        Button {
            if session.sortKey == key { session.sortAscending.toggle() } else { session.sortKey = key; session.sortAscending = true }
        } label: {
            HStack(spacing: 3) {
                Text(title).textStyle(.caption).foregroundStyle(session.sortKey == key ? Palette.ink : Palette.ink3)
                if session.sortKey == key {
                    GlyphView(glyph: session.sortAscending ? .chevronUp : .chevronDown, size: 9, color: Palette.ink)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Sort by \(title)")
        .accessibilityAddTraits(session.sortKey == key ? .isSelected : [])
    }
}

private struct FileRow: View {
    let item: VaultItem
    @Bindable var session: VaultSession
    let wide: Bool
    let showPath: Bool
    let onDelete: ([VaultPath]) -> Void
    let onClick: () -> Void
    @State private var hovering = false
    @State private var dropTarget = false
    @Environment(\.textScale) private var scale

    private var selected: Bool { session.selection.contains(item.path) }

    var body: some View {
        HStack(spacing: 0) {
            HStack(spacing: Space.s) {
                GlyphView(glyph: glyph(for: item), size: 16, color: item.isFolder ? Palette.brassText : Palette.ink2)
                if session.renaming == item.path {
                    RenameField(item: item, session: session)
                } else {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(item.name).textStyle(.body).foregroundStyle(Palette.ink).lineLimit(1).truncationMode(.middle)
                        if showPath {
                            Text(item.path.parent.isRoot ? session.record.name : item.path.parent.components.joined(separator: " › "))
                                .textStyle(.caption).foregroundStyle(Palette.ink3).lineLimit(1).truncationMode(.middle)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, Space.l)
            if wide {
                Text(VaultSession.kindName(item)).textStyle(.label).foregroundStyle(Palette.ink2).lineLimit(1)
                    .frame(width: 150 * scale, alignment: .leading)
            }
            Text(item.kind == .file ? Format.bytes(item.size) : "—").textStyle(.numeric).foregroundStyle(Palette.ink2)
                .frame(width: 90 * scale, alignment: .trailing)
            if wide {
                Text(item.modified.map { Format.date.string(from: $0) } ?? "—").textStyle(.label).foregroundStyle(Palette.ink2).lineLimit(1)
                    .frame(width: 170 * scale, alignment: .leading).padding(.leading, Space.l)
            }
        }
        .padding(.trailing, Space.l)
        .frame(minHeight: showPath ? 40 : Metrics.rowHeight * max(1, scale * 0.95))
        .background(selected ? Palette.selection : (dropTarget ? Palette.selection.opacity(0.6) : (hovering ? Palette.raised : .clear)))
        .overlay(alignment: .leading) { if selected { Rectangle().fill(Palette.brass).frame(width: Metrics.selectionBar) } }
        .overlay { if dropTarget { Rectangle().strokeBorder(Palette.brass, lineWidth: 2) } }
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture(count: 2) { session.open(item) }
        .onTapGesture { onClick() }
        .onDrag { dragProvider(for: item, session: session) }
        .modifier(FolderDrop(item: item, session: session, targeted: $dropTarget))
        .contextMenu { ItemMenu(item: item, session: session, onDelete: onDelete) }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(item.name), \(VaultSession.kindName(item))\(item.kind == .file ? ", " + Format.bytes(item.size) : "")")
        .accessibilityAddTraits(selected ? [.isSelected, .isButton] : .isButton)
        .accessibilityAction(named: "Open") { session.open(item) }
    }
}

/// Folders accept drops: Strongroom items move into them, files from elsewhere are added to them.
private struct FolderDrop: ViewModifier {
    let item: VaultItem
    let session: VaultSession
    @Binding var targeted: Bool

    func body(content: Content) -> some View {
        if item.isFolder {
            content.onDrop(of: [.strongroomItem, .fileURL], isTargeted: $targeted) { providers in
                DropLoader.dropOnFolder(providers, folder: item.path, session: session)
                return true
            }
        } else {
            content
        }
    }
}

private struct RenameField: View {
    let item: VaultItem
    let session: VaultSession
    @State private var text: String
    @FocusState private var focused: Bool

    init(item: VaultItem, session: VaultSession) {
        self.item = item
        self.session = session
        _text = State(initialValue: item.name)
    }

    var body: some View {
        TextField("Name", text: $text)
            .textFieldStyle(.plain)
            .textStyle(.body)
            .foregroundStyle(Palette.ink)
            .padding(.horizontal, Space.xs)
            .frame(height: 22)
            .background(RoundedRectangle(cornerRadius: 3).fill(Palette.field))
            .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(Palette.focus, lineWidth: Metrics.focusRing))
            .focused($focused)
            .onAppear { focused = true }
            .onSubmit { session.rename(item.path, to: text) }
            .onExitCommand { session.renaming = nil }
            .onChange(of: focused) { _, now in if !now, session.renaming == item.path { session.rename(item.path, to: text) } }
            .accessibilityLabel("New name for \(item.name)")
    }
}

// MARK: - Icons

private struct IconGrid: View {
    @Bindable var session: VaultSession
    let onDelete: ([VaultPath]) -> Void
    @State private var anchor: VaultPath?
    @Environment(\.textScale) private var scale

    var body: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: Metrics.tile * scale, maximum: Metrics.tile * scale * 1.3), spacing: Space.s)],
                      spacing: Space.s) {
                ForEach(session.displayedItems) { item in
                    IconTile(item: item, session: session, onDelete: onDelete) {
                        SelectionLogic.click(item, session: session, anchor: &anchor)
                    }
                }
            }
            .padding(Space.l)
        }
        .focusable()
        .focusEffectDisabled()
        .onKeyPress(.rightArrow) { _ = SelectionLogic.arrow(1, session: session, anchor: &anchor, extend: false); return .handled }
        .onKeyPress(.leftArrow) { _ = SelectionLogic.arrow(-1, session: session, anchor: &anchor, extend: false); return .handled }
        .onKeyPress(.return) {
            guard session.renaming == nil else { return .ignored }
            session.openSelection()
            return .handled
        }
        .onKeyPress(.space) { session.quickLook(); return .handled }
    }
}

private struct IconTile: View {
    let item: VaultItem
    @Bindable var session: VaultSession
    let onDelete: ([VaultPath]) -> Void
    let onClick: () -> Void
    @State private var hovering = false
    @State private var dropTarget = false
    @Environment(\.textScale) private var scale

    private var selected: Bool { session.selection.contains(item.path) }

    var body: some View {
        VStack(spacing: Space.s) {
            ZStack(alignment: .bottom) {
                GlyphView(glyph: glyph(for: item), size: 44, color: item.isFolder ? Palette.brassText : Palette.ink2)
                let ext = (item.name as NSString).pathExtension
                if item.kind == .file, !ext.isEmpty, ext.count <= 5 {
                    Text(ext.uppercased()).textStyle(.caption).foregroundStyle(Palette.ink)
                        .padding(.horizontal, 3).background(Palette.ground).offset(y: -4)
                }
            }
            .frame(height: 50)
            if session.renaming == item.path {
                RenameField(item: item, session: session)
            } else {
                Text(item.name).textStyle(.label).foregroundStyle(Palette.ink)
                    .multilineTextAlignment(.center).lineLimit(2).truncationMode(.middle)
                    .frame(height: 34 * scale, alignment: .top)
            }
            Text(item.kind == .file ? Format.bytes(item.size) : " ").textStyle(.caption).foregroundStyle(Palette.ink3)
        }
        .padding(Space.s)
        .frame(width: Metrics.tile * scale, height: (Metrics.tile + 22) * scale, alignment: .top)
        .background(RoundedRectangle(cornerRadius: Radius.panel).fill(selected || dropTarget ? Palette.selection : (hovering ? Palette.raised : .clear)))
        .overlay(RoundedRectangle(cornerRadius: Radius.panel).strokeBorder(selected || dropTarget ? Palette.brass : .clear, lineWidth: 2))
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture(count: 2) { session.open(item) }
        .onTapGesture { onClick() }
        .onDrag { dragProvider(for: item, session: session) }
        .modifier(FolderDrop(item: item, session: session, targeted: $dropTarget))
        .contextMenu { ItemMenu(item: item, session: session, onDelete: onDelete) }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(item.name), \(VaultSession.kindName(item))")
        .accessibilityAddTraits(selected ? [.isSelected, .isButton] : .isButton)
        .accessibilityAction(named: "Open") { session.open(item) }
    }
}

// MARK: - Status bar

private struct StatusBar: View {
    @Bindable var session: VaultSession
    @State private var showCopies = false

    var body: some View {
        HStack(spacing: Space.m) {
            if let job = session.job {
                JobView(job: job)
            } else {
                Text(summary).textStyle(.label).foregroundStyle(Palette.ink2).lineLimit(1)
                Spacer()
            }
            if !session.workingCopies.copies.isEmpty {
                Button { showCopies.toggle() } label: {
                    HStack(spacing: Space.xs) {
                        GlyphView(glyph: .openExternal, size: 13, color: Palette.brassText)
                        Text(Format.count(session.workingCopies.copies.count, "file") + " open in other apps")
                            .textStyle(.label).foregroundStyle(Palette.brassText)
                    }
                }
                .buttonStyle(SRButtonStyle(kind: .quiet, compact: true))
                .popover(isPresented: $showCopies, arrowEdge: .top) { WorkingCopiesPanel(copies: session.workingCopies) }
            }
        }
        .padding(.horizontal, Space.l)
        .frame(height: 36)
        .background(Palette.panel)
    }

    private var summary: String {
        let shown = session.displayedItems
        var s = session.searchResults != nil ? "\(Format.count(shown.count, "match", "matches"))" : Format.count(shown.count, "item")
        let selected = session.selectedItems
        if !selected.isEmpty {
            let bytes = selected.reduce(Int64(0)) { $0 + $1.size }
            s += " · \(selected.count.formatted()) selected" + (bytes > 0 ? " · \(Format.bytes(bytes))" : "")
        }
        return s
    }
}

private struct JobView: View {
    let job: Job

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { _ in
            HStack(spacing: Space.m) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: Space.s) {
                        Text(job.isCancelling ? "Stopping…" : job.title).textStyle(.label).foregroundStyle(Palette.ink).lineLimit(1)
                        Text(job.detail).textStyle(.caption).foregroundStyle(Palette.ink2).lineLimit(1)
                        if let rate = job.rateText { Text(rate).textStyle(.caption).foregroundStyle(Palette.ink3).lineLimit(1) }
                    }
                    SRProgressBar(fraction: job.fraction)
                }
                Button("Cancel") { job.cancel() }
                    .buttonStyle(SRButtonStyle(kind: .secondary, compact: true))
                    .disabled(job.isCancelling)
                    .keyboardShortcut(".", modifiers: .command)
            }
        }
        .accessibilityElement(children: .contain)
    }
}

private struct WorkingCopiesPanel: View {
    let copies: WorkingCopies

    var body: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            SectionHeading(text: "Open in other apps")
            Text("Each save is encrypted back into the vault. The decrypted copy is removed when you are done, when its app quits, or when the vault locks. The other app may keep its own recent-files list or autosaves.")
                .textStyle(.caption).foregroundStyle(Palette.ink2).fixedSize(horizontal: false, vertical: true)
            ForEach(copies.copies) { copy in
                HStack(spacing: Space.s) {
                    GlyphView(glyph: .file, size: 16, color: Palette.ink2)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(copy.vaultPath.name).textStyle(.bodyStrong).foregroundStyle(Palette.ink).lineLimit(1)
                        Text(detail(copy)).textStyle(.caption).foregroundStyle(copy.error == nil ? Palette.ink3 : Palette.danger).lineLimit(2)
                    }
                    Spacer()
                    Button("Done Editing") { Task { await copies.finish(copy.id) } }
                        .buttonStyle(SRButtonStyle(kind: .secondary, compact: true))
                }
            }
        }
        .padding(Space.l)
        .frame(width: 380)
        .background(Palette.ground)
    }

    private func detail(_ c: WorkingCopies.Copy) -> String {
        if let e = c.error { return e }
        let app = c.appName.map { "In \($0)" } ?? "Open"
        return c.saves == 0 ? "\(app) · no changes saved yet" : "\(app) · saved \(Format.count(c.saves, "time"))"
    }
}
