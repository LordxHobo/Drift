import CryptoKit
import SwiftUI

/// Linking Drift on a computer to this phone's profile, so both share one library.
///
/// The computer shows a code and posts it (with its public key) to pairings/{code}. The phone looks it
/// up, and answers with its sign-in, encrypted so only that computer can read it (P-256 key agreement,
/// HKDF-SHA256, AES-GCM). The computer deletes the code once it's linked.
@MainActor
enum ComputerLink {
    struct Request {
        let code: String
        let device: String
        let key: P256.KeyAgreement.PublicKey
    }

    enum LinkError: LocalizedError {
        case notFound, expired, used, noProfile

        var errorDescription: String? {
            switch self {
            case .notFound: return "That code wasn't found. Check it against the one on your other device."
            case .expired: return "That code has expired. Make a new one on your other device."
            case .used: return "That code was already used. Make a new one on your other device."
            case .noProfile: return "Create a Drift profile first (Settings → Profile). Your library syncs through it."
            }
        }
    }

    private static let alphabet = Set("ABCDEFGHJKLMNPQRSTUVWXYZ23456789")

    /// Upper-case, without the dash or anything that can't be in a code.
    static func normalize(_ s: String) -> String {
        String(s.uppercased().filter { alphabet.contains($0) }.prefix(8))
    }

    static func lookUp(_ raw: String) async throws -> Request {
        let code = normalize(raw)
        guard code.count == 8 else { throw LinkError.notFound }
        guard SocialStore.shared.me != nil else { throw LinkError.noProfile }
        guard let doc = try await Firestore.get("pairings/\(code)"),
              let f = doc["fields"] as? [String: Any] else { throw LinkError.notFound }
        if FV.data(f, "box") != nil { throw LinkError.used }
        let created = Double(FV.int(f, "createdAt") ?? 0) / 1000
        if Date().timeIntervalSince1970 - created > 30 * 60 { throw LinkError.expired }
        guard let keyData = FV.data(f, "desktopKey"),
              let key = try? P256.KeyAgreement.PublicKey(x963Representation: keyData) else { throw LinkError.notFound }
        return Request(code: code, device: FV.string(f, "device") ?? "this device", key: key)
    }

    static func link(_ r: Request) async throws {
        guard SocialStore.shared.me != nil else { throw LinkError.noProfile }
        let session = try await FirebaseAuth.shared.currentSession()
        let mine = P256.KeyAgreement.PrivateKey()
        let secret = try mine.sharedSecretFromKeyAgreement(with: r.key)
        let key = secret.hkdfDerivedSymmetricKey(using: SHA256.self, salt: Data(r.code.utf8),
                                                 sharedInfo: Data("drift-pairing-v1".utf8), outputByteCount: 32)
        let sealed = try AES.GCM.seal(try JSONEncoder().encode(session), using: key)
        guard let box = sealed.combined else { throw LinkError.notFound }
        try await Firestore.patch("pairings/\(r.code)",
                                  fields: ["phoneKey": FV.bytes(mine.publicKey.x963Representation), "box": FV.bytes(box)],
                                  mask: ["phoneKey", "box"])
        // Push anything not yet synced, so the computer gets everything straight away.
        LibrarySync.shared.localChanged()
    }
}

/// The other way round: a new copy of Drift on this phone (from TestFlight, say) takes the profile your
/// computer is linked to. This phone shows a code; the computer (Settings → Link a phone) answers with the
/// profile's sign-in, encrypted for this phone only (the same exchange as linking a computer).
@MainActor
@Observable
final class ProfileFromComputer {
    enum Phase: Equatable { case idle, starting, waiting(String), receiving, done(String), failed(String) }

    var phase = Phase.idle
    private var run = 0

    func start() {
        run += 1
        let me = run
        phase = .starting
        Task { await receive(me) }
    }

    func cancel() {
        run += 1
        if case .done = phase { return }
        phase = .idle
    }

    private func receive(_ me: Int) async {
        let alphabet = Array("ABCDEFGHJKLMNPQRSTUVWXYZ23456789")
        let key = P256.KeyAgreement.PrivateKey()
        var code = ""
        do {
            let uid = try await FirebaseAuth.shared.signedInUID()
            for _ in 0..<3 where code.isEmpty {
                let candidate = String((0..<8).map { _ in alphabet.randomElement()! })
                do {
                    try await Firestore.patch("pairings/\(candidate)", fields: [
                        "owner": FV.s(uid),
                        "desktopKey": FV.bytes(key.publicKey.x963Representation),
                        "device": FV.s(UIDevice.current.name),
                        "createdAt": FV.i(Int(Date().timeIntervalSince1970 * 1000)),
                    ], mustNotExist: true)
                    code = candidate
                } catch SocialError.usernameTaken {
                    continue   // That code exists already: another.
                }
            }
            guard !code.isEmpty else { throw ComputerLink.LinkError.notFound }
            guard run == me else { try? await Firestore.delete("pairings/\(code)"); return }
            phase = .waiting("\(code.prefix(4))-\(code.dropFirst(4))")
            let until = Date().addingTimeInterval(30 * 60)
            while run == me, Date() < until {
                try? await Task.sleep(for: .seconds(2))
                guard run == me else { break }
                guard let doc = try? await Firestore.get("pairings/\(code)"), let f = doc["fields"] as? [String: Any],
                      let theirs = FV.data(f, "phoneKey"), let box = FV.data(f, "box") else { continue }
                phase = .receiving
                let other = try P256.KeyAgreement.PublicKey(x963Representation: theirs)
                let secret = try key.sharedSecretFromKeyAgreement(with: other)
                let sym = secret.hkdfDerivedSymmetricKey(using: SHA256.self, salt: Data(code.utf8),
                                                         sharedInfo: Data("drift-pairing-v1".utf8), outputByteCount: 32)
                let plain = try AES.GCM.open(try AES.GCM.SealedBox(combined: box), using: sym)
                let session = try JSONDecoder().decode(Keychain.Session.self, from: plain)
                // The code goes while this phone can still delete it (it's this phone's own account's).
                try? await Firestore.delete("pairings/\(code)")
                try await FirebaseAuth.shared.adopt(session)
                await SocialStore.shared.reloadProfile()
                PodcastSync.shared.syncNow()
                phase = .done(SocialStore.shared.me.map { "@\($0.username)" } ?? "your profile")
                return
            }
            if run == me { phase = .failed("The code expired. Make a new one.") }
        } catch {
            if run == me { phase = .failed((error as? LocalizedError)?.errorDescription ?? "That didn't work. Try again.") }
        }
        if !code.isEmpty { try? await Firestore.delete("pairings/\(code)") }
    }
}

/// "Use my profile from my computer": shows the code to type on the computer.
struct ProfileFromComputerSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var link = ProfileFromComputer()
    private var accent: Color { AppSettings.shared.accent }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 18) {
                switch link.phase {
                case .idle, .starting:
                    ProgressView().tint(accent).frame(maxWidth: .infinity).padding(.top, 40)
                case .waiting(let code):
                    Text("On the device that has your profile, type this code in Drift:\n• **iPhone**: Settings → Devices → Send my profile to another device\n• **Android**: Settings → Profile → Send my profile to another device\n• **Computer**: Settings → Phone & connections → Link a phone")
                        .font(.system(size: 15))
                        .foregroundStyle(Theme.text2)
                    Text(code)
                        .font(.system(size: 38, weight: .bold, design: .monospaced))
                        .foregroundStyle(Theme.text)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 18)
                        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .textSelection(.enabled)
                    HStack(spacing: 8) {
                        ProgressView().tint(Theme.muted)
                        Text("Waiting for your other device… (the code works for 30 minutes)")
                            .font(.system(size: 13))
                            .foregroundStyle(Theme.muted)
                    }
                    Text("This phone then uses the same profile as that device: your playlists, liked songs, followed artists, podcasts and friends come over. Downloads and settings stay as they are on this phone.")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.muted)
                case .receiving:
                    HStack(spacing: 10) {
                        ProgressView().tint(accent)
                        Text("Getting your profile…").font(.system(size: 15, weight: .semibold))
                    }
                    .padding(.top, 30)
                case .done(let name):
                    Image(systemName: "checkmark.circle.fill").font(.system(size: 50)).foregroundStyle(accent)
                    Text("This phone now uses \(name)").font(.system(size: 20, weight: .bold))
                    Text("Your library is syncing in. It can take a moment to show everything.")
                        .font(.system(size: 14))
                        .foregroundStyle(Theme.muted)
                case .failed(let message):
                    Text(message).font(.system(size: 15)).foregroundStyle(Theme.text2)
                    Button("Make a new code") { link.start() }
                        .font(.system(size: 15, weight: .semibold))
                        .tint(accent)
                }
                Spacer()
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.bg.ignoresSafeArea())
            .navigationTitle("Profile from another device")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button(isDone ? "Done" : "Cancel") {
                        link.cancel()
                        dismiss()
                    }
                }
            }
        }
        .onAppear { if link.phase == .idle { link.start() } }
        .onDisappear { link.cancel() }
    }

    private var isDone: Bool { if case .done = link.phase { return true } else { return false } }
}

/// Settings → Link a computer: type the code Drift shows on the computer.
struct LinkComputerSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var code = ""
    @State private var request: ComputerLink.Request?
    @State private var working = false
    @State private var error: String?
    @State private var done = false
    @FocusState private var focused: Bool
    private var accent: Color { AppSettings.shared.accent }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 18) {
                if done {
                    finished
                } else if let request {
                    confirm(request)
                } else {
                    enterCode
                }
                Spacer()
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.bg.ignoresSafeArea())
            .navigationTitle("Send my profile")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button(done ? "Done" : "Cancel") { dismiss() }
                }
            }
        }
    }

    private var enterCode: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Type the code Drift shows on the other device: a computer (Settings → Link your phone) or a new phone (Use my profile from another device). Codes work for 30 minutes.")
                .font(.system(size: 15))
                .foregroundStyle(Theme.text2)
            TextField("ABCD-EFGH", text: Binding(
                get: { code },
                set: { new in
                    let c = ComputerLink.normalize(new)
                    code = c.count > 4 ? "\(c.prefix(4))-\(c.dropFirst(4))" : c
                    error = nil
                }))
                .font(.system(size: 30, weight: .bold, design: .monospaced))
                .textInputAutocapitalization(.characters)
                .autocorrectionDisabled()
                .keyboardType(.asciiCapable)
                .multilineTextAlignment(.center)
                .focused($focused)
                .padding(.vertical, 14)
                .background(Theme.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .onAppear { focused = true }
                .submitLabel(.next)
                .onSubmit(lookUp)
            if let error { errorText(error) }
            Button(action: lookUp) {
                HStack {
                    if working { ProgressView().tint(Theme.onAccent) }
                    Text("Next")
                }
                .font(.system(size: 16, weight: .bold))
                .foregroundStyle(Theme.onAccent)
                .frame(maxWidth: .infinity, minHeight: 50)
                .background(accent, in: Capsule())
            }
            .buttonStyle(.plain)
            .disabled(ComputerLink.normalize(code).count != 8 || working)
            .opacity(ComputerLink.normalize(code).count == 8 ? 1 : 0.5)
        }
    }

    private func confirm(_ r: ComputerLink.Request) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Image(systemName: r.device.lowercased().contains("phone") || r.device.lowercased().contains("android") || r.device.lowercased().contains("pixel") || r.device.lowercased().contains("galaxy") ? "iphone" : "desktopcomputer")
                .font(.system(size: 40))
                .foregroundStyle(accent)
            Text("Send your profile to \(r.device)?")
                .font(.system(size: 22, weight: .heavy))
            Text("It gets your Drift profile and library: playlists, albums, liked songs and followed artists, kept in sync both ways. Only send it to devices you use.")
                .font(.system(size: 14))
                .foregroundStyle(Theme.muted)
            if let error { errorText(error) }
            Button {
                working = true
                error = nil
                Task {
                    do {
                        try await ComputerLink.link(r)
                        done = true
                        UINotificationFeedbackGenerator().notificationOccurred(.success)
                    } catch {
                        self.error = error.localizedDescription
                    }
                    working = false
                }
            } label: {
                HStack {
                    if working { ProgressView().tint(Theme.onAccent) }
                    Text("Link")
                }
                .font(.system(size: 16, weight: .bold))
                .foregroundStyle(Theme.onAccent)
                .frame(maxWidth: .infinity, minHeight: 50)
                .background(accent, in: Capsule())
            }
            .buttonStyle(.plain)
            .disabled(working)
            Button("Use a different code") {
                request = nil
                code = ""
                error = nil
            }
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(Theme.muted)
            .frame(maxWidth: .infinity, minHeight: 44)
        }
    }

    private var finished: some View {
        VStack(alignment: .leading, spacing: 12) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 44))
                .foregroundStyle(accent)
            Text("Linked")
                .font(.system(size: 22, weight: .heavy))
            Text("Your library shows up on the other device in a few seconds.")
                .font(.system(size: 14))
                .foregroundStyle(Theme.muted)
        }
    }

    private func errorText(_ s: String) -> some View {
        Text(s)
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(Color(hex: 0xFF6B5B))
    }

    private func lookUp() {
        guard ComputerLink.normalize(code).count == 8, !working else { return }
        working = true
        error = nil
        Task {
            do {
                request = try await ComputerLink.lookUp(code)
            } catch {
                self.error = error.localizedDescription
            }
            working = false
        }
    }
}
