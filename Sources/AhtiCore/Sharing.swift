import Foundation

/// Space that several files hold together: clones (copy on write) and hard links. It is free only
/// when all of them are gone.
public struct Ties: Sendable, Equatable {
    /// The numbers of files and clones mean something only on their own volume.
    struct Key: Hashable { var id: UInt64; var link: Bool; var dev: Int32 = 0 }
    struct Tie: Equatable { var seen: UInt32; var need: UInt32; var bytes: UInt64; var clone: Clone? }
    /// What a file with several names shares with its clones, once all its names are here.
    struct Clone: Equatable { var id: UInt64; var dev: Int32 = 0; var need: UInt32; var bytes: UInt64 }

    var open: [Key: Tie] = [:]
    /// Bytes that nothing outside holds.
    public private(set) var free: UInt64 = 0
    public init() {}
    /// Bytes of files that have another name elsewhere: a walk counts them at the name it meets first.
    var elsewhere: UInt64 { open.reduce(0) { $0 + ($1.key.link ? $1.value.bytes : 0) } }

    /// A file of `disk` bytes, `own` of them in no other file; `clones` files share the rest.
    mutating func add(disk: UInt64, own: UInt64, cloneID: UInt64, clones: UInt32, ino: UInt64, links: UInt32, dev: Int32 = 0) {
        let clone = own < disk && clones > 1 ? Clone(id: cloneID, dev: dev, need: clones, bytes: disk - own) : nil
        if links > 1 { put(Key(id: ino, link: true, dev: dev), Tie(seen: 1, need: links, bytes: own, clone: clone)) }
        else { free += own; if let clone { put(clone) } }
    }

    /// Bytes that `users` things need, this being one of them: a layer of several models.
    mutating func add(shared bytes: UInt64, id: UInt64, by users: UInt32) { put(Key(id: id, link: true), Tie(seen: 1, need: users, bytes: bytes)) }

    private mutating func put(_ c: Clone) { put(Key(id: c.id, link: false, dev: c.dev), Tie(seen: 1, need: c.need, bytes: c.bytes)) }

    private mutating func put(_ key: Key, _ tie: Tie) {
        var tie = tie
        tie.seen += open[key]?.seen ?? 0
        if tie.seen < tie.need { open[key] = tie; return }
        open[key] = nil
        free += tie.bytes
        if let c = tie.clone { put(c) }
    }

    public mutating func merge(_ other: Ties) {
        var small = other
        if small.open.count > open.count { swap(&small, &self) }
        free += small.free
        for (key, tie) in small.open { put(key, tie) }
    }
}
