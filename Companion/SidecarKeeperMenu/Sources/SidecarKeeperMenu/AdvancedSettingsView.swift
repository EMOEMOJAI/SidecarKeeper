import SwiftUI

@MainActor
struct AdvancedSettingsView: View {
    @MainActor
    final class Model: ObservableObject {
        @Published var draft: AdvancedSettings
        @Published var status: String?
        @Published var isApplying = false

        init(settings: AdvancedSettings) {
            draft = settings
        }
    }

    @ObservedObject var model: Model
    let save: @MainActor () -> Void
    let close: @MainActor () -> Void

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section("iPad") {
                    TextField("Cible", text: $model.draft.device, prompt: Text("Automatique · premier iPad joignable"))
                        .accessibilityLabel("Nom de l’iPad")
                }
                Section("Délais (en secondes)") {
                    TextField("Vérification", text: $model.draft.interval, prompt: Text("15"))
                        .accessibilityLabel("Intervalle de vérification en secondes")
                    TextField("Après réveil ou déverrouillage", text: $model.draft.settle, prompt: Text("8"))
                        .accessibilityLabel("Délai après réveil ou déverrouillage en secondes")
                    TextField("Délai maximal du lanceur", text: $model.draft.timeout, prompt: Text("30"))
                        .accessibilityLabel("Délai maximal du lanceur en secondes")
                }
                Section {
                    Toggle("Connexion USB uniquement", isOn: $model.draft.wired)
                    TextField("Nom USB de l’iPad", text: $model.draft.usbMatch, prompt: Text("iPad"))
                } header: {
                    Text("Transport")
                } footer: {
                    if model.draft.wired {
                        Text("Mode expérimental. Sans iPad branché, la reconnexion attend. Aucune bascule vers le Wi‑Fi.")
                    }
                }
                Section {
                    TextField("Lanceur", text: $model.draft.launcher, prompt: Text("Valeur par défaut"))
                        .accessibilityLabel("Chemin du lanceur SidecarLauncher")
                    TextField("Journal", text: $model.draft.log, prompt: Text("~/Library/Logs/sidecar-keeper.log"))
                        .accessibilityLabel("Chemin du journal")
                } header: {
                    Text("Chemins facultatifs")
                } footer: {
                    Text("Les champs laissés vides utilisent les valeurs par défaut de SidecarKeeper.")
                }
            }
            .formStyle(.grouped)
            .frame(maxHeight: .infinity)

            footer
                .padding(.horizontal, 20)
                .padding(.top, 8)
                .padding(.bottom, 16)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("L’enregistrement valide le fichier officiel puis redémarre le service Homebrew SidecarKeeper.")
                .font(.footnote)
                .foregroundStyle(.secondary)
            if let status = model.status {
                Text(verbatim: status)
                    .font(.footnote)
                    .lineLimit(3)
            }
            HStack {
                Spacer()
                Button("Fermer", action: close)
                    .keyboardShortcut(.cancelAction)
                Button("Enregistrer et redémarrer", action: save)
                    .keyboardShortcut(.defaultAction)
                    .disabled(model.isApplying)
            }
        }
    }
}
