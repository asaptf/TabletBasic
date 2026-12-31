import SwiftUI

struct HelpView: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    helpSection("Keys", """
                    F1          Display this help
                    F5          Start program, or continue after a pause
                    F6          Output full screen on and off
                    F8          Run one line at a time
                    F9          Set or clear a breakpoint
                    Esc         Stop / return to editor
                    ⌘Z  ⇧⌘Z    Undo, redo
                    ⌘F  ⌘G     Find, find next
                    """)

                    helpSection("Menus", """
                    File > Open...               Open .bas from Files / iCloud
                    File > Save / Save As...     Save to Files / iCloud
                    File > Open Sample Program   82 built-in demos
                    Run > Start / Stop           Run or halt the current program
                    File > Restore Previous      Bring back unsaved code you replaced
                    Edit > Find / Go to Line     Search source and jump
                    View > Larger / Smaller Text Change the editor text size
                    Help > Learning Guide        17 chapters with exercises
                    Help > About                 Author and app info
                    """)

                    Divider()

                    Text("Language Reference")
                        .font(.title2.bold())

                    ForEach(BasicLanguageGuide.sections) { section in
                        helpSection(section.title, section.content)
                    }
                }
                .padding()
            }
            .font(QBTheme.monoFont)
            .navigationTitle("\(AppBranding.name) Help")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Close") { dismiss() }
                }
            }
        }
    }

    private func helpSection(_ title: String, _ content: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.headline)
            Text(content)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}