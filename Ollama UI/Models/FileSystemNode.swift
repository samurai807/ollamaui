//
//  FileSystemNode.swift
//  Ollama UI
//
//  Represents a file or directory in the workspace file browser
//

import Foundation

/// Represents a file or directory node in the workspace file system
struct FileSystemNode: Identifiable, Hashable {
    let id: String  // Full relative path as unique identifier
    let name: String
    let relativePath: String
    let isDirectory: Bool
    let fileSize: Int64?
    let modificationDate: Date?
    let fileExtension: String
    var children: [FileSystemNode]?  // nil = not loaded, [] = empty dir
    var isExpanded: Bool = false
    var isLoading: Bool = false

    init(
        id: String,
        name: String,
        relativePath: String,
        isDirectory: Bool,
        fileSize: Int64? = nil,
        modificationDate: Date? = nil,
        fileExtension: String = "",
        children: [FileSystemNode]? = nil,
        isExpanded: Bool = false,
        isLoading: Bool = false
    ) {
        self.id = id
        self.name = name
        self.relativePath = relativePath
        self.isDirectory = isDirectory
        self.fileSize = fileSize
        self.modificationDate = modificationDate
        self.fileExtension = fileExtension
        self.children = children
        self.isExpanded = isExpanded
        self.isLoading = isLoading
    }

    // MARK: - Computed Properties

    /// SF Symbol icon based on file type
    var icon: String {
        if isDirectory {
            return isExpanded ? "folder.fill" : "folder"
        }

        switch fileExtension.lowercased() {
        case "py": return "chevron.left.forwardslash.chevron.right"
        case "js", "ts", "jsx", "tsx": return "curlybraces"
        case "html", "htm": return "globe"
        case "css", "scss": return "paintbrush"
        case "json": return "curlybraces.square"
        case "md": return "doc.richtext"
        case "txt": return "doc.text"
        case "sh", "bash", "zsh": return "terminal"
        case "swift": return "swift"
        case "yaml", "yml": return "doc.plaintext"
        case "png", "jpg", "jpeg", "gif", "webp": return "photo"
        case "pdf": return "doc.fill"
        case "zip", "tar", "gz": return "doc.zipper"
        default: return "doc"
        }
    }

    /// Formatted file size string
    var formattedSize: String {
        guard let size = fileSize else { return "--" }

        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        return formatter.string(fromByteCount: size)
    }

    /// Formatted modification date string
    var formattedDate: String {
        guard let date = modificationDate else { return "--" }

        let formatter = DateFormatter()
        let calendar = Calendar.current

        if calendar.isDateInToday(date) {
            formatter.dateFormat = "h:mm a"
        } else if calendar.isDateInYesterday(date) {
            return "Yesterday"
        } else if calendar.isDate(date, equalTo: Date(), toGranularity: .year) {
            formatter.dateFormat = "MMM d"
        } else {
            formatter.dateFormat = "MMM d, yyyy"
        }

        return formatter.string(from: date)
    }

    /// Display name (same as name, but could be customized)
    var displayName: String { name }

    /// Check if node has children that can be expanded
    var hasChildren: Bool {
        isDirectory && (children == nil || !(children?.isEmpty ?? true))
    }

    /// Check if children need to be loaded
    var needsChildrenLoad: Bool {
        isDirectory && children == nil
    }

    // MARK: - Hashable

    func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }

    static func == (lhs: FileSystemNode, rhs: FileSystemNode) -> Bool {
        // Compare all display-relevant properties for proper SwiftUI diffing
        lhs.id == rhs.id &&
        lhs.isExpanded == rhs.isExpanded &&
        lhs.isLoading == rhs.isLoading &&
        lhs.children?.count == rhs.children?.count
    }
}

// MARK: - Sort Order

enum FileSortOrder: String, CaseIterable {
    case name = "Name"
    case date = "Date Modified"
    case size = "Size"
    case type = "Type"

    var systemImage: String {
        switch self {
        case .name: return "textformat.abc"
        case .date: return "calendar"
        case .size: return "internaldrive"
        case .type: return "doc.badge.gearshape"
        }
    }
}

// MARK: - File Type

enum FileType: String {
    case directory
    case file
    case image
    case document
    case code
    case archive
    case unknown

    static func from(extension ext: String) -> FileType {
        let lowered = ext.lowercased()
        switch lowered {
        case "png", "jpg", "jpeg", "gif", "webp", "svg", "ico":
            return .image
        case "pdf", "doc", "docx", "txt", "rtf":
            return .document
        case "py", "js", "ts", "jsx", "tsx", "swift", "html", "css", "json", "yaml", "yml", "sh", "bash", "md":
            return .code
        case "zip", "tar", "gz", "rar", "7z":
            return .archive
        default:
            return .file
        }
    }
}
