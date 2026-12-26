import SwiftUI

/// Displays the user's BBM profile editor AND the Hardware Identity Inspector proving the PIN
/// is derived from Apple Silicon IOKit identifiers and remains immutable across reinstalls.
public struct ProfileView: View {
    @EnvironmentObject var store: BBMStore
    @Binding var showQRModal: Bool

    @State private var name = ""
    @State private var status = ""
    @State private var availability: Availability = .available
    @State private var shareMusic = false
    @State private var emoji = "🫐"

    private let avatarChoices = ["🫐", "👨‍💻", "👩‍💻", "🚀", "🎧", "⚡", "🛡️", "🔥", "🎯", "💻"]

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text("My Profile & Hardware PIN")
                    .font(.title2.weight(.bold))
                    .foregroundStyle(BB10Theme.textPrimary)

                // Hardware Identity Inspector Card
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        VStack(alignment: .leading, spacing: 4) {
                            Label("IMMUTABLE HARDWARE IDENTITY", systemImage: "cpu.fill")
                                .font(.system(size: 11, weight: .black))
                                .foregroundStyle(BB10Theme.electricBlue)
                            Text(store.hardwareIdentity.formattedPIN)
                                .font(.system(size: 32, weight: .black, design: .monospaced))
                                .foregroundStyle(BB10Theme.textPrimary)
                            Text("Derived deterministically via HKDF-SHA256 — survives app reinstalls and updates.")
                                .font(.caption)
                                .foregroundStyle(BB10Theme.textSecondary)
                        }
                        Spacer()
                        Button {
                            showQRModal = true
                        } label: {
                            QRCodeView(payload: "bbm://\(store.hardwareIdentity.pin)", size: 92)
                        }
                        .buttonStyle(.plain)
                    }

                    Divider().background(BB10Theme.metalBorder)

                    infoRow("Derivation Source", store.hardwareIdentity.identifierSource)
                    infoRow("Masked Local ID (never sent)", store.hardwareIdentity.maskedLocalIdentifier)
                    infoRow("Extended Fingerprint", store.hardwareIdentity.extendedFingerprint)
                    infoRow("Apple Silicon Model", store.hardwareIdentity.hardwareModel)
                    infoRow("Chip / Architecture", store.hardwareIdentity.chipDescription)
                    infoRow("Secure Enclave P-256", store.crypto.secureEnclaveActive ? "Active & Bound" : "Unavailable (Software Keychain)")
                    infoRow("Ed25519 Keychain Status", store.crypto.keyWasFreshlyProvisioned ? "Provisioned This Launch" : "Persisted Across Launches")
                }
                .padding(16)
                .bb10Card()

                // Editable Profile
                VStack(alignment: .leading, spacing: 12) {
                    Text("BBM Display Profile").font(.headline).foregroundStyle(BB10Theme.textPrimary)

                    HStack(spacing: 8) {
                        ForEach(avatarChoices, id: \.self) { item in
                            Button { emoji = item } label: {
                                Text(item)
                                    .font(.title2)
                                    .frame(width: 36, height: 36)
                                    .background(emoji == item ? BB10Theme.electricBlue.opacity(0.28) : BB10Theme.obsidian)
                                    .clipShape(RoundedRectangle(cornerRadius: 8))
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    TextField("Display Name", text: $name)
                        .textFieldStyle(.plain)
                        .padding(9).background(BB10Theme.obsidian).clipShape(RoundedRectangle(cornerRadius: 8))

                    TextField("Personal Status Message", text: $status)
                        .textFieldStyle(.plain)
                        .padding(9).background(BB10Theme.obsidian).clipShape(RoundedRectangle(cornerRadius: 8))

                    Picker("Availability", selection: $availability) {
                        ForEach(Availability.allCases) { a in
                            Text(a.label).tag(a)
                        }
                    }
                    .pickerStyle(.segmented)

                    Toggle("Show What I'm Listening To (Apple Music / Spotify)", isOn: $shareMusic)

                    HStack {
                        Spacer()
                        Button("Save Profile") {
                            store.updateProfile(name: name, status: status, availability: availability, shareMusic: shareMusic, emoji: emoji)
                            store.showBanner("Profile updated & broadcast to contacts")
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(BB10Theme.electricBlue)
                    }
                }
                .padding(16)
                .bb10Card()
            }
            .padding(20)
        }
        .background(BB10Theme.obsidian)
        .onAppear {
            name = store.profile.displayName
            status = store.profile.statusMessage
            availability = store.profile.availability
            shareMusic = store.profile.shareMusicEnabled
            emoji = store.profile.avatarEmoji
        }
    }

    private func infoRow(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label).font(.caption).foregroundStyle(BB10Theme.textMuted)
            Spacer()
            Text(value)
                .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                .foregroundStyle(BB10Theme.textPrimary)
                .textSelection(.enabled)
        }
    }
}
