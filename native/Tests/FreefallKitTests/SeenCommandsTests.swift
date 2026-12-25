import FreefallKit

struct SeenCommandsTests {
    func aCommandDeliveredAgainIsNotTakenTwice() {
        var seen = SeenCommands()
        let taken = ["c_000000000001", "c_000000000002", "c_000000000001", "c_000000000002"].map { seen.take($0) }
        precondition(taken == [true, true, false, false])  // the last two: a resent envelope
        precondition(seen.repeats == 2)
    }

    func aNewSessionNumbersFromOneAgain() {
        var seen = SeenCommands()
        let first = seen.take("c_000000000001")
        seen.reset()
        let again = seen.take("c_000000000001")
        precondition(first && again)
    }

    func memoryIsBoundedOldestFirst() {
        var seen = SeenCommands(capacity: 2)
        let taken = ["a", "b", "c", "c", "b", "a"].map { seen.take($0) }
        // "a" was forgotten when "c" came in: the oldest id left the window.
        precondition(taken == [true, true, true, false, false, true])
    }
}
