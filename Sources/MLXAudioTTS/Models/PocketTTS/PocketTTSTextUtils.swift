import Foundation

protocol PocketTTSTextTokenizing {
    func encode(_ text: String) -> [Int]
    func decode(_ ids: [Int]) -> String
}

extension PocketTTSSentencePieceTokenizer: PocketTTSTextTokenizing {}

public enum PocketTTSTextChunkingStrategy: Equatable, Sendable {
    case bestEffort(maxTokens: Int)
    case sentence(maxTokens: Int)

    var maxTokens: Int {
        switch self {
        case .bestEffort(let maxTokens), .sentence(let maxTokens):
            max(1, maxTokens)
        }
    }
}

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
        try splitTextChunks(
            tokenizer,
            textToGenerate,
            strategy: .bestEffort(maxTokens: 50)
        )
    }

    public static func splitTextChunks(
        _ tokenizer: PocketTTSSentencePieceTokenizer,
        _ textToGenerate: String,
        strategy: PocketTTSTextChunkingStrategy = .bestEffort(maxTokens: 50)
    ) throws -> [String] {
        try splitTextChunks(
            tokenizer: tokenizer,
            textToGenerate: textToGenerate,
            strategy: strategy
        )
    }

    static func splitIntoBestSentences(
        _ tokenizer: some PocketTTSTextTokenizing,
        _ textToGenerate: String,
        maxTokens: Int
    ) throws -> [String] {
        try splitTextChunks(
            tokenizer: tokenizer,
            textToGenerate: textToGenerate,
            strategy: .bestEffort(maxTokens: maxTokens)
        )
    }

    static func splitTextChunks(
        tokenizer: some PocketTTSTextTokenizing,
        textToGenerate: String,
        strategy: PocketTTSTextChunkingStrategy = .bestEffort(maxTokens: 50)
    ) throws -> [String] {
        let maxTokens = strategy.maxTokens
        let (prepared, _) = try prepareTextPrompt(textToGenerate)
        let cleaned = prepared.trimmingCharacters(in: .whitespaces)

        let tokens = tokenizer.encode(cleaned)
        let endTokens = boundaryTokens(from: tokenizer.encode(".!...?"))
        guard !tokens.isEmpty else { return [cleaned] }

        let sentenceIndices = boundaryIndices(in: tokens, boundaryTokens: endTokens)
        let sentenceChunks = segments(from: tokens, boundaries: sentenceIndices, tokenizer: tokenizer)
        let fallbackTokens = boundaryTokens(from: tokenizer.encode(",;:"))
        let refinedChunks = sentenceChunks.flatMap { chunk in
            splitOversizedChunk(
                chunk,
                tokenizer: tokenizer,
                fallbackTokens: fallbackTokens,
                maxTokens: maxTokens
            )
        }

        switch strategy {
        case .bestEffort:
            return combineBestEffort(refinedChunks, maxTokens: maxTokens)
        case .sentence:
            return refinedChunks.compactMap { chunk in
                let text = chunk.text.trimmingCharacters(in: .whitespaces)
                return text.isEmpty ? nil : text
            }
        }
    }

    private static func combineBestEffort(
        _ refinedChunks: [(count: Int, text: String)],
        maxTokens: Int
    ) -> [String] {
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

    private static func splitOversizedChunk(
        _ chunk: (count: Int, text: String),
        tokenizer: some PocketTTSTextTokenizing,
        fallbackTokens: Set<Int>,
        maxTokens: Int
    ) -> [(count: Int, text: String)] {
        guard chunk.count > maxTokens else {
            return [chunk]
        }

        let subTokens = tokenizer.encode(chunk.text.trimmingCharacters(in: .whitespaces))
        let subIndices = boundaryIndices(in: subTokens, boundaryTokens: fallbackTokens)
        let subChunks = segments(from: subTokens, boundaries: subIndices, tokenizer: tokenizer)
        let candidates = subChunks.count > 1 ? subChunks : [chunk]

        return candidates.flatMap { candidate in
            guard candidate.count > maxTokens else {
                return [candidate]
            }

            let tokens = tokenizer.encode(candidate.text.trimmingCharacters(in: .whitespaces))
            return tokenWindows(from: tokens, maxTokens: maxTokens, tokenizer: tokenizer)
        }
    }

    private static func tokenWindows(
        from tokens: [Int],
        maxTokens: Int,
        tokenizer: some PocketTTSTextTokenizing
    ) -> [(count: Int, text: String)] {
        guard tokens.isEmpty == false else { return [] }

        var chunks: [(count: Int, text: String)] = []
        var start = tokens.startIndex
        while start < tokens.endIndex {
            let end = min(start + maxTokens, tokens.endIndex)
            let slice = Array(tokens[start..<end])
            let text = tokenizer.decode(slice).trimmingCharacters(in: .whitespaces)
            if text.isEmpty == false {
                chunks.append((count: end - start, text: text))
            }
            start = end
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
