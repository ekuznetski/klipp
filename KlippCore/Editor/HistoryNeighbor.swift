/// Which screenshot the editor shows after the open one is deleted from the history list.
public enum HistoryNeighbor {
    /// The nearest row that stays: the one below `current` (older; the list is newest first), else the
    /// one above. `names` is the visible list (a search narrows it), `removed` what is being deleted.
    public static func replacement(for current: String, in names: [String], removing removed: Set<String>) -> String? {
        guard let i = names.firstIndex(of: current) else { return nil }
        if let below = names[(i + 1)...].first(where: { !removed.contains($0) }) { return below }
        return names[..<i].last { !removed.contains($0) }
    }
}
