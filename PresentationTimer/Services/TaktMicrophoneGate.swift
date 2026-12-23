import Foundation

/// One owner of the microphone. Meeting listen and the stage coach both need it.
@MainActor
final class TaktMicrophoneGate: ObservableObject {
    enum Owner: String {
        case meeting
        case coach
    }

    @Published private(set) var owner: Owner?

    func acquire(_ owner: Owner) -> Bool {
        if let current = self.owner, current != owner {
            return false
        }
        self.owner = owner
        return true
    }

    func release(_ owner: Owner) {
        if self.owner == owner {
            self.owner = nil
        }
    }
}
