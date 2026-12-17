import Foundation
import Combine

@MainActor
final class PhotoEditorViewModel: ObservableObject {
    @Published var recipe = EditRecipe()
    private var historyCurrent = EditRecipe()
    @Published private var historyPast: [EditRecipe] = []
    @Published private var historyFuture: [EditRecipe] = []
    private var lastHistoryChange: Date?

    var canUndo: Bool { !historyPast.isEmpty }
    var canRedo: Bool { !historyFuture.isEmpty }

    func resetHistory(_ initial: EditRecipe) {
        historyCurrent = initial
        historyPast = []
        historyFuture = []
        lastHistoryChange = nil
    }

    func recordHistory(_ next: EditRecipe, interacting: Bool) {
        guard next != historyCurrent else { return }
        let now = Date()
        let grouped = interacting && (lastHistoryChange.map { now.timeIntervalSince($0) < 0.4 } ?? false)
        if !grouped {
            historyPast.append(historyCurrent)
            if historyPast.count > 50 { historyPast.removeFirst() }
        }
        historyCurrent = next
        historyFuture = []
        lastHistoryChange = interacting ? now : nil
    }

    func undoEdit() {
        guard let previous = historyPast.popLast() else { return }
        historyFuture.append(historyCurrent)
        historyCurrent = previous
        lastHistoryChange = nil
        recipe = previous
    }

    func redoEdit() {
        guard let next = historyFuture.popLast() else { return }
        historyPast.append(historyCurrent)
        historyCurrent = next
        lastHistoryChange = nil
        recipe = next
    }
}
