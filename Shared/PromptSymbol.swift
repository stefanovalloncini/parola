import ParolaCore

extension Prompt {
    /// A built-in prompt's sign in a menu; one you wrote has none of its own.
    var symbol: String {
        switch name {
        case "Action items": "checklist"
        case "Follow-up email", "Email": "envelope"
        case "Highlight key points": "highlighter"
        case "Bullet points": "list.bullet"
        case "Extract questions": "questionmark.bubble"
        case "Extract statistics": "chart.bar"
        case "Identify emotions": "theatermasks"
        case "Split into paragraphs": "paragraphsign"
        case "Generate FAQ": "questionmark.text.page"
        case "Create a mind map": "point.3.connected.trianglepath.dotted"
        case "Cleanup": "wand.and.stars"
        case "Professional tone": "briefcase"
        case "Concise": "rectangle.compress.vertical"
        case "Casual": "face.smiling"
        case "Paraphrase": "arrow.triangle.2.circlepath"
        case "Note": "note.text"
        case "Translate to English", "Translate to Italian": "translate"
        default: "sparkles"
        }
    }
}
