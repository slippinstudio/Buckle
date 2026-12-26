import Darwin
import Foundation

enum NewTextFileError: LocalizedError {
    case directoryChanged, alreadyConsumed, journalDamaged
    case createdButUnavailable(URL, Error)

    var errorDescription: String? {
        switch self {
        case .directoryChanged: localized("finder.newTextFile.directory.changed")
        case .alreadyConsumed: localized("finder.newTextFile.already.consumed")
        case .journalDamaged: localized("finder.newTextFile.journal.damaged")
        case .createdButUnavailable: localized("finder.newTextFile.created.unavailable")
        }
    }

    var recoverySuggestion: String? {
        switch self {
        case .createdButUnavailable(let url, let error): url.path + "\n" + error.localizedDescription
        case .directoryChanged, .alreadyConsumed: localized("finder.newTextFile.retry.help")
        case .journalDamaged: localized("finder.newTextFile.journal.help")
        }
    }
}

actor NewTextFileService {
    static let shared = NewTextFileService()

    func create(
        _ request: FinderNewTextFileRequest, baseName: String,
        store: FinderConfigurationStore, now: Date = Date()
    ) throws -> URL {
        try request.validate(key: store.loadNewTextFileKey(), now: now)
        guard try store.load().newTextFileEnabled else {
            throw CocoaError(
                .featureUnsupported, userInfo: [NSLocalizedDescriptionKey: localized("finder.action.disabled")])
        }
        guard !baseName.isEmpty, !baseName.contains("/"), !baseName.contains("\0") else {
            throw FinderActionRequest.RequestError.invalidFiles
        }
        let target = request.target
        let directoryFD = open(target.directory.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard directoryFD >= 0 else { throw finderFileError() }
        defer { close(directoryFD) }
        var info = stat()
        guard fstat(directoryFD, &info) == 0 else { throw finderFileError() }
        guard FinderDirectoryIdentity(info) == target.identity,
            try FinderMenuContext.container(target.directory).directory() != nil
        else { throw NewTextFileError.directoryChanged }

        // Persist consumption before the side effect. A crash may lose this click, never repeat it.
        try consume(target.requestID, in: store.directory, now: now)
        var number = 1
        while true {
            let name = number == 1 ? baseName + ".txt" : "\(baseName) \(number).txt"
            let fd = openat(directoryFD, name, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o644)
            if fd < 0 {
                if errno == EEXIST {
                    number += 1
                    continue
                }
                throw finderFileError()
            }
            let url = target.directory.appendingPathComponent(name)
            do {
                var created = stat()
                let status = fstat(fd, &created)
                let errorCode = errno
                let closeStatus = close(fd)
                guard status == 0 else { throw finderFileError(errorCode) }
                guard closeStatus == 0 else { throw finderFileError() }
                var liveDirectory = stat()
                var liveFile = stat()
                guard stat(target.directory.path, &liveDirectory) == 0, lstat(url.path, &liveFile) == 0,
                    FinderDirectoryIdentity(liveDirectory) == target.identity,
                    FinderDirectoryIdentity(liveFile) == FinderDirectoryIdentity(created)
                else { throw NewTextFileError.directoryChanged }
            } catch {
                // Never retry creation or delete a file after a successful O_EXCL create.
                throw NewTextFileError.createdButUnavailable(url, error)
            }
            return url
        }
    }

    private func consume(_ id: UUID, in directory: URL, now: Date) throws {
        // Coordinate concurrent callers on a stable lock file so atomic journal replacement never splits locks.
        let lockFile = directory.appendingPathComponent("new-text-file-consumed.lock")
        let lockFD = open(lockFile.path, O_RDWR | O_CREAT | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard lockFD >= 0 else { throw finderFileError() }
        defer { close(lockFD) }
        guard flock(lockFD, LOCK_EX) == 0 else { throw finderFileError() }
        defer { flock(lockFD, LOCK_UN) }

        let file = directory.appendingPathComponent("new-text-file-consumed.log")
        let nowSeconds = Int64(now.timeIntervalSince1970)
        let expiresAt = nowSeconds + Int64(FinderNewTextFileRequest.lifetime) + 60
        let fileExists: Bool
        let data: Data
        let readFD = open(file.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
        if readFD >= 0 {
            defer { close(readFD) }
            fileExists = true
            let handle = FileHandle(fileDescriptor: readFD, closeOnDealloc: false)
            data = try handle.readToEnd() ?? Data()
        } else if errno == ENOENT {
            fileExists = false
            data = Data()
        } else {
            throw finderFileError()
        }

        guard let text = String(data: data, encoding: .utf8), text.isEmpty || text.hasSuffix("\n") else {
            throw NewTextFileError.journalDamaged
        }
        var retained: [(id: UUID, expiresAt: Int64?)] = []
        var droppedExpired = false
        for line in text.split(separator: "\n", omittingEmptySubsequences: false).dropLast() {
            let parts = line.split(separator: " ", omittingEmptySubsequences: true)
            if parts.count == 1, let previous = UUID(uuidString: String(parts[0])) {
                retained.append((previous, nil))
            } else if parts.count == 2, let previous = UUID(uuidString: String(parts[0])),
                let entryExpiry = Int64(parts[1])
            {
                if entryExpiry < nowSeconds {
                    droppedExpired = true
                } else {
                    retained.append((previous, entryExpiry))
                }
            } else {
                throw NewTextFileError.journalDamaged
            }
        }
        if retained.contains(where: { $0.id == id }) {
            throw NewTextFileError.alreadyConsumed
        }

        if droppedExpired || !fileExists {
            retained.append((id, expiresAt))
            let encoded = retained.map { entry in
                if let expiry = entry.expiresAt {
                    return "\(entry.id.uuidString) \(expiry)\n"
                }
                return "\(entry.id.uuidString)\n"
            }.joined()
            try replaceJournalAtomically(file: file, in: directory, data: Data(encoded.utf8))
        } else {
            let fd = open(file.path, O_WRONLY | O_APPEND | O_NOFOLLOW | O_CLOEXEC)
            guard fd >= 0 else { throw finderFileError() }
            defer { close(fd) }
            try finderWriteAll(fd, data: Data("\(id.uuidString) \(expiresAt)\n".utf8))
            guard fsync(fd) == 0 else { throw finderFileError() }
        }
    }

    private func replaceJournalAtomically(file: URL, in directory: URL, data: Data) throws {
        let temp = directory.appendingPathComponent("new-text-file-consumed.\(UUID().uuidString).tmp")
        let fd = open(temp.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw finderFileError() }
        var fdOpen = true
        var shouldUnlink = true
        defer {
            if fdOpen { _ = close(fd) }
            if shouldUnlink { _ = unlink(temp.path) }
        }
        try finderWriteAll(fd, data: data)
        guard fsync(fd) == 0 else { throw finderFileError() }
        // Release ownership before closing so a failed close is never retried on a potentially reused fd.
        fdOpen = false
        guard close(fd) == 0 else { throw finderFileError() }
        guard rename(temp.path, file.path) == 0 else { throw finderFileError() }
        shouldUnlink = false
        let dirFD = open(directory.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard dirFD >= 0 else { throw finderFileError() }
        defer { close(dirFD) }
        guard fsync(dirFD) == 0 else { throw finderFileError() }
    }
}
