//
//  NativeApplyPatchTool.swift
//  Ollama UI
//
//  Native tool that applies patches using the *** Begin Patch format
//

import Foundation

/// Native apply_patch tool compatible with Claude-style edit payloads
struct NativeApplyPatchTool: AgentTool {
    static var name: String { "apply_patch" }

    static var description: String {
        "Apply code modifications using the *** Begin Patch format. Supports adding, updating, deleting, and moving files."
    }

    static var parameters: [ToolParameter] {
        [
            ToolParameter(
                name: "patch",
                type: .string,
                description: "Patch instructions exactly as provided in apply_patch responses (including *** Begin Patch ... *** End Patch markers)."
            )
        ]
    }

    static var examples: [ToolExample] {
        [
            ToolExample(
                description: "Update a file",
                arguments: [
                    "patch": AnyCodableValue(
                        """
                        *** Begin Patch
                        *** Update File: README.md
                        @@
                        -Old line
                        +New line
                        @@
                        *** End Patch
                        """
                    )
                ],
                expectedOutput: "Patched 1 file(s): updated README.md"
            )
        ]
    }

    func execute(arguments: [String: Any], dockerManager: DockerManager) async throws -> ToolResult {
        let start = Date()

        guard let patch = arguments["patch"] as? String else {
            throw ToolError.missingRequiredArgumentWithHint(
                argument: "patch",
                tool: Self.name,
                receivedKeys: Array(arguments.keys)
            )
        }

        let workspacePath = await MainActor.run {
            dockerManager.activeWorkspaceHostPath ?? dockerManager.workspaceHostPath
        }

        guard let workspace = workspacePath else {
            return ToolResult.failure(error: "Workspace not configured. Enable Agent Mode first.")
        }

        let normalizedPatch = patch.replacingOccurrences(of: "\r\n", with: "\n")

        do {
            var parser = ApplyPatchParser(text: normalizedPatch)
            let operations = try parser.parse()
            guard !operations.isEmpty else {
                throw ApplyPatchToolError.invalidFormat("No patch operations were found in the payload.")
            }

            let workspaceURL = URL(fileURLWithPath: workspace)
            var updated: [String] = []
            var created: [String] = []
            var deleted: [String] = []
            var moved: [(String, String)] = []

            for op in operations {
                switch op {
                case .update(let path, let hunks, let newlinePreference):
                    try ApplyPatchExecutor.applyUpdate(
                        hunks: hunks,
                        relativePath: path,
                        workspaceURL: workspaceURL,
                        newlinePreference: newlinePreference
                    )
                    updated.append(path)
                case .add(let path, let lines, let newlinePreference):
                    try ApplyPatchExecutor.addFile(
                        lines: lines,
                        relativePath: path,
                        workspaceURL: workspaceURL,
                        newlinePreference: newlinePreference
                    )
                    created.append(path)
                case .delete(let path):
                    try ApplyPatchExecutor.deleteFile(relativePath: path, workspaceURL: workspaceURL)
                    deleted.append(path)
                case .move(let from, let to):
                    try ApplyPatchExecutor.moveFile(from: from, to: to, workspaceURL: workspaceURL)
                    moved.append((from, to))
                }
            }

            let executionTime = Date().timeIntervalSince(start)
            let summary = ApplyPatchExecutor.summary(
                updated: updated,
                created: created,
                deleted: deleted,
                moved: moved
            )

            var metadata: [String: AnyCodableValue] = [
                "updated": AnyCodableValue(updated),
                "created": AnyCodableValue(created),
                "deleted": AnyCodableValue(deleted)
            ]
            if !moved.isEmpty {
                metadata["moved"] = AnyCodableValue(moved.map { ["from": $0.0, "to": $0.1] })
            }

            return ToolResult.success(
                output: summary,
                executionTime: executionTime,
                metadata: metadata
            )
        } catch {
            let executionTime = Date().timeIntervalSince(start)
            return ToolResult.failure(from: error, executionTime: executionTime)
        }
    }
}

// MARK: - Parser

private enum PatchOperation {
    case update(path: String, hunks: [PatchHunk], newlinePreference: Bool?)
    case add(path: String, lines: [String], newlinePreference: Bool?)
    case delete(path: String)
    case move(from: String, to: String)
}

private struct PatchHunk {
    struct Line {
        enum Kind {
            case context
            case addition
            case removal
        }

        let kind: Kind
        let content: String
    }

    let oldStart: Int
    let oldLength: Int
    let newStart: Int
    let newLength: Int
    let lines: [Line]
}

private struct ApplyPatchParser {
    private static let hunkRegex: NSRegularExpression = {
        // Safe to force-try since the pattern is constant
        return try! NSRegularExpression(pattern: #"@@\s+-(\d+)(?:,(\d+))?\s+\+(\d+)(?:,(\d+))?\s+@@"#, options: [])
    }()
    private let lines: [String]
    private var index: Int = 0

    init(text: String) {
        // Preserve empty trailing segments so newline intent is clearer downstream
        self.lines = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
    }

    mutating func parse() throws -> [PatchOperation] {
        var operations: [PatchOperation] = []

        while index < lines.count {
            let current = lines[index].trimmingCharacters(in: .whitespaces)

            if current.isEmpty {
                index += 1
                continue
            }

            guard current == "*** Begin Patch" else {
                throw ApplyPatchToolError.invalidFormat("Expected '*** Begin Patch' but found '\(lines[index])'.")
            }

            index += 1
            guard index < lines.count else {
                throw ApplyPatchToolError.invalidFormat("Patch ended unexpectedly after '*** Begin Patch'.")
            }

            let headerLine = lines[index]
            index += 1

            if headerLine.hasPrefix("*** Update File:") {
                let path = headerLine.replacingOccurrences(of: "*** Update File:", with: "").trimmingCharacters(in: .whitespaces)
                let body = try readBody()
                let (hunks, newlinePref) = try parseUpdateBody(body)
                operations.append(.update(path: path, hunks: hunks, newlinePreference: newlinePref))
            } else if headerLine.hasPrefix("*** Add File:") {
                let path = headerLine.replacingOccurrences(of: "*** Add File:", with: "").trimmingCharacters(in: .whitespaces)
                let body = try readBody()
                let (content, newlinePref) = parseAddBody(body)
                operations.append(.add(path: path, lines: content, newlinePreference: newlinePref))
            } else if headerLine.hasPrefix("*** Delete File:") {
                let path = headerLine.replacingOccurrences(of: "*** Delete File:", with: "").trimmingCharacters(in: .whitespaces)
                _ = try readBody() // consume block (usually empty)
                operations.append(.delete(path: path))
            } else if headerLine.hasPrefix("*** Move File:") {
                let payload = headerLine.replacingOccurrences(of: "*** Move File:", with: "").trimmingCharacters(in: .whitespaces)
                let components = payload.components(separatedBy: "->").map { $0.trimmingCharacters(in: .whitespaces) }
                guard components.count == 2 else {
                    throw ApplyPatchToolError.invalidFormat("Move file header must be in the form 'old -> new'.")
                }
                _ = try readBody()
                operations.append(.move(from: components[0], to: components[1]))
            } else {
                throw ApplyPatchToolError.invalidFormat("Unsupported patch header: \(headerLine)")
            }
        }

        return operations
    }

    private mutating func readBody() throws -> [String] {
        var body: [String] = []
        var foundEnd = false

        while index < lines.count {
            let line = lines[index]
            if line.trimmingCharacters(in: .whitespaces) == "*** End Patch" {
                foundEnd = true
                index += 1
                break
            }
            body.append(line)
            index += 1
        }

        guard foundEnd else {
            throw ApplyPatchToolError.invalidFormat("Missing '*** End Patch' marker.")
        }

        return body
    }

    private func parseUpdateBody(_ body: [String]) throws -> ([PatchHunk], Bool?) {
        var hunks: [PatchHunk] = []
        var idx = 0
        var newlinePreference: Bool?

        while idx < body.count {
            if body[idx].trimmingCharacters(in: .whitespaces).isEmpty {
                idx += 1
                continue
            }

            guard let hunk = try parseHunk(from: body, index: &idx, newlinePreference: &newlinePreference) else {
                break
            }
            hunks.append(hunk)
        }

        guard !hunks.isEmpty else {
            throw ApplyPatchToolError.invalidFormat("Update block did not contain any hunks.")
        }

        return (hunks, newlinePreference)
    }

    private func parseHunk(from body: [String], index idx: inout Int, newlinePreference: inout Bool?) throws -> PatchHunk? {
        guard idx < body.count else { return nil }
        let header = body[idx]
        guard let match = parseHunkHeader(header) else {
            throw ApplyPatchToolError.invalidFormat("Invalid hunk header: \(header)")
        }

        let oldStart = match.oldStart
        let oldLength = match.oldLength
        let newStart = match.newStart
        let newLength = match.newLength
        idx += 1

        var lines: [PatchHunk.Line] = []
        var lastLineKind: PatchHunk.Line.Kind?

        while idx < body.count {
            let line = body[idx]
            if line.hasPrefix("@@") {
                break
            }

            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed == "\\ No newline at end of file" {
                if lastLineKind == .addition {
                    newlinePreference = false
                }
                idx += 1
                continue
            }

            guard let firstChar = line.first else {
                throw ApplyPatchToolError.invalidFormat("Encountered empty diff line.")
            }

            let content = String(line.dropFirst())
            switch firstChar {
            case " ":
                lines.append(.init(kind: .context, content: content))
                lastLineKind = .context
            case "+":
                lines.append(.init(kind: .addition, content: content))
                lastLineKind = .addition
            case "-":
                lines.append(.init(kind: .removal, content: content))
                lastLineKind = .removal
            default:
                throw ApplyPatchToolError.invalidFormat("Unexpected diff line prefix '\(firstChar)'.")
            }

            idx += 1
        }

        return PatchHunk(
            oldStart: oldStart,
            oldLength: oldLength,
            newStart: newStart,
            newLength: newLength,
            lines: lines
        )
    }

    private func parseAddBody(_ body: [String]) -> ([String], Bool?) {
        var content: [String] = []
        var newlinePreference: Bool?
        var lastLineWasAddition = false

        for rawLine in body {
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            if trimmed == "\\ No newline at end of file" {
                if lastLineWasAddition {
                    newlinePreference = false
                }
                continue
            }

            guard rawLine.first == "+" else {
                continue
            }

            content.append(String(rawLine.dropFirst()))
            lastLineWasAddition = true
        }

        return (content, newlinePreference)
    }

    private func parseHunkHeader(_ header: String) -> (oldStart: Int, oldLength: Int, newStart: Int, newLength: Int)? {
        let range = NSRange(header.startIndex..<header.endIndex, in: header)
        guard let match = Self.hunkRegex.firstMatch(in: header, options: [], range: range) else {
            return nil
        }

        func intValue(at idx: Int) -> Int? {
            let nsRange = match.range(at: idx)
            guard let swiftRange = Range(nsRange, in: header) else {
                return nil
            }
            return Int(header[swiftRange])
        }

        guard let oldStart = intValue(at: 1), let newStart = intValue(at: 3) else {
            return nil
        }

        return (
            oldStart: oldStart,
            oldLength: intValue(at: 2) ?? 1,
            newStart: newStart,
            newLength: intValue(at: 4) ?? 1
        )
    }
}

// MARK: - Execution Helpers

private enum ApplyPatchToolError: LocalizedError {
    case invalidFormat(String)
    case fileNotFound(String)
    case fileAlreadyExists(String)
    case pathTraversal(String)
    case hunkMismatch(String)

    var errorDescription: String? {
        switch self {
        case .invalidFormat(let message):
            return "apply_patch: \(message)"
        case .fileNotFound(let path):
            return "apply_patch: File not found: \(path)"
        case .fileAlreadyExists(let path):
            return "apply_patch: File already exists: \(path)"
        case .pathTraversal(let path):
            return "apply_patch: Invalid path '\(path)' (path traversal not allowed)"
        case .hunkMismatch(let reason):
            return "apply_patch: Failed to apply hunk - \(reason)"
        }
    }
}

private enum ApplyPatchExecutor {
    static func summary(updated: [String], created: [String], deleted: [String], moved: [(String, String)]) -> String {
        var parts: [String] = []
        if !updated.isEmpty {
            parts.append("updated \(updated.joined(separator: ", "))")
        }
        if !created.isEmpty {
            parts.append("created \(created.joined(separator: ", "))")
        }
        if !deleted.isEmpty {
            parts.append("deleted \(deleted.joined(separator: ", "))")
        }
        if !moved.isEmpty {
            let moves = moved.map { "\($0.0) -> \($0.1)" }.joined(separator: ", ")
            parts.append("moved \(moves)")
        }
        let changedCount = updated.count + created.count + deleted.count + moved.count
        guard !parts.isEmpty else {
            return "Patched 0 file(s)"
        }
        return "Patched \(changedCount) file(s): \(parts.joined(separator: "; "))"
    }

    static func applyUpdate(
        hunks: [PatchHunk],
        relativePath: String,
        workspaceURL: URL,
        newlinePreference: Bool?
    ) throws {
        let fileURL = try resolve(relativePath: relativePath, workspaceURL: workspaceURL)
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            throw ApplyPatchToolError.fileNotFound(relativePath)
        }

        let original = try String(contentsOf: fileURL, encoding: .utf8).replacingOccurrences(of: "\r\n", with: "\n")
        let originalLines = splitLines(original)
        let originalHasNewline = original.hasSuffix("\n")

        var result: [String] = []
        var cursor = 0

        for hunk in hunks {
            let targetIndex = max(hunk.oldStart - 1, 0)
            guard targetIndex <= originalLines.count else {
                throw ApplyPatchToolError.hunkMismatch("Hunk start (\(targetIndex)) is beyond end of file.")
            }

            while cursor < targetIndex {
                guard cursor < originalLines.count else {
                    throw ApplyPatchToolError.hunkMismatch("Unexpected end of file while copying unchanged lines.")
                }
                result.append(originalLines[cursor])
                cursor += 1
            }

            var workingIndex = cursor
            for line in hunk.lines {
                switch line.kind {
                case .context:
                    guard workingIndex < originalLines.count else {
                        throw ApplyPatchToolError.hunkMismatch("Context line out of range.")
                    }
                    guard originalLines[workingIndex] == line.content else {
                        throw ApplyPatchToolError.hunkMismatch("Context mismatch. Expected '\(line.content)' but found '\(originalLines[workingIndex])'.")
                    }
                    result.append(originalLines[workingIndex])
                    workingIndex += 1
                case .removal:
                    guard workingIndex < originalLines.count else {
                        throw ApplyPatchToolError.hunkMismatch("Removal line beyond end of file.")
                    }
                    guard originalLines[workingIndex] == line.content else {
                        throw ApplyPatchToolError.hunkMismatch("Removal mismatch. Expected '\(line.content)'.")
                    }
                    workingIndex += 1
                case .addition:
                    result.append(line.content)
                }
            }

            cursor = workingIndex
        }

        while cursor < originalLines.count {
            result.append(originalLines[cursor])
            cursor += 1
        }

        let finalText = buildString(from: result, newlinePreference: newlinePreference, defaultEndsWithNewline: originalHasNewline)
        try finalText.write(to: fileURL, atomically: true, encoding: .utf8)
    }

    static func addFile(
        lines: [String],
        relativePath: String,
        workspaceURL: URL,
        newlinePreference: Bool?
    ) throws {
        let fileURL = try resolve(relativePath: relativePath, workspaceURL: workspaceURL)
        if FileManager.default.fileExists(atPath: fileURL.path) {
            throw ApplyPatchToolError.fileAlreadyExists(relativePath)
        }

        let parentURL = fileURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: parentURL, withIntermediateDirectories: true, attributes: nil)

        let defaultNewline = !lines.isEmpty
        let finalText = buildString(from: lines, newlinePreference: newlinePreference, defaultEndsWithNewline: defaultNewline)
        try finalText.write(to: fileURL, atomically: true, encoding: .utf8)
    }

    static func deleteFile(relativePath: String, workspaceURL: URL) throws {
        let fileURL = try resolve(relativePath: relativePath, workspaceURL: workspaceURL)
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            throw ApplyPatchToolError.fileNotFound(relativePath)
        }
        try FileManager.default.removeItem(at: fileURL)
    }

    static func moveFile(from: String, to: String, workspaceURL: URL) throws {
        let sourceURL = try resolve(relativePath: from, workspaceURL: workspaceURL)
        let destinationURL = try resolve(relativePath: to, workspaceURL: workspaceURL)

        guard FileManager.default.fileExists(atPath: sourceURL.path) else {
            throw ApplyPatchToolError.fileNotFound(from)
        }

        let destinationParent = destinationURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: destinationParent, withIntermediateDirectories: true, attributes: nil)

        if FileManager.default.fileExists(atPath: destinationURL.path) {
            try FileManager.default.removeItem(at: destinationURL)
        }

        try FileManager.default.moveItem(at: sourceURL, to: destinationURL)
    }

    private static func resolve(relativePath: String, workspaceURL: URL) throws -> URL {
        let trimmed = relativePath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw ApplyPatchToolError.invalidFormat("Empty path encountered in patch.")
        }

        let url = workspaceURL.appendingPathComponent(trimmed)
        let standardized = url.standardizedFileURL

        guard standardized.path.hasPrefix(workspaceURL.path) else {
            throw ApplyPatchToolError.pathTraversal(relativePath)
        }

        return standardized
    }

    private static func splitLines(_ text: String) -> [String] {
        if text.isEmpty {
            return []
        }
        return text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
    }

    private static func buildString(from lines: [String], newlinePreference: Bool?, defaultEndsWithNewline: Bool) -> String {
        var text = lines.joined(separator: "\n")
        let desiredTrailingNewline: Bool?
        if let preference = newlinePreference {
            desiredTrailingNewline = preference
        } else if defaultEndsWithNewline {
            desiredTrailingNewline = true
        } else {
            desiredTrailingNewline = nil
        }

        if let shouldEndWithNewline = desiredTrailingNewline {
            if shouldEndWithNewline {
                if !text.isEmpty && !text.hasSuffix("\n") {
                    text.append("\n")
                }
            } else {
                while text.hasSuffix("\n") {
                    text.removeLast()
                }
            }
        }

        return text
    }
}
