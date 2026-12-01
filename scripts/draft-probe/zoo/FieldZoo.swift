// Field zoo: one text field per launch, for the draft probe
// (scripts/draft-probe/README.md). Built by build-zoo.sh for the Simulator.
//
// Launch arguments: -field <kind> -text <initial text> -cursor <UTF-16 offset>
// -url <page URL, for the web kind>. Every 20 ms the field's full text,
// marked range and selected range are compared with the last ones, and a
// change is appended to Documents/zoo.jsonl as one JSON object a line.
//
// The host's own edits, for the probe: a script writes Documents/act.json,
// {"do": "reset" | "caretStart" | "clear" | "append", "text": ..., "cursor": ...};
// the zoo applies it to the focused field, logs it and deletes the file.
import SwiftUI
import UIKit
import WebKit

let arguments = UserDefaults.standard
let fieldKind = arguments.string(forKey: "field") ?? "textField"
let initialText = arguments.string(forKey: "text") ?? "Hi "
let initialCursor = arguments.string(forKey: "cursor").flatMap { Int($0) } ?? (initialText as NSString).length
let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
let logURL = documents.appendingPathComponent("zoo.jsonl")
let actURL = documents.appendingPathComponent("act.json")

func appendLog(_ entry: [String: Any]) {
    var line = entry
    line["at"] = Date().timeIntervalSince1970
    line["field"] = fieldKind
    guard var data = try? JSONSerialization.data(withJSONObject: line) else { return }
    data.append(0x0A)
    if let handle = try? FileHandle(forWritingTo: logURL) {
        handle.seekToEndOfFile()
        handle.write(data)
        try? handle.close()
    } else {
        try? data.write(to: logURL)
    }
}

/// A UITextField whose editingChanged handler assigns its own text, as a
/// controlled React Native input does.
final class ControlledField: UITextField {
    override init(frame: CGRect) {
        super.init(frame: frame)
        addTarget(self, action: #selector(changed), for: .editingChanged)
    }
    required init?(coder: NSCoder) { fatalError() }
    @objc private func changed() { text = text }
}

/// A UITextView whose delegate reformats its text after every change.
final class ReformattingView: UITextView, UITextViewDelegate {
    override init(frame: CGRect, textContainer: NSTextContainer?) {
        super.init(frame: frame, textContainer: textContainer)
        delegate = self
    }
    required init?(coder: NSCoder) { fatalError() }
    func textViewDidChange(_ textView: UITextView) {
        let selection = selectedRange
        text = text.replacingOccurrences(of: "  ", with: " ")
        selectedRange = NSRange(location: min(selection.location, (text as NSString).length), length: 0)
    }
}

/// A UITextField that refuses every change.
final class RefusingField: UITextField, UITextFieldDelegate {
    override init(frame: CGRect) {
        super.init(frame: frame)
        delegate = self
    }
    required init?(coder: NSCoder) { fatalError() }
    func textField(_ textField: UITextField, shouldChangeCharactersIn range: NSRange, replacementString string: String) -> Bool {
        false
    }
}

/// Refuses any change that would make its text longer than 12 characters.
final class LimitedField: UITextField, UITextFieldDelegate {
    override init(frame: CGRect) {
        super.init(frame: frame)
        delegate = self
    }
    required init?(coder: NSCoder) { fatalError() }
    func textField(_ textField: UITextField, shouldChangeCharactersIn range: NSRange, replacementString string: String) -> Bool {
        ((textField.text ?? "") as NSString).replacingCharacters(in: range, with: string).utf16.count <= 12
    }
}

struct SwiftUIField: View {
    @State var text = initialText
    let editor: Bool
    var body: some View {
        if editor {
            TextEditor(text: $text).frame(height: 120).border(Color.gray)
        } else {
            TextField("SwiftUI", text: $text).textFieldStyle(.roundedBorder)
        }
    }
}

final class ZooController: UIViewController, WKScriptMessageHandler {
    private var last = ""
    private var web: WKWebView?

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        let field = makeField()
        field.translatesAutoresizingMaskIntoConstraints = false
        field.accessibilityIdentifier = "zoo-field-\(fieldKind)"
        field.accessibilityLabel = "Label \(fieldKind)"
        (field as? UITextField)?.placeholder = "Placeholder \(fieldKind)"
        view.addSubview(field)
        let isLarge = field is UITextView || field is WKWebView
        NSLayoutConstraint.activate([
            field.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 16),
            field.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -16),
            field.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 16),
            field.heightAnchor.constraint(equalToConstant: isLarge ? (field is WKWebView ? 360 : 120) : 44),
        ])
        Timer.scheduledTimer(withTimeInterval: 0.02, repeats: true) { [weak self] _ in
            self?.act()
            self?.record()
        }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { self.focus() }
    }

    private func makeField() -> UIView {
        switch fieldKind {
        case "textView", "textView2", "reformatting":
            let view = fieldKind == "reformatting" ? ReformattingView() : UITextView()
            view.font = .systemFont(ofSize: 18)
            view.layer.borderWidth = 1
            view.text = initialText
            return view
        case "swiftUITextField", "swiftUITextEditor":
            let host = UIHostingController(rootView: SwiftUIField(editor: fieldKind == "swiftUITextEditor"))
            addChild(host)
            return host.view
        case "search":
            let field = UISearchTextField()
            field.text = initialText
            return field
        case "web":
            let configuration = WKWebViewConfiguration()
            configuration.userContentController.add(self, name: "zoo")
            let web = WKWebView(frame: .zero, configuration: configuration)
            web.isInspectable = true
            self.web = web
            if let url = URL(string: arguments.string(forKey: "url") ?? "") { web.load(URLRequest(url: url)) }
            return web
        default:
            let field: UITextField = switch fieldKind {
            case "controlled": ControlledField()
            case "refusing": RefusingField()
            case "limited": LimitedField()
            default: UITextField()
            }
            field.isSecureTextEntry = fieldKind == "secure"
            field.borderStyle = .roundedRect
            field.font = .systemFont(ofSize: 18)
            field.text = initialText
            return field
        }
    }

    /// The UIKit text input that has focus, SwiftUI's included.
    private func focusedInput() -> (UIResponder & UITextInput)? {
        func find(_ view: UIView) -> (UIResponder & UITextInput)? {
            if let input = view as? (UIView & UITextInput), view.isFirstResponder { return input }
            for sub in view.subviews { if let found = find(sub) { return found } }
            return nil
        }
        return find(view)
    }

    private func firstInput(_ view: UIView) -> (UIView & UITextInput)? {
        if let input = view as? (UIView & UITextInput) { return input }
        for sub in view.subviews { if let found = firstInput(sub) { return found } }
        return nil
    }

    private func focus() {
        guard web == nil, let input = firstInput(view) else { return }
        input.becomeFirstResponder()
        // A text field puts the cursor at the end once it has focus.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
            if let start = input.position(from: input.beginningOfDocument, offset: initialCursor) {
                input.selectedTextRange = input.textRange(from: start, to: start)
            }
        }
    }

    /// Applies the script's edit in Documents/act.json, as the app would.
    private func act() {
        guard let data = try? Data(contentsOf: actURL) else { return }
        try? FileManager.default.removeItem(at: actURL)
        guard let action = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let what = action["do"] as? String, let input = focusedInput() ?? firstInput(view) else { return }
        let all = input.textRange(from: input.beginningOfDocument, to: input.endOfDocument)
        let current = all.flatMap { input.text(in: $0) } ?? ""
        func setText(_ text: String) {
            switch input {
            case let field as UITextField: field.text = text
            case let view as UITextView: view.text = text
            default: if let all { input.replace(all, withText: text) }
            }
        }
        func caret(_ offset: Int) {
            if let at = input.position(from: input.beginningOfDocument, offset: offset) {
                input.selectedTextRange = input.textRange(from: at, to: at)
            }
        }
        switch what {
        case "reset":
            let text = action["text"] as? String ?? ""
            input.unmarkText()
            setText(text)
            if !input.isFirstResponder { input.becomeFirstResponder() }
            caret(action["cursor"] as? Int ?? (text as NSString).length)
        case "caretStart": caret(0)
        case "refocus":
            // Focus leaves the field, then comes back, without a relaunch.
            input.resignFirstResponder()
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { input.becomeFirstResponder() }
        case "clear": setText("")
        case "append": setText(current + (action["text"] as? String ?? ""))
        default: break
        }
        appendLog(["event": "act", "do": what])
    }

    private func record() {
        guard let input = focusedInput() else {
            if last != "unfocused" { last = "unfocused"; appendLog(["focused": false]) }
            return
        }
        let all = input.textRange(from: input.beginningOfDocument, to: input.endOfDocument)
        let text = all.flatMap { input.text(in: $0) } ?? ""
        func offsets(_ range: UITextRange?) -> [Int]? {
            guard let range else { return nil }
            let start = input.offset(from: input.beginningOfDocument, to: range.start)
            return [start, input.offset(from: range.start, to: range.end)]
        }
        let marked = offsets(input.markedTextRange)
        let selected = offsets(input.selectedTextRange)
        let key = "\(text)|\(String(describing: marked))|\(String(describing: selected))"
        guard key != last else { return }
        last = key
        let markedText = input.markedTextRange.flatMap { input.text(in: $0) } as Any? ?? NSNull()
        if web != nil {
            // WKContentView: its own marked range; the page logs the text.
            appendLog(["nativeMarked": marked as Any? ?? NSNull(), "selected": selected as Any? ?? NSNull(), "markedText": markedText])
            return
        }
        appendLog(["text": text, "marked": marked as Any? ?? NSNull(), "selected": selected as Any? ?? NSNull(),
                   "markedText": markedText])
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any] else { return }
        var entry = body
        entry["source"] = "page"
        appendLog(entry)
    }
}

final class AppDelegate: UIResponder, UIApplicationDelegate {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        appendLog(["event": "launched", "text": initialText, "cursor": initialCursor])
        return true
    }
}

@objc(SceneDelegate)
final class SceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?
    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions) {
        guard let scene = scene as? UIWindowScene else { return }
        let window = UIWindow(windowScene: scene)
        window.rootViewController = ZooController()
        window.makeKeyAndVisible()
        self.window = window
    }
}

UIApplicationMain(CommandLine.argc, CommandLine.unsafeArgv, nil, NSStringFromClass(AppDelegate.self))
