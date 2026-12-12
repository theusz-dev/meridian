import AppKit
import SwiftUI

/// Senhas dos PDFs desbloqueados nesta sessão, para não pedir de novo ao voltar a um documento.
/// Ficam só na memória e somem quando o app fecha.
@MainActor
enum PDFPasswords {
    private static var passwords: [URL: String] = [:]

    static func password(for url: URL) -> String? {
        passwords[url.standardizedFileURL]
    }

    static func remember(_ password: String, for url: URL) {
        passwords[url.standardizedFileURL] = password
    }
}

/// Pedido de senha exibido no lugar de um PDF protegido.
/// Com o campo vazio, ← e → continuam trocando de arquivo.
struct PDFPasswordPrompt: View {
    let isCurrent: Bool
    let move: (Int) -> Void
    /// Tenta abrir o documento com a senha; devolve `false` se ela estiver errada.
    let unlock: (String) -> Bool
    @State private var password = ""
    @State private var failed = false
    @State private var attempts = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 0) {
            Image(systemName: "lock.fill")
                .font(.system(size: 24, weight: .light))
                .foregroundStyle(MeridianTheme.accent)
                .accessibilityHidden(true)
            Text("PDF protegido por senha")
                .font(.system(size: 17, weight: .semibold))
                .padding(.top, 12)
                .accessibilityAddTraits(.isHeader)
            Text(failed ? "Senha incorreta. Tente de novo." : "Digite a senha para abrir o documento.")
                .font(.system(size: 12.5))
                .foregroundStyle(failed ? Color(red: 1, green: 0.62, blue: 0.58) : MeridianTheme.muted)
                .padding(.top, 5)
            HStack(spacing: 8) {
                PasswordField(text: $password, wantsFocus: isCurrent, submit: submit, move: move)
                    .frame(height: 30)
                    .padding(.horizontal, 10)
                    .background(Color.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .modifier(Shake(animatableData: CGFloat(attempts)))
                Button("Abrir", action: submit)
                    .buttonStyle(AccentButton())
                    .disabled(password.isEmpty)
            }
            .frame(width: 280)
            .padding(.top, 16)
        }
        .multilineTextAlignment(.center)
        .padding(.horizontal, 24)
        .padding(.vertical, 22)
        .pdfGlass(in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .padding(16)
    }

    private func submit() {
        guard !password.isEmpty else { return }
        if unlock(password) { return }
        failed = true
        password = ""
        withAnimation(reduceMotion ? nil : .linear(duration: 0.35)) { attempts += 1 }
        AccessibilityNotification.Announcement("Senha incorreta").post()
    }
}

/// Campo de senha do AppKit: permite deixar ← e → para a navegação enquanto está vazio.
private struct PasswordField: NSViewRepresentable {
    @Binding var text: String
    /// Recebe o foco ao aparecer, a menos que outro campo de texto esteja em uso.
    let wantsFocus: Bool
    let submit: () -> Void
    let move: (Int) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> FocusingField {
        let field = FocusingField()
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = .systemFont(ofSize: 13)
        field.textColor = .white
        field.placeholderString = "Senha"
        field.delegate = context.coordinator
        field.setAccessibilityLabel("Senha do PDF")
        return field
    }

    func updateNSView(_ field: FocusingField, context: Context) {
        context.coordinator.parent = self
        if field.stringValue != text { field.stringValue = text }
        field.wantsFocus = wantsFocus
    }

    /// Pega o foco uma vez por exibição, assim que estiver numa janela e for o arquivo atual.
    final class FocusingField: NSSecureTextField {
        private var tookFocus = false

        var wantsFocus = false {
            didSet {
                if !wantsFocus { tookFocus = false }
                takeFocusIfWanted()
            }
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            takeFocusIfWanted()
        }

        private func takeFocusIfWanted() {
            guard wantsFocus, !tookFocus, let window else { return }
            tookFocus = true
            // Fora da atualização da interface; não tira o foco de outro campo em uso, como o filtro da lista.
            DispatchQueue.main.async { [weak self] in
                guard let self, self.window === window, !(window.firstResponder is NSTextView) else { return }
                window.makeFirstResponder(self)
            }
        }
    }

    @MainActor
    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: PasswordField

        init(_ parent: PasswordField) { self.parent = parent }

        func controlTextDidChange(_ notification: Notification) {
            parent.text = (notification.object as? NSTextField)?.stringValue ?? ""
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            switch selector {
            case #selector(NSResponder.insertNewline(_:)):
                parent.submit()
            case #selector(NSResponder.cancelOperation(_:)):
                control.window?.makeFirstResponder(nil)
            case #selector(NSResponder.moveLeft(_:)) where textView.string.isEmpty:
                parent.move(-1)
            case #selector(NSResponder.moveRight(_:)) where textView.string.isEmpty:
                parent.move(1)
            default:
                return false
            }
            return true
        }
    }
}

/// Balança o campo para os lados quando a senha está errada.
private struct Shake: GeometryEffect {
    var animatableData: CGFloat

    func effectValue(size: CGSize) -> ProjectionTransform {
        ProjectionTransform(CGAffineTransform(translationX: 6 * sin(animatableData * .pi * 4), y: 0))
    }
}
