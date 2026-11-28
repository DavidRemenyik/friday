import Foundation

@MainActor
protocol VoiceSession: AnyObject {
    var onEvent: (LiveSession.Event) -> Void { get set }
    var holdsTurns: @MainActor () -> Bool { get set }
    var reconnects: Int { get }
    var isReady: Bool { get }
    var wantsAutomaticFrames: Bool { get }
    func open()
    func close()
    func dropConnection()
    func sendAudio(_ pcm: Data)
    func endAudioStream()
    func sendFrame(_ jpeg: Data)
    func sendText(_ text: String)
    func sendToolResponses(_ responses: [JSON], screenshot: Data?)
}

extension LiveSession: VoiceSession {
    var wantsAutomaticFrames: Bool { true }
}
