import Foundation

/// The session timer as the watch shows it, sent over from the iPhone.
struct TeleprompterTimerState: Codable, Hashable {
    enum Phase: String, Codable {
        case countingDown, playing, paused
    }

    /// How far along the timer is, which sets its color in the theme.
    ///
    /// Sent as the color it had before there were themes, which is what a
    /// watch app from then draws it in.
    enum Stage: String, Codable {
        /// The start delay, before the script scrolls.
        case countdown = "pink"
        case normal = "green"
        case warning = "yellow"
        case overtime = "red"

        init(from decoder: Decoder) throws {
            // An iPhone app from before themes may send any color.
            self = Stage(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .normal
        }
    }

    var phase: Phase
    var stage: Stage
    /// Running, the moment the display reads zero: the end of the start
    /// delay, the end of the timer, or when an untimed session began. The
    /// system ticks the time from it, counting up again once it has passed.
    var zeroDate: Date
    /// Paused, the time to show instead.
    var pausedSeconds: Int
    /// Past the end of a set timer, shown with a minus like the app.
    var isOvertime: Bool

    private enum CodingKeys: String, CodingKey {
        case phase, zeroDate, pausedSeconds, isOvertime
        case stage = "tint"
    }

    /// Close enough to skip an update. A running zero date is recomputed
    /// from the clock each tick and drifts by fractions of a millisecond.
    func matches(_ other: TeleprompterTimerState) -> Bool {
        phase == other.phase && stage == other.stage
            && pausedSeconds == other.pausedSeconds && isOvertime == other.isOvertime
            && abs(zeroDate.timeIntervalSince(other.zeroDate)) < 0.5
    }
}

extension TeleprompterTimerState {
    /// A timer that has been running since `start` without a pause, as a deck
    /// of cards has: counting down from `duration`, or up when it is zero.
    /// `style` says when it warns, like the teleprompter's.
    static func running(since start: Date, duration: Int, style: TimerStyle,
                        at now: Date = Date()) -> TeleprompterTimerState {
        let remaining = duration - Int(now.timeIntervalSince(start))
        return TeleprompterTimerState(phase: .playing, stage: style.stage(remaining: remaining, duration: duration),
                                      zeroDate: start.addingTimeInterval(Double(duration)),
                                      pausedSeconds: 0, isOvertime: duration > 0 && remaining < 0)
    }

    /// Paused time in the same m:ss form the system's running timer uses.
    var pausedDisplay: String {
        let seconds = abs(pausedSeconds)
        let formatted = seconds >= 3600
            ? String(format: "%d:%02d:%02d", seconds / 3600, seconds / 60 % 60, seconds % 60)
            : String(format: "%d:%02d", seconds / 60, seconds % 60)
        return isOvertime ? "-\(formatted)" : formatted
    }
}

/// When a set timer changes color: one while there's time, another from
/// `warningSeconds` left, and a third from zero on into overtime. The colors
/// are the theme's. With no timer set it counts up in the normal one.
struct TimerStyle: Codable, Hashable {
    /// Time left when the warning color starts. Zero skips the warning.
    var warningSeconds: Int

    static let `default` = TimerStyle(warningSeconds: 10)

    /// The stage with `remaining` seconds left of `duration`.
    func stage(remaining: Int, duration: Int) -> TeleprompterTimerState.Stage {
        guard duration > 0 else { return .normal }
        if remaining <= 0 { return .overtime }
        if remaining <= warningSeconds { return .warning }
        return .normal
    }

    /// Seconds into a `duration` timer at which its color changes.
    func colorChanges(duration: Int) -> [Int] {
        guard duration > 0 else { return [] }
        let warning = duration - warningSeconds
        return (warningSeconds > 0 && warning > 0 ? [warning] : []) + [duration]
    }

    // MARK: Coding

    private enum CodingKeys: String, CodingKey {
        case warningSeconds
    }

    private enum ColorKeys: String, CodingKey {
        case normalColor, warningColor, overtimeColor, countdownColor
    }

    // The colors used to be part of it, and a watch app from then can't read
    // one without them.
    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(warningSeconds, forKey: .warningSeconds)
        var colors = encoder.container(keyedBy: ColorKeys.self)
        try colors.encode(TeleprompterTimerState.Stage.normal, forKey: .normalColor)
        try colors.encode(TeleprompterTimerState.Stage.warning, forKey: .warningColor)
        try colors.encode(TeleprompterTimerState.Stage.overtime, forKey: .overtimeColor)
        try colors.encode(TeleprompterTimerState.Stage.countdown, forKey: .countdownColor)
    }
}
