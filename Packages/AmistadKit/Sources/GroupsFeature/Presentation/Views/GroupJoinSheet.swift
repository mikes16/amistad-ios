import AmistadCore
import AmistadDesign
import SwiftUI

/// «Quiero unirme»: qué se le comparte a quien dirige el grupo (mi nombre y mi celular), el celular si mi perfil no
/// tiene, y mandar. Después, el mensaje de la API y «Listo».
///
/// Si el celular de mi perfil no le sirve a la API, lleva a «Mi cuenta» (la pone la app: `account`) y, al volver,
/// vuelve a pedir el perfil.
public struct GroupJoinSheet<Account: View>: View {
    @Environment(\.palette) private var palette
    @Environment(\.dismiss) private var dismiss
    @State private var model: GroupJoinViewModel
    @State private var showsAccount = false
    private let account: () -> Account

    public init(model: GroupJoinViewModel, @ViewBuilder account: @escaping () -> Account) {
        _model = State(initialValue: model)
        self.account = account
    }

    public var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Space.s14) {
                    if model.sessionChanged {
                        Banner("Tu sesión cambió. Cierra y vuelve a intentarlo.", tone: .warning)
                    }
                    Text(model.groupName)
                        .overlineStyle()
                        .foregroundStyle(palette.inkMuted)
                    content
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(Space.s20)
            }
            .background(palette.bg)
            .navigationTitle("Quiero unirme")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    if model.sentMessage == nil {
                        Button("Cancelar") { dismiss() }
                    }
                }
            }
            .safeAreaInset(edge: .bottom) {
                footer
            }
            .navigationDestination(isPresented: $showsAccount) {
                account()
            }
            // Volvió de «Mi cuenta»: el celular pudo cambiar.
            .onChange(of: showsAccount) { _, shows in
                if !shows {
                    Task { await model.load() }
                }
            }
        }
        .interactiveDismissDisabled(model.isSending)
        .task { await model.load() }
    }

    @ViewBuilder
    private var content: some View {
        if let message = model.sentMessage {
            Banner(message)
        } else if let me = model.state.value, !model.sessionChanged {
            Text("Para que te contacte, le compartimos a quien dirige el grupo tu nombre y tu celular.")
                .textStyle(.body)
                .foregroundStyle(palette.ink)
            VStack(alignment: .leading, spacing: 0) {
                ListRow(title: model.name ?? me.name, subtitle: "Nombre") {
                    Avatar(name: model.name ?? me.name)
                } trailing: {
                    EmptyView()
                }
                if let phone = model.profilePhone {
                    ListRow(title: phone, subtitle: "Celular") {
                        Image(systemName: "phone")
                            .foregroundStyle(palette.inkMuted)
                            .frame(width: Size.avatar)
                            .accessibilityHidden(true)
                    } trailing: {
                        EmptyView()
                    }
                }
            }
            .amistadCard(padding: Space.s14)
            if model.profilePhoneIsIncomplete {
                Banner("Tu celular en Mi cuenta no está completo. Corrígelo para que quien dirige el grupo pueda contactarte.", tone: .warning)
                Button("Ir a Mi cuenta") { showsAccount = true }
                    .buttonStyle(.amistad(.tint, height: .medium))
            }
            if model.needsPhone {
                FieldBox(
                    title: "Celular",
                    help: "Tu perfil no tiene celular. Se manda solo con esta solicitud; no se guarda en tu perfil.",
                    problem: model.phoneProblem
                ) {
                    TextField("Celular", text: $model.phone, prompt: Text("10 dígitos"))
                        .textContentType(.telephoneNumber)
                        .keyboardType(.phonePad)
                }
            }
            if let problem = model.problem {
                Banner(problem, tone: .warning)
            }
        } else if !model.sessionChanged {
            ListStatus(
                isLoading: model.state.isLoading,
                errorTitle: model.state.error?.title,
                        errorMessage: model.state.error?.message,
                        errorSymbol: model.state.error?.symbol,
                emptyTitle: "",
                emptySymbol: "person",
                retry: { Task { await model.load() } }
            )
        }
    }

    @ViewBuilder
    private var footer: some View {
        Group {
            if model.sentMessage != nil {
                Button("Listo") { dismiss() }
                    .buttonStyle(.amistad(.primary, fullWidth: true))
            } else {
                Button {
                    Task { await model.send() }
                } label: {
                    if model.isSending {
                        ProgressView()
                    } else {
                        Text("Mandar solicitud")
                    }
                }
                .buttonStyle(.amistad(.primary, fullWidth: true))
                .disabled(!model.canSend)
            }
        }
        .padding(.horizontal, Space.s20)
        .padding(.vertical, Space.s12)
        .background(palette.bg)
    }
}
