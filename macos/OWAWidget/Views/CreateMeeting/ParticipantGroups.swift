import SwiftUI

struct ParticipantGroup: Identifiable, Codable {
    var id = UUID()
    let name: String
    let required: [ResolvedAttendee]
    let optional: [ResolvedAttendee]

    func adding(to draft: MeetingDraft) -> MeetingDraft {
        var next = draft
        var seen = Set(next.allAttendees.map { $0.email.lowercased() })
        next.requiredAttendees += required.filter { seen.insert($0.email.lowercased()).inserted }
        next.optionalAttendees += optional.filter { seen.insert($0.email.lowercased()).inserted }
        return next
    }
}

struct ParticipantGroups: View {
    @ObservedObject var vm: CreateMeetingViewModel
    @EnvironmentObject private var l: LocalizationService
    @State private var groups: [ParticipantGroup] = []
    @State private var name = ""
    @State private var saving = false
    @State private var remove: ParticipantGroup?
    private var key: String { "groups." + vm.accountID.uuidString }
    private var trimmed: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    var body: some View {
        VStack(alignment: .leading) {
            HStack {
                Menu(l.copy("Добавить группу", "Add group")) {
                    ForEach(groups) { group in
                        Button("\(group.name) · \(group.required.count + group.optional.count)") {
                            let oldKey = vm.draft.slotAutoRefreshKey
                            vm.draft = group.adding(to: vm.draft)
                            vm.clearSearch(kind: .required)
                            vm.clearSearch(kind: .optional)
                            // Required changes already trigger the debounced search.
                            if oldKey == vm.draft.slotAutoRefreshKey { Task { await vm.findSlots() } }
                        }
                    }
                    Divider()
                    Menu(l.copy("Удалить", "Delete")) {
                        ForEach(groups) { group in Button(group.name) { remove = group } }
                    }
                }.disabled(groups.isEmpty || vm.isCreating)
                Button { saving.toggle() } label: { Image(systemName: "person.2.badge.plus") }
                    .help(l.copy("Сохранить участников как группу", "Save attendees as group"))
                    .disabled(vm.draft.allAttendees.isEmpty || vm.isCreating)
            }
            if saving {
                TextField(l.copy("Название группы", "Group name"), text: $name)
                HStack {
                    Button(l.copy("Отмена", "Cancel")) { saving = false }
                    Button(l.copy("Сохранить на Mac", "Save locally")) {
                        groups.append(ParticipantGroup(name: trimmed, required: vm.draft.requiredAttendees, optional: vm.draft.optionalAttendees))
                        save()
                        name = ""
                        saving = false
                    }.disabled(trimmed.isEmpty || vm.draft.allAttendees.isEmpty ||
                               groups.contains { $0.name.localizedCaseInsensitiveCompare(trimmed) == .orderedSame })
                }
            }
        }
        .onAppear {
            let data = UserDefaults.standard.data(forKey: key) ?? Data()
            groups = (try? JSONDecoder().decode([ParticipantGroup].self, from: data)) ?? []
        }
        .alert(l.copy("Удалить группу?", "Remove group?"), isPresented: Binding(get: { remove != nil }, set: { if !$0 { remove = nil } }), presenting: remove) { group in
            Button(l.copy("Удалить", "Delete"), role: .destructive) {
                groups.removeAll { $0.id == group.id }
                save()
            }
            Button(l.copy("Отмена", "Cancel"), role: .cancel) {}
        } message: { group in Text(group.name) }
    }
    private func save() {
        if let data = try? JSONEncoder().encode(groups) { UserDefaults.standard.set(data, forKey: key) }
    }
}
