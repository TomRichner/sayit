import Foundation

enum GlobalHotKeyAction: UInt32, Hashable, Sendable {
    case readClipboard = 1
    case speakSelection = 2
    case rewind, forward, pause, resume, previousWord, nextWord, slower, faster, releaseArrows
}
