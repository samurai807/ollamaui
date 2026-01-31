//
//  PromptLibraryView.swift
//  Ollama UI
//
//  Created by Yongbin Lin on 12/27/24.
//

import SwiftUI

// Main prompt library view
struct PromptLibraryView: View {
    @StateObject private var libraryManager = PromptLibraryManager()
    @State private var selectedTemplate: PromptTemplate?
    @State private var showingTemplateEditor = false
    @State private var showingChainBuilder = false
    @State private var columnVisibility: NavigationSplitViewVisibility = .all
    
    var body: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            // Sidebar - Categories and filters
            PromptLibrarySidebar(
                libraryManager: libraryManager,
                selectedTemplate: $selectedTemplate
            )
            .navigationSplitViewColumnWidth(min: 200, ideal: 250, max: 300)
        } content: {
            // Content - Template list
            PromptTemplateList(
                libraryManager: libraryManager,
                selectedTemplate: $selectedTemplate,
                showingTemplateEditor: $showingTemplateEditor
            )
            .navigationSplitViewColumnWidth(min: 300, ideal: 400, max: 500)
        } detail: {
            // Detail - Template preview and usage
            if let template = selectedTemplate {
                PromptTemplateDetail(
                    template: template,
                    libraryManager: libraryManager,
                    onEdit: {
                        selectedTemplate = template
                        showingTemplateEditor = true
                    },
                    onUse: { filledPrompt in
                        // Use the filled prompt in chat
                        usePromptInChat(filledPrompt)
                    }
                )
            } else {
                EmptyPromptDetailView()
            }
        }
        .sheet(isPresented: $showingTemplateEditor) {
            if let template = selectedTemplate {
                PromptTemplateEditor(
                    template: template,
                    libraryManager: libraryManager
                )
            } else {
                PromptTemplateEditor(
                    template: nil,
                    libraryManager: libraryManager
                )
            }
        }
        .sheet(isPresented: $showingChainBuilder) {
            PromptChainBuilder(libraryManager: libraryManager)
        }
    }
    
    private func usePromptInChat(_ prompt: String) {
        // Send notification to use prompt in active chat
        NotificationCenter.default.post(
            name: .usePromptTemplate,
            object: nil,
            userInfo: ["prompt": prompt]
        )
    }
}

// Sidebar with categories and filters
struct PromptLibrarySidebar: View {
    @ObservedObject var libraryManager: PromptLibraryManager
    @Binding var selectedTemplate: PromptTemplate?
    
    var body: some View {
        List {
            Section("Library") {
                Label("All Templates", systemImage: "square.stack")
                    .tag(nil as PromptCategory?)
                
                Label("Favorites", systemImage: "star.fill")
                    .foregroundColor(.yellow)
                
                Label("Recent", systemImage: "clock")
                    .foregroundColor(.blue)
            }
            
            Section("Categories") {
                ForEach(PromptCategory.allCases, id: \.self) { category in
                    Label(category.rawValue, systemImage: category.icon)
                        .foregroundColor(category.color)
                        .tag(category as PromptCategory?)
                        .onTapGesture {
                            libraryManager.selectedCategory = category
                        }
                }
            }
            
            Section("Collections") {
                Label("My Templates", systemImage: "person")
                Label("Shared Templates", systemImage: "person.2")
                Label("Prompt Chains", systemImage: "link")
            }
        }
        .listStyle(.sidebar)
        .navigationTitle("Prompt Library")
        .toolbar {
            ToolbarItem {
                Button(action: { /* Show template creator */ }) {
                    Image(systemName: "plus")
                }
            }
        }
    }
}

// Template list view
struct PromptTemplateList: View {
    @ObservedObject var libraryManager: PromptLibraryManager
    @Binding var selectedTemplate: PromptTemplate?
    @Binding var showingTemplateEditor: Bool
    
    var body: some View {
        VStack(spacing: 0) {
            // Search and sort bar
            HStack {
                Image(systemName: "magnifyingglass")
                    .foregroundColor(.secondary)
                
                TextField("Search templates...", text: $libraryManager.searchText)
                    .textFieldStyle(.plain)
                
                Picker("Sort", selection: $libraryManager.sortBy) {
                    ForEach(PromptLibraryManager.SortOption.allCases, id: \.self) { option in
                        Text(option.rawValue).tag(option)
                    }
                }
                .pickerStyle(.menu)
                .frame(width: 120)
            }
            .padding()
            
            Divider()
            
            // Template list
            ScrollView {
                LazyVStack(spacing: 8) {
                    ForEach(libraryManager.filteredTemplates) { template in
                        PromptTemplateCard(
                            template: template,
                            isSelected: selectedTemplate?.id == template.id,
                            onSelect: { selectedTemplate = template },
                            onToggleFavorite: { libraryManager.toggleFavorite(template) },
                            onDuplicate: { _ = libraryManager.duplicateTemplate(template) }
                        )
                    }
                }
                .padding()
            }
        }
        .navigationTitle(libraryManager.selectedCategory?.rawValue ?? "All Templates")
        .toolbar {
            ToolbarItem {
                Button("New Template") {
                    selectedTemplate = nil
                    showingTemplateEditor = true
                }
                .buttonStyle(.borderedProminent)
            }
        }
    }
}

// Template card
struct PromptTemplateCard: View {
    let template: PromptTemplate
    let isSelected: Bool
    let onSelect: () -> Void
    let onToggleFavorite: () -> Void
    let onDuplicate: () -> Void
    
    @State private var isHovering = false
    
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text(template.title)
                        .font(.system(size: 14, weight: .medium))
                    
                    if !template.description.isEmpty {
                        Text(template.description)
                            .font(.system(size: 12))
                            .foregroundColor(.secondary)
                            .lineLimit(2)
                    }
                }
                
                Spacer()
                
                if isHovering {
                    HStack(spacing: 8) {
                        Button(action: onToggleFavorite) {
                            Image(systemName: template.isFavorite ? "star.fill" : "star")
                                .foregroundColor(template.isFavorite ? .yellow : .secondary)
                        }
                        .buttonStyle(.plain)
                        
                        Menu {
                            Button("Duplicate", action: onDuplicate)
                            Button("Share") { }
                            Divider()
                            Button("Delete", role: .destructive) { }
                        } label: {
                            Image(systemName: "ellipsis")
                        }
                        .menuStyle(.borderlessButton)
                    }
                }
            }
            
            HStack(spacing: 12) {
                Label(template.category.rawValue, systemImage: template.category.icon)
                    .font(.caption)
                    .foregroundColor(template.category.color)
                
                if template.usageCount > 0 {
                    Label("\(template.usageCount)", systemImage: "arrow.clockwise")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                
                if template.rating > 0 {
                    Label(String(format: "%.1f", template.rating), systemImage: "star")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                
                Spacer()
                
                Text(template.updatedAt, style: .date)
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
            
            if !template.tags.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 4) {
                        ForEach(template.tags, id: \.self) { tag in
                            Text(tag)
                                .font(.caption)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color.accentColor.opacity(0.1))
                                .cornerRadius(4)
                        }
                    }
                }
            }
        }
        .padding()
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(isSelected ? Color.accentColor.opacity(0.1) : Color.gray.opacity(0.05))
                .overlay(
                    RoundedRectangle(cornerRadius: 8)
                        .stroke(isSelected ? Color.accentColor : Color.clear, lineWidth: 2)
                )
        )
        .onTapGesture(perform: onSelect)
        .onHover { hovering in
            isHovering = hovering
        }
    }
}

// Template detail view
struct PromptTemplateDetail: View {
    let template: PromptTemplate
    @ObservedObject var libraryManager: PromptLibraryManager
    let onEdit: () -> Void
    let onUse: (String) -> Void
    
    @State private var variableValues: [String: String] = [:]
    @State private var showingPreview = false
    @State private var validationErrors: [String] = []
    
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                // Header
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text(template.title)
                            .font(.title2)
                            .bold()
                        
                        Spacer()
                        
                        Button("Edit", action: onEdit)
                            .buttonStyle(.bordered)
                        
                        Button("Use Template") {
                            useTemplate()
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(!validationErrors.isEmpty)
                    }
                    
                    Text(template.description)
                        .foregroundColor(.secondary)
                    
                    HStack(spacing: 16) {
                        Label(template.author, systemImage: "person")
                        Label("v\(template.version)", systemImage: "number")
                        if template.usageCount > 0 {
                            Label("\(template.usageCount) uses", systemImage: "arrow.clockwise")
                        }
                    }
                    .font(.caption)
                    .foregroundColor(.secondary)
                }
                .padding()
                
                Divider()
                
                // Variables
                if !template.variables.isEmpty {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Variables")
                            .font(.headline)
                        
                        ForEach(template.variables) { variable in
                            VariableInputField(
                                variable: variable,
                                value: Binding(
                                    get: { variableValues[variable.name] ?? variable.defaultValue ?? "" },
                                    set: { variableValues[variable.name] = $0 }
                                )
                            )
                        }
                        
                        if !validationErrors.isEmpty {
                            VStack(alignment: .leading, spacing: 4) {
                                ForEach(validationErrors, id: \.self) { error in
                                    Label(error, systemImage: "exclamationmark.triangle")
                                        .font(.caption)
                                        .foregroundColor(.red)
                                }
                            }
                            .padding(8)
                            .background(Color.red.opacity(0.1))
                            .cornerRadius(6)
                        }
                    }
                    .padding()
                }
                
                Divider()
                
                // Template content
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("Template")
                            .font(.headline)
                        
                        Spacer()
                        
                        Button("Preview") {
                            showingPreview.toggle()
                        }
                        .buttonStyle(.bordered)
                    }
                    
                    Text(showingPreview ? template.apply(with: variableValues) : template.content)
                        .font(.system(size: 13, design: .monospaced))
                        .textSelection(.enabled)
                        .padding()
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.gray.opacity(0.1))
                        .cornerRadius(8)
                }
                .padding()
                
                // Examples
                if !template.examples.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Examples")
                            .font(.headline)
                        
                        ForEach(template.examples) { example in
                            PromptExampleView(example: example)
                        }
                    }
                    .padding()
                }
            }
        }
        .onAppear {
            validateInputs()
        }
        .onChange(of: variableValues) { _, _ in
            validateInputs()
        }
    }
    
    private func validateInputs() {
        validationErrors = template.validate(values: variableValues)
    }
    
    private func useTemplate() {
        let filledPrompt = template.apply(with: variableValues)
        libraryManager.incrementUsage(template)
        onUse(filledPrompt)
    }
}

// Variable input field
struct VariableInputField: View {
    let variable: PromptVariable
    @Binding var value: String
    
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(variable.name)
                    .font(.system(size: 13, weight: .medium))
                
                if variable.required {
                    Text("*")
                        .foregroundColor(.red)
                }
                
                Spacer()
            }
            
            if !variable.description.isEmpty {
                Text(variable.description)
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
            
            switch variable.type {
            case .text, .number:
                TextField(
                    variable.placeholder ?? "Enter \(variable.name)",
                    text: $value
                )
                .textFieldStyle(.roundedBorder)
                
            case .select:
                if let options = variable.options {
                    Picker("", selection: $value) {
                        ForEach(options, id: \.self) { option in
                            Text(option).tag(option)
                        }
                    }
                    .pickerStyle(.menu)
                }
                
            case .boolean:
                Toggle("", isOn: Binding(
                    get: { value == "true" },
                    set: { value = $0 ? "true" : "false" }
                ))
                .toggleStyle(.switch)
                
            default:
                TextField(
                    variable.placeholder ?? "Enter \(variable.name)",
                    text: $value
                )
                .textFieldStyle(.roundedBorder)
            }
        }
    }
}

// Example view
struct PromptExampleView: View {
    let example: PromptExample
    @State private var isExpanded = false
    
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Example")
                    .font(.caption)
                    .foregroundColor(.secondary)
                
                Spacer()
                
                Button(action: { isExpanded.toggle() }) {
                    Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                        .font(.caption)
                }
                .buttonStyle(.plain)
            }
            
            if isExpanded {
                VStack(alignment: .leading, spacing: 8) {
                    if !example.input.isEmpty {
                        Text("Input:")
                            .font(.caption.bold())
                        ForEach(Array(example.input.keys.sorted()), id: \.self) { key in
                            Text("\(key): \(example.input[key] ?? "")")
                                .font(.caption)
                        }
                    }
                    
                    if let output = example.expectedOutput {
                        Text("Expected Output:")
                            .font(.caption.bold())
                        Text(output)
                            .font(.caption)
                    }
                    
                    if let notes = example.notes {
                        Text("Notes:")
                            .font(.caption.bold())
                        Text(notes)
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                }
                .padding(8)
                .background(Color.gray.opacity(0.05))
                .cornerRadius(6)
            }
        }
    }
}

// Empty detail view
struct EmptyPromptDetailView: View {
    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "text.bubble")
                .font(.system(size: 48))
                .foregroundColor(.secondary)
            
            Text("Select a template to view details")
                .font(.title3)
                .foregroundColor(.secondary)
            
            Text("Choose from the library or create your own custom templates")
                .font(.caption)
                .foregroundColor(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// Template editor
struct PromptTemplateEditor: View {
    let template: PromptTemplate?
    @ObservedObject var libraryManager: PromptLibraryManager
    @Environment(\.dismiss) private var dismiss
    
    @State private var title = ""
    @State private var description = ""
    @State private var category: PromptCategory = .general
    @State private var content = ""
    @State private var variables: [PromptVariable] = []
    @State private var tags = ""
    @State private var version = "1.0"
    
    var body: some View {
        VStack(spacing: 0) {
            // Header
            HStack {
                Text(template == nil ? "New Template" : "Edit Template")
                    .font(.title2)
                    .bold()
                
                Spacer()
                
                Button("Cancel") {
                    dismiss()
                }
                .buttonStyle(.bordered)
                
                Button("Save") {
                    saveTemplate()
                }
                .buttonStyle(.borderedProminent)
                .disabled(title.isEmpty || content.isEmpty)
            }
            .padding()
            
            Divider()
            
            // Form
            Form {
                Section("Basic Information") {
                    TextField("Title", text: $title)
                    TextField("Description", text: $description)
                    Picker("Category", selection: $category) {
                        ForEach(PromptCategory.allCases, id: \.self) { cat in
                            Label(cat.rawValue, systemImage: cat.icon)
                                .tag(cat)
                        }
                    }
                    TextField("Tags (comma separated)", text: $tags)
                    TextField("Version", text: $version)
                }
                
                Section("Template Content") {
                    TextEditor(text: $content)
                        .font(.system(size: 12, design: .monospaced))
                        .frame(minHeight: 200)
                }
                
                Section("Variables") {
                    ForEach(variables) { variable in
                        HStack {
                            Text(variable.name)
                            Spacer()
                            Text(variable.type.rawValue)
                                .foregroundColor(.secondary)
                        }
                    }
                    
                    Button("Add Variable") {
                        // Show variable editor
                    }
                }
            }
            .formStyle(.grouped)
        }
        .frame(width: 600, height: 500)
        .onAppear {
            if let template = template {
                title = template.title
                description = template.description
                category = template.category
                content = template.content
                variables = template.variables
                tags = template.tags.joined(separator: ", ")
                version = template.version
            }
        }
    }
    
    private func saveTemplate() {
        let newTemplate = PromptTemplate(
            id: template?.id ?? UUID(),
            title: title,
            description: description,
            category: category,
            content: content,
            variables: variables,
            tags: tags.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) },
            version: version
        )
        
        libraryManager.saveTemplate(newTemplate)
        dismiss()
    }
}

// Prompt chain builder
struct PromptChainBuilder: View {
    @ObservedObject var libraryManager: PromptLibraryManager
    @Environment(\.dismiss) private var dismiss
    
    var body: some View {
        VStack {
            Text("Prompt Chain Builder")
                .font(.title)
            
            // Chain building interface
            
            HStack {
                Button("Cancel") {
                    dismiss()
                }
                
                Spacer()
                
                Button("Save Chain") {
                    // Save chain
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
            }
            .padding()
        }
        .frame(width: 800, height: 600)
    }
}

extension Notification.Name {
    static let usePromptTemplate = Notification.Name("usePromptTemplate")
}