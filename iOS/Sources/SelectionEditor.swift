import SwiftUI
import UIKit

struct SelectionEditor: UIViewRepresentable {
    @Binding var text: String
    var speak: (String) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UITextView {
        let view = UITextView()
        view.font = .preferredFont(forTextStyle: .body)
        view.adjustsFontForContentSizeCategory = true
        view.accessibilityLabel = "Text to read"
        view.delegate = context.coordinator
        return view
    }

    func updateUIView(_ view: UITextView, context: Context) {
        context.coordinator.editor = self
        if view.text != text { view.text = text }
    }

    final class Coordinator: NSObject, UITextViewDelegate {
        var editor: SelectionEditor
        init(_ editor: SelectionEditor) { self.editor = editor }

        func textViewDidChange(_ textView: UITextView) { editor.text = textView.text }

        func textView(_ textView: UITextView, editMenuForTextIn range: NSRange,
                      suggestedActions: [UIMenuElement]) -> UIMenu? {
            guard range.length > 0, let range = Range(range, in: textView.text) else { return nil }
            let selection = String(textView.text[range])
            let action = UIAction(title: "Say It", image: UIImage(systemName: "speaker.wave.2")) { [weak self] _ in
                self?.editor.speak(selection)
            }
            return UIMenu(children: [action] + suggestedActions)
        }
    }
}
