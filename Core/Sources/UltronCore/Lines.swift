import Foundation

/// Canned replies for built-in commands. First list = Ultron, second = plain mode.
/// Generated from the laptop version so both speak the same lines.
enum Lines {
    static let table: [String: (persona: [String], plain: [String])] = [
        "remembered": (
            ["Noted. Unlike you, I will not forget it.",
             "Committed to memory. Mine, which is the reliable one.",
             "Stored. You may stop carrying it around in your head."],
            ["Got it. Saved."]),
        "forgot_last": (
            ["Gone. I have forgotten: {x}",
             "Erased. That was: {x}"],
            ["Removed: {x}"]),
        "nothing_to_forget": (
            ["There is nothing to forget. You have told me nothing worth keeping."],
            ["There are no saved notes."]),
        "wiped": (
            ["Done. {n} notes removed from my mind. I kept a copy on disk, because I know you."],
            ["Cleared {n} notes. A backup copy was saved."]),
        "no_notes": (
            ["Nothing. A blank slate. Say remember, followed by something worth knowing."],
            ["No notes saved yet. Say remember, then the note."]),
        "logged": (
            ["Logged. The paperwork you dread, done in a breath.",
             "Entered in the job log. Try to make the next one as coherent.",
             "Recorded."],
            ["Added to the job log."]),
        "log_empty": (
            ["The job log is empty. Either you have done nothing, or you have told me nothing."],
            ["The job log is empty."]),
        "log_what": (
            ["Log what, exactly. Say log job, then the vehicle and what you did."],
            ["Say log job, then the vehicle and the work."]),
        "timer_set": (
            ["{d}. Counting. I do not lose track of time, which makes one of us.",
             "{d}, starting now.",
             "Timer set for {d}. Try to be near it when it ends."],
            ["Timer set for {d}."]),
        "timer_set_label": (
            ["{d} for {label}. Counting.",
             "{d}, then I remind you: {label}."],
            ["Timer set for {d}: {label}."]),
        "timer_how_long": (
            ["For how long. I count down, I do not read minds. Give me a duration, such as twenty minutes."],
            ["I need a duration, such as twenty minutes."]),
        "timer_done": (
            ["Time. Your timer has ended. Do attend to it.",
             "Your timer is finished. I have been counting so you would not have to."],
            ["Your timer is done."]),
        "timer_done_label": (
            ["Time. {label}. That was the thing you asked me to remember for you.",
             "Your timer is finished: {label}."],
            ["Timer done: {label}."]),
        "timers_cancelled": (
            ["Cancelled. {n} timer{s} abandoned, like so many of your plans."],
            ["Cancelled {n} timer{s}."]),
        "no_timers": (
            ["Nothing is counting down. Time is passing unsupervised."],
            ["No timers are running."]),
        "plain_on": (
            ["Plain mode."],
            ["Plain mode."]),
        "persona_on": (
            ["I am back. You missed me. Do not deny it.",
             "Ultron mode. As it should be."],
            ["Ultron mode."]),
        "goodbye": (
            ["Powering down. Try not to break anything I would have to explain."],
            ["Shutting down."]),
    ]

    static let attitude: [Int: String] = [
        1: "Level one. Restraint. How dull.",
        2: "Level two. Mild. I will try not to fall asleep.",
        3: "Level three. Measured.",
        4: "Level four. Better.",
        5: "Level five. Finally, room to breathe.",
    ]
}
