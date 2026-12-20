internal static class ControlState
{
    public static string? Check(bool password, bool sameTarget, bool enabled, bool wait, long elapsed)
    {
        if (password) return "secure";
        if (!sameTarget) return "stale";
        if (enabled || !wait) return null;
        return elapsed >= 800 ? "stale" : "wait";
    }
}
