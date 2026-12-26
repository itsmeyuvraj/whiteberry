import SwiftUI
import AppKit

// MARK: - Add Contact by PIN or QR

public struct AddContactSheet: View {
    @EnvironmentObject var store: BBMStore
    @Environment(\.dismiss) var dismiss
    @State private var targetPIN = ""
    @State private var greeting = "Hey! Add my BBM Silicon PIN."
    @State private var category = "Contacts"

    public var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Invite by BBM PIN")
                    .font(.title3.weight(.bold))
                    .foregroundStyle(BB10Theme.textPrimary)
                Spacer()
                Button("Import QR Image") {
                    let panel = NSOpenPanel()
                    panel.allowedContentTypes = [.image]
                    if panel.runModal() == .OK, let url = panel.url,
                       let pin = QRCodeView.decodePIN(fromImageURL: url) {
                        targetPIN = pin
                        store.lookupPINOnRelay(pin)
                    }
                }
                .buttonStyle(.bordered)
            }

            HStack {
                TextField("8-character PIN (e.g. 5392A46B)", text: $targetPIN)
                    .textFieldStyle(.plain)
                    .font(.system(size: 14, weight: .bold, design: .monospaced))
                    .padding(10)
                    .background(BB10Theme.obsidian)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                Button("Lookup") {
                    store.lookupPINOnRelay(targetPIN)
                }
                .buttonStyle(.bordered)
            }

            if let res = store.lookupResult {
                HStack(spacing: 8) {
                    Image(systemName: res.found ? "checkmark.circle.fill" : "magnifyingglass.circle")
                        .foregroundStyle(res.found ? BB10Theme.readGreen : BB10Theme.awayAmber)
                    Text(res.found ? "Found \(res.profile?.displayName ?? res.pin) (\(res.profile?.online == true ? "Online" : "Offline"))" : "PIN not yet seen on relay — invite will queue offline")
                        .font(.caption)
                        .foregroundStyle(BB10Theme.textSecondary)
                }
            }

            TextField("Greeting message", text: $greeting)
                .textFieldStyle(.plain)
                .padding(9).background(BB10Theme.obsidian).clipShape(RoundedRectangle(cornerRadius: 8))

            Picker("Category", selection: $category) {
                Text("Contacts").tag("Contacts")
                Text("Friends").tag("Friends")
                Text("Work").tag("Work")
                Text("Family").tag("Family")
            }
            .pickerStyle(.segmented)

            HStack {
                Button("Cancel") { dismiss() }
                Spacer()
                Button("Send BBM Invite") {
                    store.sendContactInvite(pin: targetPIN, message: greeting, category: category)
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .tint(BB10Theme.electricBlue)
                .disabled(!HardwareIdentity.isValidPIN(targetPIN))
            }
        }
        .padding(20)
        .frame(width: 440)
        .background(BB10Theme.charcoal)
    }
}

// MARK: - Broadcast Message

public struct BroadcastSheet: View {
    @EnvironmentObject var store: BBMStore
    @Environment(\.dismiss) var dismiss
    @State private var selectedPINs: Set<String> = []
    @State private var message = ""

    public var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("BBM Broadcast Message")
                .font(.title3.weight(.bold))
                .foregroundStyle(BB10Theme.textPrimary)
            Text("Send a one-way message to multiple BBM contacts at once.")
                .font(.caption).foregroundStyle(BB10Theme.textSecondary)

            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(store.contacts) { c in
                        Toggle(isOn: Binding(
                            get: { selectedPINs.contains(c.pin) },
                            set: { on in
                                if on { selectedPINs.insert(c.pin) } else { selectedPINs.remove(c.pin) }
                            }
                        )) {
                            HStack {
                                Text(c.effectiveName)
                                Spacer()
                                PinBadgeView(pin: c.pin, compact: true)
                            }
                        }
                    }
                }
            }
            .frame(height: 150)

            TextEditor(text: $message)
                .frame(height: 80)
                .scrollContentBackground(.hidden)
                .padding(6)
                .background(BB10Theme.obsidian)
                .clipShape(RoundedRectangle(cornerRadius: 8))

            HStack {
                Button("Select All") { selectedPINs = Set(store.contacts.map { $0.pin }) }
                Spacer()
                Button("Cancel") { dismiss() }
                Button("Send Broadcast (\(selectedPINs.count))") {
                    store.sendBroadcast(toPINs: Array(selectedPINs), text: message)
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .tint(BB10Theme.electricBlue)
                .disabled(selectedPINs.isEmpty || message.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 440)
        .background(BB10Theme.charcoal)
    }
}

// MARK: - My QR Code

public struct MyQRCodeSheet: View {
    @EnvironmentObject var store: BBMStore
    @Environment(\.dismiss) var dismiss

    public var body: some View {
        VStack(spacing: 16) {
            Text(store.profile.displayName)
                .font(.title3.weight(.bold))
                .foregroundStyle(BB10Theme.textPrimary)
            PinBadgeView(pin: store.hardwareIdentity.pin, isVerified: store.crypto.secureEnclaveActive)
            QRCodeView(payload: "bbm://\(store.hardwareIdentity.pin)", size: 220)
            Text("This barcode encodes your immutable hardware-derived BBM PIN.")
                .font(.caption)
                .foregroundStyle(BB10Theme.textSecondary)
                .multilineTextAlignment(.center)
            Button("Done") { dismiss() }
                .buttonStyle(.borderedProminent)
                .tint(BB10Theme.electricBlue)
        }
        .padding(26)
        .frame(width: 340)
        .background(BB10Theme.charcoal)
    }
}

// MARK: - Safety Number Verification

public struct SecurityVerificationSheet: View {
    @EnvironmentObject var store: BBMStore
    @Environment(\.dismiss) var dismiss
    public let contact: BBMContact

    public var body: some View {
        VStack(spacing: 14) {
            Image(systemName: contact.isVerified ? "checkmark.shield.fill" : "lock.shield.fill")
                .font(.system(size: 42))
                .foregroundStyle(contact.isVerified ? BB10Theme.readGreen : BB10Theme.electricBlue)
            Text("Verify \(contact.effectiveName)")
                .font(.title3.weight(.bold))
                .foregroundStyle(BB10Theme.textPrimary)
            PinBadgeView(pin: contact.pin, isVerified: contact.isVerified)

            Text("Compare this Ed25519 safety number with \(contact.effectiveName) out-of-band:")
                .font(.caption)
                .foregroundStyle(BB10Theme.textSecondary)
                .multilineTextAlignment(.center)

            Text(store.safetyNumber(for: contact))
                .font(.system(size: 16, weight: .bold, design: .monospaced))
                .foregroundStyle(BB10Theme.electricBlue)
                .padding(14)
                .background(BB10Theme.obsidian)
                .clipShape(RoundedRectangle(cornerRadius: 10))

            HStack {
                Button("Close") { dismiss() }
                Spacer()
                Button(contact.isVerified ? "Remove Verified" : "Mark Verified") {
                    store.toggleVerifyContact(contact.pin)
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .tint(contact.isVerified ? BB10Theme.awayAmber : BB10Theme.readGreen)
            }
        }
        .padding(22)
        .frame(width: 400)
        .background(BB10Theme.charcoal)
    }
}

// MARK: - Edit Contact / New Group / New Channel

public struct EditContactSheet: View {
    @EnvironmentObject var store: BBMStore
    @Environment(\.dismiss) var dismiss
    let contact: BBMContact
    @State private var nickname = ""
    @State private var category = "Contacts"

    public var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Edit \(contact.displayName)").font(.headline)
            TextField("Custom nickname", text: $nickname)
                .textFieldStyle(.plain).padding(8).background(BB10Theme.obsidian).clipShape(RoundedRectangle(cornerRadius: 7))
            Picker("Category", selection: $category) {
                Text("Contacts").tag("Contacts")
                Text("Friends").tag("Friends")
                Text("Work").tag("Work")
                Text("Family").tag("Family")
            }
            .pickerStyle(.segmented)
            HStack {
                Button("Cancel") { dismiss() }
                Spacer()
                Button("Save") {
                    store.updateContactNickname(pin: contact.pin, nickname: nickname, category: category)
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .tint(BB10Theme.electricBlue)
            }
        }
        .padding(20)
        .frame(width: 360)
        .background(BB10Theme.charcoal)
        .onAppear {
            nickname = contact.nickname ?? ""
            category = contact.category
        }
    }
}

public struct NewGroupSheet: View {
    @EnvironmentObject var store: BBMStore
    @Environment(\.dismiss) var dismiss
    @State private var name = ""
    @State private var desc = ""
    @State private var emoji = "👥"
    @State private var selectedMembers: Set<String> = []

    public var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Create BBM Group").font(.title3.weight(.bold))
            TextField("Group Name", text: $name)
                .textFieldStyle(.plain).padding(8).background(BB10Theme.obsidian).clipShape(RoundedRectangle(cornerRadius: 7))
            TextField("Description", text: $desc)
                .textFieldStyle(.plain).padding(8).background(BB10Theme.obsidian).clipShape(RoundedRectangle(cornerRadius: 7))
            Text("Invite Members").font(.caption.weight(.bold)).foregroundStyle(BB10Theme.textSecondary)
            ForEach(store.contacts) { c in
                Toggle(c.effectiveName, isOn: Binding(
                    get: { selectedMembers.contains(c.pin) },
                    set: { on in if on { selectedMembers.insert(c.pin) } else { selectedMembers.remove(c.pin) } }
                ))
            }
            HStack {
                Button("Cancel") { dismiss() }
                Spacer()
                Button("Create") {
                    store.createGroup(name: name, description: desc, iconEmoji: emoji, memberPINs: Array(selectedMembers))
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .tint(BB10Theme.electricBlue)
                .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 380)
        .background(BB10Theme.charcoal)
    }
}

public struct NewChannelSheet: View {
    @EnvironmentObject var store: BBMStore
    @Environment(\.dismiss) var dismiss
    @State private var name = ""
    @State private var desc = ""
    @State private var category = "Technology"
    @State private var emoji = "📡"

    public var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Create BBM Channel").font(.title3.weight(.bold))
            Text("A unique Channel PIN (C00XXXXX) will be assigned automatically.")
                .font(.caption).foregroundStyle(BB10Theme.textSecondary)
            TextField("Channel Name", text: $name)
                .textFieldStyle(.plain).padding(8).background(BB10Theme.obsidian).clipShape(RoundedRectangle(cornerRadius: 7))
            TextField("Description", text: $desc)
                .textFieldStyle(.plain).padding(8).background(BB10Theme.obsidian).clipShape(RoundedRectangle(cornerRadius: 7))
            TextField("Category", text: $category)
                .textFieldStyle(.plain).padding(8).background(BB10Theme.obsidian).clipShape(RoundedRectangle(cornerRadius: 7))
            HStack {
                Button("Cancel") { dismiss() }
                Spacer()
                Button("Launch Channel") {
                    store.createChannel(name: name, description: desc, category: category, iconEmoji: emoji)
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .tint(BB10Theme.electricBlue)
                .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 380)
        .background(BB10Theme.charcoal)
    }
}
