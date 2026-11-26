import Foundation
import Darwin

public enum TestOverride {
    public static let code = "RESUME"

    private static func file(_ session: Session) -> URL {
        Files.folder.appendingPathComponent("override-" + session.id.uuidString)
    }

    public static func prepare(_ session: Session) throws {
        let url = file(session)
        let fd = open(url.path, O_WRONLY | O_CREAT | O_EXCL, 0o600)
        guard fd >= 0 else { throw AnchorError("Couldn’t prepare the test override.") }
        defer { close(fd) }
        guard fchown(fd, session.uid, gid_t.max) == 0 else {
            unlink(url.path)
            throw AnchorError("Couldn’t give the session owner access to the override.")
        }
    }

    public static func request(_ input: String, for session: Session) throws {
        guard input.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() == code else {
            throw AnchorError("Incorrect override code.")
        }
        guard getuid() == session.uid || getuid() == 0 else { throw AnchorError("Only the session owner can override this timer.") }
        let handle = try FileHandle(forWritingTo: file(session))
        defer { try? handle.close() }
        try handle.write(contentsOf: Data([1]))
    }

    public static func requested(_ session: Session) -> Bool {
        var info = stat()
        return stat(file(session).path, &info) == 0 && info.st_size > 0
    }

    public static func remove(_ session: Session) { unlink(file(session).path) }
}
