//
//  MarkdownTestView.swift
//  Ollama UI
//
//  Created for testing enhanced markdown rendering
//

import SwiftUI

struct MarkdownTestView: View {
    let sampleMarkdown = """
    I'm sorry, but I don't have access to live data, so I can't give you the current weather.
    The best way to find out is to:
    
    1. **Check a trusted weather website** – e.g., the National Weather Service (weather.gov), Weather.com, AccuWeather, or your local meteorological agency.
    2. **Use a weather app** – most smartphones come with a built-in weather app, or you can download one like Weather Underground or The Weather Channel.
    3. **Ask a voice assistant** – if you have Siri, Google Assistant, Alexa, or Cortana, just say "What's the weather today?" and it'll pull up the latest forecast.
    4. **Search online** – simply type "weather today" followed by your city or ZIP code into a search engine.
    
    If you let me know your city or ZIP code, I can give you a general idea of what to expect based on typical patterns for this time of year (e.g., "In mid-September, the average temperature in Seattle is around 65°F with a chance of rain"). Let me know if you'd like that!
    
    ## Code Example
    
    Here's how you might check weather programmatically:
    
    ```swift
    func fetchWeather(for city: String) async throws -> Weather {
        let url = URL(string: "https://api.weather.com/v1/city/\\(city)")!
        let (data, _) = try await URLSession.shared.data(from: url)
        return try JSONDecoder().decode(Weather.self, from: data)
    }
    ```
    
    ### Features
    
    - **Bold text** for emphasis
    - *Italic text* for subtle emphasis  
    - `Inline code` for technical terms
    - Numbered and bulleted lists
    - Code blocks with syntax highlighting
    
    > This is a blockquote that can be used for important notes or quotes.
    
    That's all for the markdown demo!
    """
    
    var body: some View {
        VStack {
            Text("Enhanced Markdown Rendering Test")
                .font(.title)
                .padding()
            
            Divider()
            
            MarkdownView(markdown: sampleMarkdown)
                .padding()
            
            Spacer()
        }
        .frame(minWidth: 600, minHeight: 500)
    }
}

#Preview {
    MarkdownTestView()
}