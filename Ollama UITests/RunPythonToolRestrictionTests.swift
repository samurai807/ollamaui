//
//  RunPythonToolRestrictionTests.swift
//  Ollama UITests
//

import Testing
@testable import Ollama_UI

struct RunPythonToolRestrictionTests {

    @Test func detectsDiscouragedAgentToolUsage() {
        let code = """
from agent_tools import write_file
write_file("tmp.md", "data")
"""
        #expect(RunPythonTool.restrictionReason(for: code) != nil)
    }

    @Test func allowsPureApiCalls() {
        let code = """
import urllib.request
print(urllib.request.urlopen("https://example.com").read())
"""
        #expect(RunPythonTool.restrictionReason(for: code) == nil)
    }
}
