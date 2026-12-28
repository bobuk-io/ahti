import BobukCore

/// The words of Ahti: English in the code, ru and uk in `Resources`. BobukKit chooses the language and
/// does the rest; `Scripts/release/localize.py` finds every `L("…")` in the code.
public enum L10n {
    static let bundle = "Ahti_AhtiCore.bundle"
    public static let speech = Speech(bundle: bundle)
}

public func L(_ p: Phrase) -> String { L10n.speech.say(p) }
/// The same with a number: `L(3, "%@ file|%@ files")`.
public func L(_ n: Int, _ p: Phrase) -> String { L10n.speech.say(n, p) }
