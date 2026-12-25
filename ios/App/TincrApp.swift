import SwiftUI
import TincrKit

@main
struct TincrApp: App {
    var body: some Scene {
        WindowGroup {
            if let store = NetworkStore.shared {
                ContentView(model: Model(store: store))
            } else {
                Text(verbatim: "This build has no App Group, see ios/README.md.")
            }
        }
    }
}

struct ContentView: View {
    @State var model: Model
    @State private var link = ""

    var body: some View {
        NavigationStack {
            Group {
                if model.config == nil {
                    JoinView(model: model, link: $link)
                } else {
                    HomeView(model: model)
                }
            }
            .toolbar {
                NavigationLink("Log") { LogView(log: model.store.log) }
            }
        }
        .onAppear { link = model.store.unfinished ?? "" }
        .onOpenURL { link = $0.absoluteString }
    }
}

struct JoinView: View {
    let model: Model
    @Binding var link: String

    var body: some View {
        Form {
            Section {
                TextField("Invitation link", text: $link, axis: .vertical)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .disabled(model.joining)
            } footer: {
                Text("Paste the invitation link. It looks like tinc://join/… and works once.")
            }
            Section {
                Button(model.joining ? "Joining…" : "Join network") {
                    Task { await model.join(link) }
                }
                .disabled(model.joining || link.isEmpty)
            }
            ProblemView(problem: model.problem)
        }
        .navigationTitle("Join a network")
    }
}

struct HomeView: View {
    let model: Model
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        Form {
            Section {
                Toggle(isOn: Binding(get: { model.vpn.isOn }, set: { on in Task { await model.turn(on: on) } })) {
                    Text(title).font(.headline)
                }
            } footer: {
                if let online = model.status?.online, !online.isEmpty {
                    Text("Online: \(online.formatted())")
                }
            }
            ProblemView(problem: model.problem)
        }
        .navigationTitle(model.config?.network ?? "tincr")
        // Asking keeps the tunnel busy, so only while someone looks.
        .task(id: scenePhase) {
            while scenePhase == .active, !Task.isCancelled {
                await model.refresh()
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }

    private var title: LocalizedStringKey {
        switch model.vpn.status {
        case .connected:
            guard let status = model.status else { return "Connecting…" }
            if status.asleep { return "Ready, saving battery" }
            return status.online.isEmpty ? "Connecting…" : "You’re connected"
        case .connecting, .reasserting: return "Connecting…"
        default: return "Not connected"
        }
    }
}

/// `details` is for whoever helps, in English.
struct Problem {
    let text: LocalizedStringKey
    var details = ""
}

struct ProblemView: View {
    let problem: Problem?

    var body: some View {
        if let problem {
            Section {
                Label(problem.text, systemImage: "exclamationmark.triangle")
                if !problem.details.isEmpty {
                    Text(verbatim: problem.details).font(.footnote).textSelection(.enabled)
                }
            }
        }
    }
}

struct LogView: View {
    let log: LogFile
    @State private var lines: [String] = []

    var body: some View {
        List(lines.indices.reversed(), id: \.self) { i in
            Text(verbatim: lines[i]).font(.caption.monospaced())
        }
        .navigationTitle("Log")
        .toolbar { ShareLink(item: log.url) }
        .onAppear(perform: read)
        .refreshable { read() }
    }

    private func read() {
        lines = log.read().split(separator: "\n").suffix(1000).map(String.init)
    }
}
