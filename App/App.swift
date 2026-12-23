import SwiftUI

@main
struct FeatherApp: App {
    var body: some Scene { WindowGroup { SetupView() } }
}

struct SetupView: View {
    @State private var text = ""
    @Environment(\.openURL) private var openURL
    var body: some View {
        NavigationStack {
            Form {
                Section("Turn it on") {
                    step(1, "Open Settings below, then tap Keyboards")
                    step(2, "Turn on Feather")
                    step(3, "Turn on Allow Full Access. GIFs, saved text and vibration need it")
                    Button("Open Settings") { if let u = URL(string: UIApplication.openSettingsURLString) { openURL(u) } }
                }
                Section("Turn on GIFs") {
                    step(1, "Get a free key from KLIPY and copy it")
                    Link("Get a KLIPY key", destination: URL(string: "https://partner.klipy.com")!)
                    step(2, "On the keyboard, tap the grid button, then the gear, then \"KLIPY key: paste it\"")
                }
                Section {
                    TextField("Hold the globe and pick Feather", text: $text, axis: .vertical).lineLimit(3...8)
                } header: { Text("Try it") } footer: {
                    Text("What you type is never sent anywhere. Only GIF searches go online, to the GIF service you pick.")
                }
                Section("Credits") {
                    Text("Word list from wordfreq by Robyn Speer (CC BY-SA 4.0). Word pairs from SymSpell (MIT). Emoji names from emojilib and unicode-emoji-json (MIT).").font(.footnote).foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: 700)
            .frame(maxWidth: .infinity)
            .navigationTitle("Feather")
        }
    }
    private func step(_ n: Int, _ t: String) -> some View {
        Label { Text(t) } icon: { Image(systemName: "\(n).circle.fill") }
    }
}
