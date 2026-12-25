private func seedWatch() {
    let cards = try! JSONDecoder().decode([String].self, from: Data(#"""
CARDS_JSON
"""#.utf8))
    let decks = ["The long way home", "Opening night", "Studio tour"].map {
        WatchDeck(id: UUID(), title: $0, cards: cards)
    }
    DeckStore.shared.replace(with: try! JSONEncoder().encode(decks))
    DeckStore.shared.setPosition(1, of: decks[0].id)
    let timer = TeleprompterTimerState(phase: .paused, stage: .normal, zeroDate: Date(),
                                      pausedSeconds: 102, isOvertime: false)
    WatchConnector.shared.phone = WatchPhoneState(teleprompter: timer, settings: .default,
                                                 cardsTimerDuration: 120, sentAt: Date())
}
