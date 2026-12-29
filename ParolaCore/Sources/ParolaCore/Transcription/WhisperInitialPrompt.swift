import Foundation
import WhisperKit

/// Tokenizes a user-supplied prompt into the format WhisperKit's decoder expects.
/// Returns nil when there's no prompt to tokenize or when the tokenizer isn't ready.
func promptTokens(_ prompt: String?, tokenizer: WhisperTokenizer?) -> [Int]? {
    guard let prompt, let tokenizer else { return nil }
    let trimmed = prompt.trimmingCharacters(in: .whitespaces)
    guard !trimmed.isEmpty else { return nil }
    let tokens = tokenizer.encode(text: " " + trimmed)
        .filter { $0 < tokenizer.specialTokens.specialTokenBegin }
    return tokens.isEmpty ? nil : tokens
}

/// Puts a user prompt on `decoding`. With one, no window may open on a blank, which keeps the model from answering the prompt with nothing.
func applyInitialPrompt(_ prompt: String?, to decoding: inout DecodingOptions, tokenizer: WhisperTokenizer?) {
    guard let tokens = promptTokens(prompt, tokenizer: tokenizer) else { return }
    decoding.promptTokens = tokens
    decoding.usePrefillPrompt = true
    decoding.suppressBlank = true
}
