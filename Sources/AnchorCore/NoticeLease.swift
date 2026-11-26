import Foundation
import Darwin

// Only a live notice process holds this exclusive lock. A leftover file is not a ready UI.
public struct NoticeLease {
    private let url: URL
    public init(_ session: Session, folder: URL = Files.folder) {
        url = folder.appendingPathComponent("notice-" + session.id.uuidString)
    }
    public func prepare(owner: uid_t) throws {
        let fd = open(url.path, O_CREAT | O_EXCL | O_RDWR | O_CLOEXEC | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { throw AnchorError("Couldn’t prepare app pause notices.") }
        defer { close(fd) }
        if owner != geteuid(), fchown(fd, owner, gid_t.max) != 0 {
            unlink(url.path); throw AnchorError("Couldn’t connect pause notices to this account.")
        }
    }
    public func claim() -> FileHandle? {
        let fd = open(url.path, O_RDWR | O_CLOEXEC | O_NOFOLLOW)
        guard fd >= 0 else { return nil }
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else { close(fd); return nil }
        return FileHandle(fileDescriptor: fd, closeOnDealloc: true)
    }
    public var ready: Bool {
        let fd = open(url.path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW)
        guard fd >= 0 else { return false }; defer { close(fd) }
        return flock(fd, LOCK_SH | LOCK_NB) == -1 && errno == EWOULDBLOCK
    }
    public func remove() { unlink(url.path) }
}
