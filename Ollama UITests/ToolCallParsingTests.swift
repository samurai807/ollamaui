//
//  ToolCallParsingTests.swift
//  Ollama UITests
//
//  Created by OpenAI on 1/2/26.
//

import Testing
@testable import Ollama_UI

struct ToolCallParsingTests {

    @Test func parsesToolCallWithMultilineContent() {
        let response = #"""
        ```tool_call
        {
          "tool": "write_file",
          "arguments": {
            "path": "styles.css",
            "content": "body {\ncolor: #333;\n}\n"
          }
        }
        ```
        """#

        let calls = ParsedToolCall.parseFromResponse(response)
        #expect(calls.count == 1)

        guard let call = calls.first else {
            #expect(false, "Expected to parse a tool call")
            return
        }

        #expect(call.tool == "write_file")
        #expect(call.arguments["path"] as? String == "styles.css")

        let content = call.arguments["content"] as? String
        #expect(content?.contains("body {") == true)
        #expect(content?.contains("\ncolor: #333;") == true)
    }
}
