import SwiftUI
import AppKit
import ImageIO
import UniformTypeIdentifiers

private let fileKeys: Set<URLResourceKey> = [.isDirectoryKey, .contentTypeKey, .isPackageKey, .contentModificationDateKey, .creationDateKey]

private func contents(_ folder: URL) throws -> [URL] {
    try FileManager.default.contentsOfDirectory(
        at: folder, includingPropertiesForKeys: Array(fileKeys), options: [.skipsHiddenFiles]
    ).sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
}

private func subfolders(_ folder: URL) -> [URL] {
    (try? contents(folder))?.filter {
        let info = try? $0.resourceValues(forKeys: fileKeys)
        return info?.isDirectory == true && info?.isPackage != true
    } ?? []
}

private enum Thumbnails {
    private static let memory = NSCache<NSString, CGImage>()
    private static let queue = OperationQueue()
    private static let disk = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("com.feile.ImageManager/thumbnails", isDirectory: true)

    static func prepare() {
        memory.totalCostLimit = 48 * 1024 * 1024
        queue.maxConcurrentOperationCount = 4
        try? FileManager.default.createDirectory(at: disk, withIntermediateDirectories: true)
    }

    static func load(_ url: URL, pixels: Int) async -> CGImage? {
        await withCheckedContinuation { continuation in
            queue.addOperation {
                continuation.resume(returning: render(url, pixels: pixels))
            }
        }
    }

    private static func render(_ url: URL, pixels: Int) -> CGImage? {
        let metadata = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
        let key = "\(url.path)|\(metadata?.fileSize ?? 0)|\(metadata?.contentModificationDate?.timeIntervalSinceReferenceDate ?? 0)|\(pixels)"
        if let cached = memory.object(forKey: key as NSString) { return cached }
        let diskURL = disk.appendingPathComponent(cacheName(key) + ".png")
        if pixels <= 400,
           let source = CGImageSourceCreateWithURL(diskURL as CFURL, nil),
           let cached = CGImageSourceCreateImageAtIndex(source, 0, nil) {
            memory.setObject(cached, forKey: key as NSString, cost: cached.bytesPerRow * cached.height)
            return cached
        }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [
            kCGImageSourceShouldCache: false
        ] as CFDictionary),
        let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: pixels
        ] as CFDictionary) else { return nil }

        if pixels <= 400 {
            memory.setObject(image, forKey: key as NSString, cost: image.bytesPerRow * image.height)
            let data = NSMutableData()
            if let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) {
                CGImageDestinationAddImage(destination, image, nil)
                if CGImageDestinationFinalize(destination) {
                    try? (data as Data).write(to: diskURL, options: .atomic)
                }
            }
        }
        return image
    }

    private static func cacheName(_ key: String) -> String {
        var hash: UInt64 = 14695981039346656037
        for byte in key.utf8 {
            hash = (hash ^ UInt64(byte)) &* 1099511628211
        }
        return String(hash, radix: 16)
    }
}

struct FolderRow<Menu: View>: View {
    let url: URL
    @Binding var selection: URL?
    let revision: Int
    var title: String?
    var icon = "folder"
    @ViewBuilder let menu: (URL) -> Menu
    @State private var expanded = false
    @State private var children: [URL] = []

    var body: some View {
        DisclosureGroup(isExpanded: $expanded) {
            ForEach(children, id: \.self) { child in
                FolderRow(url: child, selection: $selection, revision: revision, menu: menu)
            }
        } label: {
            Button {
                selection = url
            } label: {
                Label(title ?? url.lastPathComponent, systemImage: icon)
                    .lineLimit(1)
                    .foregroundStyle(selection == url ? Color.accentColor : Color.primary)
            }
            .buttonStyle(.plain)
            .help(url.path)
            .contextMenu { menu(url) }
        }
        .onChange(of: revision) { _, _ in
            if expanded { children = subfolders(url) }
        }
        .onChange(of: expanded) { _, isExpanded in
            if isExpanded { children = subfolders(url) }
        }
    }
}

struct Picture: View {
    let url: URL
    let pixels: Int
    @State private var image: NSImage?
    @State private var loaded = false

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image).resizable().scaledToFit()
            } else if loaded {
                Image(systemName: "photo").foregroundStyle(.secondary)
            } else {
                ProgressView().controlSize(.small)
            }
        }
        .task(id: url) {
            image = nil
            loaded = false
            let result = await Thumbnails.load(url, pixels: pixels)
            guard !Task.isCancelled else { return }
            image = result.map { NSImage(cgImage: $0, size: .zero) }
            loaded = true
        }
    }
}

private enum SidebarPage: String, CaseIterable {
    case folders = "文件夹"
    case favorites = "收藏夹"
}

private enum BrowserFilter: String, CaseIterable {
    case all = "全部"
    case images = "图片"
    case folders = "文件夹"
}

private enum BrowserSort: String, CaseIterable {
    case name = "名称"
    case modified = "修改日期"
    case created = "创建日期"
}

private struct BrowserItem: Identifiable {
    let url: URL
    let isFolder: Bool
    let modified: Date
    let created: Date

    var id: URL { url }
    var name: String { url.lastPathComponent }
}

struct Workspace: View {
    let slot: String
    @AppStorage private var rootPath: String
    @AppStorage private var folderPath: String
    @AppStorage private var cardWidth: Double
    @State private var folder: URL?
    @AppStorage private var showPreview: Bool
    @State private var items: [BrowserItem] = []
    @State private var results: [BrowserItem] = []
    @State private var selection: BrowserItem?
    @State private var selectedIDs: Set<URL> = []
    @State private var selectionAnchor: URL?
    @State private var tileBounds: [URL: CGRect] = [:]
    @State private var selectionBox: CGRect?
    @State private var gridActivated = false
    @State private var sidebarPage: SidebarPage = .folders
    @State private var filter: BrowserFilter = .all
    @State private var sort: BrowserSort = .modified
    @State private var descending = true
    @State private var address = ""
    @State private var backHistory: [URL] = []
    @State private var forwardHistory: [URL] = []
    @State private var historyNavigation = false
    @State private var layoutRevision = 0
    @State private var search = ""
    @State private var preview: URL?
    @State private var errorMessage: String?
    @State private var revision = 0
    @State private var treeRevision = 0
    @State private var shortcuts: [String] = []
    @State private var volumes: [URL] = []
    @State private var placesExpanded = true
    @State private var volumesExpanded = true
    @State private var favorites: [String] = []
    @State private var renameTarget: URL?
    @State private var renameText = ""
    @State private var showRename = false
    @State private var operationError: String?
    @State private var isPasting = false
    @Environment(\.appearsActive) private var appearsActive

    private static let preferences = UserDefaults(suiteName: "com.feile.ImageManager") ?? .standard

    init(slot: String) {
        self.slot = slot
        let preferences = Self.preferences
        _rootPath = AppStorage(wrappedValue: "", "root.\(slot)", store: preferences)
        _folderPath = AppStorage(wrappedValue: "", "folder.\(slot)", store: preferences)
        _cardWidth = AppStorage(wrappedValue: 170, "width.\(slot)", store: preferences)
        _showPreview = AppStorage(wrappedValue: true, "showPreview.\(slot)", store: preferences)
    }

    var body: some View {
        VStack(spacing: 0) {
            navigationBar
            Divider()
            HSplitView {
                sidebar
                    .frame(minWidth: 114, idealWidth: 192, maxHeight: .infinity)
                browser
                    .frame(minWidth: 230, idealWidth: 550, maxHeight: .infinity)
                if showPreview {
                    previewPane
                        .frame(minWidth: 190, idealWidth: 440, maxHeight: .infinity)
                }
            }
            .id(layoutRevision)
            Divider()
            statusBar
        }
        .frame(minWidth: 660, minHeight: 410)
        .navigationTitle("FEILE 图片管理器 · \(slot) · 主图浏览")
        .onAppear {
            loadSavedFolders()
            loadVolumes()
            if !rootPath.isEmpty {
                folder = URL(fileURLWithPath: folderPath.isEmpty ? rootPath : folderPath)
            }
        }
        .onChange(of: folder) { previous, selected in
            if !historyNavigation, let previous {
                backHistory.append(previous)
                forwardHistory.removeAll()
            }
            historyNavigation = false
            folderPath = selected?.path ?? ""
            address = folderPath
            selection = nil
            selectedIDs = []
            selectionAnchor = nil
            selectionBox = nil
            reload()
        }
        .onChange(of: search) { _, _ in applySearch() }
        .onChange(of: filter) { _, _ in applySearch() }
        .onChange(of: sort) { _, _ in applySearch() }
        .onChange(of: descending) { _, _ in applySearch() }
        .onChange(of: appearsActive) { _, active in
            if active {
                loadSavedFolders()
                loadVolumes()
            }
        }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didMountNotification)) { _ in
            loadVolumes()
        }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didUnmountNotification)) { _ in
            loadVolumes()
        }
        .alert("重命名", isPresented: $showRename, presenting: renameTarget) { url in
            TextField("名称", text: $renameText)
            Button("取消", role: .cancel) {}
            Button("重命名") { rename(url) }
        } message: { url in
            Text(url.lastPathComponent)
        }
        .alert("文件操作失败", isPresented: Binding(
            get: { operationError != nil },
            set: { if !$0 { operationError = nil } }
        )) {
            Button("好", role: .cancel) {}
        } message: {
            Text(operationError ?? "")
        }
        .sheet(isPresented: Binding(get: { preview != nil }, set: { if !$0 { preview = nil } })) {
            if let preview {
                VStack {
                    Picture(url: preview, pixels: 2048)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    HStack {
                        Button("上一张", systemImage: "chevron.left") { movePreview(-1) }
                            .keyboardShortcut(.leftArrow, modifiers: [])
                        Text(preview.lastPathComponent).lineLimit(1)
                            .frame(maxWidth: .infinity)
                        Button("下一张", systemImage: "chevron.right") { movePreview(1) }
                            .keyboardShortcut(.rightArrow, modifiers: [])
                        Button("关闭") { self.preview = nil }.keyboardShortcut(.cancelAction)
                    }
                }
                .padding(16)
                .frame(minWidth: 650, minHeight: 460)
            }
        }
    }

    private var navigationBar: some View {
        HStack(spacing: 9) {
            Button("后退", systemImage: "arrow.left") { navigate(back: true) }
                .labelStyle(.iconOnly).disabled(backHistory.isEmpty)
            Button("上一级", systemImage: "arrow.up") {
                if let folder { openSavedFolder(folder.deletingLastPathComponent()) }
            }
            .labelStyle(.iconOnly).disabled(folder == nil || folder?.path == "/")
            Button("前进", systemImage: "arrow.right") { navigate(back: false) }
                .labelStyle(.iconOnly).disabled(forwardHistory.isEmpty)
            Button("刷新", systemImage: "arrow.clockwise") { refreshFiles() }
                .labelStyle(.iconOnly).keyboardShortcut("r").disabled(folder == nil)
            TextField("文件夹路径", text: $address)
                .textFieldStyle(.roundedBorder)
                .onSubmit { openAddress() }
            Button("打开文件夹", action: chooseFolder).keyboardShortcut("o")
            Button("默认布局") {
                showPreview = true
                sidebarPage = .folders
                layoutRevision += 1
            }
            Toggle("预览", isOn: $showPreview).toggleStyle(.button)
        }
        .controlSize(.small)
        .padding(8)
        .background(Color(nsColor: .controlBackgroundColor))
    }

    private var sidebar: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                ForEach(SidebarPage.allCases, id: \.self) { page in
                    Button {
                        sidebarPage = page
                    } label: {
                        Text(page.rawValue)
                            .font(.callout)
                            .fixedSize()
                            .rotationEffect(.degrees(-90))
                            .frame(width: 32, height: 76)
                            .contentShape(Rectangle())
                            .background(sidebarPage == page ? Color.accentColor.opacity(0.16) : .clear)
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(sidebarPage == page ? .isSelected : [])
                    Divider()
                }
                Spacer(minLength: 0)
            }
            .frame(width: 32)
            .background(Color(nsColor: .controlBackgroundColor))
            Divider()
            List {
                switch sidebarPage {
                case .folders:
                    directoryTree
                case .favorites:
                    Button("添加文件夹", systemImage: "plus") {
                        if let directory = chooseDirectory() {
                            changeSavedFolder(directory, key: "favorites", add: true)
                        }
                    }
                    .buttonStyle(.plain)
                    savedSection("收藏夹", paths: favorites, key: "favorites", icon: "star")
                }
            }
            .listStyle(.sidebar)
        }
        .background(Color(nsColor: .underPageBackgroundColor))
    }

    private var defaultPlaces: [(url: URL, title: String)] {
        let directories: [(FileManager.SearchPathDirectory, String)] = [
            (.desktopDirectory, "桌面"), (.downloadsDirectory, "下载"), (.picturesDirectory, "图片")
        ]
        return directories.compactMap { directory, title in
            FileManager.default.urls(for: directory, in: .userDomainMask).first.map { ($0, title) }
        }
    }

    private var directoryTree: some View {
        let defaults = defaultPlaces
        let defaultPaths = Set(defaults.map { $0.url.path })
        let custom = Array(NSOrderedSet(array: shortcuts).compactMap { $0 as? String })
            .filter { !defaultPaths.contains($0) }
        return Group {
            DisclosureGroup(isExpanded: $placesExpanded) {
                ForEach(defaults, id: \.url) { entry in
                    FolderRow(url: entry.url, selection: $folder, revision: treeRevision,
                              title: entry.title) { folderMenu($0) }
                }
                ForEach(custom, id: \.self) { path in
                    FolderRow(url: URL(fileURLWithPath: path), selection: $folder, revision: treeRevision) { directory in
                        folderMenu(directory)
                        Divider()
                        Button("从常用位置移除") { changeSavedFolder(directory, key: "shortcuts", add: false) }
                    }
                }
            } label: {
                HStack {
                    Label("常用位置", systemImage: "folder")
                    Spacer(minLength: 0)
                    Button("添加常用位置", systemImage: "plus") {
                        if let directory = chooseDirectory() {
                            changeSavedFolder(directory, key: "shortcuts", add: true)
                            placesExpanded = true
                        }
                    }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .help("添加常用位置")
                }
            }
            DisclosureGroup(isExpanded: $volumesExpanded) {
                ForEach(volumes, id: \.self) { volume in
                    FolderRow(url: volume, selection: $folder, revision: treeRevision,
                              title: volumeTitle(volume), icon: "internaldrive") { folderMenu($0) }
                }
            } label: {
                Label("此电脑", systemImage: "desktopcomputer")
            }
        }
    }

    private func volumeTitle(_ volume: URL) -> String {
        let info = try? volume.resourceValues(forKeys: [.volumeLocalizedNameKey])
        return info?.volumeLocalizedName ?? (volume.path == "/" ? "启动磁盘" : volume.lastPathComponent)
    }

    private func loadVolumes() {
        let system = URL(fileURLWithPath: "/", isDirectory: true)
        let mounted = FileManager.default.mountedVolumeURLs(
            includingResourceValuesForKeys: [.volumeLocalizedNameKey], options: [.skipHiddenVolumes]
        ) ?? []
        let others = Set(mounted.map { $0.standardizedFileURL }).filter { $0.path != "/" }
        volumes = [system] + others.sorted { volumeTitle($0).localizedStandardCompare(volumeTitle($1)) == .orderedAscending }
    }

    private var browser: some View {
        VStack(spacing: 0) {
            browserControls
            Divider()
            GeometryReader { viewport in
                Group {
                    if results.isEmpty {
                        ContentUnavailableView(
                            emptyTitle, systemImage: "photo.on.rectangle.angled",
                            description: Text(errorMessage ?? (folder == nil ? "点击「打开文件夹」开始浏览。" : folder?.path ?? ""))
                        )
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background { blankMenuSurface }
                    } else {
                        ScrollView {
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: cardWidth), spacing: 8)], spacing: 8) {
                                ForEach(results) { item in
                                    browserTile(item)
                                }
                            }
                            .padding(8)
                            .id(revision)
                            .frame(minHeight: viewport.size.height, alignment: .top)
                            .background { blankMenuSurface }
                        }
                    }
                }
                .coordinateSpace(name: "browserViewport")
                .onPreferenceChange(TileBounds.self) { tileBounds = $0 }
                .overlay(alignment: .topLeading) {
                    if let box = selectionBox {
                        Rectangle()
                            .fill(Color.accentColor.opacity(0.14))
                            .overlay { Rectangle().strokeBorder(Color.accentColor, lineWidth: 1) }
                            .frame(width: box.width, height: box.height)
                            .offset(x: box.minX, y: box.minY)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                }
                .overlay {
                    GridInput(didClick: { gridActivated = true }, shiftClick: shiftClick,
                              boxChanged: { rectangle in
                                  selectionBox = rectangle
                                  let viewportBounds = CGRect(origin: .zero, size: viewport.size)
                                  updateSelection(GridSelection.enclosed(in: rectangle, viewport: viewportBounds, tiles: tileBounds))
                              },
                              boxEnded: {
                                  selectionBox = nil
                                  selectionAnchor = selection?.id
                              }, shortcut: gridShortcut)
                    .accessibilityHidden(true)
                }
            }
        }
        .background(Color(nsColor: .textBackgroundColor))
    }

    private var browserControls: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                sortControls
                filterControls
            }
            VStack(alignment: .leading, spacing: 5) {
                sortControls
                filterControls
            }
        }
        .controlSize(.small)
        .padding(6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(nsColor: .controlBackgroundColor))
    }

    private var sortControls: some View {
        HStack(spacing: 5) {
            Picker("类型", selection: $filter) {
                ForEach(BrowserFilter.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .labelsHidden().frame(width: 70)
            Picker("排序", selection: $sort) {
                ForEach(BrowserSort.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .labelsHidden().frame(width: 82)
            Button(descending ? "降序" : "升序",
                   systemImage: descending ? "arrow.down" : "arrow.up") { descending.toggle() }
                .labelStyle(.iconOnly)
                .help(descending ? "降序排列" : "升序排列")
        }
    }

    private var filterControls: some View {
        HStack(spacing: 5) {
            TextField("筛选名称", text: $search)
                .textFieldStyle(.roundedBorder).frame(minWidth: 66, idealWidth: 112, maxWidth: 140)
            Slider(value: $cardWidth, in: 110...300) { Text("缩略图大小") }
                .labelsHidden().frame(width: 65)
                .help("缩略图大小")
        }
    }

    private func browserTile(_ item: BrowserItem) -> some View {
        let selected = selectedIDs.contains(item.id)
        return Button {
            gridActivated = true
            if NSApp.currentEvent?.modifierFlags.contains(.command) == true {
                var updated = selectedIDs
                if !updated.insert(item.id).inserted { updated.remove(item.id) }
                updateSelection(updated, preferred: item.id)
            } else {
                updateSelection([item.id], preferred: item.id)
            }
            selectionAnchor = item.id
        } label: {
            VStack(spacing: 5) {
                Group {
                    if item.isFolder {
                        Image(systemName: "folder.fill")
                            .resizable()
                            .scaledToFit()
                            .foregroundStyle(.green.gradient)
                            .frame(width: cardWidth * 0.55, height: cardWidth * 0.52)
                            .accessibilityHidden(true)
                    } else {
                        Picture(url: item.url, pixels: 400)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .background(Color(nsColor: .controlBackgroundColor))
                    }
                }
                .frame(maxWidth: .infinity)
                .frame(height: cardWidth * 0.75)
                Text(item.name).font(.callout).lineLimit(1).truncationMode(.middle)
            }
            .padding(5)
            .contentShape(Rectangle())
            .background(selected ? Color.accentColor.opacity(0.12) : .clear)
            .overlay { Rectangle().strokeBorder(selected ? Color.accentColor : .clear) }
        }
        .buttonStyle(.plain)
        .background {
            GeometryReader { tile in
                Color.clear.preference(key: TileBounds.self,
                                       value: [item.id: tile.frame(in: .named("browserViewport"))])
            }
        }
        .accessibilityLabel(item.isFolder ? "文件夹，" + item.name : item.name)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .help(item.name)
        .simultaneousGesture(TapGesture(count: 2).onEnded {
            if item.isFolder {
                openSavedFolder(item.url)
            } else {
                preview = item.url
            }
        })
        .onKeyPress(.return) {
            if item.isFolder {
                openSavedFolder(item.url)
            } else {
                preview = item.url
            }
            return .handled
        }
        .contextMenu {
            if selectedIDs.contains(item.id), selectedIDs.count > 1 {
                let urls = selectedURLs
                Button("复制所选 \(urls.count) 项") { copy(urls) }
                Button("复制所选项目到文件夹…") { copyToFolder(urls) }
                Divider()
                Button("在 Finder 中显示所选项目") {
                    NSWorkspace.shared.activateFileViewerSelecting(urls)
                }
            } else if item.isFolder {
                folderMenu(item.url, showCopyToFolder: true)
            } else {
                imageMenu(item.url)
            }
        }
    }

    private var selectedURLs: [URL] {
        results.compactMap { selectedIDs.contains($0.id) ? $0.url : nil }
    }

    private func updateSelection(_ ids: Set<URL>, preferred: URL? = nil) {
        selectedIDs = ids
        let focus = preferred ?? selection?.id
        selection = results.first { $0.id == focus && ids.contains($0.id) }
            ?? results.first { ids.contains($0.id) }
    }

    private func shiftClick(_ point: CGPoint) {
        guard let end = tileBounds.first(where: { $0.value.contains(point) })?.key else { return }
        if selectionAnchor == nil { selectionAnchor = selection?.id ?? end }
        updateSelection(GridSelection.range(in: results.map(\.id), from: selectionAnchor, to: end),
                        preferred: end)
    }

    private func gridShortcut(_ key: String) -> Bool {
        switch key {
        case "a" where gridActivated && !results.isEmpty:
            updateSelection(Set(results.map(\.id)))
            selectionAnchor = selection?.id
        case "c" where !selectedIDs.isEmpty:
            copy(selectedURLs)
        case "v":
            guard let folder, !clipboardFiles.isEmpty else { return false }
            paste(into: folder)
        default:
            return false
        }
        return true
    }

    private var previewPane: some View {
        VStack(spacing: 0) {
            HStack {
                Text("预览").font(.callout.weight(.semibold))
                Spacer()
                if let selection, !selection.isFolder {
                    Button("放大预览", systemImage: "arrow.up.left.and.arrow.down.right") {
                        preview = selection.url
                    }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .help("放大预览")
                }
            }
            .padding(8)
            .background(Color(nsColor: .controlBackgroundColor))
            Divider()
            Group {
                if let selection, !selection.isFolder {
                    Picture(url: selection.url, pixels: 2560)
                        .padding(6)
                        .contextMenu { imageMenu(selection.url) }
                } else {
                    Text(selection == nil ? "选择图片以预览" : "双击打开文件夹")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            Divider()
            Text(selection?.name ?? " ")
                .font(.caption).lineLimit(1).truncationMode(.middle)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(7)
        }
        .background(Color(nsColor: .underPageBackgroundColor))
    }

    private var statusBar: some View {
        HStack {
            let imageCount = results.filter { !$0.isFolder }.count
            Text("\(imageCount) 张图片 · \(results.count - imageCount) 个文件夹")
            if selectedIDs.count > 1 {
                Text("已选 \(selectedIDs.count) 项")
            } else if let selection {
                Text(selection.name).lineLimit(1)
            }
            Spacer()
            Text(folder?.path ?? "").lineLimit(1).truncationMode(.middle)
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .padding(7)
        .background { blankMenuSurface }
    }

    private func navigate(back: Bool) {
        guard let current = folder else { return }
        if back {
            guard let destination = backHistory.popLast() else { return }
            forwardHistory.append(current)
            historyNavigation = true
            openSavedFolder(destination)
        } else {
            guard let destination = forwardHistory.popLast() else { return }
            backHistory.append(current)
            historyNavigation = true
            openSavedFolder(destination)
        }
    }

    private func openAddress() {
        let path = (address as NSString).expandingTildeInPath
        guard path.hasPrefix("/") else {
            operationError = "请输入以 / 开头的文件夹路径。"
            return
        }
        let destination = URL(fileURLWithPath: path).standardizedFileURL
        var directory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: destination.path, isDirectory: &directory),
              directory.boolValue else {
            operationError = "找不到文件夹：" + path
            return
        }
        openSavedFolder(destination)
    }

    private var blankMenuSurface: some View {
        Rectangle()
            .fill(.clear)
            .contentShape(Rectangle())
            .contextMenu {
                Button("打开文件夹…", action: chooseFolder)
                if let folder {
                    Divider()
                    folderMenu(folder, includeOpen: false)
                }
            }
    }

    private func savedSection(_ title: String, paths: [String], key: String, icon: String) -> some View {
        Section(title) {
            if paths.isEmpty {
                Text("暂无").foregroundStyle(.secondary)
            }
            ForEach(paths, id: \.self) { path in
                let directory = URL(fileURLWithPath: path)
                Button {
                    openSavedFolder(directory)
                } label: {
                    Label(directory.lastPathComponent.isEmpty ? path : directory.lastPathComponent,
                          systemImage: icon)
                        .lineLimit(1)
                        .foregroundStyle(folder == directory ? Color.accentColor : Color.primary)
                }
                .buttonStyle(.plain)
                .help(path)
                .contextMenu {
                    folderMenu(directory)
                    Divider()
                    Button("从" + title + "移除") { changeSavedFolder(directory, key: key, add: false) }
                }
            }
        }
    }

    @ViewBuilder
    private func folderMenu(_ directory: URL, includeOpen: Bool = true, showCopyToFolder: Bool = false) -> some View {
        if includeOpen {
            Button("打开文件夹") { openSavedFolder(directory) }
        }
        Button("在 Finder 中打开文件夹") { NSWorkspace.shared.open(directory) }
        Divider()
        Button("复制") { copy([directory]) }
        if showCopyToFolder {
            Button("复制到文件夹…") { copyToFolder([directory]) }
        }
        Button("粘贴到此文件夹") { paste(into: directory) }
            .disabled(isPasting || clipboardFiles.isEmpty)
        Button("重命名…") { beginRename(directory) }
        Divider()
        Button("添加到常用位置") { changeSavedFolder(directory, key: "shortcuts", add: true) }
            .disabled(shortcuts.contains(directory.path) || defaultPlaces.contains { $0.url.path == directory.path })
        Button("添加到收藏夹") { changeSavedFolder(directory, key: "favorites", add: true) }
            .disabled(favorites.contains(directory.path))
    }

    @ViewBuilder
    private func imageMenu(_ url: URL) -> some View {
        let directory = url.deletingLastPathComponent()
        Button("打开文件所在文件夹") {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        }
        Button("用默认应用打开") { NSWorkspace.shared.open(url) }
        Divider()
        Button("复制") { copy([url]) }
        Button("复制到文件夹…") { copyToFolder([url]) }
        Button("粘贴到所在文件夹") { paste(into: directory) }
            .disabled(isPasting || clipboardFiles.isEmpty)
        Button("重命名…") { beginRename(url) }
    }

    private var clipboardFiles: [URL] {
        (NSPasteboard.general.readObjects(forClasses: [NSURL.self],
                                          options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? [])
    }

    private func copy(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        let clipboard = NSPasteboard.general
        clipboard.clearContents()
        if !clipboard.writeObjects(urls.map { $0 as NSURL }) { operationError = "无法写入剪贴板。" }
    }

    private func paste(into directory: URL) {
        transfer(clipboardFiles, into: directory)
    }

    private func copyToFolder(_ sources: [URL]) {
        guard !isPasting, !sources.isEmpty, let directory = chooseDirectory(prompt: "复制到此处") else { return }
        transfer(sources, into: directory)
    }

    private func transfer(_ sources: [URL], into directory: URL) {
        guard !isPasting, !sources.isEmpty else { return }
        isPasting = true
        Task {
            let failures = await Task.detached(priority: .userInitiated) {
                sources.compactMap { source -> String? in
                    do {
                        try FileActions.paste(source, into: directory)
                        return nil
                    } catch {
                        return source.lastPathComponent + " — " + error.localizedDescription
                    }
                }
            }.value
            isPasting = false
            refreshFiles()
            if !failures.isEmpty { operationError = failures.joined(separator: "\n") }
        }
    }

    private func beginRename(_ url: URL) {
        renameTarget = url
        renameText = url.lastPathComponent
        showRename = true
    }

    private func rename(_ url: URL) {
        do {
            let target = try FileActions.rename(url, to: renameText)
            guard target != url else { return }
            rootPath = FileActions.updatedPath(rootPath, from: url, to: target)
            if let folder {
                let updated = FileActions.updatedPath(folder.path, from: url, to: target)
                if updated != folder.path { self.folder = URL(fileURLWithPath: updated) }
            }
            for key in ["shortcuts", "favorites"] {
                let paths = Self.preferences.stringArray(forKey: key) ?? []
                Self.preferences.set(paths.map { FileActions.updatedPath($0, from: url, to: target) }, forKey: key)
            }
            loadSavedFolders()
            refreshFiles()
        } catch {
            operationError = error.localizedDescription
        }
    }

    private func refreshFiles() {
        loadVolumes()
        treeRevision += 1
        reload()
    }

    private func loadSavedFolders() {
        shortcuts = Self.preferences.stringArray(forKey: "shortcuts") ?? []
        favorites = Self.preferences.stringArray(forKey: "favorites") ?? []
    }

    private func changeSavedFolder(_ directory: URL, key: String, add: Bool) {
        var paths = Self.preferences.stringArray(forKey: key) ?? []
        if add {
            if !paths.contains(directory.path) { paths.append(directory.path) }
        } else {
            paths.removeAll { $0 == directory.path }
        }
        Self.preferences.set(paths, forKey: key)
        loadSavedFolders()
    }

    private func openSavedFolder(_ directory: URL) {
        let path = directory.path
        if rootPath.isEmpty || (path != rootPath && !path.hasPrefix(rootPath.hasSuffix("/") ? rootPath : rootPath + "/")) {
            rootPath = path
        }
        search = ""
        if folder == directory { refreshFiles() } else { folder = directory }
    }

    private var emptyTitle: String {
        if errorMessage != nil { return "无法打开文件夹" }
        if folder == nil { return "打开图片文件夹" }
        return search.isEmpty && filter == .all ? "此文件夹没有图片或子文件夹" : "没有匹配的项目"
    }

    private func chooseDirectory(prompt: String = "打开") -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.directoryURL = folder
        panel.prompt = prompt
        return panel.runModal() == .OK ? panel.url : nil
    }

    private func chooseFolder() {
        guard let url = chooseDirectory() else { return }
        rootPath = url.path
        openSavedFolder(url)
    }

    private func reload() {
        guard let folder else { return }
        do {
            items = try contents(folder).compactMap { url in
                guard let metadata = try? url.resourceValues(forKeys: fileKeys) else { return nil }
                let isFolder = metadata.isDirectory == true && metadata.isPackage != true
                guard isFolder || (metadata.isDirectory == false &&
                    metadata.contentType?.conforms(to: .image) == true) else { return nil }
                return BrowserItem(url: url, isFolder: isFolder,
                                   modified: metadata.contentModificationDate ?? .distantPast,
                                   created: metadata.creationDate ?? .distantPast)
            }
            errorMessage = nil
        } catch {
            items = []
            errorMessage = error.localizedDescription
        }
        revision += 1
        applySearch()
    }

    private func applySearch() {
        results = items.filter { item in
            if filter == .folders && !item.isFolder { return false }
            if filter == .images && item.isFolder { return false }
            return search.isEmpty || item.name.localizedStandardContains(search)
        }.sorted { lhs, rhs in
            if lhs.isFolder != rhs.isFolder { return lhs.isFolder }
            if sort == .modified && lhs.modified != rhs.modified {
                return descending ? lhs.modified > rhs.modified : lhs.modified < rhs.modified
            }
            if sort == .created && lhs.created != rhs.created {
                return descending ? lhs.created > rhs.created : lhs.created < rhs.created
            }
            let names = lhs.name.localizedStandardCompare(rhs.name)
            return sort == .name && descending ? names == .orderedDescending : names == .orderedAscending
        }
        let visibleIDs = Set(results.map(\.id))
        updateSelection(selectedIDs.intersection(visibleIDs))
        if let selectionAnchor, !visibleIDs.contains(selectionAnchor) { self.selectionAnchor = selection?.id }
    }

    private func movePreview(_ offset: Int) {
        let matchingImages = results.filter { !$0.isFolder }.map(\.url)
        guard let preview, let current = matchingImages.firstIndex(of: preview),
              matchingImages.indices.contains(current + offset) else { return }
        self.preview = matchingImages[current + offset]
    }
}

@main
struct FEILEApp: App {
    private let slot = Bundle.main.object(forInfoDictionaryKey: "FEILEWorkspace") as? String ?? "A"

    init() { Thumbnails.prepare() }

    var body: some Scene {
        Window("素材查看 " + slot, id: slot) { Workspace(slot: slot) }
            .defaultSize(width: 1050, height: 700)
    }
}
