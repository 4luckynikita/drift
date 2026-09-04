import Foundation
import XCTest

@testable import MotionpaperCore

final class CompatibilityFileTransactionTests: XCTestCase {
    func testHardLinkReplacementDoesNotMutateSourceMetadata() throws {
        let fileManager = FileManager.default
        let directory = fileManager.temporaryDirectory
            .appendingPathComponent("Motionpaper-Compatibility-\(UUID().uuidString)", isDirectory: true)
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: directory) }

        let source = directory.appendingPathComponent("source.mov")
        let staged = directory.appendingPathComponent("staged.mov")
        let destination = directory.appendingPathComponent("current.mov")
        try Data("source-video".utf8).write(to: source)
        try Data("old-video".utf8).write(to: destination)
        try fileManager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: source.path)
        try fileManager.setAttributes([.posixPermissions: 0o644], ofItemAtPath: destination.path)
        try runXattr(["-w", "io.github.motionpaper.transaction-test", "source-value", source.path])
        try runXattr(["-w", "io.github.motionpaper.transaction-test", "old-value", destination.path])
        try fileManager.linkItem(at: source, to: staged)

        try CompatibilityFileTransaction.install(stagedFile: staged, at: destination)

        let sourceAttributes = try fileManager.attributesOfItem(atPath: source.path)
        let destinationAttributes = try fileManager.attributesOfItem(atPath: destination.path)
        XCTAssertEqual(sourceAttributes[.posixPermissions] as? NSNumber, NSNumber(value: 0o600))
        XCTAssertEqual(destinationAttributes[.posixPermissions] as? NSNumber, NSNumber(value: 0o600))
        XCTAssertEqual(
            sourceAttributes[.systemFileNumber] as? NSNumber, destinationAttributes[.systemFileNumber] as? NSNumber)
        XCTAssertEqual(try readXattr(at: source), "source-value")
        XCTAssertEqual(try readXattr(at: destination), "source-value")
    }

    func testUnexpectedDestinationDirectoryIsPreserved() throws {
        let fileManager = FileManager.default
        let directory = fileManager.temporaryDirectory
            .appendingPathComponent("Motionpaper-Compatibility-\(UUID().uuidString)", isDirectory: true)
        let staged = directory.appendingPathComponent("staged.mov")
        let destination = directory.appendingPathComponent("current.mov", isDirectory: true)
        try fileManager.createDirectory(at: destination, withIntermediateDirectories: true)
        try Data("source-video".utf8).write(to: staged)
        defer { try? fileManager.removeItem(at: directory) }

        XCTAssertThrowsError(
            try CompatibilityFileTransaction.install(stagedFile: staged, at: destination))
        XCTAssertTrue(fileManager.fileExists(atPath: destination.path))
        XCTAssertTrue(fileManager.fileExists(atPath: staged.path))
    }

    func testSameInodeInstallConsumesCandidateWithoutReplacingDestination() throws {
        let fileManager = FileManager.default
        let directory = fileManager.temporaryDirectory
            .appendingPathComponent("Motionpaper-Compatibility-\(UUID().uuidString)", isDirectory: true)
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: directory) }

        let source = directory.appendingPathComponent("source.mov")
        let destination = directory.appendingPathComponent("current.mov")
        let staged = directory.appendingPathComponent("staged.mov")
        try Data("updated-video".utf8).write(to: source)
        try fileManager.linkItem(at: source, to: destination)
        try fileManager.linkItem(at: source, to: staged)

        try CompatibilityFileTransaction.install(stagedFile: staged, at: destination)

        XCTAssertFalse(fileManager.fileExists(atPath: staged.path))
        XCTAssertEqual(try Data(contentsOf: destination), Data("updated-video".utf8))
        let sourceAttributes = try fileManager.attributesOfItem(atPath: source.path)
        let destinationAttributes = try fileManager.attributesOfItem(atPath: destination.path)
        XCTAssertEqual(
            sourceAttributes[.systemFileNumber] as? NSNumber,
            destinationAttributes[.systemFileNumber] as? NSNumber)
    }

    private func readXattr(at url: URL) throws -> String {
        try runXattr(["-p", "io.github.motionpaper.transaction-test", url.path])
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    @discardableResult
    private func runXattr(_ arguments: [String]) throws -> String {
        let process = Process()
        let output = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/xattr")
        process.arguments = arguments
        process.standardOutput = output
        process.standardError = output
        try process.run()
        process.waitUntilExit()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        let text = String(decoding: data, as: UTF8.self)
        guard process.terminationStatus == 0 else {
            throw NSError(
                domain: "CompatibilityFileTransactionTests",
                code: Int(process.terminationStatus),
                userInfo: [NSLocalizedDescriptionKey: text])
        }
        return text
    }
}
