import AmistadCore
import AmistadDesign
import SwiftUI
import UIKit

/// Escanear en la puerta: el turno (punto, función y día) a la vista, cuántas personas ya entraron, cuántas entradas
/// faltan por subir, la cámara (con linterna) y «Buscar por nombre» para marcar a mano. Cada código muestra su
/// resultado a pantalla completa, con vibración y sonido distintos para «pasa» y «no pasa». La pantalla no se apaga
/// mientras está abierta.
///
/// Si no hay permiso de cámara se explica, con «Abrir Ajustes» y la búsqueda a mano como salida. La cámara solo lee
/// con el escáner a la vista y sin nada encima (la búsqueda, el historial, un registro o un aviso).
public struct ScannerScreen: View {
    @Environment(\.palette) private var palette
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL
    @Environment(\.dismiss) private var dismiss
    @State private var model: ScannerViewModel
    @State private var access = CameraAccess.current
    @State private var torch = false
    @State private var isSearching = false
    @State private var leftPending: Int?
    /// El registro al que se le cobra desde «Falta pagar».
    @State private var collecting: CollectPaymentViewModel?
    /// Al cerrarse el cobro: si quedó pagado (para regresar a marcar la entrada).
    @State private var paidOnClose = false
    /// El escáner está a la vista (no hay otra pantalla encima en la pila).
    @State private var appeared = false
    private let openHistory: () -> Void
    private let openRegistration: (RosterRegistration, [StaffSession]) -> Void
    private let makePayment: ((RosterRegistration, String?) -> CollectPaymentViewModel)?
    private let admit: RosterRegistration?

    /// - Parameters:
    ///   - openHistory: el historial del turno.
    ///   - openRegistration: un registro, solo para ver («Ver registro»).
    ///   - makePayment: cobrarle a un registro desde «Falta pagar» (con Taquilla), con el día de su función.
    ///   - admit: un registro recién vendido en taquilla para marcar su entrada en cuanto haya turno.
    public init(
        model: ScannerViewModel,
        openHistory: @escaping () -> Void,
        openRegistration: @escaping (RosterRegistration, [StaffSession]) -> Void,
        makePayment: ((RosterRegistration, String?) -> CollectPaymentViewModel)? = nil,
        admit: RosterRegistration? = nil
    ) {
        _model = State(initialValue: model)
        self.openHistory = openHistory
        self.openRegistration = openRegistration
        self.makePayment = makePayment
        self.admit = admit
    }

    public var body: some View {
        content
            .background(palette.bg)
            .navigationTitle("Escanear")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Historial", action: openHistory)
                }
                if model.stage == .scanning {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("Terminar") {
                            Task {
                                let left = await model.endShift()
                                if left > 0 { leftPending = left } else { dismiss() }
                            }
                        }
                    }
                }
            }
            .overlay {
                if let result = model.result {
                    DoorResultView(
                        result: result,
                        selection: $model.selection,
                        isRecording: model.isRecording,
                        confirm: { Task { await model.confirm() } },
                        dismiss: { model.dismiss() },
                        stopChecking: { model.stopChecking() },
                        search: {
                            model.dismiss()
                            isSearching = true
                        },
                        openRegistration: { openRegistration($0, model.sessions) },
                        retryPaid: { Task { await model.retryAdmitPaid() } },
                        collect: makePayment == nil ? nil : {
                            if let registration = model.startCollecting(), let makePayment {
                                collecting = makePayment(registration, model.sessionDay(of: registration))
                            }
                        }
                    )
                    .transition(.opacity)
                }
            }
            .sensoryFeedback(trigger: model.signal) { _, signal in
                guard let signal else { return nil }
                return signal.passes ? .success : .error
            }
            .onChange(of: model.signal) { _, signal in
                if let signal { DoorSound.play(passes: signal.passes) }
            }
            .sheet(item: $collecting, onDismiss: {
                // Pagado: se regresa a marcar la entrada. Cerrada sin cobrar (o deslizando): no se marca nada.
                let paid = paidOnClose
                paidOnClose = false
                Task { await model.finishedCollecting(paid: paid) }
            }) { payment in
                NavigationStack {
                    CollectPaymentScreen(model: payment, fromScan: true) { paid in
                        paidOnClose = paid
                        collecting = nil
                    }
                }
            }
            .sheet(isPresented: $isSearching) {
                NavigationStack {
                    RosterScreen(model: model.search) { registration in
                        isSearching = false
                        Task { await model.manual(registration) }
                    }
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Cerrar") { isSearching = false }
                        }
                    }
                }
            }
            .alert(
                "Quedan \(leftPending ?? 0) entradas sin subir",
                isPresented: Binding(get: { leftPending != nil }, set: { if !$0 { leftPending = nil } })
            ) {
                Button("Entendido") {
                    leftPending = nil
                    dismiss()
                }
            } message: {
                Text("Se suben solas en cuanto haya señal, con la app abierta. Si cierras sesión, se subirán cuando vuelvas a entrar con esta cuenta.")
            }
            // Una vez por sesión: volver del historial o de un registro no la repite (y el registro vendido se marca
            // una sola vez).
            .task {
                if let admit { await model.admit(admit) }
                await model.open()
            }
            .task(id: model.refreshKey) { await model.refresh() }
            .task { await model.keepSynced() }
            .task {
                if access == .notDetermined { access = await CameraAccess.request() }
            }
            .onChange(of: scenePhase) { _, phase in
                guard phase == .active else { return }
                // Al volver de Ajustes, o del fondo.
                access = CameraAccess.current
                Task { await model.sync() }
            }
            // La pantalla no se apaga mientras se escanea.
            .onAppear {
                appeared = true
                UIApplication.shared.isIdleTimerDisabled = true
            }
            .onDisappear {
                appeared = false
                UIApplication.shared.isIdleTimerDisabled = false
            }
            .onChange(of: isReading, initial: true) { _, reading in model.isOnScreen = reading }
    }

    /// A la vista, al frente y sin nada encima: solo entonces lee la cámara.
    private var isReading: Bool {
        appeared && !isSearching && collecting == nil && leftPending == nil && scenePhase == .active
    }

    @ViewBuilder
    private var content: some View {
        switch model.stage {
        case .loading:
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .noPermission:
            message("Ya no tienes el permiso de Entrada en este evento: no se puede escanear. Lo que marcaste se sigue subiendo.")
        case .noRoster:
            noRoster
        case .noRules:
            noRules
        case .needsUpdate:
            message("Este evento tiene una forma de entrada que esta versión de Servidores no conoce. Actualiza la app para escanear aquí.")
        case .choosingShift:
            ShiftSetupView(model: model)
        case .scanning:
            scanning
        }
    }

    private var scanning: some View {
        VStack(spacing: 0) {
            header
                .padding(.horizontal, Space.s16)
                .padding(.vertical, Space.s10)
            camera
            HStack(spacing: Space.s10) {
                Button {
                    isSearching = true
                } label: {
                    Label("Buscar por nombre", systemImage: "magnifyingglass")
                }
                .buttonStyle(.amistad(.inverse, fullWidth: true))
                if access == .authorized {
                    Button {
                        torch.toggle()
                    } label: {
                        Image(systemName: torch ? "flashlight.on.fill" : "flashlight.off.fill")
                            .accessibilityLabel(torch ? "Apagar la linterna" : "Prender la linterna")
                    }
                    .buttonStyle(.amistad(.tonal))
                }
            }
            .padding(Space.s16)
        }
    }

    private var header: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            VStack(alignment: .leading, spacing: Space.s6) {
                HStack(alignment: .firstTextBaseline) {
                    Text(model.title)
                        .textStyle(.heading)
                        .foregroundStyle(palette.ink)
                        .lineLimit(1)
                    Spacer()
                    Button("Cambiar") { model.changeShift() }
                        .buttonStyle(.amistad(.outline, height: .small))
                }
                if let summary = model.shiftSummary {
                    Text(summary)
                        .textStyle(.callout)
                        .foregroundStyle(palette.inkMuted)
                }
                HStack(spacing: Space.s8) {
                    if let arrivals = model.arrivals {
                        StatusTag("\(arrivals.title): \(arrivals.entered) de \(arrivals.total)", tone: .neutral)
                    }
                    Button(action: openHistory) {
                        StatusTag(
                            model.pendingCount == 0 ? (model.setAsideNotice == nil ? "Todo subido" : "Sin leer") : "\(model.pendingCount) sin subir",
                            tone: model.pendingCount == 0 && model.setAsideNotice == nil ? .success : .warning
                        )
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("Abre el historial del turno")
                }
                if let clock = model.clockNotice {
                    Banner(clock, tone: .warning)
                }
                if let aside = model.setAsideNotice {
                    Banner(aside, tone: .warning)
                }
                if let notice = model.rosterNotice(at: context.date) {
                    Banner(notice.text, tone: notice.isWarning ? .warning : .info)
                } else if let age = model.rosterAge(at: context.date) {
                    Text(age)
                        .textStyle(.caption)
                        .foregroundStyle(palette.inkMuted)
                }
            }
        }
    }

    @ViewBuilder
    private var camera: some View {
        switch access {
        case .authorized:
            QRCamera(isActive: model.result == nil && isReading, torch: torch) { text in
                Task { await model.scanned(text) }
            }
            .overlay {
                RoundedRectangle(cornerRadius: Radius.xl)
                    .strokeBorder(palette.inverse.opacity(0.8), lineWidth: 3)
                    .frame(width: 240, height: 240)
                    .accessibilityHidden(true)
            }
            .clipped()
        case .notDetermined:
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .denied:
            VStack(alignment: .leading, spacing: Space.s14) {
                Banner("Servidores no tiene permiso para usar la cámara. Puedes darlo en Ajustes, o marcar la entrada buscando a la persona por nombre.", tone: .warning)
                Button("Abrir Ajustes") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                }
                .buttonStyle(.amistad(.outline, fullWidth: true))
            }
            .padding(Space.s16)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        case .unavailable:
            message("Este teléfono no tiene cámara. Marca la entrada buscando a la persona por nombre.")
        }
    }

    private var noRoster: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            VStack(alignment: .leading, spacing: Space.s14) {
                Text("Para escanear hace falta la lista del evento en el teléfono.")
                    .textStyle(.body)
                    .foregroundStyle(palette.ink)
                if let notice = model.rosterNotice(at: context.date) {
                    Banner(notice.text, tone: notice.isWarning ? .warning : .info)
                }
                Button {
                    Task { await model.sync(full: true) }
                } label: {
                    if model.isSyncing { ProgressView() } else { Text("Descargar la lista") }
                }
                .buttonStyle(.amistad(.inverse, fullWidth: true))
                .disabled(model.isSyncing)
            }
            .padding(Space.s20)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
    }

    private var noRules: some View {
        VStack(alignment: .leading, spacing: Space.s14) {
            Text("Para escanear sin señal, el teléfono necesita las reglas de entrada del evento. Se bajan solas con conexión.")
                .textStyle(.body)
                .foregroundStyle(palette.ink)
            if let problem = model.rulesProblem {
                Banner(problem, tone: .warning)
            }
            Button("Intentar de nuevo") { Task { await model.loadRules() } }
                .buttonStyle(.amistad(.inverse, fullWidth: true))
        }
        .padding(Space.s20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private func message(_ text: String) -> some View {
        VStack(alignment: .leading, spacing: Space.s14) {
            Banner(text, tone: .warning)
        }
        .padding(Space.s20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
}

/// Elegir dónde se escanea al empezar el turno: el punto y, si hace falta, la función (las de hoy y las de ayer que
/// siguen). El día sale de la fecha. Si se vuelve aquí porque cambió la fecha o terminó la función, se dice.
private struct ShiftSetupView: View {
    @Environment(\.palette) private var palette
    @Bindable var model: ScannerViewModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.s16) {
                Text("¿Dónde estás sirviendo?")
                    .textStyle(.titleSm)
                    .foregroundStyle(palette.ink)
                if let notice = model.shiftNotice {
                    Banner(notice, tone: .warning)
                }
                if !model.pointOptions.isEmpty {
                    Text("Punto")
                        .overlineStyle()
                        .foregroundStyle(palette.inkMuted)
                    VStack(spacing: Space.s8) {
                        ForEach(model.pointOptions, id: \.self) { point in
                            ChoiceRow(point, isSelected: model.draftPoint == point) { model.draftPoint = point }
                        }
                    }
                }
                if model.needsSession {
                    Text("Función")
                        .overlineStyle()
                        .foregroundStyle(palette.inkMuted)
                    if model.sessionOptions.isEmpty {
                        Banner("Hoy no hay funciones de este evento dentro de tu permiso.", tone: .warning)
                    }
                    VStack(spacing: Space.s8) {
                        ForEach(model.sessionOptions) { session in
                            ChoiceRow(StaffText.session(session), isSelected: model.draftSession == session.id) {
                                model.draftSession = session.id
                            }
                        }
                    }
                }
                Button("Empezar a escanear") { Task { await model.startShift() } }
                    .buttonStyle(.amistad(.inverse, fullWidth: true))
                    .disabled(!model.canStartShift)
            }
            .padding(Space.s20)
        }
    }
}

/// El resultado de un código a pantalla completa: verde si pasa, amarillo si hay que fijarse (ya entró, falta pagar,
/// no se puede comprobar) y rojo si no pasa. Letras grandes, para leerse a un brazo de distancia.
private struct DoorResultView: View {
    @Environment(\.palette) private var palette
    let result: ScannerViewModel.Result
    @Binding var selection: Set<String>
    let isRecording: Bool
    let confirm: () -> Void
    let dismiss: () -> Void
    let stopChecking: () -> Void
    let search: () -> Void
    let openRegistration: (RosterRegistration) -> Void
    /// «Reintentar» actualizar la lista para marcar la entrada de quien acaba de pagar.
    let retryPaid: () -> Void
    /// «Cobrar $250» en «Falta pagar», si se puede.
    let collect: (() -> Void)?

    var body: some View {
        ZStack {
            background.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: Space.s14) {
                    Text(result.title)
                        .textStyle(.display)
                        .foregroundStyle(foreground)
                        .accessibilityAddTraits(.isHeader)
                    if let subtitle = result.subtitle {
                        Text(subtitle)
                            .textStyle(.heading)
                            .foregroundStyle(foreground)
                    }
                    if let detail = result.detail {
                        Text(detail)
                            .textStyle(.titleSm)
                            .foregroundStyle(foreground)
                    }
                    if let credentials = result.credentials {
                        Text(credentials)
                            .textStyle(.titleSm)
                            .foregroundStyle(foreground)
                            .padding(Space.s12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(foreground.opacity(0.12), in: RoundedRectangle(cornerRadius: Radius.md))
                    }
                    people
                    actions
                }
                .padding(Space.s20)
            }
        }
        .task(id: result) {
            // «Pasa» se quita solo: la fila sigue.
            guard result.kind == .entered else { return }
            try? await Task.sleep(for: .seconds(2.5))
            if !Task.isCancelled { dismiss() }
        }
    }

    @ViewBuilder
    private var people: some View {
        if !result.people.isEmpty {
            VStack(alignment: .leading, spacing: Space.s8) {
                if result.kind == .choose {
                    Text("¿Quiénes entran?")
                        .overlineStyle()
                        .foregroundStyle(foreground)
                }
                ForEach(result.people) { person in
                    if result.kind == .choose, person.selectable {
                        // Una casilla con el color del texto del veredicto, no un interruptor del sistema: su riel no
                        // se leía encima del verde o del rojo (1.49 y 1.64:1) y su perilla siempre es blanca.
                        let selected = selection.contains(person.id)
                        Button {
                            if selected { selection.remove(person.id) } else { selection.insert(person.id) }
                        } label: {
                            HStack(spacing: Space.s12) {
                                line(person)
                                Spacer(minLength: 0)
                                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                                    .font(.title2)
                                    .foregroundStyle(foreground)
                                    .accessibilityHidden(true)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(selected ? .isSelected : [])
                    } else {
                        line(person)
                            .opacity(person.selectable ? 1 : 0.75)
                    }
                }
            }
        }
    }

    private func line(_ person: ScannerViewModel.Result.Person) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(person.name)
                .textStyle(.heading)
                .foregroundStyle(foreground)
            if let note = person.note {
                Text(note)
                    .textStyle(.callout)
                    .foregroundStyle(foreground)
            }
        }
        .frame(minHeight: Size.touchMin, alignment: .leading)
    }

    @ViewBuilder
    private var actions: some View {
        VStack(spacing: Space.s10) {
            switch result.kind {
            case .checking, .paidUpdating:
                ProgressView()
                    .tint(foreground)
                    .frame(maxWidth: .infinity)
                secondary("Dejar de esperar", action: stopChecking)
            case .paidNotUpdated:
                Button("Reintentar", action: retryPaid)
                    .buttonStyle(VerdictButtonStyle(filled: true, ink: foreground, paper: background))
                secondary("Buscar a mano", action: search)
                secondary("Escanear otro", action: dismiss)
            case .choose:
                Button(action: confirm) {
                    if isRecording {
                        ProgressView()
                    } else {
                        Text(selection.count == 1 ? "Registrar entrada de 1" : "Registrar entrada de \(selection.count)")
                    }
                }
                .buttonStyle(VerdictButtonStyle(filled: true, ink: foreground, paper: background))
                .disabled(selection.isEmpty || isRecording)
                secondary("No dar entrada", action: dismiss)
            case .entered, .verdict, .notSaved:
                if let cents = result.collectCents, let collect {
                    Button("Cobrar \(Fmt.money(cents))", action: collect)
                        .buttonStyle(VerdictButtonStyle(filled: true, ink: foreground, paper: background))
                }
                Button("Escanear otro", action: dismiss)
                    .buttonStyle(VerdictButtonStyle(filled: result.collectCents == nil || collect == nil, ink: foreground, paper: background))
                if result.offersSearch {
                    secondary("Buscar a mano", action: search)
                }
                if let registration = result.registration, result.kind == .verdict {
                    secondary("Ver registro") { openRegistration(registration) }
                }
            }
        }
        .padding(.top, Space.s10)
    }

    private func secondary(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .textStyle(.button)
                .foregroundStyle(foreground)
                .frame(maxWidth: .infinity, minHeight: Size.touchMin)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// Los veredictos tienen su propio par opaco de fondo y texto (`door-*` en los tokens): van encima de la cámara y se
    /// leen a un brazo de distancia, así que no dependen de los tintes de aviso (que en Servidores son translúcidos).
    private var background: Color {
        switch result.tone {
        case .pass: palette.doorPass
        case .caution: palette.doorCaution
        case .stop: palette.doorStop
        }
    }

    private var foreground: Color {
        switch result.tone {
        case .pass: palette.onDoorPass
        case .caution: palette.onDoorCaution
        case .stop: palette.onDoorStop
        }
    }
}

/// Un botón encima de un veredicto, con su mismo par de colores (`door-*` y `on-door-*`, en la prueba de contraste):
/// relleno con el color del texto y el texto con el del fondo, o solo el borde y el texto con el color del texto. Los
/// botones de siempre (`inverse`, `outline`) dejaban «Escanear otro» crema sobre crema en el veredicto de atención.
private struct VerdictButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    let filled: Bool
    let ink: Color
    let paper: Color

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .textStyle(.button)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .foregroundStyle(filled ? paper : ink)
            .padding(.horizontal, Space.s20)
            .padding(.vertical, Space.s8)
            .frame(maxWidth: .infinity, minHeight: Size.touchMin)
            .background(filled ? ink : .clear, in: Capsule())
            .overlay { Capsule().strokeBorder(ink, lineWidth: filled ? 0 : 2) }
            .contentShape(Capsule())
            .opacity(isEnabled ? (configuration.isPressed ? 0.85 : 1) : 0.5)
    }
}

#Preview {
    NavigationStack {
        ScannerScreen(model: .preview(), openHistory: {}, openRegistration: { _, _ in })
    }
    .amistadTheme(.servidores, dark: true)
}
