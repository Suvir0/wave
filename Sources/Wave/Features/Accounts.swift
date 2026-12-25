import SwiftUI
import WaveCore

struct LastFMSettings: View {
    @Environment(AppModel.self) private var model
    @State private var key = ""
    @State private var secret = ""
    @State private var isWaiting = false
    @State private var isBusy = false
    @State private var problem: String?
    var body: some View {
        @Bindable var model = model
        if let user = model.lastFMUser {
            Section {
                LabeledContent("Account", value: user)
                Toggle("Send what I play", isOn: $model.prefs.lastFM)
                if let p = model.lastFMProblem { Text(p).foregroundStyle(.secondary) }
                Button("Disconnect") { model.disconnectLastFM(); isWaiting = false }
            } footer: { Text("A song counts once you've heard half of it, or 4 minutes. Songs you play offline are sent later.") }
        } else {
            Section {
                TextField("API key", text: $key, prompt: Text("32 letters and numbers")); SecureField("Shared secret", text: $secret, prompt: Text("32 letters and numbers"))
                Link("Get Them from Last.fm", destination: URL(string: "https://www.last.fm/api/account/create")!)
            } footer: { Text("One-time setup: on that page, create an API account, then copy its API key and shared secret here. Wave keeps them in your Mac's Keychain and sends them only to Last.fm.") }
            Section {
                HStack {
                    Button(isWaiting ? "Open the Page Again" : "Connect…") { attempt { try await model.connectLastFM(key: clean(key), secret: clean(secret)); isWaiting = true } }.disabled(clean(key).count != 32 || clean(secret).count != 32 || isBusy)
                    if isWaiting { Button("I've Approved Wave") { attempt { try await model.finishLastFM() } }.disabled(isBusy) }
                    if isBusy { ProgressView().controlSize(.small) }
                }
                if let p = problem ?? model.lastFMProblem { Text(p).foregroundStyle(.secondary) }
            } footer: { Text(isWaiting ? "Approve Wave on the page that opened in your browser, then come back and press the second button." : "Last.fm opens in your browser so you can approve Wave there.") }
        }
    }
    private func clean(_ s: String) -> String { s.trimmingCharacters(in: .whitespacesAndNewlines) }
    private func attempt(_ work: @escaping () async throws -> Void) { isBusy = true; problem = nil; Task { do { try await work() } catch { problem = error.localizedDescription }; isBusy = false } }
}

struct DiscordSettings: View {
    @Environment(AppModel.self) private var model
    @State private var id = ""
    var body: some View {
        @Bindable var model = model
        Section {
            Toggle("Show what I'm playing on Discord", isOn: $model.prefs.discordOn)
            if model.prefs.discordOn { LabeledContent("Status", value: status) }
        } footer: { Text("Your Discord friends see the song while it plays. Pausing hides it.") }
        Section {
            TextField("Application ID", text: $id, prompt: Text("For example 1234567890123456789")).onAppear { id = model.prefs.discordID }
                .onChange(of: id) { let n = id.trimmingCharacters(in: .whitespacesAndNewlines); if n != model.prefs.discordID { model.prefs.discordID = n } }
            Link("Open Discord's Developer Page", destination: URL(string: "https://discord.com/developers/applications")!)
        } footer: { Text("One-time setup: on that page, create an application and name it what friends should see after “Listening to”, such as Wave. Then copy its Application ID here. The ID is public, so it's safe to paste. Wave never needs the token or client secret.") }
        Section("What friends see") {
            Picker("Next to my name", selection: $model.prefs.discordStatus) { ForEach(Preferences.DiscordStatus.allCases, id: \.self) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented)
            Toggle("Cover", isOn: $model.prefs.discordCover)
            Toggle("Album name on the cover", isOn: $model.prefs.discordAlbum).disabled(!model.prefs.discordCover)
            Toggle("Progress", isOn: $model.prefs.discordTime)
            Toggle("Link to the song on Tidal", isOn: $model.prefs.discordLink)
        }.disabled(!model.prefs.discordOn)
    }
    var status: String {
        if model.prefs.discordID.isEmpty { return "Add an application ID below" }
        if !DiscordPresence.isValid(id: model.prefs.discordID) { return "That ID should be 17 to 20 digits" }
        return switch model.discordStatus {
        case .off, .connecting: "Connecting…"
        case .connected(let who): who.isEmpty ? "Connected" : "Connected as \(who)"
        case .notRunning: "Discord isn't open. Wave keeps trying."
        case .wrongID: "Discord doesn't know that ID"
        case .failed(let why): why
        }
    }
}
