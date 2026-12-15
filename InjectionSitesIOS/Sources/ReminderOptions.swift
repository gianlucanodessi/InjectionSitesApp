import SwiftUI

struct ReminderOptions: View {
    @Binding var enabled: Bool
    @Binding var minutes: Int
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle("Sveglia dopo l’insulina rapida", isOn: $enabled)
                .accessibilityIdentifier("rapidReminderToggle")
            if enabled {
                Text("Avvisami fra \(minutes) minuti").font(.headline)
                    .accessibilityIdentifier("rapidReminderSummary")
                Picker("Minuti", selection: $minutes) {
                    ForEach(RapidReminder.allowedMinutes, id: \.self) { Text("\($0) minuti").tag($0) }
                }
                .pickerStyle(.wheel).frame(height: 130)
                .accessibilityIdentifier("rapidReminderMinutes")
                Text("Il tempo parte dal salvataggio. Riceverai una notifica sonora; il suono segue le impostazioni notifiche, Silenzioso e Full immersion dell’iPhone.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}
