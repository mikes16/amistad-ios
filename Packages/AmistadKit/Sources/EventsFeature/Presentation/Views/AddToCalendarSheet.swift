import AmistadCore
import EventKit
import EventKitUI
import SwiftUI

/// La hoja del sistema para agregar un evento al calendario («Agendar»), ya llena. Es el único archivo que
/// importa EventKit (el script de reglas lo revisa).
///
/// Desde iOS 17 esta hoja corre fuera de la app: la persona elige el calendario y guarda, y la app no pide
/// acceso al calendario ni lo lee.
struct AddToCalendarSheet: UIViewControllerRepresentable {
    let entry: CalendarEntry
    let done: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(done: done)
    }

    func makeUIViewController(context: Context) -> EKEventEditViewController {
        let store = EKEventStore()
        let event = EKEvent(eventStore: store)
        event.title = entry.title
        event.location = entry.location
        // Las fechas las arma `CalendarEntry` (probado): días completos con el calendario del teléfono.
        let dates = entry.eventDates(in: .current)
        event.startDate = dates.start
        event.endDate = dates.end
        event.isAllDay = entry.isAllDay
        event.timeZone = dates.timeZone
        let controller = EKEventEditViewController()
        controller.eventStore = store
        controller.event = event
        controller.editViewDelegate = context.coordinator
        return controller
    }

    func updateUIViewController(_ uiViewController: EKEventEditViewController, context: Context) {}

    @MainActor
    final class Coordinator: NSObject, EKEventEditViewDelegate {
        let done: () -> Void

        init(done: @escaping () -> Void) {
            self.done = done
        }

        nonisolated func eventEditViewController(
            _ controller: EKEventEditViewController,
            didCompleteWith action: EKEventEditViewAction
        ) {
            MainActor.assumeIsolated { done() }
        }
    }
}
