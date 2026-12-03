// fit BEFORE TEXT AFTER: TEXT as the keyboard fits it between BEFORE and
// AFTER (`SurroundingText.fitted`, no field kind). everywhere.py builds it
// with VoiceIQCore's Bridge sources to compute expected field texts.
@main
struct Fit {
    static func main() {
        let arguments = CommandLine.arguments
        print(SurroundingText(before: arguments[1], after: arguments[3]).fitted(arguments[2]), terminator: "")
    }
}
