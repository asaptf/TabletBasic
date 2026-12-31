import SwiftUI
import UIKit

struct DOSMenuItem {
    let title: String
    let action: IDEAction?
    let enabled: Bool
    let shortcut: String

    init(_ title: String, _ shortcut: String = "", action: IDEAction?, enabled: Bool = true) {
        self.title = title
        self.shortcut = shortcut
        self.action = action
        self.enabled = enabled
    }

    static let separator = DOSMenuItem("—", action: nil, enabled: false)
    var isSeparator: Bool { action == nil && title == "—" }
}

struct DOSMenuDefinition {
    let title: String
    let items: [DOSMenuItem]
}

struct DOSMenuBar: View {
    @ObservedObject var viewModel: IDEViewModel
    @Binding var isMenuOpen: Bool
    let containerSize: CGSize
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @State private var openMenuTitle: String?
    @State private var highlightedIndex: Int = 0
    @State private var anchors: [Int: CGFloat] = [:]

    private var menus: [DOSMenuDefinition] {
        [
            DOSMenuDefinition(title: "File", items: [
                .init("New...", "⌘N", action: .newFile),
                .init("Open...", "⌘O", action: .openFile),
                .init("Save", "⌘S", action: .saveFile),
                .init("Save As...", action: .saveAsFile),
                .init("Open Sample Program...", action: .openSamples),
                .init("Restore Previous", action: .restorePrevious, enabled: viewModel.canRestoreProgram),
                .separator,
                .init("Clear Output", action: .clear)
            ]),
            DOSMenuDefinition(title: "Edit", items: [
                .init("Undo", "⌘Z", action: .undo, enabled: viewModel.canUndo),
                .init("Redo", "⇧⌘Z", action: .redo, enabled: viewModel.canRedo),
                .separator,
                .init("Find...", "⌘F", action: .find),
                .init("Find Next", "⌘G", action: .findNext, enabled: !viewModel.findQuery.isEmpty),
                .init("Go to Line...", "⌘L", action: .goToLine),
                .separator,
                .init("Insert Line Numbers", action: .insertLineNumber)
            ]),
            DOSMenuDefinition(title: "View", items: [
                .init("Return to Editor", action: .returnToEditor),
                .init("Output Full Screen", "F6", action: .toggleOutput),
                .init("Go to Error", action: .jumpToError, enabled: viewModel.canJumpToError),
                .separator,
                .init("Larger Text", action: .largerText),
                .init("Smaller Text", action: .smallerText)
            ]),
            DOSMenuDefinition(title: "Run", items: [
                .init("Start", "F5", action: .run, enabled: !viewModel.isRunning),
                .init("Restart", action: .run),
                .init("Stop", "Esc", action: .stop, enabled: viewModel.isRunning),
                .separator,
                .init("Step", "F8", action: .step),
                .init("Continue", "F5", action: .continueRun, enabled: viewModel.isPaused),
                .init("Toggle Breakpoint", "F9", action: .toggleBreakpoint)
            ]),
            DOSMenuDefinition(title: "Help", items: [
                .init("Help (F1)", action: .help),
                .init("Learning Guide", action: .survivalGuide),
                .separator,
                .init("About", action: .about)
            ])
        ]
    }

    private var compactLayout: Bool {
        LayoutMetrics.isCompact(horizontalSizeClass) || containerSize.width < 600
    }

    private var menuBarRowHeight: CGFloat {
        compactLayout ? 44 : 40
    }

    var body: some View {
        VStack(spacing: 0) {
            menuBarRow
            titleRow
        }
        .background(QBTheme.background)
        .overlay(alignment: .topLeading) {
            menuDropdownOverlay
        }
        .onChange(of: openMenuTitle) { _, newValue in
            isMenuOpen = newValue != nil
        }
        .onChange(of: isMenuOpen) { _, open in
            if !open {
                openMenuTitle = nil
                highlightedIndex = 0
            }
        }
        // The height also changes when opening a menu hides the keyboard.
        .onChange(of: containerSize.width) { _, _ in
            closeMenu()
        }
    }

    /// The program name in the frame of its window, as in QuickBASIC.
    private var titleRow: some View {
        HStack(spacing: 0) {
            frameLine
            Text(viewModel.documentTitle)
                .font(compactLayout ? QBTheme.monoSmall : QBTheme.monoMenu)
                .foregroundStyle(QBTheme.barText)
                .lineLimit(1)
                .padding(.horizontal, 10)
                .padding(.vertical, 1)
                .background(QBTheme.barBackground)
                .layoutPriority(1)
            frameLine
        }
        .padding(.horizontal, 6)
        .frame(height: titleRowHeight)
    }

    private var frameLine: some View {
        Rectangle()
            .fill(QBTheme.menuText.opacity(0.6))
            .frame(height: 1)
            .frame(maxWidth: .infinity)
    }

    private var runButton: some View {
        Button(viewModel.isRunning ? "■ Stop" : "► Run") {
            closeMenu()
            viewModel.handleShortcut(viewModel.isRunning ? .stop : .run)
        }
        .buttonStyle(DOSButtonStyle(kind: viewModel.isRunning ? .stop : .go))
        .fixedSize()
        .accessibilityLabel(viewModel.isRunning ? "Stop" : "Run")
        .accessibilityIdentifier("quickRun")
    }

    @ViewBuilder
    private var menuDropdownOverlay: some View {
        if let menuIndex = menus.firstIndex(where: { $0.title == openMenuTitle }) {
            let menu = menus[menuIndex]
            let rightmost = max(4, containerSize.width - dropdownWidth(for: menu) - 4)
            dosDropdown(menu: menu)
                .offset(x: min(anchors[menuIndex] ?? 4, rightmost), y: menuBarRowHeight)
        }
    }

    private var menuBarRow: some View {
        HStack(spacing: 0) {
            ForEach(Array(menus.enumerated()), id: \.element.title) { index, menu in
                menuBarButton(menu)
                    .background(
                        GeometryReader { geo in
                            Color.clear.preference(
                                key: MenuAnchorKey.self,
                                value: [index: geo.frame(in: .named("menubar")).minX]
                            )
                        }
                    )
            }
            Spacer(minLength: 0)
            runButton
        }
        .padding(.horizontal, 4)
        .frame(height: menuBarRowHeight)
        .background(QBTheme.barBackground)
        .coordinateSpace(name: "menubar")
        .onPreferenceChange(MenuAnchorKey.self) { anchors = $0 }
    }

    private var titleRowHeight: CGFloat { 24 }

    private var availableDropdownHeight: CGFloat {
        LayoutMetrics.dropdownAvailableHeight(
            screenHeight: containerSize.height,
            menuHeaderHeight: menuBarRowHeight + titleRowHeight
        )
    }

    private func menuBarButton(_ menu: DOSMenuDefinition) -> some View {
        let isOpen = openMenuTitle == menu.title
        return Button {
            if isOpen {
                closeMenu()
            } else {
                dismissKeyboard()
                openMenuTitle = menu.title
                highlightedIndex = firstSelectableIndex(in: menu)
                isMenuOpen = true
            }
        } label: {
            Text(menu.title)
                .font(QBTheme.monoMenu)
                .foregroundStyle(isOpen ? QBTheme.menuBarActiveText : QBTheme.barText)
                .fixedSize()
                .padding(.horizontal, compactLayout ? 8 : 12)
                .frame(height: 32)
                .background(isOpen ? QBTheme.menuBarActiveBackground : Color.clear)
                .frame(height: menuBarRowHeight)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("menu\(menu.title)")
    }

    private func dosDropdown(menu: DOSMenuDefinition) -> some View {
        let itemWidth = dropdownWidth(for: menu)

        let idealHeight = CGFloat(menu.items.filter { !$0.isSeparator }.count) * LayoutMetrics.menuItemHeight
            + CGFloat(menu.items.filter(\.isSeparator).count) * 7 + 4
        return ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(menu.items.enumerated()), id: \.offset) { index, item in
                    menuItemRow(item, menu: menu, width: itemWidth, highlighted: highlightedIndex == index)
                        .onHover { hovering in
                            if hovering && item.enabled {
                                highlightedIndex = index
                            }
                        }
                }
            }
            .padding(.vertical, 2)
        }
        .frame(width: min(itemWidth, max(0, containerSize.width - 8)),
               height: min(idealHeight, availableDropdownHeight))
        .background(QBTheme.dosMenuBackground)
        .overlay(
            Rectangle()
                .strokeBorder(QBTheme.dosMenuBorder, lineWidth: 2)
        )
        .shadow(color: .black.opacity(0.25), radius: 0, x: 1, y: 1)
    }

    @ViewBuilder
    private func menuItemRow(
        _ item: DOSMenuItem,
        menu: DOSMenuDefinition,
        width: CGFloat,
        highlighted: Bool = false
    ) -> some View {
        let verticalPadding: CGFloat = 3

        if item.isSeparator {
            Rectangle()
                .fill(QBTheme.dosMenuBorder)
                .frame(width: width - 8, height: 1)
                .padding(.horizontal, 4)
                .padding(.vertical, verticalPadding)
        } else {
            Button {
                if item.enabled, let action = item.action {
                    viewModel.handleShortcut(action)
                    closeMenu()
                }
            } label: {
                HStack {
                    Text(item.title)
                        .font(QBTheme.monoMenu)
                        .foregroundStyle(
                            item.enabled
                                ? (highlighted ? QBTheme.dosMenuHighlightText : QBTheme.dosMenuText)
                                : QBTheme.dosMenuDisabledText
                        )
                    Spacer(minLength: 12)
                    Text(item.shortcut)
                        .font(QBTheme.monoSmall)
                        .foregroundStyle(highlighted ? QBTheme.dosMenuHighlightText : QBTheme.dosMenuDisabledText)
                        .accessibilityHidden(true)
                }
                .padding(.horizontal, 12)
                .frame(height: LayoutMetrics.menuItemHeight)
                .frame(width: width, alignment: .leading)
                .background(highlighted && item.enabled ? QBTheme.dosMenuHighlightBackground : QBTheme.dosMenuBackground)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!item.enabled)
            .accessibilityIdentifier("menuItem_\(menu.title)_\(item.title)")
        }
    }

    private func dropdownWidth(for menu: DOSMenuDefinition) -> CGFloat {
        let maxLen = menu.items.map { $0.title.count + $0.shortcut.count + 2 }.max() ?? 12
        return CGFloat(max(160, maxLen * 9 + 32))
    }

    private func firstSelectableIndex(in menu: DOSMenuDefinition) -> Int {
        menu.items.firstIndex { $0.enabled && !$0.isSeparator } ?? 0
    }

    func closeMenu() {
        openMenuTitle = nil
        highlightedIndex = 0
        isMenuOpen = false
    }

    private func dismissKeyboard() {
        UIApplication.shared.sendAction(
            #selector(UIResponder.resignFirstResponder),
            to: nil,
            from: nil,
            for: nil
        )
    }
}

private struct MenuAnchorKey: PreferenceKey {
    static let defaultValue: [Int: CGFloat] = [:]
    static func reduce(value: inout [Int: CGFloat], nextValue: () -> [Int: CGFloat]) {
        value.merge(nextValue(), uniquingKeysWith: { $1 })
    }
}
