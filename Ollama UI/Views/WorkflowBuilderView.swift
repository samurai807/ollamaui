//
//  WorkflowBuilderView.swift
//  Ollama UI
//
//  Created by Yongbin Lin on 12/27/24.
//

import SwiftUI

// Basic workflow builder interface
struct WorkflowBuilderView: View {
    @State private var workflows: [Workflow] = []
    @State private var selectedWorkflow: Workflow?
    @State private var showingNewWorkflowSheet = false
    @State private var showingWorkflowEditor = false
    
    var body: some View {
        NavigationSplitView {
            // Workflow list sidebar
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    Text("Workflows")
                        .font(.title2)
                        .fontWeight(.bold)
                    
                    Spacer()
                    
                    Button(action: { showingNewWorkflowSheet.toggle() }) {
                        Image(systemName: "plus.circle.fill")
                            .font(.title2)
                    }
                    .buttonStyle(.plain)
                }
                .padding()
                
                List(workflows, selection: $selectedWorkflow) { workflow in
                    WorkflowRowView(workflow: workflow)
                        .tag(workflow)
                }
                .listStyle(.sidebar)
            }
            .frame(minWidth: 250)
        } detail: {
            // Workflow detail/editor
            if let workflow = selectedWorkflow {
                WorkflowDetailView(workflow: workflow) {
                    selectedWorkflow = workflow
                    showingWorkflowEditor = true
                }
            } else {
                WorkflowEmptyStateView {
                    showingNewWorkflowSheet = true
                }
            }
        }
        .navigationTitle("Workflow Builder")
        .sheet(isPresented: $showingNewWorkflowSheet) {
            NewWorkflowSheet { workflow in
                workflows.append(workflow)
                selectedWorkflow = workflow
            }
        }
        .sheet(isPresented: $showingWorkflowEditor) {
            if let workflow = selectedWorkflow {
                WorkflowEditorSheet(workflow: workflow) { updatedWorkflow in
                    if let index = workflows.firstIndex(where: { $0.id == updatedWorkflow.id }) {
                        workflows[index] = updatedWorkflow
                        selectedWorkflow = updatedWorkflow
                    }
                }
            }
        }
        .onAppear {
            loadSampleWorkflows()
        }
    }
    
    private func loadSampleWorkflows() {
        // Load some sample workflows for demonstration
        workflows = [
            Workflow(
                name: "Content Generation",
                description: "Generate blog content with outline, draft, and review steps",
                steps: [
                    WorkflowStep(name: "Create Outline", prompt: "Create an outline for: {topic}"),
                    WorkflowStep(name: "Write Draft", prompt: "Write a blog post based on this outline: {previous_output}"),
                    WorkflowStep(name: "Review & Edit", prompt: "Review and improve this blog post: {previous_output}")
                ]
            ),
            Workflow(
                name: "Code Review",
                description: "Automated code review process",
                steps: [
                    WorkflowStep(name: "Analyze Code", prompt: "Analyze this code for potential issues: {code}"),
                    WorkflowStep(name: "Suggest Improvements", prompt: "Suggest improvements for: {previous_output}"),
                    WorkflowStep(name: "Generate Tests", prompt: "Generate unit tests for the analyzed code")
                ]
            )
        ]
    }
}

// Workflow data models
struct Workflow: Identifiable, Hashable {
    let id = UUID()
    var name: String
    var description: String
    var steps: [WorkflowStep]
    var isEnabled: Bool = true
    var createdAt: Date = Date()
    
    func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }
    
    static func == (lhs: Workflow, rhs: Workflow) -> Bool {
        lhs.id == rhs.id
    }
}

struct WorkflowStep: Identifiable {
    let id = UUID()
    var name: String
    var prompt: String
    var isEnabled: Bool = true
    var model: String = ""
    var temperature: Double = 0.7
}

// Workflow row in sidebar
struct WorkflowRowView: View {
    let workflow: Workflow
    
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Image(systemName: "flowchart")
                    .foregroundColor(.blue)
                
                Text(workflow.name)
                    .font(.headline)
                    .lineLimit(1)
                
                Spacer()
                
                if !workflow.isEnabled {
                    Image(systemName: "pause.circle")
                        .foregroundColor(.orange)
                        .font(.caption)
                }
            }
            
            Text(workflow.description)
                .font(.caption)
                .foregroundColor(.secondary)
                .lineLimit(2)
            
            Text("\(workflow.steps.count) steps")
                .font(.caption2)
                .foregroundColor(.secondary)
        }
        .padding(.vertical, 4)
    }
}

// Workflow detail view
struct WorkflowDetailView: View {
    let workflow: Workflow
    let onEdit: () -> Void
    
    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            // Header
            HStack {
                VStack(alignment: .leading, spacing: 8) {
                    Text(workflow.name)
                        .font(.title)
                        .fontWeight(.bold)
                    
                    Text(workflow.description)
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                }
                
                Spacer()
                
                Button("Edit Workflow", action: onEdit)
                    .buttonStyle(.borderedProminent)
                
                Button("Run Workflow") {
                    // TODO: Implement workflow execution
                }
                .buttonStyle(.bordered)
            }
            .padding()
            
            Divider()
            
            // Steps list
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("Workflow Steps")
                        .font(.headline)
                        .padding(.horizontal)
                    
                    ForEach(Array(workflow.steps.enumerated()), id: \.element.id) { index, step in
                        WorkflowStepCard(step: step, stepNumber: index + 1)
                            .padding(.horizontal)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

// Individual workflow step card
struct WorkflowStepCard: View {
    let step: WorkflowStep
    let stepNumber: Int
    
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("\(stepNumber)")
                    .font(.caption)
                    .fontWeight(.bold)
                    .foregroundColor(.white)
                    .frame(width: 24, height: 24)
                    .background(Color.blue, in: Circle())
                
                Text(step.name)
                    .font(.headline)
                
                Spacer()
                
                if !step.isEnabled {
                    Text("Disabled")
                        .font(.caption)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Color.orange.opacity(0.2))
                        .foregroundColor(.orange)
                        .cornerRadius(4)
                }
            }
            
            Text(step.prompt)
                .font(.body)
                .padding()
                .background(Color.gray.opacity(0.1))
                .cornerRadius(8)
            
            HStack {
                if !step.model.isEmpty {
                    Label(step.model, systemImage: "brain")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                
                Spacer()
                
                Text("Temp: \(step.temperature, specifier: "%.1f")")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
        }
        .padding()
        .background(Color.gray.opacity(0.05))
        .cornerRadius(12)
    }
}

// Empty state view
struct WorkflowEmptyStateView: View {
    let onCreateWorkflow: () -> Void
    
    var body: some View {
        VStack(spacing: 20) {
            Image(systemName: "flowchart")
                .font(.system(size: 60))
                .foregroundColor(.gray)
            
            Text("No Workflow Selected")
                .font(.title2)
                .fontWeight(.medium)
            
            Text("Create or select a workflow to get started with automation")
                .font(.body)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
            
            Button("Create New Workflow", action: onCreateWorkflow)
                .buttonStyle(.borderedProminent)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding()
    }
}

// New workflow creation sheet
struct NewWorkflowSheet: View {
    @Environment(\.dismiss) private var dismiss
    let onCreate: (Workflow) -> Void
    
    @State private var name = ""
    @State private var description = ""
    
    var body: some View {
        NavigationView {
            Form {
                Section("Workflow Details") {
                    TextField("Workflow Name", text: $name)
                    TextField("Description", text: $description, axis: .vertical)
                        .lineLimit(3...6)
                }
            }
            .padding()
            .navigationTitle("New Workflow")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        dismiss()
                    }
                }
                
                ToolbarItem(placement: .confirmationAction) {
                    Button("Create") {
                        let workflow = Workflow(
                            name: name.isEmpty ? "Untitled Workflow" : name,
                            description: description,
                            steps: [
                                WorkflowStep(name: "Step 1", prompt: "Enter your first prompt here...")
                            ]
                        )
                        onCreate(workflow)
                        dismiss()
                    }
                    .disabled(name.isEmpty)
                }
            }
        }
        .frame(minWidth: 400, minHeight: 300)
    }
}

// Workflow editor sheet (placeholder)
struct WorkflowEditorSheet: View {
    @Environment(\.dismiss) private var dismiss
    let workflow: Workflow
    let onSave: (Workflow) -> Void
    
    @State private var editingWorkflow: Workflow
    
    init(workflow: Workflow, onSave: @escaping (Workflow) -> Void) {
        self.workflow = workflow
        self.onSave = onSave
        self._editingWorkflow = State(initialValue: workflow)
    }
    
    var body: some View {
        NavigationView {
            VStack {
                Text("Workflow Editor")
                    .font(.title)
                
                Text("Advanced workflow editing will be implemented here")
                    .foregroundColor(.secondary)
                
                Spacer()
            }
            .padding()
            .navigationTitle("Edit \(workflow.name)")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        dismiss()
                    }
                }
                
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        onSave(editingWorkflow)
                        dismiss()
                    }
                }
            }
        }
        .frame(minWidth: 600, minHeight: 500)
    }
}