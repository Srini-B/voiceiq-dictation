import VoiceIQInference

@main
enum LocalSpeechMain {
    static func main() async {
        await LocalSpeechHelperServer.run()
    }
}
