import SwiftUI
import AppKit

/// Full classic BBM Groups experience: Chat, Pictures, Shared Lists, and Group Calendar with RSVP.
public struct GroupsView: View {
    @EnvironmentObject var store: BBMStore
    @State private var activeSubTab: GroupSubTab = .chat
    @State private var showNewGroup = false
    @State private var newTaskText = ""
    @State private var newEventTitle = ""
    @State private var newEventLocation = ""
    @State private var newEventDate = Date().addingTimeInterval(86400)

    enum GroupSubTab: String, CaseIterable, Identifiable {
        case chat = "Chat"
        case pictures = "Pictures"
        case lists = "Lists"
        case calendar = "Calendar"
        var id: String { rawValue }
    }

    private var activeGroup: BBMGroup? {
        store.groups.first { $0.id == store.selectedGroupID } ?? store.groups.first
    }

    public var body: some View {
        HStack(spacing: 0) {
            // Left group list
            VStack(spacing: 0) {
                HStack {
                    Text("BBM Groups")
                        .font(.headline.weight(.bold))
                        .foregroundStyle(BB10Theme.textPrimary)
                    Spacer()
                    Button { showNewGroup = true } label: {
                        Image(systemName: "plus.circle.fill")
                            .font(.title3)
                            .foregroundStyle(BB10Theme.electricBlue)
                    }
                    .buttonStyle(.plain)
                }
                .padding(12)
                Divider().background(BB10Theme.metalBorder)

                ScrollView {
                    VStack(spacing: 4) {
                        ForEach(store.groups) { g in
                            let selected = g.id == activeGroup?.id
                            Button {
                                store.selectedGroupID = g.id
                            } label: {
                                HStack(spacing: 10) {
                                    BBMAvatarView(emoji: g.iconEmoji, size: 36)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(g.name)
                                            .font(.system(size: 13, weight: .semibold))
                                            .foregroundStyle(BB10Theme.textPrimary)
                                        Text("\(g.memberPINs.count) members")
                                            .font(.caption2)
                                            .foregroundStyle(BB10Theme.textMuted)
                                    }
                                    Spacer()
                                }
                                .padding(8)
                                .background(selected ? BB10Theme.electricBlue.opacity(0.18) : Color.clear)
                                .clipShape(RoundedRectangle(cornerRadius: 8))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(8)
                }
            }
            .frame(width: 240)
            .background(BB10Theme.charcoal)

            Divider().background(BB10Theme.metalBorder)

            // Right group workspace
            if let group = activeGroup {
                VStack(spacing: 0) {
                    HStack {
                        BBMAvatarView(emoji: group.iconEmoji, size: 40)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(group.name).font(.title3.weight(.bold)).foregroundStyle(BB10Theme.textPrimary)
                            Text(group.description).font(.caption).foregroundStyle(BB10Theme.textSecondary)
                        }
                        Spacer()
                        Picker("", selection: $activeSubTab) {
                            ForEach(GroupSubTab.allCases) { tab in
                                Text(tab.rawValue).tag(tab)
                            }
                        }
                        .pickerStyle(.segmented)
                        .frame(width: 300)
                    }
                    .padding(14)
                    .background(BB10Theme.charcoal)
                    Divider().background(BB10Theme.metalBorder)

                    Group {
                        switch activeSubTab {
                        case .chat:
                            VStack(spacing: 12) {
                                Spacer()
                                Image(systemName: "bubble.left.and.bubble.right.fill")
                                    .font(.system(size: 36))
                                    .foregroundStyle(BB10Theme.electricBlue)
                                Text("\(group.name) Group Chat")
                                    .font(.headline)
                                    .foregroundStyle(BB10Theme.textPrimary)
                                Button("Open in Chats") {
                                    store.selectedThreadID = group.threadID
                                    store.activeTab = .chats
                                }
                                .buttonStyle(.borderedProminent)
                                .tint(BB10Theme.electricBlue)
                                Spacer()
                            }
                        case .pictures:
                            groupPicturesView(group)
                        case .lists:
                            groupListsView(group)
                        case .calendar:
                            groupCalendarView(group)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(BB10Theme.obsidian)
                }
            } else {
                VStack(spacing: 10) {
                    Text("No BBM Groups yet").foregroundStyle(BB10Theme.textSecondary)
                    Button("Create BBM Group") { showNewGroup = true }
                        .buttonStyle(.borderedProminent)
                        .tint(BB10Theme.electricBlue)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .sheet(isPresented: $showNewGroup) {
            NewGroupSheet().environmentObject(store)
        }
    }

    private func groupPicturesView(_ group: BBMGroup) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text("Shared Group Pictures").font(.headline).foregroundStyle(BB10Theme.textPrimary)
                    Spacer()
                    Button {
                        let panel = NSOpenPanel()
                        panel.allowedContentTypes = [.image]
                        if panel.runModal() == .OK, let url = panel.url {
                            store.addGroupPicture(groupID: group.id, caption: url.lastPathComponent, fileURL: url)
                        }
                    } label: {
                        Label("Add Photo", systemImage: "photo.badge.plus")
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(BB10Theme.electricBlue)
                }

                LazyVGrid(columns: [GridItem(.adaptive(minimum: 180), spacing: 12)], spacing: 12) {
                    ForEach(group.pictures) { pic in
                        VStack(alignment: .leading, spacing: 6) {
                            Group {
                                if let path = pic.localPath, let img = NSImage(contentsOfFile: path) {
                                    Image(nsImage: img).resizable().scaledToFill()
                                } else {
                                    ZStack {
                                        Color(hex: pic.placeholderColorHex)
                                        Image(systemName: "photo.fill")
                                            .font(.largeTitle)
                                            .foregroundStyle(Color.white.opacity(0.65))
                                    }
                                }
                            }
                            .frame(height: 120)
                            .clipShape(RoundedRectangle(cornerRadius: 8))

                            Text(pic.caption).font(.callout.weight(.semibold)).foregroundStyle(BB10Theme.textPrimary).lineLimit(1)
                            Text("By \(store.contactName(for: pic.uploaderPIN)) • ❤️ \(pic.likes.count)")
                                .font(.caption2).foregroundStyle(BB10Theme.textSecondary)
                        }
                        .padding(8)
                        .bb10Card()
                    }
                }
            }
            .padding(18)
        }
    }

    private func groupListsView(_ group: BBMGroup) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                ForEach(group.lists) { list in
                    VStack(alignment: .leading, spacing: 10) {
                        Text(list.title).font(.headline).foregroundStyle(BB10Theme.electricBlue)
                        ForEach(list.items) { item in
                            Button {
                                store.toggleGroupChecklistItem(groupID: group.id, listID: list.id, itemID: item.id)
                            } label: {
                                HStack(spacing: 10) {
                                    Image(systemName: item.isCompleted ? "checkmark.circle.fill" : "circle")
                                        .foregroundStyle(item.isCompleted ? BB10Theme.readGreen : BB10Theme.textMuted)
                                    Text(item.title)
                                        .strikethrough(item.isCompleted)
                                        .foregroundStyle(item.isCompleted ? BB10Theme.textMuted : BB10Theme.textPrimary)
                                    Spacer()
                                    if let pin = item.assigneePIN {
                                        PinBadgeView(pin: pin, compact: true)
                                    }
                                }
                                .padding(.vertical, 4)
                            }
                            .buttonStyle(.plain)
                        }

                        HStack {
                            TextField("Add shared task...", text: $newTaskText)
                                .textFieldStyle(.plain)
                                .padding(8)
                                .background(BB10Theme.obsidian)
                                .clipShape(RoundedRectangle(cornerRadius: 7))
                            Button("Add") {
                                store.addGroupChecklistItem(groupID: group.id, listID: list.id, title: newTaskText)
                                newTaskText = ""
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(BB10Theme.electricBlue)
                        }
                    }
                    .padding(14)
                    .bb10Card()
                }
            }
            .padding(18)
        }
    }

    private func groupCalendarView(_ group: BBMGroup) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("New Group Event").font(.subheadline.weight(.bold)).foregroundStyle(BB10Theme.electricBlue)
                    HStack {
                        TextField("Event title", text: $newEventTitle)
                            .textFieldStyle(.plain)
                            .padding(7).background(BB10Theme.obsidian).clipShape(RoundedRectangle(cornerRadius: 6))
                        TextField("Location", text: $newEventLocation)
                            .textFieldStyle(.plain)
                            .padding(7).background(BB10Theme.obsidian).clipShape(RoundedRectangle(cornerRadius: 6))
                        DatePicker("", selection: $newEventDate, displayedComponents: [.date, .hourAndMinute])
                            .labelsHidden()
                        Button("Create") {
                            guard !newEventTitle.isEmpty else { return }
                            store.addGroupEvent(groupID: group.id, title: newEventTitle, location: newEventLocation, startsAt: newEventDate)
                            newEventTitle = ""
                            newEventLocation = ""
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(BB10Theme.electricBlue)
                    }
                }
                .padding(12)
                .bb10Card()

                ForEach(group.events) { ev in
                    HStack {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(ev.title).font(.headline).foregroundStyle(BB10Theme.textPrimary)
                            Text("\(ev.startsAt.formatted(date: .abbreviated, time: .shortened)) • \(ev.location)")
                                .font(.caption).foregroundStyle(BB10Theme.textSecondary)
                            Text("Going: \(ev.rsvpYes.count) • Declined: \(ev.rsvpNo.count)")
                                .font(.caption2).foregroundStyle(BB10Theme.readGreen)
                        }
                        Spacer()
                        Button("Going") { store.rsvpGroupEvent(groupID: group.id, eventID: ev.id, going: true) }
                            .buttonStyle(.borderedProminent)
                            .tint(ev.rsvpYes.contains(store.hardwareIdentity.pin) ? BB10Theme.readGreen : BB10Theme.raisedCard)
                        Button("No") { store.rsvpGroupEvent(groupID: group.id, eventID: ev.id, going: false) }
                            .buttonStyle(.bordered)
                    }
                    .padding(12)
                    .bb10Card()
                }
            }
            .padding(18)
        }
    }
}
