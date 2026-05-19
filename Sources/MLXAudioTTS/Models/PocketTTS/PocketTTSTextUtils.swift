import Foundation

protocol PocketTTSTextTokenizing {
    func encode(_ text: String) -> [Int]
    func decode(_ ids: [Int]) -> String
}

extension PocketTTSSentencePieceTokenizer: PocketTTSTextTokenizing {}

public enum PocketTTSTextUtils {
    public static func prepareTextPrompt(_ text: String) throws -> (String, Int) {
        var t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty {
            throw NSError(domain: "PocketTTSTextUtils", code: 1, userInfo: [NSLocalizedDescriptionKey: "Text prompt cannot be empty"])
        }
        t = t.replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
            .replacingOccurrences(of: "  ", with: " ")

        let wordCount = t.split(separator: " ").count
        let framesAfterEosGuess = wordCount <= 4 ? 3 : 1

        if let first = t.first, !first.isUppercase {
            t = first.uppercased() + t.dropFirst()
        }
        if let last = t.last, last.isLetter || last.isNumber {
            t += "."
        }
        if t.split(separator: " ").count < 5 {
            t = String(repeating: " ", count: 8) + t
        }
        return (t, framesAfterEosGuess)
    }

    public static func splitIntoBestSentences(
        _ tokenizer: PocketTTSSentencePieceTokenizer,
        _ textToGenerate: String
    ) throws -> [String] {
        try splitIntoBestSentences(tokenizer, textToGenerate, maxTokens: 50)
    }

    static func splitIntoBestSentences(
        _ tokenizer: some PocketTTSTextTokenizing,
        _ textToGenerate: String,
        maxTokens: Int
    ) throws -> [String] {
        let (prepared, _) = try prepareTextPrompt(textToGenerate)
        let cleaned = prepared.trimmingCharacters(in: .whitespaces)

        let tokens = tokenizer.encode(cleaned)
        let endTokens = boundaryTokens(from: tokenizer.encode(".!...?"))
        guard !tokens.isEmpty else { return [cleaned] }

        let sentenceIndices = boundaryIndices(in: tokens, boundaryTokens: endTokens)
        let sentenceChunks = segments(from: tokens, boundaries: sentenceIndices, tokenizer: tokenizer)
        let fallbackTokens = boundaryTokens(from: tokenizer.encode(",;:"))
        let refinedChunks = sentenceChunks.flatMap { count, text in
            guard count > maxTokens else {
                return [(count: count, text: text)]
            }

            let subTokens = tokenizer.encode(text.trimmingCharacters(in: .whitespaces))
            let subIndices = boundaryIndices(in: subTokens, boundaryTokens: fallbackTokens)
            let subChunks = segments(from: subTokens, boundaries: subIndices, tokenizer: tokenizer)
            return subChunks.count > 1 ? subChunks : [(count: count, text: text)]
        }

        var chunks: [String] = []
        var current = ""
        var currentCount = 0
        for (count, text) in refinedChunks {
            if current.isEmpty {
                current = text
                currentCount = count
                continue
            }
            if currentCount + count > maxTokens {
                chunks.append(current.trimmingCharacters(in: .whitespaces))
                current = text
                currentCount = count
            } else {
                current += " " + text
                currentCount += count
            }
        }
        if !current.isEmpty {
            chunks.append(current.trimmingCharacters(in: .whitespaces))
        }
        return chunks
    }

    private static func boundaryTokens(from tokens: [Int]) -> Set<Int> {
        Set(tokens.dropFirst())
    }

    private static func boundaryIndices(in tokens: [Int], boundaryTokens: Set<Int>) -> [Int] {
        var indices: [Int] = [0]
        var previousWasBoundary = false
        for (idx, token) in tokens.enumerated() {
            if boundaryTokens.contains(token) {
                previousWasBoundary = true
            } else {
                if previousWasBoundary {
                    indices.append(idx)
                }
                previousWasBoundary = false
            }
        }
        indices.append(tokens.count)
        return indices
    }

    private static func segments(
        from tokens: [Int],
        boundaries: [Int],
        tokenizer: some PocketTTSTextTokenizing
    ) -> [(count: Int, text: String)] {
        var result: [(count: Int, text: String)] = []
        for i in 0..<(boundaries.count - 1) {
            let start = boundaries[i]
            let end = boundaries[i + 1]
            let slice = Array(tokens[start..<end])
            result.append((end - start, tokenizer.decode(slice)))
        }
        return result
    }
}
