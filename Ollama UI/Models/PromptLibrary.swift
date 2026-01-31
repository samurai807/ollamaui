//
//  PromptLibrary.swift
//  Ollama UI
//
//  Created by Yongbin Lin on 12/27/24.
//

import Foundation
import SwiftUI

// Prompt template model
struct PromptTemplate: Identifiable, Codable {
    let id: UUID
    var title: String
    var description: String
    var category: PromptCategory
    var content: String
    var variables: [PromptVariable]
    var tags: [String]
    var author: String
    var version: String
    var createdAt: Date
    var updatedAt: Date
    var usageCount: Int
    var rating: Double
    var isFavorite: Bool
    var isPublic: Bool
    var examples: [PromptExample]
    var chainedPrompts: [UUID] // IDs of prompts that can follow this one
    
    init(
        id: UUID = UUID(),
        title: String,
        description: String = "",
        category: PromptCategory = .general,
        content: String,
        variables: [PromptVariable] = [],
        tags: [String] = [],
        author: String = "User",
        version: String = "1.0",
        createdAt: Date = Date(),
        updatedAt: Date = Date(),
        usageCount: Int = 0,
        rating: Double = 0,
        isFavorite: Bool = false,
        isPublic: Bool = false,
        examples: [PromptExample] = [],
        chainedPrompts: [UUID] = []
    ) {
        self.id = id
        self.title = title
        self.description = description
        self.category = category
        self.content = content
        self.variables = variables
        self.tags = tags
        self.author = author
        self.version = version
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.usageCount = usageCount
        self.rating = rating
        self.isFavorite = isFavorite
        self.isPublic = isPublic
        self.examples = examples
        self.chainedPrompts = chainedPrompts
    }
    
    // Apply variables to generate final prompt
    func apply(with values: [String: String]) -> String {
        var result = content
        
        for variable in variables {
            let placeholder = "{{\(variable.name)}}"
            let value = values[variable.name] ?? variable.defaultValue ?? ""
            result = result.replacingOccurrences(of: placeholder, with: value)
        }
        
        return result
    }
    
    // Validate that all required variables have values
    func validate(values: [String: String]) -> [String] {
        var errors: [String] = []
        
        for variable in variables where variable.required {
            if values[variable.name]?.isEmpty ?? true {
                errors.append("\(variable.name) is required")
            }
        }
        
        return errors
    }
}

enum PromptCategory: String, Codable, CaseIterable {
    case general = "General"
    case creative = "Creative Writing"
    case technical = "Technical"
    case business = "Business"
    case education = "Education"
    case research = "Research"
    case coding = "Coding"
    case analysis = "Analysis"
    case translation = "Translation"
    case roleplay = "Role Play"
    case custom = "Custom"
    
    var icon: String {
        switch self {
        case .general: return "text.bubble"
        case .creative: return "paintbrush"
        case .technical: return "gearshape"
        case .business: return "briefcase"
        case .education: return "graduationcap"
        case .research: return "magnifyingglass"
        case .coding: return "chevron.left.forwardslash.chevron.right"
        case .analysis: return "chart.bar"
        case .translation: return "globe"
        case .roleplay: return "person.2"
        case .custom: return "star"
        }
    }
    
    var color: Color {
        switch self {
        case .general: return .gray
        case .creative: return .purple
        case .technical: return .blue
        case .business: return .green
        case .education: return .orange
        case .research: return .indigo
        case .coding: return .mint
        case .analysis: return .teal
        case .translation: return .cyan
        case .roleplay: return .pink
        case .custom: return .yellow
        }
    }
}

struct PromptVariable: Identifiable, Codable {
    let id: UUID
    var name: String
    var description: String
    var type: VariableType
    var required: Bool
    var defaultValue: String?
    var options: [String]? // For select/multi-select types
    var validation: String? // Regex pattern for validation
    var placeholder: String?
    
    init(
        id: UUID = UUID(),
        name: String,
        description: String = "",
        type: VariableType = .text,
        required: Bool = false,
        defaultValue: String? = nil,
        options: [String]? = nil,
        validation: String? = nil,
        placeholder: String? = nil
    ) {
        self.id = id
        self.name = name
        self.description = description
        self.type = type
        self.required = required
        self.defaultValue = defaultValue
        self.options = options
        self.validation = validation
        self.placeholder = placeholder
    }
}

enum VariableType: String, Codable, CaseIterable {
    case text = "Text"
    case number = "Number"
    case boolean = "Boolean"
    case select = "Select"
    case multiSelect = "Multi-Select"
    case date = "Date"
    case file = "File"
    case json = "JSON"
}

struct PromptExample: Identifiable, Codable {
    let id: UUID
    var input: [String: String]
    var expectedOutput: String?
    var notes: String?
    
    init(
        id: UUID = UUID(),
        input: [String: String],
        expectedOutput: String? = nil,
        notes: String? = nil
    ) {
        self.id = id
        self.input = input
        self.expectedOutput = expectedOutput
        self.notes = notes
    }
}

// Prompt chain for workflow automation
struct PromptChain: Identifiable, Codable {
    let id: UUID
    var name: String
    var description: String
    var prompts: [ChainedPrompt]
    var globalVariables: [String: String]
    var createdAt: Date
    var updatedAt: Date
    
    init(
        id: UUID = UUID(),
        name: String,
        description: String = "",
        prompts: [ChainedPrompt] = [],
        globalVariables: [String: String] = [:],
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.description = description
        self.prompts = prompts
        self.globalVariables = globalVariables
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

struct ChainedPrompt: Identifiable, Codable {
    let id: UUID
    var promptId: UUID
    var condition: ChainCondition?
    var variableMapping: [String: String] // Map output to next input
    var order: Int
    
    init(
        id: UUID = UUID(),
        promptId: UUID,
        condition: ChainCondition? = nil,
        variableMapping: [String: String] = [:],
        order: Int
    ) {
        self.id = id
        self.promptId = promptId
        self.condition = condition
        self.variableMapping = variableMapping
        self.order = order
    }
}

struct ChainCondition: Codable {
    var type: ConditionType
    var field: String
    var comparisonOperator: ComparisonOperator
    var value: String
    
    enum ConditionType: String, Codable {
        case outputContains = "Output Contains"
        case variableEquals = "Variable Equals"
        case responseLength = "Response Length"
        case customFunction = "Custom Function"
    }
    
    enum ComparisonOperator: String, Codable {
        case equals = "="
        case notEquals = "!="
        case contains = "contains"
        case greaterThan = ">"
        case lessThan = "<"
        case matches = "matches"
    }
}

// Prompt library manager
@MainActor
class PromptLibraryManager: ObservableObject {
    @Published var templates: [PromptTemplate] = []
    @Published var chains: [PromptChain] = []
    @Published var searchText = ""
    @Published var selectedCategory: PromptCategory?
    @Published var sortBy: SortOption = .mostUsed
    
    enum SortOption: String, CaseIterable {
        case alphabetical = "A-Z"
        case mostRecent = "Most Recent"
        case mostUsed = "Most Used"
        case highestRated = "Highest Rated"
    }
    
    private let persistence = PersistenceManager.shared
    
    init() {
        loadTemplates()
        loadBuiltInTemplates()
    }
    
    var filteredTemplates: [PromptTemplate] {
        var filtered = templates
        
        // Filter by search text
        if !searchText.isEmpty {
            filtered = filtered.filter { template in
                template.title.localizedCaseInsensitiveContains(searchText) ||
                template.description.localizedCaseInsensitiveContains(searchText) ||
                template.tags.contains { $0.localizedCaseInsensitiveContains(searchText) }
            }
        }
        
        // Filter by category
        if let category = selectedCategory {
            filtered = filtered.filter { $0.category == category }
        }
        
        // Sort
        switch sortBy {
        case .alphabetical:
            filtered.sort { $0.title < $1.title }
        case .mostRecent:
            filtered.sort { $0.updatedAt > $1.updatedAt }
        case .mostUsed:
            filtered.sort { $0.usageCount > $1.usageCount }
        case .highestRated:
            filtered.sort { $0.rating > $1.rating }
        }
        
        return filtered
    }
    
    func loadTemplates() {
        Task {
            do {
                templates = try await persistence.loadPromptTemplates()
                chains = try await persistence.loadPromptChains()
            } catch {
                print("Failed to load prompt templates: \(error)")
            }
        }
    }
    
    func saveTemplate(_ template: PromptTemplate) {
        if let index = templates.firstIndex(where: { $0.id == template.id }) {
            templates[index] = template
        } else {
            templates.append(template)
        }
        
        Task {
            try? await persistence.savePromptTemplate(template)
        }
    }
    
    func deleteTemplate(_ template: PromptTemplate) {
        templates.removeAll { $0.id == template.id }
        
        Task {
            try? await persistence.deletePromptTemplate(template.id)
        }
    }
    
    func duplicateTemplate(_ template: PromptTemplate) -> PromptTemplate {
        var newTemplate = template
        newTemplate = PromptTemplate(
            title: "\(template.title) (Copy)",
            description: template.description,
            category: template.category,
            content: template.content,
            variables: template.variables,
            tags: template.tags,
            author: template.author,
            version: "1.0",
            isFavorite: false,
            isPublic: false,
            examples: template.examples
        )
        
        saveTemplate(newTemplate)
        return newTemplate
    }
    
    func toggleFavorite(_ template: PromptTemplate) {
        if let index = templates.firstIndex(where: { $0.id == template.id }) {
            templates[index].isFavorite.toggle()
            saveTemplate(templates[index])
        }
    }
    
    func incrementUsage(_ template: PromptTemplate) {
        if let index = templates.firstIndex(where: { $0.id == template.id }) {
            templates[index].usageCount += 1
            templates[index].updatedAt = Date()
            saveTemplate(templates[index])
        }
    }
    
    // Load built-in templates
    private func loadBuiltInTemplates() {
        let builtInTemplates = [
            PromptTemplate(
                title: "Code Review Assistant",
                description: "Comprehensive code review with best practices",
                category: .coding,
                content: "Please review the following {{language}} code:\n\n```{{language}}\n{{code}}\n```\n\nFocus on:\n1. Code quality and readability\n2. Performance optimizations\n3. Security vulnerabilities\n4. Best practices for {{language}}\n5. Potential bugs or edge cases\n\nProvide specific suggestions for improvement.",
                variables: [
                    PromptVariable(name: "language", description: "Programming language", type: .select, required: true, options: ["Swift", "Python", "JavaScript", "TypeScript", "Java", "C++", "Go", "Rust"]),
                    PromptVariable(name: "code", description: "Code to review", type: .text, required: true)
                ],
                tags: ["code", "review", "programming"],
                author: "System"
            ),
            
            PromptTemplate(
                title: "Academic Paper Summarizer",
                description: "Extract key insights from academic papers",
                category: .research,
                content: "Please analyze the following academic paper and provide:\n\n1. **Main Thesis**: What is the primary argument or finding?\n2. **Methodology**: How was the research conducted?\n3. **Key Results**: What are the main findings?\n4. **Implications**: What are the broader implications?\n5. **Limitations**: What are the study's limitations?\n6. **Future Work**: What future research is suggested?\n\nPaper Title: {{title}}\nAuthors: {{authors}}\nAbstract: {{abstract}}\n\n{{additionalContent}}",
                variables: [
                    PromptVariable(name: "title", description: "Paper title", type: .text, required: true),
                    PromptVariable(name: "authors", description: "Paper authors", type: .text, required: false),
                    PromptVariable(name: "abstract", description: "Paper abstract", type: .text, required: true),
                    PromptVariable(name: "additionalContent", description: "Additional content or sections", type: .text, required: false)
                ],
                tags: ["research", "academic", "summary"],
                author: "System"
            ),
            
            PromptTemplate(
                title: "Business Email Composer",
                description: "Professional business email templates",
                category: .business,
                content: "Compose a professional {{emailType}} email with the following details:\n\n**Recipient**: {{recipient}}\n**Subject**: {{subject}}\n**Key Points**:\n{{keyPoints}}\n\n**Tone**: {{tone}}\n**Call to Action**: {{callToAction}}\n\nEnsure the email is clear, concise, and maintains appropriate business etiquette.",
                variables: [
                    PromptVariable(name: "emailType", description: "Type of email", type: .select, required: true, options: ["Introduction", "Follow-up", "Proposal", "Thank you", "Apology", "Request", "Announcement"]),
                    PromptVariable(name: "recipient", description: "Recipient name/title", type: .text, required: true),
                    PromptVariable(name: "subject", description: "Email subject", type: .text, required: true),
                    PromptVariable(name: "keyPoints", description: "Main points to cover", type: .text, required: true),
                    PromptVariable(name: "tone", description: "Email tone", type: .select, required: true, defaultValue: "Semi-formal", options: ["Formal", "Semi-formal", "Friendly", "Urgent"]),
                    PromptVariable(name: "callToAction", description: "Desired action", type: .text, required: false)
                ],
                tags: ["business", "email", "communication"],
                author: "System"
            )
        ]
        
        // Add built-in templates if they don't exist
        for template in builtInTemplates {
            if !templates.contains(where: { $0.title == template.title && $0.author == "System" }) {
                saveTemplate(template)
            }
        }
    }
}