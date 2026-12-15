import SwiftUI

@main @MainActor struct InSofinaApp: App {
    @UIApplicationDelegateAdaptor(PortraitAppDelegate.self) private var appDelegate
    @StateObject private var store: StateStore = {
        #if DEBUG
        if let fixture = UITestSupport.historyStore() { return fixture }
        #endif
        return StateStore.live()
    }()
    var body: some Scene {
        WindowGroup {
            HomeScreen().environmentObject(store).environment(\.locale, Locale(identifier: "it_IT"))
                .preferredColorScheme(.light)
                .tint(Color(hex: 0x1557C0))
                .onChange(of: store.state.records.map(\.id)) { oldIDs, newIDs in
                    RapidReminderScheduler.live.cancel(recordIDs: Set(oldIDs).subtracting(newIDs))
                }
                .alert("Attenzione", isPresented: Binding(get: { store.error != nil }, set: { if !$0 { store.error = nil } })) {
                    Button("OK") { store.error = nil }
                } message: { Text(store.error ?? "") }
        }
    }
}
struct HomeScreen: View {
    @EnvironmentObject var store: StateStore
    @State private var path: [BodyArea] = []
    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("Seleziona una zona sulla sagoma").foregroundStyle(.secondary)
                    Text("Vista a specchio").font(.headline)
                    Text("Il lato destro dello schermo è il tuo lato destro.").font(.caption)
                    BodyDiagram(state: store.state) { area, _ in path.append(area) }
                    Text("Vista posteriore · glutei").font(.headline)
                    BodyDiagram(state: store.state, back: true) { area, _ in path.append(area) }
                    AvailabilityLegend(settings: store.state.settings)
                    Text("Tutte le aree").font(.title2.bold())
                    ForEach(BodyArea.allCases) { area in
                        NavigationLink(value: area) {
                            HStack { VStack(alignment: .leading) { Text(area.label).bold(); Text("\(area.zoneCount) zone selezionabili").font(.caption) }; Spacer(); Image(systemName: "chevron.right") }.padding().background(.thinMaterial, in: RoundedRectangle(cornerRadius: 14))
                        }
                    }
                }.padding()
            }
            .navigationTitle("Nuova iniezione")
            .navigationDestination(for: BodyArea.self) { AreaScreen(area: $0) }
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    NavigationLink { HistoryScreen() } label: { Image(systemName: "clock.arrow.circlepath").accessibilityLabel("Storico") }
                    NavigationLink { SettingsScreen(state: store.state) } label: { Image(systemName: "gearshape").accessibilityLabel("Impostazioni") }
                }
            }
        }
    }
}
struct AvailabilityLegend: View {
    let settings: TimingSettings
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Disponibilità").bold()
            let labels = ["< \(settings.redHours.formatted()) h", "\(settings.redHours.formatted())–\(settings.orangeHours.formatted()) h", "\(settings.orangeHours.formatted())–\(settings.yellowHours.formatted()) h", "≥ \(settings.yellowHours.formatted()) h"]
            ForEach(0..<4) { i in HStack { Circle().fill(Visuals.availabilityColors[i]).frame(width: 10, height: 10); Text(labels[i]) } }
            Text("Sensori: anelli attorno al numero, progressivamente più chiari; quello corrente ha il bordo più spesso.").font(.caption)
        }.font(.subheadline).padding().frame(maxWidth: .infinity, alignment: .leading).background(.thinMaterial, in: RoundedRectangle(cornerRadius: 14))
    }
}
struct AreaScreen: View {
    @EnvironmentObject var store: StateStore
    let area: BodyArea
    @State private var mode = EntryMode.INSULINA
    @State private var insulin = InsulinType.RAPIDA
    @State private var zone: Int?
    @State private var date = Calendar.current.dateInterval(of: .minute, for: Date())!.start
    @State private var saved = false
    @State private var future = false
    @State private var timePicker = false
    @State private var reminderEnabled = false
    @State private var reminderMinutes = RapidReminder.defaultMinutes
    @State private var reminderOutcome = ReminderOutcome.notRequested
    @State private var savedRecord: RecordItem?
    @State private var saving = false
    private var calendarDate: Binding<Date> {
        Binding(
            get: { date },
            set: { selectedDay in
                if let merged = EventTime.replacingDate(in: date, with: selectedDay) { date = merged }
            }
        )
    }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("Vista a specchio · \(store.state.avatar.label)").font(.headline)
                Text("Scelta iniezione").font(.headline).accessibilityIdentifier("entryChoiceHeading")
                Picker("Tipo di registrazione", selection: $mode) { ForEach(EntryMode.allCases, id: \.self) { Text($0.label).tag($0) } }.pickerStyle(.segmented)
                if mode == .INSULINA {
                    Picker("Tipo di insulina", selection: $insulin) { ForEach(InsulinType.allCases, id: \.self) { Text($0.label).tag($0) } }.pickerStyle(.segmented)
                    if insulin == .RAPIDA {
                        ReminderOptions(enabled: $reminderEnabled, minutes: $reminderMinutes).disabled(saved)
                    }
                }
                Text("Orario").font(.headline).accessibilityIdentifier("eventTimeHeading")
                Button { timePicker = true } label: { Label("Ora: \(EventTime.text(for: date))", systemImage: "clock") }
                    .accessibilityIdentifier("eventTimeButton")
                Text("Immagine").font(.headline).accessibilityIdentifier("bodyImageHeading")
                BodyDiagram(state: store.state, detail: area, selected: zone) { _, index in zone = index; resetFeedback() }
                    .accessibilityIdentifier("bodyDiagram")
                Text("Elenco posizioni").font(.headline).accessibilityIdentifier("positionsHeading")
                TimelineView(.periodic(from: .now, by: 60)) { timeline in
                    VStack(spacing: 10) {
                        ForEach(0..<area.zoneCount, id: \.self) { index in
                            Button { zone = index; resetFeedback() } label: {
                                HStack {
                                    ZoneNumberBadge(number: index + 1,
                                                    color: Visuals.color(state: store.state, area: area, zone: index, now: timeline.date.milliseconds),
                                                    markers: Visuals.markers(state: store.state, area: area, zone: index, now: timeline.date.milliseconds),
                                                    activeID: activeSensor(store.state.records)?.id)
                                    Text(area.zoneName(index)); Spacer()
                                    if zone == index { Image(systemName: "checkmark.circle.fill").foregroundStyle(.green) }
                                }.padding(10).background(.thinMaterial, in: RoundedRectangle(cornerRadius: 12))
                            }.buttonStyle(.plain)
                        }
                    }
                }
                if saved { Text(mode == .INSULINA ? "Iniezione salvata." : "Sensore salvato.").foregroundStyle(.green).accessibilityIdentifier("eventSaved") }
                Text("Calendario").font(.headline).accessibilityIdentifier("calendarHeading")
                DatePicker("Data", selection: calendarDate, displayedComponents: .date)
                    .datePickerStyle(.graphical)
                    .accessibilityIdentifier("eventCalendar")
            }.padding()
        }
        .disabled(saving)
        .navigationTitle(area.label)
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 8) {
                reminderFeedback
                Button(saving ? "Salvataggio…" : saved ? "Salvato" : "Salva posizione") { if date > Date() { future = true } else { save() } }
                    .buttonStyle(.borderedProminent).tint(saved ? .green : Color(hex: 0x1557C0))
                    .disabled(zone == nil || saved || saving || store.loadFailed)
            }.frame(maxWidth: .infinity).padding().background(.bar)
        }
        .onChange(of: date) { _, _ in resetFeedback() }
        .onChange(of: mode) { _, _ in resetFeedback(); reminderEnabled = false }
        .onChange(of: insulin) { _, _ in resetFeedback(); reminderEnabled = false }
        .sheet(isPresented: $timePicker) { TimeWheel(date: $date) }
        .alert("Data futura", isPresented: $future) {
            Button("Salva") { save() }; Button("Annulla", role: .cancel) {}
        } message: { Text("La data e l’ora selezionate sono nel futuro. Vuoi salvare comunque?") }
    }
    private func save() {
        guard let zone, !saving, !saved else { return }
        let event = Calendar.current.dateInterval(of: .minute, for: date)!.start
        let record = RecordItem(area: area, zone: zone, mode: mode, insulinType: mode == .INSULINA ? insulin : nil, eventDateTime: event.milliseconds)
        let minutes = reminderEnabled && RapidReminder.eligible(record) ? reminderMinutes : nil
        saving = true
        Task { @MainActor in
            defer { saving = false }
            do {
                reminderOutcome = try await EntrySaveCoordinator.save(record, to: store, reminderMinutes: minutes, scheduler: .live)
                savedRecord = record; saved = true
            } catch { saved = false; store.error = error.localizedDescription }
        }
    }

    private func resetFeedback() {
        saved = false; savedRecord = nil; reminderOutcome = .notRequested
    }

    @ViewBuilder private var reminderFeedback: some View {
        switch reminderOutcome {
        case .notRequested: EmptyView()
        case .scheduled(let fireDate):
            Text("Sveglia attiva alle \(EventTime.text(for: fireDate))").foregroundStyle(.green)
                .accessibilityIdentifier("rapidReminderScheduled")
            Button("Annulla sveglia") {
                if let record = savedRecord { RapidReminderScheduler.live.cancel(recordIDs: [record.id]) }
                reminderOutcome = .notRequested
            }.disabled(saving)
        case .failed(let message, let needsSettings):
            Text("Registrazione salvata. \(message)").font(.caption).foregroundStyle(.red)
                .accessibilityIdentifier("rapidReminderError")
            HStack {
                if needsSettings {
                    Button("Apri Impostazioni") {
                        if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                    }
                }
                Button("Riprova sveglia") {
                    guard let record = savedRecord, !saving else { return }
                    saving = true
                    Task { @MainActor in
                        defer { saving = false }
                        reminderOutcome = await EntrySaveCoordinator.schedule(record, minutes: reminderMinutes, scheduler: .live)
                    }
                }
            }.disabled(saving)
        }
    }
}
struct TimeWheel: View {
    @Environment(\.dismiss) private var dismiss
    @Binding var date: Date
    @State private var hour = 0
    @State private var minute = 0
    var body: some View {
        NavigationStack {
            HStack {
                Picker("Ora", selection: $hour) { ForEach(0..<24) { Text(String(format: "%02d", $0)).tag($0) } }
                Text(":")
                Picker("Minuti", selection: $minute) { ForEach(0..<60) { Text(String(format: "%02d", $0)).tag($0) } }
            }.pickerStyle(.wheel).padding()
                .navigationTitle("Seleziona l’ora")
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Annulla") { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) { Button("Conferma") {
                        if let result = EventTime.replacingTime(in: date, hour: hour, minute: minute) { date = result }
                        dismiss()
                    } }
                }
        }.presentationDetents([.medium]).onAppear { hour = Calendar.current.component(.hour, from: date); minute = Calendar.current.component(.minute, from: date) }
    }
}
struct HistoryScreen: View {
    @EnvironmentObject var store: StateStore
    @State private var deleting: RecordItem?
    var body: some View {
        List {
            if store.state.records.isEmpty { Text("Nessuna registrazione").foregroundStyle(Color(hex: HistoryPalette.secondaryText)) }
            ForEach(ordered(store.state.records)) { record in
                HStack {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(record.area.label).bold()
                            .foregroundStyle(Color(hex: HistoryPalette.primaryText))
                            .accessibilityIdentifier("history-area-\(record.id)")
                        Text("\(record.area.zoneName(record.zone)) · \(record.mode.label)")
                            .foregroundStyle(Color(hex: HistoryPalette.secondaryText))
                            .accessibilityIdentifier("history-zone-\(record.id)")
                        if let insulin = record.insulinType {
                            Text(insulin.label)
                                .foregroundStyle(Color(hex: insulin == .RAPIDA ? HistoryPalette.rapidText : HistoryPalette.basalText))
                                .accessibilityIdentifier("history-insulin-\(record.id)")
                        }
                        Text(Date(milliseconds: record.eventDateTime).formatted(date: .numeric, time: .shortened)).font(.caption)
                            .foregroundStyle(Color(hex: HistoryPalette.secondaryText))
                            .accessibilityIdentifier("history-date-\(record.id)")
                    }.accessibilityElement(children: .contain)
                    Spacer()
                    Button(role: .destructive) { deleting = record } label: {
                        Image(systemName: "trash").foregroundStyle(Color(hex: HistoryPalette.deleteText)).accessibilityLabel("Elimina registrazione")
                    }.buttonStyle(.borderless).accessibilityIdentifier("history-delete-\(record.id)")
                }.listRowBackground(HistoryPalette.background(for: record))
            }
        }.navigationTitle("Storico")
            .alert("Eliminare registrazione?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } })) {
                Button("Elimina", role: .destructive) { if let record = deleting { do { try store.delete(record) } catch { store.error = error.localizedDescription } }; deleting = nil }
                Button("Annulla", role: .cancel) { deleting = nil }
            } message: { Text("Questa operazione non può essere annullata.") }
    }
}
