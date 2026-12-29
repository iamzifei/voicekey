import Darwin
import Foundation

/// Homebrew sanitizes its subprocess environment. Bind a GUI update to the
/// actual running app's PID instead. The kernel clears this lease on exit.
/// No messages or paths are passed between processes via the file.
nonisolated enum UpdateLease {
    static var file: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Caches/local.dji-vibe-mic/upgrade")
    }

    private static func record() -> flock {
        var value = flock()
        value.l_type = Int16(F_WRLCK)
        value.l_whence = Int16(SEEK_SET)
        return value
    }

    static func held<T>(at file: URL = file, _ operation: () throws -> T) throws -> T {
        let fd = Darwin.open(file.path, O_RDWR | O_CREAT | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK, 0o600)
        guard fd >= 0 else { throw CocoaError(.fileWriteNoPermission) }
        defer { Darwin.close(fd) }
        var item = stat()
        var lock = record()
        guard fstat(fd, &item) == 0, item.st_uid == getuid(), item.st_nlink == 1,
            (item.st_mode & S_IFMT) == S_IFREG, fcntl(fd, F_SETLK, &lock) == 0
        else { throw CocoaError(.fileWriteNoPermission) }
        return try operation()
    }

    static func owner(at file: URL = file) -> pid_t? {
        let fd = Darwin.open(file.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
        guard fd >= 0 else { return nil }
        defer { Darwin.close(fd) }
        var lock = record()
        guard fcntl(fd, F_GETLK, &lock) == 0, lock.l_type == Int16(F_WRLCK) else { return nil }
        return lock.l_pid
    }
}
