import AppKit
import CoreGraphics
import OyobidashiCore
import QuartzCore

// MARK: - Main Application Setup
let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.regular) // Enable Dock icon

// Setup Menu (CMD+Q to quit)
let menuBar = NSMenu()
let appMenuItem = NSMenuItem()
menuBar.addItem(appMenuItem)
app.mainMenu = menuBar

let appMenu = NSMenu()
let quitTitle = "Quit Oyobidashi"
let quitMenuItem = NSMenuItem(title: quitTitle, action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
appMenu.addItem(quitMenuItem)
appMenuItem.submenu = appMenu

app.run()

final class RestoreInteractionBlockerView: NSView {
    private let cardView = NSView()
    private let progressIndicator = NSProgressIndicator()
    private let titleLabel = NSTextField(labelWithString: "Restoring…")
    private let detailLabel = NSTextField(labelWithString: "Preparing windows…")

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.withAlphaComponent(0.2).cgColor

        cardView.wantsLayer = true
        cardView.layer?.cornerRadius = 12
        cardView.layer?.backgroundColor = NSColor.windowBackgroundColor
            .withAlphaComponent(0.96).cgColor
        cardView.layer?.shadowColor = NSColor.black.cgColor
        cardView.layer?.shadowOpacity = 0.22
        cardView.layer?.shadowRadius = 12
        cardView.layer?.shadowOffset = CGSize(width: 0, height: -2)
        cardView.setAccessibilityElement(true)
        cardView.setAccessibilityRole(.group)
        cardView.setAccessibilityLabel("Restore in progress")
        addSubview(cardView)

        progressIndicator.style = .spinning
        progressIndicator.controlSize = .large
        progressIndicator.isIndeterminate = true
        progressIndicator.isDisplayedWhenStopped = false
        progressIndicator.setAccessibilityLabel("Restore progress")
        cardView.addSubview(progressIndicator)

        titleLabel.alignment = .center
        titleLabel.font = NSFont.systemFont(ofSize: 14, weight: .semibold)
        titleLabel.textColor = .labelColor
        cardView.addSubview(titleLabel)

        detailLabel.alignment = .center
        detailLabel.font = NSFont.systemFont(ofSize: 11, weight: .regular)
        detailLabel.textColor = .secondaryLabelColor
        detailLabel.lineBreakMode = .byTruncatingMiddle
        cardView.addSubview(detailLabel)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var mouseDownCanMoveWindow: Bool { false }

    override func layout() {
        super.layout()
        let cardSize = CGSize(width: 280, height: 132)
        cardView.frame = NSRect(
            x: bounds.midX - cardSize.width / 2,
            y: bounds.midY - cardSize.height / 2,
            width: cardSize.width,
            height: cardSize.height
        )
        progressIndicator.frame = NSRect(x: 124, y: 82, width: 32, height: 32)
        titleLabel.frame = NSRect(x: 20, y: 52, width: 240, height: 22)
        detailLabel.frame = NSRect(x: 20, y: 22, width: 240, height: 20)
    }

    func start(detail: String) {
        update(detail: detail)
        progressIndicator.startAnimation(nil)
    }

    func update(detail: String) {
        detailLabel.stringValue = detail
        cardView.setAccessibilityValue(detail)
    }

    func stop() {
        progressIndicator.stopAnimation(nil)
    }

    override func mouseDown(with event: NSEvent) {}
    override func mouseUp(with event: NSEvent) {}
}

// MARK: - AppDelegate
class AppDelegate: NSObject, NSApplicationDelegate {
    private struct RunningApplicationSnapshot {
        let processIdentifier: pid_t
        let bundleIdentifier: String?
        let localizedName: String?
    }

    private struct RestoreContext {
        let windows: [SavedWindow]
        let targetDisplayUUID: String
        let targetDisplayBounds: CGRect
        let targetSpace: ManagedSpaceRecord
        let topology: ManagedSpaceTopology
        let availableDisplayUUIDs: Set<String>
        let runningApplications: [RunningApplicationSnapshot]
    }

    private struct RestoreOperation {
        let savedWindow: SavedWindow
        let liveWindow: LiveAXWindow
        let windowID: CGWindowID
        let originalSpaceIDs: Set<UInt64>
        let targetFrame: CGRect
    }

    private struct RestoreExecutionResult {
        let status: String
    }

    private struct OneShotFastGatheringResult {
        let isAvailable: Bool
        let targetConfirmedWindowIDs: Set<CGWindowID>
        let targetObservedWindowIDs: Set<CGWindowID>
        let identityInvalidWindowIDs: Set<CGWindowID>
        let attemptedWindowIDs: Set<CGWindowID>
    }

    var window: NSWindow! // Changed to NSWindow for standard behavior

    var historyStack: NSStackView!
    var statusLabel: NSTextField!
    private var restoreIsInProgress = false
    private let restoreQueue = DispatchQueue(
        label: "com.yoshhiide.Oyobidashi.restore-pipeline",
        qos: .userInitiated
    )
    private let restoreTracePath = ProcessInfo.processInfo.environment[
        "OYOBIDASHI_RESTORE_TRACE_PATH"
    ]
    private var restoreInteractionBlocker: RestoreInteractionBlockerView?
    private var restoreControlStates: [(control: NSControl, isEnabled: Bool)] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Create Window
        let windowSize = CGSize(width: 400, height: 500)
        let screenSize = NSScreen.main?.frame.size ?? CGSize(width: 1440, height: 900)
        let rect = NSRect(
            x: (screenSize.width - windowSize.width) / 2,
            y: (screenSize.height - windowSize.height) / 2,
            width: windowSize.width,
            height: windowSize.height
        )

        window = NSWindow(
            contentRect: rect,
            styleMask: [.titled, .closable, .miniaturizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        // window.level = .floating // Optional: Keep floating or behave like normal app? User asked for standard controls. Let's make it standard.
        window.title = "Oyobidashi"
        window.titlebarAppearsTransparent = true
        window.center()
        window.isMovableByWindowBackground = true

        // Modern Backend
        let visualEffect = NSVisualEffectView(frame: NSRect(origin: .zero, size: windowSize))
        visualEffect.material = .headerView // Slightly more standard opaque look, or .sidebar
        visualEffect.state = .active
        visualEffect.blendingMode = .behindWindow
        window.contentView = visualEffect

        setupUI(in: visualEffect)

        window.makeKeyAndOrderFront(nil)
        app.activate(ignoringOtherApps: true)

        // Listen for Space changes
        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(topologyDidChange(_:)),
            name: NSWorkspace.activeSpaceDidChangeNotification,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(topologyDidChange(_:)),
            name: NSApplication.didChangeScreenParametersNotification,
            object: nil
        )

        // Initial refresh
        loadHistory()
        refreshHistoryList()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        return true
    }

    func setupUI(in view: NSView) {
        // Title
        // let titleLabel = NSTextField(labelWithString: "Oyobidashi")
        // titleLabel.font = NSFont.systemFont(ofSize: 18, weight: .bold)
        // titleLabel.textColor = .labelColor
        // titleLabel.frame = NSRect(x: 20, y: 460, width: 360, height: 30)
        // titleLabel.alignment = .center
        // view.addSubview(titleLabel)


        // Big Save Button
        // Using custom ColoredButton for style
        let saveButton = ColoredButton(title: "SAVE CURRENT SPACE", target: self, action: #selector(saveClicked))
        saveButton.frame = NSRect(x: 20, y: 410, width: 175, height: 44) // Half width
        saveButton.backgroundColor = NSColor.systemBlue.withAlphaComponent(0.35)
        saveButton.font = NSFont.systemFont(ofSize: 13, weight: .bold)
        saveButton.titleColor = .white
        view.addSubview(saveButton)

        // Save All Button
        let saveAllButton = ColoredButton(title: "SAVE ALL SPACES", target: self, action: #selector(saveAllClicked))
        saveAllButton.frame = NSRect(x: 205, y: 410, width: 175, height: 44) // Other half
        saveAllButton.backgroundColor = NSColor.systemPurple.withAlphaComponent(0.35)
        saveAllButton.font = NSFont.systemFont(ofSize: 13, weight: .bold)
        saveAllButton.titleColor = .white
        view.addSubview(saveAllButton)

        // History Label
        let historyLabel = NSTextField(labelWithString: "History")
        historyLabel.font = NSFont.systemFont(ofSize: 12, weight: .medium)
        historyLabel.textColor = .secondaryLabelColor
        historyLabel.frame = NSRect(x: 20, y: 380, width: 60, height: 20)
        view.addSubview(historyLabel)

        // Filter Button (♡/❤️)
        let filterButton = NSButton(title: "♡", target: self, action: #selector(toggleFavoritesFilter))
        filterButton.bezelStyle = .inline
        filterButton.isBordered = false
        filterButton.font = NSFont.systemFont(ofSize: 16)
        filterButton.frame = NSRect(x: 80, y: 378, width: 30, height: 24)
        filterButton.tag = 999  // Tag to identify this button
        view.addSubview(filterButton)

        // History area - subtle white background

        // Background view for History area
        let historyBgView = NSView(frame: NSRect(x: 20, y: 50, width: 360, height: 320))
        historyBgView.wantsLayer = true
        historyBgView.layer?.cornerRadius = 8
        historyBgView.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.1).cgColor
        view.addSubview(historyBgView)

        // ScrollView + StackView for History
        let scrollView = NSScrollView(frame: NSRect(x: 20, y: 50, width: 360, height: 320))
        scrollView.hasVerticalScroller = true
        scrollView.drawsBackground = false
        scrollView.wantsLayer = true
        scrollView.layer?.cornerRadius = 8
        scrollView.layer?.masksToBounds = true

        historyStack = NSStackView()
        historyStack.orientation = .vertical
        historyStack.alignment = .width
        historyStack.spacing = 5
        historyStack.translatesAutoresizingMaskIntoConstraints = false

        // Fix for stack view in scroll view (requires flipping for top-down)
        let clipView = FlippedClipView()
        clipView.drawsBackground = false
        clipView.wantsLayer = true
        clipView.layer?.backgroundColor = NSColor.clear.cgColor
        clipView.documentView = historyStack
        scrollView.contentView = clipView

        // Constrain stack width to scroll view
        historyStack.widthAnchor.constraint(equalTo: scrollView.widthAnchor).isActive = true

        view.addSubview(scrollView)

        // Status Label (Bottom)
        statusLabel = NSTextField(labelWithString: "Ready")
        statusLabel.frame = NSRect(x: 20, y: 10, width: 360, height: 20)
        statusLabel.alignment = .center
        statusLabel.font = NSFont.systemFont(ofSize: 11)
        statusLabel.textColor = .tertiaryLabelColor
        view.addSubview(statusLabel)
    }

    // Helper for Flipped coordinates (top-down stack)
    class FlippedClipView: NSClipView {
        override var isFlipped: Bool { return true }
    }

    // Custom Button for colors
    class ColoredButton: NSButton {
        var backgroundColor: NSColor? {
            didSet { needsDisplay = true }
        }
        var titleColor: NSColor = .labelColor {
            didSet { applyAttributes() }
        }

        override var font: NSFont? {
            didSet { applyAttributes() }
        }

        convenience init(title: String, target: AnyObject?, action: Selector?) {
            self.init()
            self.title = title
            self.target = target
            self.action = action
            self.bezelStyle = .regularSquare
            self.isBordered = false
            self.wantsLayer = true
            self.layer?.cornerRadius = 8
        }

        override func updateLayer() {
            super.updateLayer()
            layer?.backgroundColor = backgroundColor?.cgColor
        }

        // Drawing title manually to control color if needed, or use attributedTitle
        override var title: String {
            didSet {
                applyAttributes()
            }
        }

        func applyAttributes() {
            let style = NSMutableParagraphStyle()
            style.alignment = .center
            let attrs: [NSAttributedString.Key: Any] = [
                .foregroundColor: titleColor,
                .font: self.font ?? NSFont.systemFont(ofSize: 13),
                .paragraphStyle: style,
            ]
            self.attributedTitle = NSAttributedString(string: self.title, attributes: attrs)
        }
    }

    // MARK: - Actions
    // ... Save/Restore methods etc ...

    func refreshHistoryList() {
        // Clear existing
        historyStack.subviews.forEach { $0.removeFromSuperview() }

        // Apply filter if enabled
        let history: [HistoryItem]
        if showFavoritesOnly {
            history = historyList.filter { $0.isFavorite }
        } else {
            history = historyList
        }

        let dateFormatter = DateFormatter()
        dateFormatter.timeStyle = .medium
        let currentTopology = managedSpaceTopology()

        for (index, item) in history.enumerated() {
            // Find actual index in historyList for tag
            let actualIndex = historyList.firstIndex(where: { $0.id == item.id }) ?? index

            let rowView = NSView()
            rowView.wantsLayer = true
            //rowView.layer?.backgroundColor = NSColor.systemGray.withAlphaComponent(0.15).cgColor  // Solid gray background
            rowView.layer?.cornerRadius = 8
            rowView.layer?.borderWidth = 1
            rowView.layer?.borderColor = NSColor.separatorColor.withAlphaComponent(0.2).cgColor

            // Height
            rowView.heightAnchor.constraint(equalToConstant: 74).isActive = true

            // Favorite Button (♡/❤️)
            let favButton = NSButton(title: item.isFavorite ? "❤️" : "♡", target: self, action: #selector(toggleFavorite(_:)))
            favButton.bezelStyle = .inline
            favButton.isBordered = false
            favButton.font = NSFont.systemFont(ofSize: 14)
            favButton.frame = NSRect(x: 10, y: 48, width: 24, height: 20)
            favButton.tag = actualIndex
            rowView.addSubview(favButton)

            // Time Label
            let timeString = dateFormatter.string(from: item.timestamp)
            let timeLabel = NSTextField(labelWithString: timeString)
            timeLabel.font = NSFont.monospacedSystemFont(ofSize: 10, weight: .regular)
            timeLabel.textColor = .secondaryLabelColor
            timeLabel.frame = NSRect(x: 48, y: 50, width: 75, height: 16)
            rowView.addSubview(timeLabel)

            // Separator
            let sepLabel = NSTextField(labelWithString: "|")
            sepLabel.font = NSFont.monospacedSystemFont(ofSize: 10, weight: .regular)
            sepLabel.textColor = .tertiaryLabelColor
            sepLabel.frame = NSRect(x: 125, y: 50, width: 10, height: 16)
            rowView.addSubview(sepLabel)

            // Delete Button (✕)
            let deleteButton = NSButton(title: "✕", target: self, action: #selector(deleteHistoryItem(_:)))
            deleteButton.bezelStyle = .inline
            deleteButton.isBordered = false
            deleteButton.font = NSFont.systemFont(ofSize: 13, weight: .bold)
            deleteButton.contentTintColor = .tertiaryLabelColor
            deleteButton.frame = NSRect(x: 330, y: 27, width: 20, height: 20)
            deleteButton.tag = actualIndex
            rowView.addSubview(deleteButton)

            // Icons Stack
            let iconsStack = NSStackView()
            iconsStack.orientation = .horizontal
            iconsStack.spacing = 4
            iconsStack.alignment = .centerY
            // Reduced width to make room for wider Restore button
            iconsStack.frame = NSRect(x: 10, y: 12, width: 220, height: 32)
            rowView.addSubview(iconsStack)

            // Show all app icons (up to limit)
            let maxIcons = 7 // Reduced from 8 to 7
            var iconCount = 0

            for win in item.windows {
                if iconCount >= maxIcons { break }

                if let bundleID = win.bundleIdentifier,
                   let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {

                    let icon = NSWorkspace.shared.icon(forFile: url.path)
                    let imgView = NSImageView(image: icon)
                    imgView.imageScaling = .scaleProportionallyUpOrDown
                    imgView.widthAnchor.constraint(equalToConstant: 24).isActive = true
                    imgView.heightAnchor.constraint(equalToConstant: 24).isActive = true
                    iconsStack.addArrangedSubview(imgView)
                    iconCount += 1
                }
            }

            if item.windows.count > maxIcons {
                 let moreLabel = NSTextField(labelWithString: "+\(item.windows.count - maxIcons)")
                 moreLabel.font = NSFont.systemFont(ofSize: 10, weight: .bold)
                 moreLabel.textColor = .secondaryLabelColor
                 iconsStack.addArrangedSubview(moreLabel)
            }

            // Transparent button to make icons clickable
            let detailsButton = NSButton(title: "", target: self, action: #selector(showHistoryItemDetail(_:)))
            detailsButton.isBordered = false
            detailsButton.isTransparent = true
            detailsButton.frame = NSRect(x: 10, y: 12, width: 220, height: 32)
            detailsButton.tag = actualIndex
            rowView.addSubview(detailsButton)

            // Restore Button
            let btn = ColoredButton(title: "RESTORE", target: self, action: #selector(restoreHistoryItem(_:)))
            btn.tag = actualIndex
            btn.backgroundColor = NSColor.systemGreen.withAlphaComponent(0.45)
            btn.titleColor = NSColor.white
            btn.font = NSFont.systemFont(ofSize: 10, weight: .bold)
            btn.frame = NSRect(x: 235, y: 17, width: 90, height: 40)
            rowView.addSubview(btn)

            // Desktop Link Button - Add LAST to ensure it's on top
            // Position next to time label and separator at the top of the row
            let currentSpace = currentTopology?.record(uuid: item.spaceUUID)
            let spaceNumber = currentSpace?.desktopNumber
                ?? (currentTopology == nil ? item.spaceNumber : nil)
            let spaceString = spaceNumber.map { "Desktop \($0)" } ?? "Unavailable"
            let spaceBtn = NSButton(title: spaceString, target: self, action: #selector(activateHistorySpace(_:)))
            spaceBtn.bezelStyle = .inline
            spaceBtn.isBordered = false
            spaceBtn.setButtonType(.momentaryPushIn)
            spaceBtn.tag = actualIndex
            spaceBtn.contentTintColor = NSColor.secondaryLabelColor
            spaceBtn.font = NSFont.monospacedSystemFont(ofSize: 10, weight: .medium)
            spaceBtn.frame = NSRect(x: 138, y: 48, width: 80, height: 20)
            spaceBtn.alignment = .left
            spaceBtn.isEnabled = currentTopology == nil || currentSpace?.isUserSpace == true
            rowView.addSubview(spaceBtn)

            historyStack.addArrangedSubview(rowView)
            rowView.widthAnchor.constraint(equalTo: historyStack.widthAnchor).isActive = true
        }

        if restoreIsInProgress {
            setControlsEnabled(false, in: historyStack)
        }
    }

    @objc func showHistoryItemDetail(_ sender: NSButton) {
        let index = sender.tag
        guard index < historyList.count else { return }

        let item = historyList[index]

        // Show Detail Popup
        let detailWindow = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 400, height: 500),
            styleMask: [.titled, .closable],
            backing: .buffered, defer: false)
        let currentSpaceNumber = managedSpaceTopology()?.record(uuid: item.spaceUUID)?.desktopNumber
        detailWindow.title = "History Details (Desktop \(currentSpaceNumber ?? item.spaceNumber ?? 0))"
        detailWindow.center()

        let contentView = NSView(frame: NSRect(x: 0, y: 0, width: 400, height: 500))
        detailWindow.contentView = contentView

        // ScrollView taking up most space but leaving room for Close button at bottom
        let scrollView = NSScrollView(frame: NSRect(x: 0, y: 50, width: 400, height: 450))
        scrollView.hasVerticalScroller = true
        scrollView.autoresizingMask = [.width, .height]
        contentView.addSubview(scrollView)

        let documentView = NSView()
        scrollView.documentView = documentView

        let stackView = NSStackView()
        stackView.orientation = .vertical
        stackView.alignment = .width
        stackView.spacing = 5
        stackView.translatesAutoresizingMaskIntoConstraints = false
        documentView.addSubview(stackView)

        // Flip coordinates helper
        let clipView = FlippedClipView()
        clipView.documentView = documentView
        scrollView.contentView = clipView

        stackView.topAnchor.constraint(equalTo: documentView.topAnchor, constant: 10).isActive = true
        stackView.leadingAnchor.constraint(equalTo: documentView.leadingAnchor, constant: 10).isActive = true
        stackView.trailingAnchor.constraint(equalTo: documentView.trailingAnchor, constant: -10).isActive = true

        // Close Button
        let closeButton = NSButton(title: "Close", target: self, action: #selector(closeDetailSheet(_:)))
        closeButton.bezelStyle = .rounded
        closeButton.frame = NSRect(x: 150, y: 10, width: 100, height: 32)
        closeButton.keyEquivalent = "\r"
        contentView.addSubview(closeButton)

        // Render List
        updateDetailStack(in: detailWindow, historyIndex: index)

        // Present
        self.window.beginSheet(detailWindow, completionHandler: nil)
    }

    func updateDetailStack(in detailWindow: NSWindow, historyIndex: Int) {
        // Find StackView
        guard let contentView = detailWindow.contentView,
              let scrollView = contentView.subviews.first(where: { $0 is NSScrollView }) as? NSScrollView,
              let documentView = scrollView.documentView,
              let stackView = documentView.subviews.first(where: { $0 is NSStackView }) as? NSStackView
        else { return }

        // Clear existing
        stackView.subviews.forEach { $0.removeFromSuperview() }

        // Validate Index
        guard historyIndex < historyList.count else {
            // Item might have been deleted completely
            self.window.endSheet(detailWindow)
            return
        }

        let currentItem = historyList[historyIndex]

        // If no windows left, remove item and close
        if currentItem.windows.isEmpty {
            var updatedHistory = historyList
            updatedHistory.remove(at: historyIndex)
            guard replaceHistory(with: updatedHistory) else { return }
            refreshHistoryList()
            self.window.endSheet(detailWindow)
            return
        }

        for (winIndex, win) in currentItem.windows.enumerated() {
            let row = NSView()
            row.wantsLayer = true
            row.layer?.borderColor = NSColor.separatorColor.cgColor
            row.layer?.borderWidth = 1
            row.layer?.cornerRadius = 5
            row.heightAnchor.constraint(equalToConstant: 50).isActive = true

            // Icon
            let iconImg = NSImageView()
            if let bID = win.bundleIdentifier,
               let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bID) {
                iconImg.image = NSWorkspace.shared.icon(forFile: url.path)
            } else {
                // Default icon
                iconImg.image = NSImage(systemSymbolName: "app.dashed", accessibilityDescription: nil)
            }
            iconImg.frame = NSRect(x: 10, y: 10, width: 30, height: 30)
            row.addSubview(iconImg)

            // App Name
            let appLabel = NSTextField(labelWithString: win.appName)
            appLabel.font = NSFont.boldSystemFont(ofSize: 12)
            appLabel.frame = NSRect(x: 50, y: 28, width: 200, height: 16)
            row.addSubview(appLabel)

            // Window Title
            let titleLabel = NSTextField(labelWithString: win.windowTitle ?? "(No Title)")
            titleLabel.font = NSFont.systemFont(ofSize: 10)
            titleLabel.textColor = .secondaryLabelColor
            titleLabel.frame = NSRect(x: 50, y: 8, width: 280, height: 14)
            row.addSubview(titleLabel)

            // Delete Button
            let btnWrapper = IndexButton(title: "✕", target: self, action: #selector(deleteSingleWindow(_:)))
            btnWrapper.historyIndex = historyIndex
            btnWrapper.windowIndex = winIndex
            btnWrapper.windowRef = detailWindow
            btnWrapper.bezelStyle = .inline
            btnWrapper.isBordered = false
            btnWrapper.frame = NSRect(x: 340, y: 15, width: 30, height: 20)
            btnWrapper.contentTintColor = .systemRed
            row.addSubview(btnWrapper)

            stackView.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: stackView.widthAnchor).isActive = true
        }

        // Adjust document height
        documentView.frame = NSRect(x: 0, y: 0, width: 400, height: CGFloat(currentItem.windows.count * 55 + 20))
    }

    @objc func closeDetailSheet(_ sender: NSButton) {
        if let sheet = sender.window {
            self.window.endSheet(sheet)
        }
    }

    // Helper class for button with indices
    class IndexButton: NSButton {
        var historyIndex: Int = 0
        var windowIndex: Int = 0
        weak var windowRef: NSWindow?
    }

    struct DeleteParams {
        let historyIndex: Int
        let windowIndex: Int
    }

    @objc func deleteSingleWindow(_ sender: IndexButton) {
        guard sender.historyIndex < historyList.count else { return }
        guard sender.windowIndex < historyList[sender.historyIndex].windows.count else { return }

        var updatedHistory = historyList
        updatedHistory[sender.historyIndex].windows.remove(at: sender.windowIndex)
        let removedHistoryItem = updatedHistory[sender.historyIndex].windows.isEmpty
        if removedHistoryItem {
            updatedHistory.remove(at: sender.historyIndex)
        }
        guard replaceHistory(with: updatedHistory) else { return }

        // Refresh Main List
        refreshHistoryList()

        // Refresh Detail View In-Place
        if let sheet = sender.windowRef {
            if removedHistoryItem {
                self.window.endSheet(sheet)
            } else {
                updateDetailStack(in: sheet, historyIndex: sender.historyIndex)
            }
        }
    }

    @objc func deleteWindowFromItem(_ sender: Any) {
        // Redundant
    }

    @objc func deleteHistoryItem(_ sender: NSButton) {
        let index = sender.tag
        if index < historyList.count {
            var updatedHistory = historyList
            updatedHistory.remove(at: index)
            guard replaceHistory(with: updatedHistory) else { return }
            refreshHistoryList()
        }
    }

    @objc func restoreHistoryItem(_ sender: NSButton) {
        let index = sender.tag
        if index < historyList.count {
            restoreWindows(historyList[index].windows)
        }
    }

    @objc func toggleFavorite(_ sender: NSButton) {
        let index = sender.tag
        if index < historyList.count {
            var updatedHistory = historyList
            updatedHistory[index].isFavorite.toggle()
            let normalizedHistory = HistoryManager.merge(
                newItems: [],
                into: updatedHistory
            ).history
            guard replaceHistory(with: normalizedHistory) else { return }
            refreshHistoryList()
        }
    }

    @objc func toggleFavoritesFilter() {
        showFavoritesOnly.toggle()

        // Update filter button appearance
        if let filterButton = window.contentView?.subviews.compactMap({ $0 as? NSButton }).first(where: { $0.tag == 999 }) {
            filterButton.title = showFavoritesOnly ? "❤️" : "♡"
        }

        refreshHistoryList()
    }

    @objc func topologyDidChange(_ notification: Notification) {
        print("DEBUG: Space or screen topology changed.")
        DispatchQueue.main.async { [weak self] in
            self?.refreshHistoryList()
        }
    }

    func ensureAccessibilityPermission() -> Bool {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true]
        guard AXIsProcessTrustedWithOptions(options as CFDictionary) else {
            updateStatus("Error: Accessibility Permissions Needed")
            return false
        }
        return true
    }

    // MARK: - Actions
    // MARK: - Logic
    // Global history list (all spaces combined)
    var historyList: [HistoryItem] = []

    func getHistoryFileURL() -> URL? {
        // Use Application Support directory
        guard let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return nil }

        let bundleID = Bundle.main.bundleIdentifier ?? "com.yoshhiide.Oyobidashi"
        let appDir = appSupport.appendingPathComponent(bundleID)
        return appDir.appendingPathComponent("history.json")
    }

    @discardableResult
    func replaceHistory(with updatedHistory: [HistoryItem]) -> Bool {
        guard let url = getHistoryFileURL() else {
            updateStatus("Could not locate history storage")
            return false
        }

        do {
            try HistoryStore(fileURL: url).save(updatedHistory)
            historyList = updatedHistory
            print("History saved to \(url.path)")
            return true
        } catch {
            print("Failed to save history: \(error)")
            updateStatus("Could not save history")
            return false
        }
    }

    func loadHistory() {
        guard let url = getHistoryFileURL() else { return }
        guard FileManager.default.fileExists(atPath: url.path) else {
            return
        }

        do {
            let store = HistoryStore(fileURL: url)
            let loadedHistory = try store.load()
            let normalizedHistory = HistoryManager.merge(
                newItems: [],
                into: loadedHistory
            ).history
            historyList = normalizedHistory
            if normalizedHistory.map(\.id) != loadedHistory.map(\.id) {
                do {
                    try store.save(normalizedHistory)
                } catch {
                    updateStatus("Could not normalize history storage")
                    print("Failed to normalize history: \(error)")
                }
            }
            print("History loaded from \(url.path) (\(historyList.count) items)")
        } catch {
            do {
                if let backupURL = try HistoryStore(fileURL: url).preserveUnreadableFile() {
                    print("Unreadable history preserved at \(backupURL.path)")
                }
            } catch {
                print("Failed to preserve unreadable history: \(error)")
            }
            updateStatus("History could not be loaded")
            print("Failed to load history: \(error)")
        }
    }


    // Filter state: show favorites only
    var showFavoritesOnly: Bool = false

    func listWindows(targetScreen: NSScreen? = nil, spaceUUID: String? = nil) -> [SavedWindow] {
        guard let windowInfoList = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]] else {
            return []
        }
        let targetDisplayUUID = targetScreen.flatMap { screen -> String? in
            guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else {
                return nil
            }
            return displayUUID(for: CGDirectDisplayID(number.uint32Value))
        }
        guard let resolvedSpaceUUID = spaceUUID ?? getCurrentSpaceUUID(on: targetDisplayUUID) else {
            return []
        }
        let topology = managedSpaceTopology()
        let targetScreenID = targetScreen.flatMap {
            ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
        }

        var validWindows: [SavedWindow] = []
        var accessibilityCache: [pid_t: [CGWindowID: CurrentWindowDescriptor]] = [:]

        for info in windowInfoList {
            guard let layer = info["kCGWindowLayer"] as? Int, layer == 0,
                  let id = info["kCGWindowNumber"] as? CGWindowID,
                  let pid = info["kCGWindowOwnerPID"] as? Int,
                  let appName = info["kCGWindowOwnerName"] as? String,
                  let boundsDict = info["kCGWindowBounds"] as? [String: Any],
                  let bounds = CGRect(dictionaryRepresentation: boundsDict as CFDictionary)
            else { continue }

            // Exclude own application (AppOyobidashi / Oyobidashi)
            if pid == Int(ProcessInfo.processInfo.processIdentifier) {
                continue
            }

            let windowTitle = info["kCGWindowName"] as? String

            // Filter: size > 50x50
            if bounds.width > 50 && bounds.height > 50 {
                guard let screen = screenMetadata(containing: bounds) else { continue }
                if let targetScreenID, screen.id != targetScreenID { continue }

                // Get Bundle ID
                let runningApp = NSRunningApplication(processIdentifier: pid_t(pid))
                let bundleID = runningApp?.bundleIdentifier
                let processID = pid_t(pid)
                let accessibilityWindows: [CGWindowID: CurrentWindowDescriptor]
                if let cached = accessibilityCache[processID] {
                    accessibilityWindows = cached
                } else {
                    let discovered = accessibilityWindowMap(for: processID)
                    accessibilityCache[processID] = discovered
                    accessibilityWindows = discovered
                }
                guard let accessibilityWindow = accessibilityWindows[id],
                      accessibilityWindow.canSetPosition || accessibilityWindow.canSetSize
                else {
                    continue
                }

                var membershipUUIDs = [resolvedSpaceUUID]
                var membershipWasInferred = true
                if let topology {
                    let resolution = WindowSpaceResolver.resolve(
                        reportedSpaceIDs: Array(windowSpaceIDs(windowID: id)),
                        displayUUID: screen.uuid,
                        topology: topology
                    )
                    if resolution.isUnsupportedSystemSpace || resolution.isUnresolved {
                        continue
                    }
                    let resolvedMemberships = resolution.spaceIDs.compactMap {
                        topology.record(id: $0)?.uuid
                    }
                    if !resolvedMemberships.isEmpty {
                        membershipUUIDs = resolvedMemberships
                        membershipWasInferred = resolution.wasInferred
                    }
                }

                validWindows.append(
                    SavedWindow(
                        id: id,
                        pid: processID,
                        appName: appName,
                        frame: bounds,
                        layer: layer,
                        screenID: screen.id,
                        bundleIdentifier: bundleID,
                        screenFrame: screen.frame,
                        windowIdentifier: accessibilityWindow.identifier,
                        windowTitle: accessibilityWindow.title ?? windowTitle,
                        spaceUUID: resolvedSpaceUUID,
                        displayUUID: screen.uuid,
                        spaceUUIDs: membershipUUIDs,
                        spaceAssignmentWasInferred: membershipWasInferred
                    )
                )
            }
        }

        print("DEBUG: listWindows found \(validWindows.count) windows. TargetScreen provided: \(targetScreen != nil)")
        return validWindows
    }
    // MARK: - Private CGS API for real-time space information
    // These are private APIs and not suitable for App Store distribution
    private let _CGSDefaultConnection: (@convention(c) () -> UInt32)? = {
        let handle = dlopen("/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics", RTLD_NOW)
        guard let sym = dlsym(handle, "CGSDefaultConnectionForThread") else { return nil }
        return unsafeBitCast(sym, to: (@convention(c) () -> UInt32).self)
    }()

    private let _CGSCopyManagedDisplaySpaces: (@convention(c) (UInt32) -> CFArray?)? = {
        let handle = dlopen("/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics", RTLD_NOW)
        guard let sym = dlsym(handle, "CGSCopyManagedDisplaySpaces") else { return nil }
        return unsafeBitCast(sym, to: (@convention(c) (UInt32) -> CFArray?).self)
    }()

    // Move windows between spaces (private API)
    // Move windows between spaces (private API)
    // NOTE: CGS API uses 'int' (Int32) for count, not 'Int' (Int64)
    // Legacy/Removed in some versions:
    // private let _CGSMoveWorkspaceWindowListToWorkspace ...

    // Modern Space Management APIs
    private let _CGSAddWindowsToSpaces: (@convention(c) (UInt32, CFArray, CFArray) -> Void)? = {
         let handle = dlopen("/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics", RTLD_NOW)
         guard let sym = dlsym(handle, "CGSAddWindowsToSpaces") else { return nil }
         return unsafeBitCast(sym, to: (@convention(c) (UInt32, CFArray, CFArray) -> Void).self)
    }()

    private let _CGSRemoveWindowsFromSpaces: (@convention(c) (UInt32, CFArray, CFArray) -> Void)? = {
         let handle = dlopen("/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics", RTLD_NOW)
         guard let sym = dlsym(handle, "CGSRemoveWindowsFromSpaces") else { return nil }
         return unsafeBitCast(sym, to: (@convention(c) (UInt32, CFArray, CFArray) -> Void).self)
    }()

    private let _CGSCopySpacesForWindows: (@convention(c) (UInt32, Int32, CFArray) -> CFArray?)? = {
         let handle = dlopen("/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics", RTLD_NOW)
         guard let sym = dlsym(handle, "CGSCopySpacesForWindows") else { return nil }
         return unsafeBitCast(sym, to: (@convention(c) (UInt32, Int32, CFArray) -> CFArray?).self)
    }()

    private let _CGSManagedDisplaySetCurrentSpace: (@convention(c) (UInt32, CFString, UInt64) -> CGError)? = {
        let handle = dlopen("/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics", RTLD_NOW)
        guard let sym = dlsym(handle, "CGSManagedDisplaySetCurrentSpace") else { return nil }
        return unsafeBitCast(
            sym,
            to: (@convention(c) (UInt32, CFString, UInt64) -> CGError).self
        )
    }()

    private let _CGSManagedDisplayGetCurrentSpace: (@convention(c) (UInt32, CFString) -> UInt64)? = {
        let handle = dlopen("/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics", RTLD_NOW)
        guard let sym = dlsym(handle, "CGSManagedDisplayGetCurrentSpace") else { return nil }
        return unsafeBitCast(
            sym,
            to: (@convention(c) (UInt32, CFString) -> UInt64).self
        )
    }()

    private let _AXUIElementGetWindow: (@convention(c) (AXUIElement, UnsafeMutablePointer<CGWindowID>) -> AXError)? = {
        let handle = dlopen("/System/Library/Frameworks/ApplicationServices.framework/ApplicationServices", RTLD_NOW)
        guard let sym = dlsym(handle, "_AXUIElementGetWindow") else { return nil }
        return unsafeBitCast(
            sym,
            to: (@convention(c) (AXUIElement, UnsafeMutablePointer<CGWindowID>) -> AXError).self
        )
    }()

    private let _AXUIElementCreateWithRemoteToken: (@convention(c) (CFData) -> Unmanaged<AXUIElement>?)? = {
        let handle = dlopen("/System/Library/Frameworks/ApplicationServices.framework/ApplicationServices", RTLD_NOW)
        guard let sym = dlsym(handle, "_AXUIElementCreateWithRemoteToken") else { return nil }
        return unsafeBitCast(
            sym,
            to: (@convention(c) (CFData) -> Unmanaged<AXUIElement>?).self
        )
    }()

    /// Get the display UUID where the app window is located
    func getWindowDisplayUUID() -> String? {
        displayUUID(for: getCurrentDisplayID())
    }

    func displayUUID(for displayID: CGDirectDisplayID) -> String? {
        if let displayUUID = CGDisplayCreateUUIDFromDisplayID(displayID)?.takeRetainedValue() {
            return CFUUIDCreateString(nil, displayUUID) as String?
        }
        return nil
    }

    func activeDisplayIDs() -> [CGDirectDisplayID] {
        var displayCount: UInt32 = 0
        guard CGGetActiveDisplayList(0, nil, &displayCount) == .success,
              displayCount > 0
        else {
            return [CGMainDisplayID()]
        }

        var displayIDs = [CGDirectDisplayID](
            repeating: CGDirectDisplayID(),
            count: Int(displayCount)
        )
        var actualCount = displayCount
        let result = displayIDs.withUnsafeMutableBufferPointer { buffer in
            CGGetActiveDisplayList(displayCount, buffer.baseAddress, &actualCount)
        }
        guard result == .success else {
            return [CGMainDisplayID()]
        }
        return Array(displayIDs.prefix(Int(actualCount)))
    }

    func displayID(for displayUUID: String) -> CGDirectDisplayID? {
        for displayID in activeDisplayIDs() {
            if self.displayUUID(for: displayID) == displayUUID {
                return displayID
            }
        }
        return nil
    }

    func screen(for displayUUID: String) -> NSScreen? {
        NSScreen.screens.first { screen in
            guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else {
                return false
            }
            return self.displayUUID(for: CGDirectDisplayID(number.uint32Value)) == displayUUID
        }
    }

    func screenMetadata(containing frame: CGRect) -> (
        id: CGDirectDisplayID,
        frame: CGRect,
        uuid: String?
    )? {
        var bestMatch: (id: CGDirectDisplayID, frame: CGRect, area: CGFloat)?
        for id in activeDisplayIDs() {
            let screenFrame = CGDisplayBounds(id)
            let intersection = screenFrame.intersection(frame)
            let area = intersection.isNull ? 0 : intersection.width * intersection.height
            if area > (bestMatch?.area ?? 0) {
                bestMatch = (id, screenFrame, area)
            }
        }
        guard let bestMatch, bestMatch.area > 0 else {
            return nil
        }
        return (bestMatch.id, bestMatch.frame, displayUUID(for: bestMatch.id))
    }


    func getCurrentDisplayID() -> CGDirectDisplayID {
        // Find screen containing window center
        guard let win = window else { return CGMainDisplayID() }
        let appCenter = CGPoint(x: win.frame.midX, y: win.frame.midY)

        for screen in NSScreen.screens {
            if screen.frame.contains(appCenter) {
                return (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? CGMainDisplayID()
            }
        }
        return CGMainDisplayID()
    }

    func managedSpaceTopology() -> ManagedSpaceTopology? {
        guard let defaultConnection = _CGSDefaultConnection,
              let copyManagedDisplaySpaces = _CGSCopyManagedDisplaySpaces,
              let displays = copyManagedDisplaySpaces(defaultConnection()) as? [[String: Any]]
        else {
            return nil
        }

        var records: [ManagedSpaceRecord] = []
        var desktopNumber = 0
        for display in displays {
            guard let displayUUID = display["Display Identifier"] as? String,
                  let spaces = display["Spaces"] as? [[String: Any]]
            else {
                continue
            }
            let currentSpace = display["Current Space"] as? [String: Any]
            let currentSpaceID = managedSpaceID(from: currentSpace)

            for space in spaces {
                guard let id = managedSpaceID(from: space),
                      let uuid = space["uuid"] as? String
                else {
                    continue
                }
                let type = (space["type"] as? NSNumber)?.intValue
                    ?? (space["type"] as? Int)
                    ?? 0
                let isUserSpace = type == 0
                if isUserSpace {
                    desktopNumber += 1
                }
                records.append(
                    ManagedSpaceRecord(
                        id: id,
                        uuid: uuid,
                        displayUUID: displayUUID,
                        desktopNumber: isUserSpace ? desktopNumber : nil,
                        isCurrent: id == currentSpaceID,
                        isUserSpace: isUserSpace
                    )
                )
            }
        }
        return ManagedSpaceTopology(records: records)
    }

    func managedSpaceID(from dictionary: [String: Any]?) -> UInt64? {
        if let managedID = dictionary?["ManagedSpaceID"] as? NSNumber {
            return managedID.uint64Value
        }
        return (dictionary?["id64"] as? NSNumber)?.uint64Value
    }

    func getCurrentSpaceUUID(on displayUUID: String? = nil) -> String? {
        guard let topology = managedSpaceTopology() else {
            return nil
        }
        if let displayUUID = displayUUID ?? getWindowDisplayUUID(),
           let current = topology.currentSpace(on: displayUUID) {
            return current.uuid
        }
        return topology.firstCurrentUserSpace?.uuid
    }

    func getCurrentManagedSpaceID(on displayUUID: String? = nil) -> UInt64? {
        guard let topology = managedSpaceTopology() else {
            return nil
        }
        if let displayUUID = displayUUID ?? getWindowDisplayUUID(),
           let current = topology.currentSpace(on: displayUUID) {
            return current.id
        }
        return topology.firstCurrentUserSpace?.id
    }

    func getSpaceNumber(for uuid: String) -> Int? {
        managedSpaceTopology()?.record(uuid: uuid)?.desktopNumber
    }

    func currentWindowID(for axWindow: AXUIElement, expectedPID: pid_t) -> CGWindowID? {
        guard let getWindow = _AXUIElementGetWindow else {
            print("DEBUG: _AXUIElementGetWindow is unavailable; skipping Space move")
            return nil
        }

        var candidate: CGWindowID = 0
        guard getWindow(axWindow, &candidate) == .success else {
            return nil
        }

        return WindowIdentityValidator.validatedWindowID(
            candidate: candidate,
            expectedPID: expectedPID,
            ownerPID: windowOwnerPID
        )
    }

    func windowOwnerPID(for windowID: CGWindowID) -> pid_t? {
        guard let info = windowServerInfo(for: windowID),
              let ownerPID = info[kCGWindowOwnerPID as String] as? NSNumber
        else {
            return nil
        }

        return pid_t(ownerPID.int32Value)
    }

    func windowLayer(for windowID: CGWindowID) -> Int? {
        guard let info = windowServerInfo(for: windowID),
              let layer = info[kCGWindowLayer as String] as? NSNumber
        else {
            return nil
        }
        return layer.intValue
    }

    func windowServerInfo(for windowID: CGWindowID) -> [String: Any]? {
        guard let infoList = CGWindowListCopyWindowInfo(
            .optionIncludingWindow,
            windowID
        ) as? [[String: Any]] else {
            return nil
        }
        return infoList.first { info in
            guard let number = info[kCGWindowNumber as String] as? NSNumber else {
                return false
            }
            return number.uint32Value == windowID
        }
    }

    func windowServerFrame(for windowID: CGWindowID) -> CGRect? {
        guard let bounds = windowServerInfo(for: windowID)?[
            kCGWindowBounds as String
        ] as? [String: Any] else {
            return nil
        }
        return CGRect(dictionaryRepresentation: bounds as CFDictionary)
    }

    struct LiveAXWindow {
        let element: AXUIElement
        let descriptor: CurrentWindowDescriptor
    }

    func liveAXWindow(for axWindow: AXUIElement, processID: pid_t) -> LiveAXWindow? {
        guard let windowID = currentWindowID(for: axWindow, expectedPID: processID),
              let layer = windowLayer(for: windowID),
              layer == 0,
              let frame = accessibilityFrame(for: axWindow),
              frame.width > 50,
              frame.height > 50
        else {
            return nil
        }

        return LiveAXWindow(
            element: axWindow,
            descriptor: CurrentWindowDescriptor(
                id: windowID,
                pid: processID,
                title: accessibilityString(for: axWindow, attribute: kAXTitleAttribute),
                identifier: accessibilityString(for: axWindow, attribute: kAXIdentifierAttribute),
                frame: frame,
                layer: layer,
                canSetPosition: accessibilityAttributeIsSettable(
                    for: axWindow,
                    attribute: kAXPositionAttribute
                ),
                canSetSize: accessibilityAttributeIsSettable(
                    for: axWindow,
                    attribute: kAXSizeAttribute
                )
            )
        )
    }

    func offSpaceAXWindows(
        for processID: pid_t,
        targetWindowIDs: Set<CGWindowID>
    ) -> [CGWindowID: AXUIElement] {
        guard let createWithRemoteToken = _AXUIElementCreateWithRemoteToken,
              let getWindow = _AXUIElementGetWindow
        else {
            return [:]
        }
        let validatedTargets = Set(targetWindowIDs.filter {
            windowOwnerPID(for: $0) == processID && windowLayer(for: $0) == 0
        })
        guard !validatedTargets.isEmpty else {
            return [:]
        }

        // AXWindows omits windows on inactive Spaces. Restrict the private
        // remote-token fallback to WindowServer-validated IDs from the same
        // saved process and a short time budget; never enumerate arbitrary
        // applications or accept a different window ID.
        let deadline = ProcessInfo.processInfo.systemUptime + 0.35
        var found: [CGWindowID: AXUIElement] = [:]
        var elementID = UInt64(0)
        while ProcessInfo.processInfo.systemUptime < deadline,
              found.count < validatedTargets.count {
            autoreleasepool {
                let token = AXRemoteTokenBuilder.token(pid: processID, elementID: elementID)
                guard let candidate = createWithRemoteToken(token as CFData)?.takeRetainedValue()
                else {
                    return
                }
                var candidateWindowID: CGWindowID = 0
                guard getWindow(candidate, &candidateWindowID) == .success,
                      validatedTargets.contains(candidateWindowID),
                      found[candidateWindowID] == nil,
                      accessibilityString(for: candidate, attribute: kAXRoleAttribute) == kAXWindowRole
                else {
                    return
                }
                found[candidateWindowID] = candidate
            }
            elementID &+= 1
        }
        return found
    }

    func liveAXWindows(
        for processID: pid_t,
        includingWindowIDs: Set<CGWindowID> = []
    ) -> [LiveAXWindow] {
        let appRef = AXUIElementCreateApplication(processID)
        var value: AnyObject?
        let axWindows: [AXUIElement]
        if AXUIElementCopyAttributeValue(
            appRef,
            kAXWindowsAttribute as CFString,
            &value
        ) == .success,
        let discovered = value as? [AXUIElement] {
            axWindows = discovered
        } else {
            axWindows = []
        }

        var result = axWindows.compactMap {
            liveAXWindow(for: $0, processID: processID)
        }
        var discoveredWindowIDs = Set(result.compactMap(\.descriptor.id))
        let missingWindowIDs = includingWindowIDs.subtracting(discoveredWindowIDs)
        let offSpaceWindows = offSpaceAXWindows(
            for: processID,
            targetWindowIDs: missingWindowIDs
        )
        for windowID in missingWindowIDs.sorted() {
            guard let element = offSpaceWindows[windowID],
                  let liveWindow = liveAXWindow(for: element, processID: processID),
                  let discoveredID = liveWindow.descriptor.id,
                  discoveredWindowIDs.insert(discoveredID).inserted
            else {
                continue
            }
            result.append(liveWindow)
        }
        if !offSpaceWindows.isEmpty {
            print("DEBUG: Resolved \(offSpaceWindows.count) off-Space window(s) for PID \(processID)")
        }
        return result
    }

    func accessibilityWindowMap(for processID: pid_t) -> [CGWindowID: CurrentWindowDescriptor] {
        liveAXWindows(for: processID).reduce(into: [:]) { result, liveWindow in
            if let windowID = liveWindow.descriptor.id {
                result[windowID] = liveWindow.descriptor
            }
        }
    }

    func accessibilityString(for element: AXUIElement, attribute: String) -> String? {
        var value: AnyObject?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else {
            return nil
        }
        return value as? String
    }

    func accessibilityAttributeIsSettable(
        for element: AXUIElement,
        attribute: String
    ) -> Bool {
        var isSettable = DarwinBoolean(false)
        return AXUIElementIsAttributeSettable(
            element,
            attribute as CFString,
            &isSettable
        ) == .success && isSettable.boolValue
    }

    func accessibilityFrame(for element: AXUIElement) -> CGRect? {
        var positionObject: AnyObject?
        var sizeObject: AnyObject?
        guard AXUIElementCopyAttributeValue(
            element,
            kAXPositionAttribute as CFString,
            &positionObject
        ) == .success,
        AXUIElementCopyAttributeValue(
            element,
            kAXSizeAttribute as CFString,
            &sizeObject
        ) == .success,
        let positionObject,
        let sizeObject,
        CFGetTypeID(positionObject) == AXValueGetTypeID(),
        CFGetTypeID(sizeObject) == AXValueGetTypeID()
        else {
            return nil
        }

        let positionValue = positionObject as! AXValue
        let sizeValue = sizeObject as! AXValue
        guard AXValueGetType(positionValue) == .cgPoint,
              AXValueGetType(sizeValue) == .cgSize
        else {
            return nil
        }

        var position = CGPoint.zero
        var size = CGSize.zero
        guard AXValueGetValue(positionValue, .cgPoint, &position),
              AXValueGetValue(sizeValue, .cgSize, &size)
        else {
            return nil
        }
        return CGRect(origin: position, size: size)
    }

    func windowSpaceIDs(windowID: CGWindowID) -> Set<UInt64> {
        guard let defaultConnection = _CGSDefaultConnection,
              let copySpacesForWindows = _CGSCopySpacesForWindows,
              let result = copySpacesForWindows(
                defaultConnection(),
                7,
                [NSNumber(value: windowID)] as CFArray
              ) as? [NSNumber]
        else {
            return []
        }
        return Set(result.map(\.uint64Value))
    }

    func waitForWindowSpaceMembership(
        windowID: CGWindowID,
        topology: ManagedSpaceTopology,
        matches: (Set<UInt64>) -> Bool
    ) -> Bool {
        SpaceMembershipVerifier.satisfiesEventually(
            maximumAttempts: 21,
            read: {
                self.windowSpaceIDs(windowID: windowID)
                    .intersection(topology.userSpaceIDs)
            },
            matches: matches,
            wait: {
                Thread.sleep(forTimeInterval: 0.05)
            }
        )
    }

    @discardableResult
    func applyWindowSpaceMembership(
        windowID: CGWindowID,
        desiredSpaceIDs: Set<UInt64>,
        topology: ManagedSpaceTopology? = nil
    ) -> Bool {
        guard !desiredSpaceIDs.isEmpty,
              let defaultConnection = _CGSDefaultConnection,
              let addWindowsToSpaces = _CGSAddWindowsToSpaces,
              let removeWindowsFromSpaces = _CGSRemoveWindowsFromSpaces,
              let topology = topology ?? managedSpaceTopology()
        else {
            return false
        }

        let originalMembership = windowSpaceIDs(windowID: windowID)
        let originalUserMembership = originalMembership.intersection(topology.userSpaceIDs)
        let desiredUserMembership = desiredSpaceIDs.intersection(topology.userSpaceIDs)
        guard !originalUserMembership.isEmpty,
              !desiredUserMembership.isEmpty
        else {
            return false
        }

        let plan = SpaceMembershipPlanner.plan(
            current: originalMembership,
            desired: desiredUserMembership,
            mutableSpaceIDs: topology.userSpaceIDs
        )
        let connection = defaultConnection()
        let windows = [NSNumber(value: windowID)] as CFArray

        func apply(
            _ membershipPlan: SpaceMembershipPlan,
            expectedUserMembership: Set<UInt64>
        ) -> Bool {
            if !membershipPlan.additions.isEmpty {
                addWindowsToSpaces(
                    connection,
                    windows,
                    membershipPlan.additions.map(NSNumber.init(value:)) as CFArray
                )
                guard waitForWindowSpaceMembership(
                    windowID: windowID,
                    topology: topology,
                    matches: { expectedUserMembership.isSubset(of: $0) }
                ) else {
                    return false
                }
            }
            if !membershipPlan.removals.isEmpty {
                removeWindowsFromSpaces(
                    connection,
                    windows,
                    membershipPlan.removals.map(NSNumber.init(value:)) as CFArray
                )
            }
            return waitForWindowSpaceMembership(
                windowID: windowID,
                topology: topology,
                matches: { $0 == expectedUserMembership }
            )
        }

        guard apply(plan, expectedUserMembership: desiredUserMembership) else {
            let finalUserMembership = windowSpaceIDs(windowID: windowID)
                .intersection(topology.userSpaceIDs)
            let rollbackPlan = SpaceMembershipPlanner.plan(
                current: finalUserMembership,
                desired: originalUserMembership,
                mutableSpaceIDs: topology.userSpaceIDs
            )
            if !apply(rollbackPlan, expectedUserMembership: originalUserMembership) {
                print("ERROR: Could not roll back Space membership for window \(windowID)")
            }
            return false
        }
        return true
    }

    func applyAccessibilityFrameAttributes(
        _ frame: CGRect,
        for liveWindow: LiveAXWindow
    ) -> (position: AXError?, size: AXError?)? {
        var position = frame.origin
        var size = frame.size
        guard let positionValue = AXValueCreate(.cgPoint, &position),
              let sizeValue = AXValueCreate(.cgSize, &size)
        else {
            return nil
        }

        let positionResult = liveWindow.descriptor.canSetPosition
            ? AXUIElementSetAttributeValue(
                liveWindow.element,
                kAXPositionAttribute as CFString,
                positionValue
            )
            : nil
        let sizeResult = liveWindow.descriptor.canSetSize
            ? AXUIElementSetAttributeValue(
                liveWindow.element,
                kAXSizeAttribute as CFString,
                sizeValue
            )
            : nil
        return (positionResult, sizeResult)
    }

    func accessibilityFrameAttributeRequestSucceeded(
        _ result: (position: AXError?, size: AXError?),
        for liveWindow: LiveAXWindow
    ) -> Bool {
        let attempted = liveWindow.descriptor.canSetPosition
            || liveWindow.descriptor.canSetSize
        return attempted
            && result.position.map { $0 == .success } != false
            && result.size.map { $0 == .success } != false
    }

    func requestAccessibilityFrame(
        _ frame: CGRect,
        for liveWindow: LiveAXWindow
    ) -> Bool {
        guard let result = applyAccessibilityFrameAttributes(
            frame,
            for: liveWindow
        ) else {
            return false
        }
        let succeeded = accessibilityFrameAttributeRequestSucceeded(
            result,
            for: liveWindow
        )
        if !succeeded {
            let positionCode = result.position.map { String($0.rawValue) }
                ?? "not-settable"
            let sizeCode = result.size.map { String($0.rawValue) }
                ?? "not-settable"
            print(
                "DEBUG: Could not request frame for PID \(liveWindow.descriptor.pid) "
                    + "(position: \(positionCode), size: \(sizeCode), frame: \(frame))"
            )
        }
        return succeeded
    }

    func setAccessibilityFrame(
        _ frame: CGRect,
        for liveWindow: LiveAXWindow
    ) -> Bool {
        guard let result = applyAccessibilityFrameAttributes(
            frame,
            for: liveWindow
        ) else {
            return false
        }
        let actualFrame = accessibilityFrame(for: liveWindow.element)
        let succeeded = WindowFrameRestoreEvaluator.succeeded(
            canSetPosition: liveWindow.descriptor.canSetPosition,
            canSetSize: liveWindow.descriptor.canSetSize,
            positionSucceeded: result.position.map { $0 == .success },
            sizeSucceeded: result.size.map { $0 == .success },
            expectedFrame: frame,
            actualFrame: actualFrame
        )
        if !succeeded {
            let positionCode = result.position.map { String($0.rawValue) }
                ?? "not-settable"
            let sizeCode = result.size.map { String($0.rawValue) }
                ?? "not-settable"
            print(
                "DEBUG: Could not restore frame for PID \(liveWindow.descriptor.pid) "
                    + "(position: \(positionCode), size: \(sizeCode), "
                    + "expected: \(frame), actual: \(String(describing: actualFrame)))"
            )
        }
        return succeeded
    }

    func switchDisplay(
        _ displayUUID: String,
        to spaceID: UInt64
    ) -> Bool {
        guard let defaultConnection = _CGSDefaultConnection,
              let setCurrentSpace = _CGSManagedDisplaySetCurrentSpace,
              let getCurrentSpace = _CGSManagedDisplayGetCurrentSpace
        else {
            return false
        }
        let connection = defaultConnection()
        if getCurrentSpace(connection, displayUUID as CFString) == spaceID {
            return true
        }
        guard setCurrentSpace(
            connection,
            displayUUID as CFString,
            spaceID
        ) == .success else {
            return false
        }
        for attempt in 0..<21 {
            if getCurrentSpace(connection, displayUUID as CFString) == spaceID {
                return true
            }
            if attempt < 20 {
                Thread.sleep(forTimeInterval: 0.05)
            }
        }
        return false
    }

    func currentSpaceID(on displayUUID: String) -> UInt64? {
        guard let defaultConnection = _CGSDefaultConnection,
              let getCurrentSpace = _CGSManagedDisplayGetCurrentSpace
        else {
            return nil
        }
        return getCurrentSpace(defaultConnection(), displayUUID as CFString)
    }

    func frontmostStandardWindowID(at point: CGPoint) -> CGWindowID? {
        guard let windows = CGWindowListCopyWindowInfo(
            [.optionOnScreenOnly, .excludeDesktopElements],
            kCGNullWindowID
        ) as? [[String: Any]] else {
            return nil
        }

        for windowInfo in windows {
            let layer = (windowInfo[kCGWindowLayer as String] as? NSNumber)?.intValue
                ?? windowInfo[kCGWindowLayer as String] as? Int
                ?? -1
            guard layer == 0,
                  let number = windowInfo[kCGWindowNumber as String] as? NSNumber,
                  let boundsDictionary = windowInfo[kCGWindowBounds as String]
                    as? [String: Any],
                  let bounds = CGRect(
                    dictionaryRepresentation: boundsDictionary as CFDictionary
                  ),
                  bounds.contains(point)
            else {
                continue
            }
            let alpha = (windowInfo[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 1
            if alpha > 0.01 {
                return CGWindowID(number.uint32Value)
            }
        }
        return nil
    }

    func waitUntilWindowIsFrontmost(
        windowID: CGWindowID,
        at point: CGPoint
    ) -> Bool {
        ConsecutiveMatchVerifier.satisfiesEventually(
            requiredConsecutiveMatches: 2,
            maximumAttempts: 12,
            read: { self.frontmostStandardWindowID(at: point) },
            matches: { $0 == windowID },
            wait: { Thread.sleep(forTimeInterval: 0.05) }
        )
    }

    func titleBarFocusPoint(for window: AXUIElement, frame: CGRect) -> CGPoint {
        var titleElementObject: AnyObject?
        if AXUIElementCopyAttributeValue(
            window,
            kAXTitleUIElementAttribute as CFString,
            &titleElementObject
        ) == .success,
        let titleElementObject,
        CFGetTypeID(titleElementObject) == AXUIElementGetTypeID(),
        let titleFrame = accessibilityFrame(for: titleElementObject as! AXUIElement) {
            let candidate = CGPoint(x: titleFrame.midX, y: titleFrame.midY)
            if frame.insetBy(dx: 2, dy: 2).contains(candidate) {
                return candidate
            }
        }
        return CGPoint(x: frame.midX, y: frame.minY + min(8, frame.height / 2))
    }

    func makeExactWindowFrontmost(
        _ liveWindow: LiveAXWindow,
        windowID: CGWindowID,
        sourceSpace: ManagedSpaceRecord,
        at point: CGPoint
    ) -> Bool {
        let application = AXUIElementCreateApplication(liveWindow.descriptor.pid)
        guard AXUIElementSetAttributeValue(
                liveWindow.element,
                kAXMainAttribute as CFString,
                kCFBooleanTrue
              ) == .success
        else {
            return false
        }

        // AXMain defines the one document window that would become active for
        // an inactive app. Focus it before making the process frontmost so an
        // arbitrary same-app window on another Desktop is not selected.
        _ = AXUIElementSetAttributeValue(
            application,
            kAXFocusedWindowAttribute as CFString,
            liveWindow.element
        )
        guard AXUIElementSetAttributeValue(
                application,
                kAXFrontmostAttribute as CFString,
                kCFBooleanTrue
              ) == .success,
              AXUIElementPerformAction(
                liveWindow.element,
                kAXRaiseAction as CFString
              ) == .success,
              currentSpaceID(on: sourceSpace.displayUUID) == sourceSpace.id,
              windowSpaceIDs(windowID: windowID).contains(sourceSpace.id)
        else {
            return false
        }
        return waitUntilWindowIsFrontmost(windowID: windowID, at: point)
    }

    func windowIsOnscreen(windowID: CGWindowID) -> Bool {
        guard let value = windowServerInfo(for: windowID)?[
            kCGWindowIsOnscreen as String
        ] as? NSNumber else {
            return false
        }
        return value.boolValue
    }

    @objc func activateHistorySpace(_ sender: NSButton) {
        let index = sender.tag
        guard index < historyList.count else { return }
        let item = historyList[index]
        guard let topology = managedSpaceTopology(),
              let targetSpace = topology.record(uuid: item.spaceUUID),
              targetSpace.isUserSpace
        else {
            updateStatus("Desktop not found")
            return
        }
        guard let defaultConnection = _CGSDefaultConnection,
              let setCurrentSpace = _CGSManagedDisplaySetCurrentSpace,
              let getCurrentSpace = _CGSManagedDisplayGetCurrentSpace
        else {
            updateStatus("Desktop switching is unavailable")
             return
        }

        var originalMembership: Set<UInt64> = []
        if let win = self.window {
            let windowID = CGWindowID(win.windowNumber)
            originalMembership = windowSpaceIDs(windowID: windowID)
            guard applyWindowSpaceMembership(
                windowID: windowID,
                desiredSpaceIDs: [targetSpace.id],
                topology: topology
            ) else {
                updateStatus("Could not move Oyobidashi to target Desktop")
                return
            }
        }

        let connection = defaultConnection()
        let switchResult = setCurrentSpace(
            connection,
            targetSpace.displayUUID as CFString,
            targetSpace.id
        )
        let switchedSpaceID = getCurrentSpace(connection, targetSpace.displayUUID as CFString)
        guard switchResult == .success, switchedSpaceID == targetSpace.id else {
            if let win = self.window, !originalMembership.isEmpty {
                applyWindowSpaceMembership(
                    windowID: CGWindowID(win.windowNumber),
                    desiredSpaceIDs: originalMembership,
                    topology: topology
                )
            }
            updateStatus("Could not switch Desktop")
            return
        }

        let spaceNumber = targetSpace.desktopNumber ?? item.spaceNumber
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            if let targetScreen = self.screen(for: targetSpace.displayUUID) {
                let centeredFrame = WindowPlacement.centeredFrame(
                    windowSize: self.window.frame.size,
                    targetScreenFrame: targetScreen.visibleFrame
                )
                self.window.setFrame(centeredFrame, display: true)
            } else {
                self.window.center()
            }
            self.window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            self.updateStatus("Switched to Desktop \(spaceNumber.map(String.init) ?? "?")")
        }
    }

    @objc func saveClicked() {
        print("DEBUG: Save clicked")
        guard ensureAccessibilityPermission() else { return }

        // Force activation to refresh window server context if needed
        NSApp.activate(ignoringOtherApps: true)

        let currentDisplayID = getCurrentDisplayID()
        guard let currentDisplayUUID = displayUUID(for: currentDisplayID),
              let spaceUUID = getCurrentSpaceUUID(on: currentDisplayUUID)
        else {
            updateStatus("Could not determine current Desktop")
            return
        }

        // Get all visible windows and filter by identifying which match our current display
        let currentWindows = listWindows(targetScreen: nil, spaceUUID: spaceUUID)
            .filter { $0.screenID == currentDisplayID }

        if currentWindows.isEmpty {
            print("DEBUG: No windows to save.")
            updateStatus("No windows found.")
            return
        }

        // Get Space Number
        let spaceNum = getSpaceNumber(for: spaceUUID)

        // Create new item
        let newItem = HistoryItem(id: UUID(), timestamp: Date(), windows: currentWindows, spaceNumber: spaceNum, spaceUUID: spaceUUID)

        let mergeResult = HistoryManager.merge(
            newItems: [newItem],
            into: historyList
        )
        guard !mergeResult.insertedItems.isEmpty else {
            print("DEBUG: No changes detected. Skipping save.")
            updateStatus("No changes detected.")
            return
        }
        guard replaceHistory(with: mergeResult.history) else { return }

        print("DEBUG: History saved. Total count: \(historyList.count)")
        let statusText = spaceNum != nil ? "Saved for Desktop \(spaceNum!)" : "Saved!"
        updateStatus("\(statusText) (\(historyList.count) items)")

        // Refresh UI List
        refreshHistoryList()
    }

    func updateStatus(_ text: String) {
        if Thread.isMainThread {
            statusLabel?.stringValue = text
            restoreInteractionBlocker?.update(detail: text)
        } else {
            DispatchQueue.main.async { [weak self] in
                self?.statusLabel?.stringValue = text
                self?.restoreInteractionBlocker?.update(detail: text)
            }
        }
    }

    private func writeRestoreTrace(_ line: String) {
        guard let restoreTracePath, !restoreTracePath.isEmpty else { return }
        let destination = URL(fileURLWithPath: restoreTracePath)
        let payload = "\(Date().timeIntervalSince1970) \(line)\n"
        guard let data = payload.data(using: .utf8) else { return }

        do {
            try FileManager.default.createDirectory(
                at: destination.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            if !FileManager.default.fileExists(atPath: destination.path) {
                _ = FileManager.default.createFile(
                    atPath: destination.path,
                    contents: nil
                )
            }
            let handle = try FileHandle(forWritingTo: destination)
            try handle.seekToEnd()
            try handle.write(contentsOf: data)
            try handle.close()
        } catch {
            print("ERROR: Could not write Restore trace: \(error)")
        }
    }

    func beginRestoreInteractionLock() {
        restoreInteractionBlocker?.removeFromSuperview()
        guard let contentView = window.contentView else { return }

        restoreControlStates = controls(in: contentView).map {
            ($0, $0.isEnabled)
        }
        setControlsEnabled(false, in: contentView)
        let blocker = RestoreInteractionBlockerView(frame: contentView.bounds)
        blocker.autoresizingMask = [.width, .height]
        contentView.addSubview(blocker, positioned: .above, relativeTo: nil)
        restoreInteractionBlocker = blocker
        blocker.start(detail: "Preparing windows…")
        window.isMovable = false
        window.isMovableByWindowBackground = false
    }

    func completeRestoreInteractionLock(status: String) {
        restoreInteractionBlocker?.stop()
        restoreInteractionBlocker?.removeFromSuperview()
        restoreInteractionBlocker = nil
        for state in restoreControlStates {
            state.control.isEnabled = state.isEnabled
        }
        restoreControlStates.removeAll()
        restoreIsInProgress = false
        refreshHistoryList()
        window.ignoresMouseEvents = false
        window.isMovable = true
        window.isMovableByWindowBackground = true
        updateStatus(status)
    }

    func prepareRestoreInteractionCompletion() {
        window.makeKeyAndOrderFront(nil)
        NSApp.activate()
        updateStatus("Finalizing...")
    }

    func controls(in view: NSView) -> [NSControl] {
        let current = (view as? NSControl).map { [$0] } ?? []
        return current + view.subviews.flatMap(controls(in:))
    }

    func setControlsEnabled(_ enabled: Bool, in view: NSView) {
        for control in controls(in: view) {
            control.isEnabled = enabled
        }
    }

    // MARK: - Save All Logic
    @objc func saveAllClicked() {
        print("DEBUG: Save All clicked")
        guard ensureAccessibilityPermission() else { return }
        guard let defaultConnection = _CGSDefaultConnection,
              let getSpacesFunc = _CGSCopySpacesForWindows,
              let topology = managedSpaceTopology()
        else {
            updateStatus("Private API unavailable")
            return
        }
        let conn = defaultConnection()

        var windowsBySpaceUUID: [String: [SavedWindow]] = [:]
        var savedWindowCount = 0
        var inferredWindowCount = 0
        var unsupportedSystemSpaceCount = 0
        var unresolvedSpaceCount = 0
        var nonRestorableWindowCount = 0
        let runningApps = NSWorkspace.shared.runningApplications
            .filter {
                $0.processIdentifier != ProcessInfo.processInfo.processIdentifier
                    && $0.activationPolicy != .prohibited
            }
            .sorted { $0.processIdentifier < $1.processIdentifier }

        for runningApp in runningApps {
            let processID = runningApp.processIdentifier
            let appName = runningApp.localizedName
                ?? runningApp.bundleIdentifier
                ?? "Unknown Application"

            for liveWindow in liveAXWindows(for: processID) {
                let descriptor = liveWindow.descriptor
                guard let windowID = descriptor.id,
                      descriptor.canSetPosition || descriptor.canSetSize
                else {
                    nonRestorableWindowCount += 1
                    continue
                }
                let screen = screenMetadata(containing: descriptor.frame)
                let reportedSpaceIDs: [UInt64]
                if let result = getSpacesFunc(
                    conn,
                    7,
                    [NSNumber(value: windowID)] as CFArray
                   ) as? [NSNumber] {
                    reportedSpaceIDs = result.map(\.uint64Value)
                } else {
                    reportedSpaceIDs = []
                }
                let resolution = WindowSpaceResolver.resolve(
                    reportedSpaceIDs: reportedSpaceIDs,
                    displayUUID: screen?.uuid,
                    topology: topology
                )
                if resolution.isUnsupportedSystemSpace {
                    unsupportedSystemSpaceCount += 1
                    continue
                }
                if resolution.isUnresolved {
                    unresolvedSpaceCount += 1
                    continue
                }
                let spaceRecords = resolution.spaceIDs.compactMap(topology.record(id:))
                guard !spaceRecords.isEmpty else { continue }

                let spaceUUIDs = spaceRecords.map(\.uuid)
                if resolution.wasInferred {
                    inferredWindowCount += 1
                }
                savedWindowCount += 1

                for spaceRecord in spaceRecords {
                    let savedWindow = SavedWindow(
                        id: windowID,
                        pid: processID,
                        appName: appName,
                        frame: descriptor.frame,
                        layer: descriptor.layer,
                        screenID: screen?.id ?? 0,
                        bundleIdentifier: runningApp.bundleIdentifier,
                        screenFrame: screen?.frame,
                        windowIdentifier: descriptor.identifier,
                        windowTitle: descriptor.title,
                        spaceUUID: spaceRecord.uuid,
                        displayUUID: screen?.uuid ?? spaceRecord.displayUUID,
                        spaceUUIDs: spaceUUIDs,
                        spaceAssignmentWasInferred: resolution.wasInferred
                    )
                    windowsBySpaceUUID[spaceRecord.uuid, default: []].append(savedWindow)
                }
            }
        }

        guard savedWindowCount > 0 else {
            updateStatus("No restorable windows found")
            return
        }

        let timestamp = Date()
        let newItems = windowsBySpaceUUID.map { uuid, windows in
            HistoryItem(
                id: UUID(),
                timestamp: timestamp,
                windows: windows,
                spaceNumber: getSpaceNumber(for: uuid),
                spaceUUID: uuid
            )
        }.sorted {
            ($0.spaceNumber ?? Int.max, $0.spaceUUID)
                < ($1.spaceNumber ?? Int.max, $1.spaceUUID)
        }
        let mergeResult = HistoryManager.merge(
            newItems: newItems,
            into: historyList
        )
        if mergeResult.insertedItems.isEmpty {
            updateStatus("No changes detected across all Spaces")
            return
        }
        guard replaceHistory(with: mergeResult.history) else { return }
        refreshHistoryList()
        var details = "\(savedWindowCount) windows / \(windowsBySpaceUUID.keys.count) spaces"
        details += ", \(mergeResult.insertedItems.count) histories added"
        if inferredWindowCount > 0 {
            details += ", \(inferredWindowCount) inferred"
        }
        if unsupportedSystemSpaceCount > 0 {
            details += ", \(unsupportedSystemSpaceCount) fullscreen skipped"
        }
        if unresolvedSpaceCount > 0 {
            details += ", \(unresolvedSpaceCount) unresolved skipped"
        }
        if nonRestorableWindowCount > 0 {
            details += ", \(nonRestorableWindowCount) immovable skipped"
        }
        updateStatus("Saved All Spaces (\(details))")
    }



    @objc func restoreClicked() {
        print("DEBUG: Restore clicked")
        restoreLatest()
    }

    func restoreLatest() {
        guard let spaceUUID = getCurrentSpaceUUID() else {
            updateStatus("Could not determine current Desktop")
            return
        }
        guard let latestItem = historyList.first(where: { $0.spaceUUID == spaceUUID }) else {
            print("DEBUG: No saved history for Space \(spaceUUID)")
            updateStatus("No saved history for this Space")
            return
        }

        restoreWindows(latestItem.windows)
    }

    func restoreWindows(_ windows: [SavedWindow]) {
        guard !restoreIsInProgress else {
            updateStatus("Restore already in progress")
            return
        }
        guard ensureAccessibilityPermission() else {
            print("ERROR: Accessibility permissions denied.")
            return
        }

        guard !windows.isEmpty else {
            updateStatus("No windows in this history")
            return
        }
        let targetDisplayID = getCurrentDisplayID()
        guard let targetDisplayUUID = displayUUID(for: targetDisplayID),
              let topology = managedSpaceTopology(),
              let targetSpace = topology.currentSpace(on: targetDisplayUUID),
              targetSpace.isUserSpace
        else {
            updateStatus("Could not determine the current Desktop")
            return
        }
        let context = RestoreContext(
            windows: windows,
            targetDisplayUUID: targetDisplayUUID,
            targetDisplayBounds: CGDisplayBounds(targetDisplayID),
            targetSpace: targetSpace,
            topology: topology,
            availableDisplayUUIDs: Set(
                activeDisplayIDs().compactMap(displayUUID(for:))
            ),
            runningApplications: NSWorkspace.shared.runningApplications.map {
                RunningApplicationSnapshot(
                    processIdentifier: $0.processIdentifier,
                    bundleIdentifier: $0.bundleIdentifier,
                    localizedName: $0.localizedName
                )
            }
        )

        restoreIsInProgress = true
        beginRestoreInteractionLock()
        updateStatus("Preparing \(windows.count) windows...")
        restoreQueue.async { [weak self] in
            guard let self else { return }
            let executionResult = autoreleasepool {
                self.executeRestore(context)
            }
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.prepareRestoreInteractionCompletion()
                self.completeRestoreInteractionLock(
                    status: executionResult.status
                )
            }
        }
    }

    private func prepareRestoreOperations(
        bundleKey: String,
        bundleWindows: [SavedWindow],
        context: RestoreContext
    ) -> [RestoreOperation] {
        var runningApps: [RunningApplicationSnapshot]
        if let bundleID = bundleWindows.first?.bundleIdentifier {
            runningApps = context.runningApplications.filter {
                $0.bundleIdentifier == bundleID
            }
        } else {
            runningApps = context.runningApplications.filter {
                $0.localizedName == bundleKey
            }
        }
        runningApps.removeAll {
            $0.processIdentifier == ProcessInfo.processInfo.processIdentifier
        }
        runningApps.sort { $0.processIdentifier < $1.processIdentifier }

        if runningApps.isEmpty {
            print("DEBUG: No running instances found for \(bundleKey)")
            return []
        }

        let liveWindows = runningApps
            .flatMap { runningApp in
                let sameSessionWindowIDs = Set(bundleWindows.lazy.filter {
                    $0.pid == runningApp.processIdentifier && $0.id != 0
                }.map(\.id))
                return liveAXWindows(
                    for: runningApp.processIdentifier,
                    includingWindowIDs: sameSessionWindowIDs
                )
            }
            .filter { $0.descriptor.canSetPosition || $0.descriptor.canSetSize }
        let matches = WindowMatcher.matches(
            saved: bundleWindows,
            current: liveWindows.map(\.descriptor)
        )
        return matches.compactMap { match in
            let savedWindow = bundleWindows[match.savedIndex]
            let liveWindow = liveWindows[match.currentIndex]
            guard let windowID = liveWindow.descriptor.id else {
                return nil
            }
            return RestoreOperation(
                savedWindow: savedWindow,
                liveWindow: liveWindow,
                windowID: windowID,
                originalSpaceIDs: windowSpaceIDs(windowID: windowID)
                    .intersection(context.topology.userSpaceIDs),
                targetFrame: WindowPlacement.restoredFrame(
                    savedFrame: savedWindow.frame,
                    savedScreenFrame: savedWindow.screenFrame,
                    targetScreenFrame: context.targetDisplayBounds
                )
            )
        }
    }

    private func prepareRestoreOperations(
        context: RestoreContext
    ) -> [RestoreOperation] {
        let windowsByBundle = Dictionary(grouping: context.windows) {
            $0.bundleIdentifier ?? $0.appName
        }
        let orderedBundles = windowsByBundle.keys.sorted()
        guard orderedBundles.count > 1 else {
            guard let bundleKey = orderedBundles.first,
                  let bundleWindows = windowsByBundle[bundleKey]
            else {
                return []
            }
            return prepareRestoreOperations(
                bundleKey: bundleKey,
                bundleWindows: bundleWindows,
                context: context
            )
        }

        let preparationQueue = OperationQueue()
        preparationQueue.name = "com.yoshhiide.Oyobidashi.restore-preparation"
        preparationQueue.qualityOfService = .userInitiated
        preparationQueue.maxConcurrentOperationCount = min(
            WindowFrameBatchPolicy.maximumConcurrentApplicationGroups,
            orderedBundles.count
        )
        let resultLock = NSLock()
        var groupedResults: [(order: Int, operations: [RestoreOperation])] = []

        for (order, bundleKey) in orderedBundles.enumerated() {
            guard let bundleWindows = windowsByBundle[bundleKey] else { continue }
            preparationQueue.addOperation { [weak self] in
                guard let self else { return }
                let operations = autoreleasepool {
                    self.prepareRestoreOperations(
                        bundleKey: bundleKey,
                        bundleWindows: bundleWindows,
                        context: context
                    )
                }
                resultLock.lock()
                groupedResults.append((order, operations))
                resultLock.unlock()
            }
        }
        preparationQueue.waitUntilAllOperationsAreFinished()
        return groupedResults
            .sorted { $0.order < $1.order }
            .flatMap(\.operations)
    }

    private func requestTargetFrames(
        for operations: [RestoreOperation]
    ) -> Set<CGWindowID> {
        let operationsByProcess = Dictionary(grouping: operations) {
            $0.liveWindow.descriptor.pid
        }
        let orderedProcessIDs = operationsByProcess.keys.sorted()
        guard orderedProcessIDs.count > 1 else {
            return Set(operations.filter {
                requestAccessibilityFrame(
                    $0.targetFrame,
                    for: $0.liveWindow
                )
            }.map(\.windowID))
        }

        let frameQueue = OperationQueue()
        frameQueue.name = "com.yoshhiide.Oyobidashi.restore-frames"
        frameQueue.qualityOfService = .userInitiated
        frameQueue.maxConcurrentOperationCount = min(
            WindowFrameBatchPolicy.maximumConcurrentApplicationGroups,
            orderedProcessIDs.count
        )
        let resultLock = NSLock()
        var requestedWindowIDs: Set<CGWindowID> = []

        for processID in orderedProcessIDs {
            guard let processOperations = operationsByProcess[processID] else {
                continue
            }
            frameQueue.addOperation { [weak self] in
                guard let self else { return }
                var processResults: Set<CGWindowID> = []
                for operation in processOperations {
                    if self.requestAccessibilityFrame(
                        operation.targetFrame,
                        for: operation.liveWindow
                    ) {
                        processResults.insert(operation.windowID)
                    }
                }
                resultLock.lock()
                requestedWindowIDs.formUnion(processResults)
                resultLock.unlock()
            }
        }
        frameQueue.waitUntilAllOperationsAreFinished()
        return requestedWindowIDs
    }

    private func waitForStableTargetFrames(
        for operations: [RestoreOperation],
        expectedDisplayUUID: String,
        expectedSpaceID: UInt64,
        requiredConsecutiveMatches: Int = WindowFrameBatchPolicy
            .requiredConsecutiveSamples,
        maximumAttempts: Int = WindowFrameBatchPolicy.maximumSamples,
        sampleInterval: Double = WindowFrameBatchPolicy.sampleInterval,
        exactUserSpaceMembershipWindowIDs: Set<CGWindowID> = [],
        requiresOnscreenWindow: Bool = false,
        knownUserSpaceIDs: Set<UInt64>? = nil
    ) -> Set<CGWindowID> {
        var operationByWindowID: [CGWindowID: RestoreOperation] = [:]
        for operation in operations {
            operationByWindowID[operation.windowID] = operation
        }
        return BatchConsecutiveMatchVerifier.successesEventually(
            keys: operations.map(\.windowID),
            requiredConsecutiveMatches: requiredConsecutiveMatches,
            maximumAttempts: maximumAttempts,
            readMatches: { windowID in
                guard let operation = operationByWindowID[windowID],
                      let accessibilityFrame = self.accessibilityFrame(
                          for: operation.liveWindow.element
                      ),
                      let windowServerFrame = self.windowServerFrame(
                          for: windowID
                      ),
                      self.screenMetadata(containing: windowServerFrame)?.uuid
                        == expectedDisplayUUID
                else {
                    return false
                }
                let reportedSpaceIDs = self.windowSpaceIDs(windowID: windowID)
                let userSpaceIDs = knownUserSpaceIDs.map {
                    reportedSpaceIDs.intersection($0)
                } ?? reportedSpaceIDs
                let membershipMatches = exactUserSpaceMembershipWindowIDs
                    .contains(windowID)
                    ? OneShotSpaceGatheringPolicy.isExactTargetMembership(
                        userSpaceIDs,
                        targetSpaceID: expectedSpaceID
                      )
                    : userSpaceIDs.contains(expectedSpaceID)
                guard membershipMatches,
                      !requiresOnscreenWindow
                        || self.windowIsOnscreen(windowID: windowID)
                else {
                    return false
                }
                return WindowFrameSettlementVerifier.framesMatch(
                    accessibilityFrame: accessibilityFrame,
                    windowServerFrame: windowServerFrame,
                    expectedFrame: operation.targetFrame
                )
            },
            wait: {
                Thread.sleep(forTimeInterval: sampleInterval)
            }
        )
    }

    private func requestOneShotSpaceMembership(
        for operations: [RestoreOperation],
        targetSpaceID: UInt64,
        topology: ManagedSpaceTopology,
        maximumSamples: Int
    ) -> OneShotFastGatheringResult {
        guard !operations.isEmpty,
              let defaultConnection = _CGSDefaultConnection,
              let addWindowsToSpaces = _CGSAddWindowsToSpaces,
              let removeWindowsFromSpaces = _CGSRemoveWindowsFromSpaces
        else {
            return OneShotFastGatheringResult(
                isAvailable: false,
                targetConfirmedWindowIDs: [],
                targetObservedWindowIDs: [],
                identityInvalidWindowIDs: [],
                attemptedWindowIDs: []
            )
        }

        var identityInvalidWindowIDs = Set(
            operations.filter {
                windowOwnerPID(for: $0.windowID)
                    != $0.liveWindow.descriptor.pid
                    || windowLayer(for: $0.windowID) != 0
            }.map(\.windowID)
        )
        let eligibleOperations = operations.filter { operation in
            guard operation.originalSpaceIDs.count == 1,
                  windowOwnerPID(for: operation.windowID)
                    == operation.liveWindow.descriptor.pid,
                  windowLayer(for: operation.windowID) == 0
            else {
                return false
            }
            let currentUserSpaceIDs = windowSpaceIDs(
                windowID: operation.windowID
            ).intersection(topology.userSpaceIDs)
            let permittedSpaceIDs = operation.originalSpaceIDs
                .union([targetSpaceID])
            return !currentUserSpaceIDs.isEmpty
                && currentUserSpaceIDs.isSubset(of: permittedSpaceIDs)
        }
        guard !eligibleOperations.isEmpty else {
            return OneShotFastGatheringResult(
                isAvailable: true,
                targetConfirmedWindowIDs: [],
                targetObservedWindowIDs: [],
                identityInvalidWindowIDs: identityInvalidWindowIDs,
                attemptedWindowIDs: []
            )
        }
        let eligibleOperationByWindowID = Dictionary(
            uniqueKeysWithValues: eligibleOperations.map {
                ($0.windowID, $0)
            }
        )

        let connection = defaultConnection()
        let windowsMissingTarget = eligibleOperations.filter {
            !windowSpaceIDs(windowID: $0.windowID).contains(targetSpaceID)
        }
        if !windowsMissingTarget.isEmpty {
            addWindowsToSpaces(
                connection,
                windowsMissingTarget.map {
                    NSNumber(value: $0.windowID)
                } as CFArray,
                [NSNumber(value: targetSpaceID)] as CFArray
            )
        }

        var targetObservedWindowIDs: Set<CGWindowID> = []
        let targetPresentWindowIDs = BatchConsecutiveMatchVerifier
            .successesEventually(
                keys: eligibleOperations.map(\.windowID),
                requiredConsecutiveMatches: OneShotSpaceGatheringPolicy
                    .membershipRequiredConsecutiveSamples,
                maximumAttempts: maximumSamples,
                readMatches: { windowID in
                    guard let operation = eligibleOperationByWindowID[windowID],
                          self.windowOwnerPID(for: windowID)
                            == operation.liveWindow.descriptor.pid,
                          self.windowLayer(for: windowID) == 0
                    else {
                        identityInvalidWindowIDs.insert(windowID)
                        return false
                    }
                    let userSpaceIDs = self.windowSpaceIDs(windowID: windowID)
                        .intersection(topology.userSpaceIDs)
                    if userSpaceIDs.contains(targetSpaceID) {
                        targetObservedWindowIDs.insert(windowID)
                    }
                    return userSpaceIDs.contains(targetSpaceID)
                },
                wait: {
                    Thread.sleep(
                        forTimeInterval: OneShotSpaceGatheringPolicy
                            .membershipSampleInterval
                    )
                }
            )

        let targetCandidateWindowIDs = targetPresentWindowIDs
            .union(targetObservedWindowIDs)
            .subtracting(identityInvalidWindowIDs)
        let operationsBySourceSpace = Dictionary(
            grouping: eligibleOperations.filter {
                targetCandidateWindowIDs.contains($0.windowID)
            },
            by: { $0.originalSpaceIDs.first! }
        )
        for (sourceSpaceID, sourceOperations) in operationsBySourceSpace
            where sourceSpaceID != targetSpaceID {
            removeWindowsFromSpaces(
                connection,
                sourceOperations.map {
                    NSNumber(value: $0.windowID)
                } as CFArray,
                [NSNumber(value: sourceSpaceID)] as CFArray
            )
        }

        let exactTargetWindowIDs = BatchConsecutiveMatchVerifier
            .successesEventually(
                keys: eligibleOperations
                    .filter {
                        targetCandidateWindowIDs.contains($0.windowID)
                    }
                    .map(\.windowID),
                requiredConsecutiveMatches: OneShotSpaceGatheringPolicy
                    .membershipRequiredConsecutiveSamples,
                maximumAttempts: maximumSamples,
                readMatches: { windowID in
                    guard let operation = eligibleOperationByWindowID[windowID],
                          self.windowOwnerPID(for: windowID)
                            == operation.liveWindow.descriptor.pid,
                          self.windowLayer(for: windowID) == 0
                    else {
                        identityInvalidWindowIDs.insert(windowID)
                        return false
                    }
                    let userSpaceIDs = self.windowSpaceIDs(windowID: windowID)
                        .intersection(topology.userSpaceIDs)
                    if userSpaceIDs.contains(targetSpaceID) {
                        targetObservedWindowIDs.insert(windowID)
                    }
                    return OneShotSpaceGatheringPolicy
                        .isExactTargetMembership(
                        userSpaceIDs,
                        targetSpaceID: targetSpaceID
                    )
                },
                wait: {
                    Thread.sleep(
                        forTimeInterval: OneShotSpaceGatheringPolicy
                            .membershipSampleInterval
                    )
                }
            )
        return OneShotFastGatheringResult(
            isAvailable: true,
            targetConfirmedWindowIDs: exactTargetWindowIDs,
            targetObservedWindowIDs: targetObservedWindowIDs,
            identityInvalidWindowIDs: identityInvalidWindowIDs,
            attemptedWindowIDs: Set(eligibleOperations.map(\.windowID))
        )
    }

    private func performOneShotFastGathering(
        _ operations: [RestoreOperation],
        to targetSpace: ManagedSpaceRecord,
        topology: ManagedSpaceTopology,
        prepositionsTargetFrame: Bool = true
    ) -> OneShotFastGatheringResult {
        guard _CGSDefaultConnection != nil,
              _CGSAddWindowsToSpaces != nil,
              _CGSRemoveWindowsFromSpaces != nil
        else {
            return OneShotFastGatheringResult(
                isAvailable: false,
                targetConfirmedWindowIDs: [],
                targetObservedWindowIDs: [],
                identityInvalidWindowIDs: [],
                attemptedWindowIDs: []
            )
        }
        // A visible cross-display window needs AX prepositioning as part of
        // its one fast relocation. For a hidden same-display window, defer
        // frame placement until Space membership is confirmed so a silent
        // no-op leaves its source-Desktop geometry unchanged.
        if prepositionsTargetFrame {
            let prepositionedWindowIDs = requestTargetFrames(for: operations)
            print(
                "DEBUG: Fast AX preposition requested "
                    + "\(prepositionedWindowIDs.count)/"
                    + "\(operations.count) windows"
            )
            Thread.sleep(forTimeInterval: 0.05)
        } else {
            print(
                "DEBUG: Fast AX preposition deferred until hidden-window "
                    + "Space membership is confirmed"
            )
        }

        let membershipResult = requestOneShotSpaceMembership(
            for: operations,
            targetSpaceID: targetSpace.id,
            topology: topology,
            maximumSamples: OneShotSpaceGatheringPolicy
                .commandMembershipMaximumSamples
        )
        print(
            "DEBUG: One-shot fast relocation confirmed "
                + "\(membershipResult.targetConfirmedWindowIDs.count)/"
                + "\(operations.count) windows; target observed for "
                + "\(membershipResult.targetObservedWindowIDs.count)"
        )
        return OneShotFastGatheringResult(
            isAvailable: membershipResult.isAvailable,
            targetConfirmedWindowIDs: membershipResult
                .targetConfirmedWindowIDs,
            targetObservedWindowIDs: membershipResult
                .targetObservedWindowIDs,
            identityInvalidWindowIDs: membershipResult
                .identityInvalidWindowIDs,
            attemptedWindowIDs: membershipResult.attemptedWindowIDs
        )
    }

    private func prepareVisibleWindowForFastGathering(
        _ operation: RestoreOperation,
        topology: ManagedSpaceTopology
    ) -> Bool {
        guard operation.originalSpaceIDs.count == 1,
              let sourceSpaceID = operation.originalSpaceIDs.first,
              let sourceSpace = topology.record(id: sourceSpaceID),
              sourceSpace.isUserSpace,
              currentSpaceID(on: sourceSpace.displayUUID) == sourceSpace.id,
              windowIsOnscreen(windowID: operation.windowID),
              windowOwnerPID(for: operation.windowID)
                == operation.liveWindow.descriptor.pid,
              windowLayer(for: operation.windowID) == 0,
              windowSpaceIDs(windowID: operation.windowID)
                .intersection(topology.userSpaceIDs) == operation.originalSpaceIDs,
              let frame = accessibilityFrame(for: operation.liveWindow.element)
        else {
            return false
        }
        let point = titleBarFocusPoint(
            for: operation.liveWindow.element,
            frame: frame
        )
        return makeExactWindowFrontmost(
            operation.liveWindow,
            windowID: operation.windowID,
            sourceSpace: sourceSpace,
            at: point
        )
    }

    private func prepareHiddenWindowForFastGathering(
        _ operation: RestoreOperation,
        targetSpaceID: UInt64,
        topology: ManagedSpaceTopology
    ) -> Bool {
        var currentSpaceIDs: Set<UInt64> = []
        var previousSpaceIDs: Set<UInt64> = []
        var consecutiveMatches = 0
        for attempt in 0..<OneShotSpaceGatheringPolicy
            .hiddenPreparationMaximumSamples {
            let observedSpaceIDs = windowSpaceIDs(windowID: operation.windowID)
                .intersection(topology.userSpaceIDs)
            if observedSpaceIDs == operation.originalSpaceIDs {
                if observedSpaceIDs == previousSpaceIDs {
                    consecutiveMatches += 1
                } else {
                    previousSpaceIDs = observedSpaceIDs
                    consecutiveMatches = 1
                }
                if consecutiveMatches >= OneShotSpaceGatheringPolicy
                    .hiddenPreparationRequiredConsecutiveSamples {
                    currentSpaceIDs = observedSpaceIDs
                    break
                }
            } else {
                previousSpaceIDs = []
                consecutiveMatches = 0
            }
            if attempt + 1 < OneShotSpaceGatheringPolicy
                .hiddenPreparationMaximumSamples {
                Thread.sleep(
                    forTimeInterval: OneShotSpaceGatheringPolicy
                        .membershipSampleInterval
                )
            }
        }
        let preferredSourceSpaceID = operation.originalSpaceIDs.first {
            currentSpaceIDs.contains($0)
        } ?? currentSpaceIDs.first
        guard let preferredSourceSpaceID,
              let sourceSpace = topology.record(id: preferredSourceSpaceID),
              sourceSpace.isUserSpace,
              currentSpaceIDs.contains(sourceSpace.id),
              switchDisplay(sourceSpace.displayUUID, to: sourceSpace.id),
              let frame = accessibilityFrame(for: operation.liveWindow.element)
        else {
            return false
        }
        let point = titleBarFocusPoint(
            for: operation.liveWindow.element,
            frame: frame
        )
        let prepared = makeExactWindowFrontmost(
            operation.liveWindow,
            windowID: operation.windowID,
            sourceSpace: sourceSpace,
            at: point
        )
        guard prepared else {
            print(
                "DEBUG: Could not focus window \(operation.windowID) "
                    + "before one-shot gathering to Space \(targetSpaceID)"
            )
            return false
        }
        let application = AXUIElementCreateApplication(
            operation.liveWindow.descriptor.pid
        )
        guard AXUIElementSetAttributeValue(
                application,
                kAXFocusedWindowAttribute as CFString,
                operation.liveWindow.element
              ) == .success,
              AXUIElementPerformAction(
                operation.liveWindow.element,
                kAXRaiseAction as CFString
              ) == .success,
              waitUntilWindowIsFrontmost(
                windowID: operation.windowID,
                at: point
              ),
              currentSpaceID(on: sourceSpace.displayUUID) == sourceSpace.id,
              windowOwnerPID(for: operation.windowID)
                == operation.liveWindow.descriptor.pid,
              windowLayer(for: operation.windowID) == 0,
              windowSpaceIDs(windowID: operation.windowID)
                .intersection(topology.userSpaceIDs) == operation.originalSpaceIDs
        else {
            print(
                "DEBUG: Could not activate exact window \(operation.windowID) "
                    + "for one-shot gathering"
            )
            return false
        }
        return true
    }

    private func recordOneShotFastGatheringResult(
        _ result: OneShotFastGatheringResult,
        trackers: inout [CGWindowID: OneShotSpaceRelocationTracker]
    ) {
        for windowID in result.targetObservedWindowIDs {
            guard var tracker = trackers[windowID] else { continue }
            tracker.recordTargetObserved()
            trackers[windowID] = tracker
        }
        for windowID in result.targetConfirmedWindowIDs {
            guard var tracker = trackers[windowID] else { continue }
            tracker.recordTargetConfirmed()
            trackers[windowID] = tracker
        }
        for windowID in result.identityInvalidWindowIDs {
            guard var tracker = trackers[windowID] else { continue }
            tracker.observe(
                userSpaceIDs: tracker.lastUserSpaceIDs,
                identityMatches: false
            )
            trackers[windowID] = tracker
        }
    }

    private func observeOneShotRelocations(
        _ operations: [RestoreOperation],
        targetSpace: ManagedSpaceRecord,
        topology: ManagedSpaceTopology,
        trackers: inout [CGWindowID: OneShotSpaceRelocationTracker],
        maximumSamples: Int,
        sampleInterval: Double
    ) {
        var pendingWindowIDs = Set(operations.map(\.windowID))
        let attempts = max(maximumSamples, 1)
        for attempt in 0..<attempts {
            for operation in operations
                where pendingWindowIDs.contains(operation.windowID) {
                guard var tracker = trackers[operation.windowID] else {
                    pendingWindowIDs.remove(operation.windowID)
                    continue
                }
                let identityMatches = windowOwnerPID(for: operation.windowID)
                        == operation.liveWindow.descriptor.pid
                    && windowLayer(for: operation.windowID) == 0
                let userSpaceIDs = identityMatches
                    ? windowSpaceIDs(windowID: operation.windowID)
                        .intersection(topology.userSpaceIDs)
                    : []
                tracker.observe(
                    userSpaceIDs: userSpaceIDs,
                    identityMatches: identityMatches
                )
                trackers[operation.windowID] = tracker
                if tracker.targetConfirmed || tracker.identityInvalid {
                    pendingWindowIDs.remove(operation.windowID)
                }
            }
            if pendingWindowIDs.isEmpty {
                break
            }
            if attempt + 1 < attempts {
                Thread.sleep(
                    forTimeInterval: max(sampleInterval, 0)
                )
            }
        }
        for operation in operations {
            guard let tracker = trackers[operation.windowID] else { continue }
            print(
                "TRACE: Relocation window=\(operation.windowID) target="
                    + "\(targetSpace.id) membership="
                    + "\(tracker.lastUserSpaceIDs.sorted()) target_ever="
                    + "\(tracker.targetEverObserved) confirmed="
                    + "\(tracker.targetConfirmed) phase=\(tracker.phase) "
                    + "identity_valid=\(!tracker.identityInvalid)"
            )
        }
    }

    private func executeRestore(
        _ context: RestoreContext
    ) -> RestoreExecutionResult {
        let windows = context.windows
        let targetDisplayUUID = context.targetDisplayUUID
        let targetSpace = context.targetSpace
        let topology = context.topology
        let availableDisplayUUIDs = context.availableDisplayUUIDs
        let totalStartedAt = ProcessInfo.processInfo.systemUptime
        var preparationDuration = 0.0
        var gatheringDuration = 0.0
        var frameDuration = 0.0
        var matchedCount = 0
        var visibleFastCommandCount = 0
        var visiblePreparedCount = 0
        var hiddenFastCommandCount = 0
        var passiveConfirmationCount = 0
        var duplicateFastCommandBlockCount = 0
        var fastCommandClaims: [CGWindowID: Int] = [:]
        var fastCommandCounts: [CGWindowID: Int] = [:]
        var relocationTrackers: [
            CGWindowID: OneShotSpaceRelocationTracker
        ] = [:]

        defer {
            if !switchDisplay(targetDisplayUUID, to: targetSpace.id) {
                print("ERROR: Could not return to the Oyobidashi target Desktop")
            }
            Thread.sleep(forTimeInterval: 0.2)
            let totalDuration = ProcessInfo.processInfo.systemUptime - totalStartedAt
            let fastCommandClaimCount = fastCommandClaims.values.reduce(0, +)
            let fastCommandCount = fastCommandCounts.values.reduce(0, +)
            let maximumFastCommands = fastCommandCounts.values.max() ?? 0
            let targetConfirmedCount = relocationTrackers.values.filter {
                $0.relocationConfirmed
            }.count
            if maximumFastCommands
                > OneShotSpaceGatheringPolicy.maximumFastCommandsPerWindow {
                print(
                    "ERROR: One-shot fast command invariant was violated; "
                        + "maximum=\(maximumFastCommands)"
                )
            }
            let performanceTrace = String(
                format: "PERF: Restore requested=%d matched=%d prepare=%.3fs "
                    + "gather=%.3fs frame=%.3fs total=%.3fs "
                    + "fast_visible=%d fast_visible_prepared=%d "
                    + "fast_hidden=%d fast_passive=%d "
                    + "fast_claims=%d fast_commands=%d max_fast_commands=%d "
                    + "duplicate_fast_blocked=%d target_confirmed=%d "
                    + "retry=0 drag=0 rollback=0",
                windows.count,
                matchedCount,
                preparationDuration,
                gatheringDuration,
                frameDuration,
                totalDuration,
                visibleFastCommandCount,
                visiblePreparedCount,
                hiddenFastCommandCount,
                passiveConfirmationCount,
                fastCommandClaimCount,
                fastCommandCount,
                maximumFastCommands,
                duplicateFastCommandBlockCount,
                targetConfirmedCount
            )
            print(performanceTrace)
            writeRestoreTrace(performanceTrace)
        }

        print(
            "DEBUG: One-shot gathering \(windows.count) windows to Space "
                + "\(targetSpace.id) on display \(targetDisplayUUID)..."
        )
        let preparationStartedAt = ProcessInfo.processInfo.systemUptime
        let operations = prepareRestoreOperations(context: context)
        preparationDuration = ProcessInfo.processInfo.systemUptime
            - preparationStartedAt
        matchedCount = operations.count

        let visibleSpaceIDs = Set(
            topology.records.lazy.filter {
                $0.isUserSpace
                    && $0.isCurrent
                    && availableDisplayUUIDs.contains($0.displayUUID)
            }.map(\.id)
        )
        print(
            "TRACE: One-shot visible Spaces="
                + "\(visibleSpaceIDs.sorted()) target=\(targetSpace.id)"
        )

        var gatheredWindowIDs: Set<CGWindowID> = []
        var visibleFastOperations: [RestoreOperation] = []
        var hiddenFastOperationsBySourceSpace: [
            UInt64: [RestoreOperation]
        ] = [:]

        for operation in operations {
            let identityMatches = windowOwnerPID(for: operation.windowID)
                    == operation.liveWindow.descriptor.pid
                && windowLayer(for: operation.windowID) == 0
            var tracker = OneShotSpaceRelocationTracker(
                originalSpaceIDs: operation.originalSpaceIDs,
                targetSpaceID: targetSpace.id,
                requiredTargetSamples: OneShotSpaceGatheringPolicy
                    .passiveConfirmationRequiredConsecutiveSamples
            )
            guard identityMatches else {
                tracker.observe(userSpaceIDs: [], identityMatches: false)
                relocationTrackers[operation.windowID] = tracker
                print(
                    "ERROR: Window \(operation.windowID) identity changed "
                        + "before one-shot classification"
                )
                continue
            }

            let onscreen = windowIsOnscreen(windowID: operation.windowID)
            let plan = OneShotSpaceRelocationPlanner.plan(
                sourceSpaceIDs: operation.originalSpaceIDs,
                targetSpaceID: targetSpace.id,
                visibleSpaceIDs: visibleSpaceIDs,
                topology: topology,
                availableDisplayUUIDs: availableDisplayUUIDs
            )
            switch plan {
            case .alreadyAtTarget:
                tracker.recordAlreadyAtTarget()
                gatheredWindowIDs.insert(operation.windowID)
                print(
                    "TRACE: Relocation window=\(operation.windowID) "
                        + "classification=already_target command=none"
                )
            case .moveFromVisibleSpace(let sourceSpaceID):
                visibleFastOperations.append(operation)
                print(
                    "TRACE: Relocation window=\(operation.windowID) "
                        + "classification=visible source=\(sourceSpaceID) "
                        + "onscreen=\(onscreen)"
                )
            case .revealHiddenSpace(let sourceSpaceID):
                hiddenFastOperationsBySourceSpace[
                    sourceSpaceID,
                    default: []
                ].append(operation)
                print(
                    "TRACE: Relocation window=\(operation.windowID) "
                        + "classification=hidden source=\(sourceSpaceID)"
                )
            case .unavailable(let reason):
                print(
                    "ERROR: Window \(operation.windowID) one-shot "
                        + "classification unavailable: \(reason)"
                )
            }
            relocationTrackers[operation.windowID] = tracker
        }

        func claimFastCommand(for operation: RestoreOperation) -> Bool {
            let existingClaims = fastCommandClaims[
                operation.windowID,
                default: 0
            ]
            guard existingClaims
                    < OneShotSpaceGatheringPolicy.maximumFastCommandsPerWindow,
                  var tracker = relocationTrackers[operation.windowID],
                  tracker.claimFastCommand()
            else {
                duplicateFastCommandBlockCount += 1
                print(
                    "ERROR: Duplicate fast command blocked for window "
                        + "\(operation.windowID)"
                )
                return false
            }
            fastCommandClaims[operation.windowID] = existingClaims + 1
            relocationTrackers[operation.windowID] = tracker
            return true
        }

        func recordFastCommandAttempts(
            _ result: OneShotFastGatheringResult
        ) {
            for windowID in result.attemptedWindowIDs {
                fastCommandCounts[windowID, default: 0] += 1
            }
        }

        let gatheringStartedAt = ProcessInfo.processInfo.systemUptime
        if !visibleFastOperations.isEmpty {
            if !switchDisplay(targetDisplayUUID, to: targetSpace.id) {
                print(
                    "ERROR: Could not keep the Restore target Desktop visible "
                        + "before the visible-source fast command"
                )
            }
            for (index, operation) in visibleFastOperations
                .sorted(by: { $0.windowID < $1.windowID })
                .enumerated() {
                let prepared = prepareVisibleWindowForFastGathering(
                    operation,
                    topology: topology
                )
                if prepared {
                    visiblePreparedCount += 1
                } else {
                    print(
                        "DEBUG: Visible window \(operation.windowID) could "
                            + "not be made frontmost; its one fast command "
                            + "will still be attempted"
                    )
                }
                guard claimFastCommand(for: operation) else { continue }
                updateStatus(
                    "Fast moving visible window \(index + 1)/"
                        + "\(visibleFastOperations.count)..."
                )
                let result = performOneShotFastGathering(
                    [operation],
                    to: targetSpace,
                    topology: topology
                )
                recordFastCommandAttempts(result)
                recordOneShotFastGatheringResult(
                    result,
                    trackers: &relocationTrackers
                )
                visibleFastCommandCount += result.attemptedWindowIDs.count
                if !result.isAvailable {
                    print(
                        "ERROR: One-shot fast Space API is unavailable; "
                            + "no fallback will be attempted"
                    )
                }
                if !result.attemptedWindowIDs.contains(operation.windowID) {
                    print(
                        "ERROR: Window \(operation.windowID) changed before "
                            + "its only "
                            + "fast command; no retry will be attempted"
                    )
                }
            }
        }

        for sourceSpaceID in hiddenFastOperationsBySourceSpace.keys.sorted() {
            guard let sourceOperations = hiddenFastOperationsBySourceSpace[
                sourceSpaceID
            ],
            let sourceSpace = topology.record(id: sourceSpaceID),
            switchDisplay(sourceSpace.displayUUID, to: sourceSpace.id)
            else {
                for operation in hiddenFastOperationsBySourceSpace[
                    sourceSpaceID,
                    default: []
                ] {
                    print(
                        "ERROR: Window \(operation.windowID) remains on "
                            + "hidden source Space \(sourceSpaceID)"
                    )
                }
                print(
                    "ERROR: Could not reveal hidden source Space "
                        + "\(sourceSpaceID); no fast command issued"
                )
                continue
            }

            for (index, operation) in sourceOperations
                .sorted(by: { $0.windowID < $1.windowID })
                .enumerated() {
                updateStatus(
                    "Preparing hidden window \(index + 1)/"
                        + "\(sourceOperations.count)..."
                )
                guard prepareHiddenWindowForFastGathering(
                    operation,
                    targetSpaceID: targetSpace.id,
                    topology: topology
                ) else {
                    print(
                        "ERROR: Hidden window \(operation.windowID) could not "
                            + "be prepared; no fast command issued"
                    )
                    continue
                }
                guard claimFastCommand(for: operation) else {
                    continue
                }

                updateStatus(
                    "Fast moving hidden window \(index + 1)/"
                        + "\(sourceOperations.count)..."
                )
                let result = performOneShotFastGathering(
                    [operation],
                    to: targetSpace,
                    topology: topology,
                    prepositionsTargetFrame: false
                )
                recordFastCommandAttempts(result)
                recordOneShotFastGatheringResult(
                    result,
                    trackers: &relocationTrackers
                )
                hiddenFastCommandCount += result.attemptedWindowIDs.count
                if !result.isAvailable {
                    print(
                        "ERROR: One-shot fast Space API is unavailable for "
                            + "hidden window \(operation.windowID); no fallback"
                    )
                } else if !result.attemptedWindowIDs
                    .contains(operation.windowID) {
                    print(
                        "ERROR: Hidden window \(operation.windowID) changed "
                            + "before its only fast command; no retry"
                    )
                }
            }
        }

        if !switchDisplay(targetDisplayUUID, to: targetSpace.id) {
            print("ERROR: Could not show the Restore target Desktop")
        }

        let confirmedBeforePassive = Set(
            relocationTrackers.compactMap { windowID, tracker in
                tracker.relocationConfirmed ? windowID : nil
            }
        )
        let passiveOperations = operations.filter {
            guard let tracker = relocationTrackers[$0.windowID] else {
                return false
            }
            return tracker.phase == .commandIssued
                && !tracker.relocationConfirmed
                && !tracker.identityInvalid
        }
        if !passiveOperations.isEmpty {
            updateStatus(
                "Confirming \(passiveOperations.count) one-shot moves..."
            )
            observeOneShotRelocations(
                passiveOperations,
                targetSpace: targetSpace,
                topology: topology,
                trackers: &relocationTrackers,
                maximumSamples: OneShotSpaceGatheringPolicy
                    .passiveConfirmationMaximumSamples,
                sampleInterval: OneShotSpaceGatheringPolicy
                    .passiveConfirmationSampleInterval
            )
        }

        let confirmedAfterPassive = Set(
            relocationTrackers.compactMap { windowID, tracker in
                tracker.relocationConfirmed ? windowID : nil
            }
        )
        passiveConfirmationCount = confirmedAfterPassive
            .subtracting(confirmedBeforePassive)
            .count
        gatheredWindowIDs.formUnion(confirmedAfterPassive)

        for operation in operations
            where !gatheredWindowIDs.contains(operation.windowID) {
            if let tracker = relocationTrackers[operation.windowID] {
                print(
                    "ERROR: Window \(operation.windowID) was not confirmed "
                        + "at the target after its one-shot path; phase="
                        + "\(tracker.phase) membership="
                        + "\(tracker.lastUserSpaceIDs.sorted()). No retry, "
                        + "drag, or rollback will run"
                )
            }
        }

        let gatheredOperations = operations.filter {
            gatheredWindowIDs.contains($0.windowID)
        }
        let gatherFailureCount = operations.count - gatheredOperations.count
        gatheringDuration = ProcessInfo.processInfo.systemUptime
            - gatheringStartedAt

        var restoredCount = 0
        var frameFailureCount = 0
        if !gatheredOperations.isEmpty {
            let frameStartedAt = ProcessInfo.processInfo.systemUptime
            updateStatus("Restoring \(gatheredOperations.count) frames...")

            let requestedFrameIDs: Set<CGWindowID>
            if switchDisplay(targetDisplayUUID, to: targetSpace.id) {
                requestedFrameIDs = requestTargetFrames(
                    for: gatheredOperations
                )
            } else {
                requestedFrameIDs = []
            }
            let requestedOperations = gatheredOperations.filter {
                requestedFrameIDs.contains($0.windowID)
            }
            let exactMembershipWindowIDs = Set(
                requestedOperations.filter {
                    relocationTrackers[$0.windowID]?.phase == .commandIssued
                }.map(\.windowID)
            )
            func waitForFinalTargetFrames(
                _ candidates: [RestoreOperation]
            ) -> Set<CGWindowID> {
                guard !candidates.isEmpty else { return [] }
                return waitForStableTargetFrames(
                    for: candidates,
                    expectedDisplayUUID: targetDisplayUUID,
                    expectedSpaceID: targetSpace.id,
                    exactUserSpaceMembershipWindowIDs:
                        exactMembershipWindowIDs,
                    requiresOnscreenWindow: true,
                    knownUserSpaceIDs: topology.userSpaceIDs
                )
            }

            var stableFrameIDs = waitForFinalTargetFrames(requestedOperations)
            for requestAttempt in 1..<WindowFrameBatchPolicy
                .maximumFinalFrameRequestAttempts {
                let pendingOperations = requestedOperations.filter {
                    !stableFrameIDs.contains($0.windowID)
                }
                guard !pendingOperations.isEmpty else { break }
                updateStatus(
                    "Retrying \(pendingOperations.count) frames "
                        + "(\(requestAttempt + 1)/"
                        + "\(WindowFrameBatchPolicy.maximumFinalFrameRequestAttempts))..."
                )
                print(
                    "DEBUG: Retrying final AX frame request for "
                        + "\(pendingOperations.count) window(s); this does not "
                        + "issue another Space move"
                )
                let retryRequestedIDs = requestTargetFrames(
                    for: pendingOperations
                )
                let retryRequestedOperations = pendingOperations.filter {
                    retryRequestedIDs.contains($0.windowID)
                }
                stableFrameIDs.formUnion(
                    waitForFinalTargetFrames(retryRequestedOperations)
                )
            }
            restoredCount = stableFrameIDs.count
            let failedOperations = gatheredOperations.filter {
                !stableFrameIDs.contains($0.windowID)
            }
            frameFailureCount = failedOperations.count

            for operation in failedOperations {
                print(
                    "ERROR: Final frame did not settle for window "
                        + "\(operation.windowID); Space relocation remains "
                        + "terminal and will not be retried"
                )
            }
            frameDuration = ProcessInfo.processInfo.systemUptime
                - frameStartedAt
        }

        let report = WindowRestoreReport(
            requestedCount: windows.count,
            matchedCount: operations.count,
            frameRestoredCount: restoredCount,
            frameFailureCount: frameFailureCount,
            spaceFailureCount: gatherFailureCount
        )
        let status: String
        if report.isComplete {
            status = "Restored \(restoredCount) windows"
        } else {
            var issues: [String] = []
            if report.unavailableCount > 0 {
                issues.append("\(report.unavailableCount) not found")
            }
            if report.frameFailureCount > 0 {
                issues.append("\(report.frameFailureCount) frame failed")
            }
            if report.spaceFailureCount > 0 {
                issues.append("\(report.spaceFailureCount) not moved")
            }
            let prefix = report.hasAnyFrameSuccess
                ? "Restored \(restoredCount)/\(windows.count)"
                : "Restore failed"
            let details = issues.isEmpty
                ? ""
                : " (\(issues.joined(separator: ", ")))"
            status = prefix + details
        }
        return RestoreExecutionResult(
            status: status
        )
    }

}
