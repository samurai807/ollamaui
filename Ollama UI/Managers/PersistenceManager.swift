//
//  PersistenceManager.swift
//  Ollama UI
//
//  Created by Yongbin Lin on 9/8/25.
//

import Foundation
import SQLite3

final class PersistenceManager: @unchecked Sendable {
    static let shared = PersistenceManager()
    private var db: OpaquePointer?
    private let dbQueue = DispatchQueue(label: "com.ollamaui.database", attributes: .concurrent)
    
    private init() {
        openDatabase()
        createTables()
    }
    
    deinit {
        dbQueue.sync(flags: .barrier) {
            if db != nil {
                sqlite3_close(db)
            }
        }
    }
    
    private func openDatabase() {
        let fileURL = try! FileManager.default
            .url(for: .applicationSupportDirectory,
                 in: .userDomainMask,
                 appropriateFor: nil,
                 create: true)
            .appendingPathComponent("OllamaChat")
        
        try? FileManager.default.createDirectory(at: fileURL, withIntermediateDirectories: true)
        
        let dbURL = fileURL.appendingPathComponent("chats.db")
        
        // Open with thread-safe flags
        if sqlite3_open_v2(dbURL.path, &db, SQLITE_OPEN_CREATE | SQLITE_OPEN_READWRITE | SQLITE_OPEN_FULLMUTEX, nil) != SQLITE_OK {
            print("Error opening database: \(String(cString: sqlite3_errmsg(db)))")
        } else {
            // Enable Write-Ahead Logging for better concurrency
            if sqlite3_exec(db, "PRAGMA journal_mode = WAL", nil, nil, nil) != SQLITE_OK {
                print("Error setting WAL mode")
            }
        }
    }
    
    private func createTables() {
        let createChatsTable = """
            CREATE TABLE IF NOT EXISTS chats (
                id TEXT PRIMARY KEY,
                title TEXT NOT NULL,
                model TEXT,
                system_prompt TEXT,
                created_at REAL,
                updated_at REAL,
                is_pinned INTEGER DEFAULT 0,
                tags TEXT,
                settings TEXT,
                project_id TEXT,
                memory_enabled INTEGER DEFAULT 1,
                is_agent_mode INTEGER DEFAULT 0
            );
        """

        let createProjectsTable = """
            CREATE TABLE IF NOT EXISTS projects (
                id TEXT PRIMARY KEY,
                name TEXT NOT NULL,
                icon TEXT DEFAULT 'folder.fill',
                color TEXT DEFAULT '#007AFF',
                custom_instructions TEXT,
                is_expanded INTEGER DEFAULT 1,
                sort_order INTEGER DEFAULT 0,
                created_at REAL,
                updated_at REAL
            );
        """

        let createMemoriesTable = """
            CREATE TABLE IF NOT EXISTS memories (
                id TEXT PRIMARY KEY,
                content TEXT NOT NULL,
                category TEXT NOT NULL,
                is_active INTEGER DEFAULT 1,
                created_at REAL,
                updated_at REAL
            );
        """

        let createPromptTemplatesTable = """
            CREATE TABLE IF NOT EXISTS prompt_templates (
                id TEXT PRIMARY KEY,
                title TEXT NOT NULL,
                description TEXT,
                category TEXT,
                content TEXT NOT NULL,
                variables BLOB,
                tags TEXT,
                author TEXT,
                version TEXT,
                created_at REAL,
                updated_at REAL,
                usage_count INTEGER DEFAULT 0,
                rating REAL DEFAULT 0,
                is_favorite INTEGER DEFAULT 0,
                is_public INTEGER DEFAULT 0,
                examples BLOB,
                chained_prompts TEXT
            );
        """
        
        let createPromptChainsTable = """
            CREATE TABLE IF NOT EXISTS prompt_chains (
                id TEXT PRIMARY KEY,
                name TEXT NOT NULL,
                description TEXT,
                prompts BLOB,
                global_variables BLOB,
                created_at REAL,
                updated_at REAL
            );
        """

        let createNativeAppsTable = """
            CREATE TABLE IF NOT EXISTS native_apps (
                id TEXT PRIMARY KEY,
                bundle_identifier TEXT NOT NULL,
                app_name TEXT NOT NULL,
                pid INTEGER,
                is_running INTEGER DEFAULT 1,
                last_detected REAL,
                app_type TEXT NOT NULL,
                content_snapshot TEXT,
                icon_data BLOB
            );
        """

        let createMessagesTable = """
            CREATE TABLE IF NOT EXISTS messages (
                id TEXT PRIMARY KEY,
                chat_id TEXT NOT NULL,
                role TEXT NOT NULL,
                content TEXT NOT NULL,
                timestamp REAL,
                tokens_in INTEGER,
                tokens_out INTEGER,
                latency_ms INTEGER,
                parent_id TEXT,
                FOREIGN KEY (chat_id) REFERENCES chats(id) ON DELETE CASCADE
            );
        """
        
        let createFTSTable = """
            CREATE VIRTUAL TABLE IF NOT EXISTS messages_fts USING fts5(
                chat_id,
                content,
                content=messages,
                content_rowid=rowid
            );
        """
        
        let createTriggers = """
            CREATE TRIGGER IF NOT EXISTS messages_ai AFTER INSERT ON messages BEGIN
                INSERT INTO messages_fts(chat_id, content) VALUES (new.chat_id, new.content);
            END;
            
            CREATE TRIGGER IF NOT EXISTS messages_ad AFTER DELETE ON messages BEGIN
                DELETE FROM messages_fts WHERE rowid = old.rowid;
            END;
            
            CREATE TRIGGER IF NOT EXISTS messages_au AFTER UPDATE ON messages BEGIN
                UPDATE messages_fts SET content = new.content WHERE rowid = new.rowid;
            END;
        """
        
        if sqlite3_exec(db, createChatsTable, nil, nil, nil) != SQLITE_OK {
            print("Error creating chats table")
        }

        if sqlite3_exec(db, createProjectsTable, nil, nil, nil) != SQLITE_OK {
            print("Error creating projects table")
        }

        if sqlite3_exec(db, createMemoriesTable, nil, nil, nil) != SQLITE_OK {
            print("Error creating memories table")
        }

        // Migration: Add new columns to existing chats table
        let alterTableQueries = [
            "ALTER TABLE chats ADD COLUMN project_id TEXT",
            "ALTER TABLE chats ADD COLUMN memory_enabled INTEGER DEFAULT 1",
            "ALTER TABLE chats ADD COLUMN is_agent_mode INTEGER DEFAULT 0"
        ]
        for query in alterTableQueries {
            // Ignore errors - columns may already exist
            sqlite3_exec(db, query, nil, nil, nil)
        }

        // Create index for project lookups
        let createProjectIndex = "CREATE INDEX IF NOT EXISTS idx_chats_project_id ON chats(project_id)"
        if sqlite3_exec(db, createProjectIndex, nil, nil, nil) != SQLITE_OK {
            print("Error creating project index")
        }

        let createChatUpdatedIndex = "CREATE INDEX IF NOT EXISTS idx_chats_updated_at ON chats(updated_at)"
        if sqlite3_exec(db, createChatUpdatedIndex, nil, nil, nil) != SQLITE_OK {
            print("Error creating chats updated_at index")
        }

        if sqlite3_exec(db, createMessagesTable, nil, nil, nil) != SQLITE_OK {
            print("Error creating messages table")
        }

        let messageIndexStatements = [
            "CREATE INDEX IF NOT EXISTS idx_messages_chat_id ON messages(chat_id)",
            "CREATE INDEX IF NOT EXISTS idx_messages_chat_timestamp ON messages(chat_id, timestamp)"
        ]

        for statement in messageIndexStatements {
            if sqlite3_exec(db, statement, nil, nil, nil) != SQLITE_OK {
                print("Error creating message index: \(statement)")
            }
        }
        
        if sqlite3_exec(db, createFTSTable, nil, nil, nil) != SQLITE_OK {
            print("Error creating FTS table")
        }
        
        if sqlite3_exec(db, createTriggers, nil, nil, nil) != SQLITE_OK {
            print("Error creating triggers")
        }
        
        if sqlite3_exec(db, createPromptTemplatesTable, nil, nil, nil) != SQLITE_OK {
            print("Error creating prompt templates table")
        }
        
        if sqlite3_exec(db, createPromptChainsTable, nil, nil, nil) != SQLITE_OK {
            print("Error creating prompt chains table")
        }

        if sqlite3_exec(db, createNativeAppsTable, nil, nil, nil) != SQLITE_OK {
            print("Error creating native apps table")
        }

        // Create index for native apps
        let createNativeAppsIndex = "CREATE INDEX IF NOT EXISTS idx_native_apps_last_detected ON native_apps(last_detected)"
        if sqlite3_exec(db, createNativeAppsIndex, nil, nil, nil) != SQLITE_OK {
            print("Error creating native apps index")
        }
    }
    
    func saveChat(_ chat: Chat) async throws {
        let encoder = JSONEncoder()
        let settingsData = try encoder.encode(chat.settings)
        let settingsString = String(data: settingsData, encoding: .utf8) ?? "{}"
        let tagsString = chat.tags.joined(separator: ",")
        
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            dbQueue.async(flags: .barrier) { [weak self] in
                guard let self = self, let db = self.db else {
                    continuation.resume(throwing: NSError(domain: "PersistenceManager", code: -1, userInfo: [NSLocalizedDescriptionKey: "Database not available"]))
                    return
                }
                
                let upsertQuery = """
                    INSERT OR REPLACE INTO chats
                    (id, title, model, system_prompt, created_at, updated_at, is_pinned, tags, settings, project_id, memory_enabled, is_agent_mode)
                    VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                """

                var statement: OpaquePointer?
                defer { sqlite3_finalize(statement) }

                if sqlite3_prepare_v2(db, upsertQuery, -1, &statement, nil) == SQLITE_OK {
                    _ = chat.id.uuidString.withCString { sqlite3_bind_text(statement, 1, $0, -1, nil) }
                    _ = chat.title.withCString { sqlite3_bind_text(statement, 2, $0, -1, nil) }
                    _ = chat.model.withCString { sqlite3_bind_text(statement, 3, $0, -1, nil) }
                    _ = chat.systemPrompt.withCString { sqlite3_bind_text(statement, 4, $0, -1, nil) }
                    sqlite3_bind_double(statement, 5, chat.createdAt.timeIntervalSince1970)
                    sqlite3_bind_double(statement, 6, chat.updatedAt.timeIntervalSince1970)
                    sqlite3_bind_int(statement, 7, chat.isPinned ? 1 : 0)
                    _ = tagsString.withCString { sqlite3_bind_text(statement, 8, $0, -1, nil) }
                    _ = settingsString.withCString { sqlite3_bind_text(statement, 9, $0, -1, nil) }
                    if let projectId = chat.projectId {
                        _ = projectId.uuidString.withCString { sqlite3_bind_text(statement, 10, $0, -1, nil) }
                    } else {
                        sqlite3_bind_null(statement, 10)
                    }
                    sqlite3_bind_int(statement, 11, chat.memoryEnabled ? 1 : 0)
                    sqlite3_bind_int(statement, 12, chat.isAgentMode ? 1 : 0)
                    
                    if sqlite3_step(statement) != SQLITE_DONE {
                        let errorMessage = String(cString: sqlite3_errmsg(db))
                        continuation.resume(throwing: NSError(domain: "PersistenceManager", code: -1, userInfo: [NSLocalizedDescriptionKey: "Error saving chat: \(errorMessage)"]))
                        return
                    }
                    continuation.resume()
                } else {
                    let errorMessage = String(cString: sqlite3_errmsg(db))
                    continuation.resume(throwing: NSError(domain: "PersistenceManager", code: -1, userInfo: [NSLocalizedDescriptionKey: "Error preparing statement: \(errorMessage)"]))
                }
            }
        }
        
        try await saveMessages(chat.messages, chatId: chat.id)
    }
    
    private func saveMessages(_ messages: [Message], chatId: UUID) async throws {
        guard !messages.isEmpty else { return }

        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            dbQueue.async(flags: .barrier) { [weak self] in
                guard let self = self, let db = self.db else {
                    continuation.resume(throwing: NSError(domain: "PersistenceManager", code: -1, userInfo: [NSLocalizedDescriptionKey: "Database not available"]))
                    return
                }
                
                let upsertQuery = """
                    INSERT OR REPLACE INTO messages 
                    (id, chat_id, role, content, timestamp, tokens_in, tokens_out, latency_ms, parent_id)
                    VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
                """
                var statement: OpaquePointer?
                defer { sqlite3_finalize(statement) }

                guard sqlite3_prepare_v2(db, upsertQuery, -1, &statement, nil) == SQLITE_OK else {
                    let errorMessage = String(cString: sqlite3_errmsg(db))
                    continuation.resume(throwing: NSError(domain: "PersistenceManager", code: -1, userInfo: [NSLocalizedDescriptionKey: "Error preparing message statement: \(errorMessage)"]))
                    return
                }

                guard sqlite3_exec(db, "BEGIN IMMEDIATE TRANSACTION", nil, nil, nil) == SQLITE_OK else {
                    let errorMessage = String(cString: sqlite3_errmsg(db))
                    continuation.resume(throwing: NSError(domain: "PersistenceManager", code: -1, userInfo: [NSLocalizedDescriptionKey: "Error starting transaction: \(errorMessage)"]))
                    return
                }

                for message in messages {
                    sqlite3_clear_bindings(statement)
                    sqlite3_reset(statement)

                    _ = message.id.uuidString.withCString { sqlite3_bind_text(statement, 1, $0, -1, nil) }
                    _ = chatId.uuidString.withCString { sqlite3_bind_text(statement, 2, $0, -1, nil) }
                    _ = message.role.rawValue.withCString { sqlite3_bind_text(statement, 3, $0, -1, nil) }
                    _ = message.content.withCString { sqlite3_bind_text(statement, 4, $0, -1, nil) }
                    sqlite3_bind_double(statement, 5, message.timestamp.timeIntervalSince1970)
                    
                    if let tokensIn = message.tokensIn {
                        sqlite3_bind_int(statement, 6, Int32(tokensIn))
                    } else {
                        sqlite3_bind_null(statement, 6)
                    }
                    
                    if let tokensOut = message.tokensOut {
                        sqlite3_bind_int(statement, 7, Int32(tokensOut))
                    } else {
                        sqlite3_bind_null(statement, 7)
                    }
                    
                    if let latencyMs = message.latencyMs {
                        sqlite3_bind_int(statement, 8, Int32(latencyMs))
                    } else {
                        sqlite3_bind_null(statement, 8)
                    }
                    
                    if let parentId = message.parentId {
                        _ = parentId.uuidString.withCString { sqlite3_bind_text(statement, 9, $0, -1, nil) }
                    } else {
                        sqlite3_bind_null(statement, 9)
                    }
                    
                    if sqlite3_step(statement) != SQLITE_DONE {
                        let errorMessage = String(cString: sqlite3_errmsg(db))
                        sqlite3_exec(db, "ROLLBACK", nil, nil, nil)
                        continuation.resume(throwing: NSError(domain: "PersistenceManager", code: -1, userInfo: [NSLocalizedDescriptionKey: "Error saving message: \(errorMessage)"]))
                        return
                    }
                }

                if sqlite3_exec(db, "COMMIT", nil, nil, nil) == SQLITE_OK {
                    continuation.resume()
                } else {
                    sqlite3_exec(db, "ROLLBACK", nil, nil, nil)
                    let errorMessage = String(cString: sqlite3_errmsg(db))
                    continuation.resume(throwing: NSError(domain: "PersistenceManager", code: -1, userInfo: [NSLocalizedDescriptionKey: "Error committing message batch: \(errorMessage)"]))
                }
            }
        }
    }
    
    func loadChats(messagePreviewLimit: Int = 5) async throws -> [Chat] {
        return try await withCheckedThrowingContinuation { continuation in
            dbQueue.async { [weak self] in
                guard let self = self, let db = self.db else {
                    continuation.resume(throwing: NSError(domain: "PersistenceManager", code: -1, userInfo: [NSLocalizedDescriptionKey: "Database not available"]))
                    return
                }
                
                var chats: [Chat] = []
                let query = "SELECT * FROM chats ORDER BY updated_at DESC"
                
                var statement: OpaquePointer?
                defer { sqlite3_finalize(statement) }
                
                if sqlite3_prepare_v2(db, query, -1, &statement, nil) == SQLITE_OK {
                    while sqlite3_step(statement) == SQLITE_ROW {
                        if let chat = self.chatFromStatement(statement) {
                            chats.append(chat)
                        }
                    }
                    
                    // Load messages for each chat synchronously within the queue
                    for i in 0..<chats.count {
                        let result = self.loadMessagesSync(for: chats[i].id, db: db, limit: messagePreviewLimit)
                        chats[i].messages = result.messages
                        chats[i].isHistoryComplete = result.isComplete
                    }
                    
                    continuation.resume(returning: chats)
                } else {
                    let errorMessage = String(cString: sqlite3_errmsg(db))
                    continuation.resume(throwing: NSError(domain: "PersistenceManager", code: -1, userInfo: [NSLocalizedDescriptionKey: "Error loading chats: \(errorMessage)"]))
                }
            }
        }
    }
    
    private func chatFromStatement(_ statement: OpaquePointer?) -> Chat? {
        guard let idString = sqlite3_column_text(statement, 0),
              let id = UUID(uuidString: String(cString: idString)),
              let title = sqlite3_column_text(statement, 1) else {
            return nil
        }

        let model = sqlite3_column_text(statement, 2).map { String(cString: $0) } ?? ""
        let systemPrompt = sqlite3_column_text(statement, 3).map { String(cString: $0) } ?? ""
        let createdAt = Date(timeIntervalSince1970: sqlite3_column_double(statement, 4))
        let updatedAt = Date(timeIntervalSince1970: sqlite3_column_double(statement, 5))
        let isPinned = sqlite3_column_int(statement, 6) == 1
        let tagsString = sqlite3_column_text(statement, 7).map { String(cString: $0) } ?? ""
        let tags = tagsString.isEmpty ? [] : tagsString.split(separator: ",").map(String.init)

        var settings = ChatSettings()
        if let settingsString = sqlite3_column_text(statement, 8),
           let settingsData = String(cString: settingsString).data(using: .utf8),
           let decodedSettings = try? JSONDecoder().decode(ChatSettings.self, from: settingsData) {
            settings = decodedSettings
        }

        // Read project_id (column 9)
        var projectId: UUID?
        if sqlite3_column_type(statement, 9) != SQLITE_NULL,
           let projectIdString = sqlite3_column_text(statement, 9) {
            projectId = UUID(uuidString: String(cString: projectIdString))
        }

        // Read optional columns defensively to stay compatible with older schemas
        let columnCount = sqlite3_column_count(statement)

        // Read memory_enabled (column 10) - default to true
        let memoryEnabled: Bool
        if columnCount > 10, sqlite3_column_type(statement, 10) != SQLITE_NULL {
            memoryEnabled = sqlite3_column_int(statement, 10) == 1
        } else {
            memoryEnabled = true
        }

        // Read is_agent_mode (column 11) - default to false for performance
        let isAgentMode: Bool
        if columnCount > 11, sqlite3_column_type(statement, 11) != SQLITE_NULL {
            isAgentMode = sqlite3_column_int(statement, 11) == 1
        } else {
            isAgentMode = false
        }

        return Chat(
            id: id,
            title: String(cString: title),
            model: model,
            systemPrompt: systemPrompt,
            messages: [],
            settings: settings,
            createdAt: createdAt,
            updatedAt: updatedAt,
            isPinned: isPinned,
            tags: tags,
            projectId: projectId,
            memoryEnabled: memoryEnabled,
            isAgentMode: isAgentMode
        )
    }

    private struct MessageFetchResult {
        let messages: [Message]
        let isComplete: Bool
    }
    
    private func loadMessagesSync(for chatId: UUID, db: OpaquePointer, limit: Int? = nil) -> MessageFetchResult {
        var messagesDescending: [Message] = []
        var query = "SELECT * FROM messages WHERE chat_id = ? ORDER BY timestamp DESC"
        if let limit = limit {
            query += " LIMIT \(limit + 1)"
        }
        
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        
        if sqlite3_prepare_v2(db, query, -1, &statement, nil) == SQLITE_OK {
            _ = chatId.uuidString.withCString { sqlite3_bind_text(statement, 1, $0, -1, nil) }
            
            while sqlite3_step(statement) == SQLITE_ROW {
                if let message = messageFromStatement(statement) {
                    messagesDescending.append(message)
                }
            }
        }

        var isComplete = true
        if let limit = limit, messagesDescending.count > limit {
            messagesDescending.removeLast()
            isComplete = false
        }

        return MessageFetchResult(messages: messagesDescending.reversed(), isComplete: isComplete)
    }
    
    func loadMessages(for chatId: UUID, limit: Int? = nil) async throws -> [Message] {
        return try await withCheckedThrowingContinuation { continuation in
            dbQueue.async { [weak self] in
                guard let self = self, let db = self.db else {
                    continuation.resume(throwing: NSError(domain: "PersistenceManager", code: -1, userInfo: [NSLocalizedDescriptionKey: "Database not available"]))
                    return
                }
                
                let result = self.loadMessagesSync(for: chatId, db: db, limit: limit)
                continuation.resume(returning: result.messages)
            }
        }
    }
    
    private func messageFromStatement(_ statement: OpaquePointer?) -> Message? {
        guard let idString = sqlite3_column_text(statement, 0),
              let id = UUID(uuidString: String(cString: idString)),
              let roleString = sqlite3_column_text(statement, 2),
              let role = MessageRole(rawValue: String(cString: roleString)),
              let content = sqlite3_column_text(statement, 3) else {
            return nil
        }
        
        let timestamp = Date(timeIntervalSince1970: sqlite3_column_double(statement, 4))
        
        let tokensIn = sqlite3_column_type(statement, 5) == SQLITE_NULL ? nil : Int(sqlite3_column_int(statement, 5))
        let tokensOut = sqlite3_column_type(statement, 6) == SQLITE_NULL ? nil : Int(sqlite3_column_int(statement, 6))
        let latencyMs = sqlite3_column_type(statement, 7) == SQLITE_NULL ? nil : Int(sqlite3_column_int(statement, 7))
        
        var parentId: UUID?
        if sqlite3_column_type(statement, 8) != SQLITE_NULL,
           let parentIdString = sqlite3_column_text(statement, 8) {
            parentId = UUID(uuidString: String(cString: parentIdString))
        }
        
        return Message(
            id: id,
            role: role,
            content: String(cString: content),
            timestamp: timestamp,
            tokensIn: tokensIn,
            tokensOut: tokensOut,
            latencyMs: latencyMs,
            isStreaming: false,
            parentId: parentId
        )
    }
    
    func deleteChat(_ chatId: UUID) async throws {
        let deleteQuery = "DELETE FROM chats WHERE id = ?"
        
        var statement: OpaquePointer?
        if sqlite3_prepare_v2(db, deleteQuery, -1, &statement, nil) == SQLITE_OK {
            sqlite3_bind_text(statement, 1, chatId.uuidString, -1, nil)
            
            if sqlite3_step(statement) != SQLITE_DONE {
                print("Error deleting chat")
            }
        }
        sqlite3_finalize(statement)
    }
    
    // MARK: - Prompt Templates
    
    func savePromptTemplate(_ template: PromptTemplate) async throws {
        let encoder = JSONEncoder()
        let variablesData = try encoder.encode(template.variables)
        let examplesData = try encoder.encode(template.examples)
        
        let upsertQuery = """
            INSERT OR REPLACE INTO prompt_templates 
            (id, title, description, category, content, variables, tags, author, version, 
             created_at, updated_at, usage_count, rating, is_favorite, is_public, examples, chained_prompts)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
        """
        
        var statement: OpaquePointer?
        if sqlite3_prepare_v2(db, upsertQuery, -1, &statement, nil) == SQLITE_OK {
            sqlite3_bind_text(statement, 1, template.id.uuidString, -1, nil)
            sqlite3_bind_text(statement, 2, template.title, -1, nil)
            sqlite3_bind_text(statement, 3, template.description, -1, nil)
            sqlite3_bind_text(statement, 4, template.category.rawValue, -1, nil)
            sqlite3_bind_text(statement, 5, template.content, -1, nil)
            sqlite3_bind_blob(statement, 6, (variablesData as NSData).bytes, Int32(variablesData.count), nil)
            sqlite3_bind_text(statement, 7, template.tags.joined(separator: ","), -1, nil)
            sqlite3_bind_text(statement, 8, template.author, -1, nil)
            sqlite3_bind_text(statement, 9, template.version, -1, nil)
            sqlite3_bind_double(statement, 10, template.createdAt.timeIntervalSince1970)
            sqlite3_bind_double(statement, 11, template.updatedAt.timeIntervalSince1970)
            sqlite3_bind_int(statement, 12, Int32(template.usageCount))
            sqlite3_bind_double(statement, 13, template.rating)
            sqlite3_bind_int(statement, 14, template.isFavorite ? 1 : 0)
            sqlite3_bind_int(statement, 15, template.isPublic ? 1 : 0)
            sqlite3_bind_blob(statement, 16, (examplesData as NSData).bytes, Int32(examplesData.count), nil)
            sqlite3_bind_text(statement, 17, template.chainedPrompts.map { $0.uuidString }.joined(separator: ","), -1, nil)
            
            if sqlite3_step(statement) != SQLITE_DONE {
                print("Error saving prompt template")
            }
        }
        sqlite3_finalize(statement)
    }
    
    func loadPromptTemplates() async throws -> [PromptTemplate] {
        var templates: [PromptTemplate] = []
        let query = "SELECT * FROM prompt_templates ORDER BY updated_at DESC"
        
        var statement: OpaquePointer?
        if sqlite3_prepare_v2(db, query, -1, &statement, nil) == SQLITE_OK {
            while sqlite3_step(statement) == SQLITE_ROW {
                if let template = promptTemplateFromStatement(statement) {
                    templates.append(template)
                }
            }
        }
        sqlite3_finalize(statement)
        
        return templates
    }
    
    func deletePromptTemplate(_ id: UUID) async throws {
        let deleteQuery = "DELETE FROM prompt_templates WHERE id = ?"
        
        var statement: OpaquePointer?
        if sqlite3_prepare_v2(db, deleteQuery, -1, &statement, nil) == SQLITE_OK {
            sqlite3_bind_text(statement, 1, id.uuidString, -1, nil)
            
            if sqlite3_step(statement) != SQLITE_DONE {
                print("Error deleting prompt template")
            }
        }
        sqlite3_finalize(statement)
    }
    
    func savePromptChain(_ chain: PromptChain) async throws {
        let encoder = JSONEncoder()
        let promptsData = try encoder.encode(chain.prompts)
        let variablesData = try encoder.encode(chain.globalVariables)
        
        let upsertQuery = """
            INSERT OR REPLACE INTO prompt_chains 
            (id, name, description, prompts, global_variables, created_at, updated_at)
            VALUES (?, ?, ?, ?, ?, ?, ?)
        """
        
        var statement: OpaquePointer?
        if sqlite3_prepare_v2(db, upsertQuery, -1, &statement, nil) == SQLITE_OK {
            sqlite3_bind_text(statement, 1, chain.id.uuidString, -1, nil)
            sqlite3_bind_text(statement, 2, chain.name, -1, nil)
            sqlite3_bind_text(statement, 3, chain.description, -1, nil)
            sqlite3_bind_blob(statement, 4, (promptsData as NSData).bytes, Int32(promptsData.count), nil)
            sqlite3_bind_blob(statement, 5, (variablesData as NSData).bytes, Int32(variablesData.count), nil)
            sqlite3_bind_double(statement, 6, chain.createdAt.timeIntervalSince1970)
            sqlite3_bind_double(statement, 7, chain.updatedAt.timeIntervalSince1970)
            
            if sqlite3_step(statement) != SQLITE_DONE {
                print("Error saving prompt chain")
            }
        }
        sqlite3_finalize(statement)
    }
    
    func loadPromptChains() async throws -> [PromptChain] {
        var chains: [PromptChain] = []
        let query = "SELECT * FROM prompt_chains ORDER BY updated_at DESC"
        
        var statement: OpaquePointer?
        if sqlite3_prepare_v2(db, query, -1, &statement, nil) == SQLITE_OK {
            while sqlite3_step(statement) == SQLITE_ROW {
                if let chain = promptChainFromStatement(statement) {
                    chains.append(chain)
                }
            }
        }
        sqlite3_finalize(statement)
        
        return chains
    }
    
    private func promptTemplateFromStatement(_ statement: OpaquePointer?) -> PromptTemplate? {
        // Implementation would parse the SQLite row into a PromptTemplate
        // This is a placeholder
        return nil
    }
    
    private func promptChainFromStatement(_ statement: OpaquePointer?) -> PromptChain? {
        // Implementation would parse the SQLite row into a PromptChain
        // This is a placeholder
        return nil
    }
    
    func searchChats(query: String) async throws -> [Chat] {
        var chats: [Chat] = []
        let searchQuery = """
            SELECT DISTINCT c.* FROM chats c
            LEFT JOIN messages_fts m ON c.id = m.chat_id
            WHERE c.title LIKE ? OR m.content MATCH ?
            ORDER BY c.updated_at DESC
        """

        var statement: OpaquePointer?
        if sqlite3_prepare_v2(db, searchQuery, -1, &statement, nil) == SQLITE_OK {
            let searchTerm = "%\(query)%"
            sqlite3_bind_text(statement, 1, searchTerm, -1, nil)
            sqlite3_bind_text(statement, 2, query, -1, nil)

            while sqlite3_step(statement) == SQLITE_ROW {
                if let chat = chatFromStatement(statement) {
                    chats.append(chat)
                }
            }
        }
        sqlite3_finalize(statement)

        return chats
    }

    // MARK: - Projects

    func saveProject(_ project: Project) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            dbQueue.async(flags: .barrier) { [weak self] in
                guard let self = self, let db = self.db else {
                    continuation.resume(throwing: NSError(domain: "PersistenceManager", code: -1, userInfo: [NSLocalizedDescriptionKey: "Database not available"]))
                    return
                }

                let upsertQuery = """
                    INSERT OR REPLACE INTO projects
                    (id, name, icon, color, custom_instructions, is_expanded, sort_order, created_at, updated_at)
                    VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
                """

                var statement: OpaquePointer?
                defer { sqlite3_finalize(statement) }

                if sqlite3_prepare_v2(db, upsertQuery, -1, &statement, nil) == SQLITE_OK {
                    _ = project.id.uuidString.withCString { sqlite3_bind_text(statement, 1, $0, -1, nil) }
                    _ = project.name.withCString { sqlite3_bind_text(statement, 2, $0, -1, nil) }
                    _ = project.icon.withCString { sqlite3_bind_text(statement, 3, $0, -1, nil) }
                    _ = project.color.withCString { sqlite3_bind_text(statement, 4, $0, -1, nil) }
                    _ = project.customInstructions.withCString { sqlite3_bind_text(statement, 5, $0, -1, nil) }
                    sqlite3_bind_int(statement, 6, project.isExpanded ? 1 : 0)
                    sqlite3_bind_int(statement, 7, Int32(project.sortOrder))
                    sqlite3_bind_double(statement, 8, project.createdAt.timeIntervalSince1970)
                    sqlite3_bind_double(statement, 9, project.updatedAt.timeIntervalSince1970)

                    if sqlite3_step(statement) != SQLITE_DONE {
                        let errorMessage = String(cString: sqlite3_errmsg(db))
                        continuation.resume(throwing: NSError(domain: "PersistenceManager", code: -1, userInfo: [NSLocalizedDescriptionKey: "Error saving project: \(errorMessage)"]))
                        return
                    }
                    continuation.resume()
                } else {
                    let errorMessage = String(cString: sqlite3_errmsg(db))
                    continuation.resume(throwing: NSError(domain: "PersistenceManager", code: -1, userInfo: [NSLocalizedDescriptionKey: "Error preparing statement: \(errorMessage)"]))
                }
            }
        }
    }

    func loadProjects() async throws -> [Project] {
        return try await withCheckedThrowingContinuation { continuation in
            dbQueue.async { [weak self] in
                guard let self = self, let db = self.db else {
                    continuation.resume(throwing: NSError(domain: "PersistenceManager", code: -1, userInfo: [NSLocalizedDescriptionKey: "Database not available"]))
                    return
                }

                var projects: [Project] = []
                let query = "SELECT * FROM projects ORDER BY sort_order ASC, updated_at DESC"

                var statement: OpaquePointer?
                defer { sqlite3_finalize(statement) }

                if sqlite3_prepare_v2(db, query, -1, &statement, nil) == SQLITE_OK {
                    while sqlite3_step(statement) == SQLITE_ROW {
                        if let project = self.projectFromStatement(statement) {
                            projects.append(project)
                        }
                    }
                    continuation.resume(returning: projects)
                } else {
                    let errorMessage = String(cString: sqlite3_errmsg(db))
                    continuation.resume(throwing: NSError(domain: "PersistenceManager", code: -1, userInfo: [NSLocalizedDescriptionKey: "Error loading projects: \(errorMessage)"]))
                }
            }
        }
    }

    func deleteProject(_ projectId: UUID) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            dbQueue.async(flags: .barrier) { [weak self] in
                guard let self = self, let db = self.db else {
                    continuation.resume(throwing: NSError(domain: "PersistenceManager", code: -1, userInfo: [NSLocalizedDescriptionKey: "Database not available"]))
                    return
                }

                // First, unassign all chats from this project
                let unassignQuery = "UPDATE chats SET project_id = NULL WHERE project_id = ?"
                var unassignStatement: OpaquePointer?
                if sqlite3_prepare_v2(db, unassignQuery, -1, &unassignStatement, nil) == SQLITE_OK {
                    _ = projectId.uuidString.withCString { sqlite3_bind_text(unassignStatement, 1, $0, -1, nil) }
                    sqlite3_step(unassignStatement)
                }
                sqlite3_finalize(unassignStatement)

                // Then delete the project
                let deleteQuery = "DELETE FROM projects WHERE id = ?"
                var statement: OpaquePointer?
                defer { sqlite3_finalize(statement) }

                if sqlite3_prepare_v2(db, deleteQuery, -1, &statement, nil) == SQLITE_OK {
                    _ = projectId.uuidString.withCString { sqlite3_bind_text(statement, 1, $0, -1, nil) }

                    if sqlite3_step(statement) != SQLITE_DONE {
                        let errorMessage = String(cString: sqlite3_errmsg(db))
                        continuation.resume(throwing: NSError(domain: "PersistenceManager", code: -1, userInfo: [NSLocalizedDescriptionKey: "Error deleting project: \(errorMessage)"]))
                        return
                    }
                    continuation.resume()
                } else {
                    let errorMessage = String(cString: sqlite3_errmsg(db))
                    continuation.resume(throwing: NSError(domain: "PersistenceManager", code: -1, userInfo: [NSLocalizedDescriptionKey: "Error preparing delete statement: \(errorMessage)"]))
                }
            }
        }
    }

    func updateChatProject(_ chatId: UUID, projectId: UUID?) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            dbQueue.async(flags: .barrier) { [weak self] in
                guard let self = self, let db = self.db else {
                    continuation.resume(throwing: NSError(domain: "PersistenceManager", code: -1, userInfo: [NSLocalizedDescriptionKey: "Database not available"]))
                    return
                }

                let updateQuery = "UPDATE chats SET project_id = ?, updated_at = ? WHERE id = ?"
                var statement: OpaquePointer?
                defer { sqlite3_finalize(statement) }

                if sqlite3_prepare_v2(db, updateQuery, -1, &statement, nil) == SQLITE_OK {
                    if let projectId = projectId {
                        _ = projectId.uuidString.withCString { sqlite3_bind_text(statement, 1, $0, -1, nil) }
                    } else {
                        sqlite3_bind_null(statement, 1)
                    }
                    sqlite3_bind_double(statement, 2, Date().timeIntervalSince1970)
                    _ = chatId.uuidString.withCString { sqlite3_bind_text(statement, 3, $0, -1, nil) }

                    if sqlite3_step(statement) != SQLITE_DONE {
                        let errorMessage = String(cString: sqlite3_errmsg(db))
                        continuation.resume(throwing: NSError(domain: "PersistenceManager", code: -1, userInfo: [NSLocalizedDescriptionKey: "Error updating chat project: \(errorMessage)"]))
                        return
                    }
                    continuation.resume()
                } else {
                    let errorMessage = String(cString: sqlite3_errmsg(db))
                    continuation.resume(throwing: NSError(domain: "PersistenceManager", code: -1, userInfo: [NSLocalizedDescriptionKey: "Error preparing update statement: \(errorMessage)"]))
                }
            }
        }
    }

    private func projectFromStatement(_ statement: OpaquePointer?) -> Project? {
        guard let idString = sqlite3_column_text(statement, 0),
              let id = UUID(uuidString: String(cString: idString)),
              let name = sqlite3_column_text(statement, 1) else {
            return nil
        }

        let icon = sqlite3_column_text(statement, 2).map { String(cString: $0) } ?? "folder.fill"
        let color = sqlite3_column_text(statement, 3).map { String(cString: $0) } ?? "#007AFF"
        let customInstructions = sqlite3_column_text(statement, 4).map { String(cString: $0) } ?? ""
        let isExpanded = sqlite3_column_int(statement, 5) == 1
        let sortOrder = Int(sqlite3_column_int(statement, 6))
        let createdAt = Date(timeIntervalSince1970: sqlite3_column_double(statement, 7))
        let updatedAt = Date(timeIntervalSince1970: sqlite3_column_double(statement, 8))

        return Project(
            id: id,
            name: String(cString: name),
            icon: icon,
            color: color,
            customInstructions: customInstructions,
            isExpanded: isExpanded,
            sortOrder: sortOrder,
            createdAt: createdAt,
            updatedAt: updatedAt
        )
    }

    // MARK: - Memories

    func saveMemory(_ memory: Memory) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            dbQueue.async(flags: .barrier) { [weak self] in
                guard let self = self, let db = self.db else {
                    continuation.resume(throwing: NSError(domain: "PersistenceManager", code: -1, userInfo: [NSLocalizedDescriptionKey: "Database not available"]))
                    return
                }

                let upsertQuery = """
                    INSERT OR REPLACE INTO memories
                    (id, content, category, is_active, created_at, updated_at)
                    VALUES (?, ?, ?, ?, ?, ?)
                """

                var statement: OpaquePointer?
                defer { sqlite3_finalize(statement) }

                if sqlite3_prepare_v2(db, upsertQuery, -1, &statement, nil) == SQLITE_OK {
                    _ = memory.id.uuidString.withCString { sqlite3_bind_text(statement, 1, $0, -1, nil) }
                    _ = memory.content.withCString { sqlite3_bind_text(statement, 2, $0, -1, nil) }
                    _ = memory.category.rawValue.withCString { sqlite3_bind_text(statement, 3, $0, -1, nil) }
                    sqlite3_bind_int(statement, 4, memory.isActive ? 1 : 0)
                    sqlite3_bind_double(statement, 5, memory.createdAt.timeIntervalSince1970)
                    sqlite3_bind_double(statement, 6, memory.updatedAt.timeIntervalSince1970)

                    if sqlite3_step(statement) != SQLITE_DONE {
                        let errorMessage = String(cString: sqlite3_errmsg(db))
                        continuation.resume(throwing: NSError(domain: "PersistenceManager", code: -1, userInfo: [NSLocalizedDescriptionKey: "Error saving memory: \(errorMessage)"]))
                        return
                    }
                    continuation.resume()
                } else {
                    let errorMessage = String(cString: sqlite3_errmsg(db))
                    continuation.resume(throwing: NSError(domain: "PersistenceManager", code: -1, userInfo: [NSLocalizedDescriptionKey: "Error preparing statement: \(errorMessage)"]))
                }
            }
        }
    }

    func loadMemories() async throws -> [Memory] {
        return try await withCheckedThrowingContinuation { continuation in
            dbQueue.async { [weak self] in
                guard let self = self, let db = self.db else {
                    continuation.resume(throwing: NSError(domain: "PersistenceManager", code: -1, userInfo: [NSLocalizedDescriptionKey: "Database not available"]))
                    return
                }

                var memories: [Memory] = []
                let query = "SELECT * FROM memories ORDER BY updated_at DESC"

                var statement: OpaquePointer?
                defer { sqlite3_finalize(statement) }

                if sqlite3_prepare_v2(db, query, -1, &statement, nil) == SQLITE_OK {
                    while sqlite3_step(statement) == SQLITE_ROW {
                        if let memory = self.memoryFromStatement(statement) {
                            memories.append(memory)
                        }
                    }
                    continuation.resume(returning: memories)
                } else {
                    let errorMessage = String(cString: sqlite3_errmsg(db))
                    continuation.resume(throwing: NSError(domain: "PersistenceManager", code: -1, userInfo: [NSLocalizedDescriptionKey: "Error loading memories: \(errorMessage)"]))
                }
            }
        }
    }

    func deleteMemory(_ memoryId: UUID) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            dbQueue.async(flags: .barrier) { [weak self] in
                guard let self = self, let db = self.db else {
                    continuation.resume(throwing: NSError(domain: "PersistenceManager", code: -1, userInfo: [NSLocalizedDescriptionKey: "Database not available"]))
                    return
                }

                let deleteQuery = "DELETE FROM memories WHERE id = ?"
                var statement: OpaquePointer?
                defer { sqlite3_finalize(statement) }

                if sqlite3_prepare_v2(db, deleteQuery, -1, &statement, nil) == SQLITE_OK {
                    _ = memoryId.uuidString.withCString { sqlite3_bind_text(statement, 1, $0, -1, nil) }

                    if sqlite3_step(statement) != SQLITE_DONE {
                        let errorMessage = String(cString: sqlite3_errmsg(db))
                        continuation.resume(throwing: NSError(domain: "PersistenceManager", code: -1, userInfo: [NSLocalizedDescriptionKey: "Error deleting memory: \(errorMessage)"]))
                        return
                    }
                    continuation.resume()
                } else {
                    let errorMessage = String(cString: sqlite3_errmsg(db))
                    continuation.resume(throwing: NSError(domain: "PersistenceManager", code: -1, userInfo: [NSLocalizedDescriptionKey: "Error preparing delete statement: \(errorMessage)"]))
                }
            }
        }
    }

    func clearAllMemories() async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            dbQueue.async(flags: .barrier) { [weak self] in
                guard let self = self, let db = self.db else {
                    continuation.resume(throwing: NSError(domain: "PersistenceManager", code: -1, userInfo: [NSLocalizedDescriptionKey: "Database not available"]))
                    return
                }

                let deleteQuery = "DELETE FROM memories"
                if sqlite3_exec(db, deleteQuery, nil, nil, nil) != SQLITE_OK {
                    let errorMessage = String(cString: sqlite3_errmsg(db))
                    continuation.resume(throwing: NSError(domain: "PersistenceManager", code: -1, userInfo: [NSLocalizedDescriptionKey: "Error clearing memories: \(errorMessage)"]))
                    return
                }
                continuation.resume()
            }
        }
    }

    private func memoryFromStatement(_ statement: OpaquePointer?) -> Memory? {
        guard let idString = sqlite3_column_text(statement, 0),
              let id = UUID(uuidString: String(cString: idString)),
              let content = sqlite3_column_text(statement, 1),
              let categoryString = sqlite3_column_text(statement, 2) else {
            return nil
        }

        let category = MemoryCategory(rawValue: String(cString: categoryString)) ?? .other
        let isActive = sqlite3_column_int(statement, 3) == 1
        let createdAt = Date(timeIntervalSince1970: sqlite3_column_double(statement, 4))
        let updatedAt = Date(timeIntervalSince1970: sqlite3_column_double(statement, 5))

        return Memory(
            id: id,
            content: String(cString: content),
            category: category,
            isActive: isActive,
            createdAt: createdAt,
            updatedAt: updatedAt
        )
    }

    // MARK: - Native Apps

    func saveNativeAppState(_ state: NativeAppState) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            dbQueue.async(flags: .barrier) { [weak self] in
                guard let self = self, let db = self.db else {
                    continuation.resume(throwing: NSError(domain: "PersistenceManager", code: -1, userInfo: [NSLocalizedDescriptionKey: "Database not available"]))
                    return
                }

                let upsertQuery = """
                    INSERT OR REPLACE INTO native_apps
                    (id, bundle_identifier, app_name, pid, is_running, last_detected, app_type, content_snapshot, icon_data)
                    VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
                """

                var statement: OpaquePointer?
                defer { sqlite3_finalize(statement) }

                if sqlite3_prepare_v2(db, upsertQuery, -1, &statement, nil) == SQLITE_OK {
                    _ = state.id.withCString { sqlite3_bind_text(statement, 1, $0, -1, nil) }
                    _ = state.bundleIdentifier.withCString { sqlite3_bind_text(statement, 2, $0, -1, nil) }
                    _ = state.appName.withCString { sqlite3_bind_text(statement, 3, $0, -1, nil) }
                    sqlite3_bind_int(statement, 4, Int32(state.pid))
                    sqlite3_bind_int(statement, 5, state.isRunning ? 1 : 0)
                    sqlite3_bind_double(statement, 6, state.lastDetected.timeIntervalSince1970)
                    _ = state.appType.rawValue.withCString { sqlite3_bind_text(statement, 7, $0, -1, nil) }

                    if let snapshot = state.contentSnapshot {
                        _ = snapshot.withCString { sqlite3_bind_text(statement, 8, $0, -1, nil) }
                    } else {
                        sqlite3_bind_null(statement, 8)
                    }

                    if let iconData = state.iconData {
                        sqlite3_bind_blob(statement, 9, (iconData as NSData).bytes, Int32(iconData.count), nil)
                    } else {
                        sqlite3_bind_null(statement, 9)
                    }

                    if sqlite3_step(statement) != SQLITE_DONE {
                        let errorMessage = String(cString: sqlite3_errmsg(db))
                        continuation.resume(throwing: NSError(domain: "PersistenceManager", code: -1, userInfo: [NSLocalizedDescriptionKey: "Error saving native app state: \(errorMessage)"]))
                        return
                    }
                    continuation.resume()
                } else {
                    let errorMessage = String(cString: sqlite3_errmsg(db))
                    continuation.resume(throwing: NSError(domain: "PersistenceManager", code: -1, userInfo: [NSLocalizedDescriptionKey: "Error preparing statement: \(errorMessage)"]))
                }
            }
        }
    }

    func loadNativeAppStates() async throws -> [NativeAppState] {
        return try await withCheckedThrowingContinuation { continuation in
            dbQueue.async { [weak self] in
                guard let self = self, let db = self.db else {
                    continuation.resume(throwing: NSError(domain: "PersistenceManager", code: -1, userInfo: [NSLocalizedDescriptionKey: "Database not available"]))
                    return
                }

                var states: [NativeAppState] = []
                let query = "SELECT * FROM native_apps ORDER BY last_detected DESC"

                var statement: OpaquePointer?
                defer { sqlite3_finalize(statement) }

                if sqlite3_prepare_v2(db, query, -1, &statement, nil) == SQLITE_OK {
                    while sqlite3_step(statement) == SQLITE_ROW {
                        if let state = self.nativeAppStateFromStatement(statement) {
                            states.append(state)
                        }
                    }
                    continuation.resume(returning: states)
                } else {
                    let errorMessage = String(cString: sqlite3_errmsg(db))
                    continuation.resume(throwing: NSError(domain: "PersistenceManager", code: -1, userInfo: [NSLocalizedDescriptionKey: "Error loading native app states: \(errorMessage)"]))
                }
            }
        }
    }

    func deleteNativeAppState(_ id: String) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            dbQueue.async(flags: .barrier) { [weak self] in
                guard let self = self, let db = self.db else {
                    continuation.resume(throwing: NSError(domain: "PersistenceManager", code: -1, userInfo: [NSLocalizedDescriptionKey: "Database not available"]))
                    return
                }

                let deleteQuery = "DELETE FROM native_apps WHERE id = ?"
                var statement: OpaquePointer?
                defer { sqlite3_finalize(statement) }

                if sqlite3_prepare_v2(db, deleteQuery, -1, &statement, nil) == SQLITE_OK {
                    _ = id.withCString { sqlite3_bind_text(statement, 1, $0, -1, nil) }

                    if sqlite3_step(statement) != SQLITE_DONE {
                        let errorMessage = String(cString: sqlite3_errmsg(db))
                        continuation.resume(throwing: NSError(domain: "PersistenceManager", code: -1, userInfo: [NSLocalizedDescriptionKey: "Error deleting native app state: \(errorMessage)"]))
                        return
                    }
                    continuation.resume()
                } else {
                    let errorMessage = String(cString: sqlite3_errmsg(db))
                    continuation.resume(throwing: NSError(domain: "PersistenceManager", code: -1, userInfo: [NSLocalizedDescriptionKey: "Error preparing delete statement: \(errorMessage)"]))
                }
            }
        }
    }

    private func nativeAppStateFromStatement(_ statement: OpaquePointer?) -> NativeAppState? {
        guard let idString = sqlite3_column_text(statement, 0),
              let bundleId = sqlite3_column_text(statement, 1),
              let appName = sqlite3_column_text(statement, 2) else {
            return nil
        }

        let id = String(cString: idString)
        let bundleIdentifier = String(cString: bundleId)
        let name = String(cString: appName)
        let pid = pid_t(sqlite3_column_int(statement, 3))
        let isRunning = sqlite3_column_int(statement, 4) == 1
        let lastDetected = Date(timeIntervalSince1970: sqlite3_column_double(statement, 5))

        let appType: NativeAppType
        if let typeString = sqlite3_column_text(statement, 6),
           let type = NativeAppType(rawValue: String(cString: typeString)) {
            appType = type
        } else {
            appType = .other
        }

        var contentSnapshot: String?
        if sqlite3_column_type(statement, 7) != SQLITE_NULL,
           let snapshot = sqlite3_column_text(statement, 7) {
            contentSnapshot = String(cString: snapshot)
        }

        var iconData: Data?
        if sqlite3_column_type(statement, 8) != SQLITE_NULL,
           let bytes = sqlite3_column_blob(statement, 8) {
            let length = sqlite3_column_bytes(statement, 8)
            iconData = Data(bytes: bytes, count: Int(length))
        }

        return NativeAppState(
            id: id,
            bundleIdentifier: bundleIdentifier,
            appName: name,
            pid: pid,
            isRunning: isRunning,
            lastDetected: lastDetected,
            appType: appType,
            contentSnapshot: contentSnapshot,
            iconData: iconData
        )
    }
}
