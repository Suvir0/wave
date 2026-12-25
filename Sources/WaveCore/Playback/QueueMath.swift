/// Index bookkeeping shared by every engine.
public enum QueueMath {
    /// Where the current song ends up after moving one item. `destination` is the item's final index.
    public static func currentIndex(_ current: Int, movingFrom source: Int, to destination: Int) -> Int {
        if source == current { return destination }
        if source < current && destination >= current { return current - 1 }
        if source > current && destination <= current { return current + 1 }
        return current
    }
    public static func currentIndex(_ current: Int, removing index: Int) -> Int {
        index < current ? current - 1 : current
    }
}
