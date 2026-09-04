import Foundation

public enum CompatibilityFileTransactionError: LocalizedError {
    case unsafePath(URL)

    public var errorDescription: String? {
        switch self {
        case .unsafePath:
            "An unexpected item occupies Motionpaper's compatibility-media path; it was left untouched."
        }
    }
}

/// Installs a prepared regular file without inheriting metadata from the file it
/// replaces. The metadata option is essential when `stagedFile` is a hard link:
/// default replacement semantics can otherwise mutate the user's source inode.
public enum CompatibilityFileTransaction {
    public static func install(stagedFile: URL, at destination: URL) throws {
        let fileManager = FileManager.default
        guard fileType(at: stagedFile) == .typeRegular else {
            throw CompatibilityFileTransactionError.unsafePath(stagedFile)
        }

        if let destinationType = fileType(at: destination) {
            guard destinationType == .typeRegular || destinationType == .typeSymbolicLink else {
                throw CompatibilityFileTransactionError.unsafePath(destination)
            }
            if stagedFile.standardizedFileURL == destination.standardizedFileURL { return }
            if filesShareStorage(stagedFile, destination) {
                try fileManager.removeItem(at: stagedFile)
                return
            }
            _ = try fileManager.replaceItemAt(
                destination,
                withItemAt: stagedFile,
                backupItemName: nil,
                options: [.usingNewMetadataOnly]
            )
        } else {
            try fileManager.moveItem(at: stagedFile, to: destination)
        }
    }

    private static func fileType(at url: URL) -> FileAttributeType? {
        let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
        return attributes?[.type] as? FileAttributeType
    }

    private static func filesShareStorage(_ lhs: URL, _ rhs: URL) -> Bool {
        guard let left = try? FileManager.default.attributesOfItem(atPath: lhs.path),
            let right = try? FileManager.default.attributesOfItem(atPath: rhs.path),
            let leftDevice = left[.systemNumber] as? NSNumber,
            let rightDevice = right[.systemNumber] as? NSNumber,
            let leftNode = left[.systemFileNumber] as? NSNumber,
            let rightNode = right[.systemFileNumber] as? NSNumber
        else { return false }
        return leftDevice == rightDevice && leftNode == rightNode
    }
}
