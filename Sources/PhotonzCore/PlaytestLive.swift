import Foundation

/// A live playtest: after a walk's own steps, the probe stays up and takes
/// more steps as somebody writes them, a batch at a time, so whoever drives it
/// can act, look at the picture, and decide what to do next. A walk file is
/// written blind from start to end; this is for a tester trying a feature by
/// hand (`queue/bin/second-look.mjs`).
///
/// Batch N is `N.json` in the walk's `live` folder, a script like any other
/// (`{"steps": [...]}`), and its answer lands beside it as `N.done.json`. A
/// step that fails ends its batch and not the session. A file called `end`
/// ends the session, and so does hearing nothing for `idleLimit`.
public enum PlaytestLive {
    /// How long the probe waits for the next batch before it gives up and
    /// quits, so a driver that died never leaves an app running.
    public static let idleLimit: TimeInterval = 240
    public static let endName = "end"

    public static func askName(_ batch: Int) -> String { "\(batch).json" }
    public static func answerName(_ batch: Int) -> String { "\(batch).done.json" }

    /// What a batch may not say: it runs inside a walk already set up, so a
    /// `setup`, an `out` or another `live` in it would be ignored in silence.
    public static func trouble(with batch: PlaytestScript) -> String? {
        if batch.live != nil { return "a live batch cannot start another live session" }
        if batch.out != nil { return "a live batch writes where its walk writes; take \"out\" out" }
        if batch.setup != PlaytestSetup() { return "a live batch runs in a walk already set up; take \"setup\" out" }
        if batch.steps.isEmpty { return "a live batch needs at least one step" }
        return nil
    }
}
