import Foundation

/// High-performance search indexing and relevance scoring for installed applications.
nonisolated enum ApplicationSearchIndex {
    static func keys(name: String, bundleIdentifier: String?) -> [ApplicationSearchKey] {
        let spacedName = normalize(name, keepingSpaces: true)
        let compactName = compactWhitespace(spacedName)

        var keys: [ApplicationSearchKey] = []
        keys.reserveCapacity(7)

        keys.append(ApplicationSearchKey(text: compactName, weight: 0))
        keys.append(ApplicationSearchKey(text: spacedName, weight: 10))
        keys.append(ApplicationSearchKey(text: initials(for: spacedName), weight: 30))

        // Skip expensive ICU mandarinToLatin transform for pure ASCII names.
        if !isPureASCII(name) {
            let spacedPinyin = normalize(pinyinSearchText(for: name), keepingSpaces: true)
            let compactPinyin = compactWhitespace(spacedPinyin)
            keys.append(ApplicationSearchKey(text: compactPinyin, weight: 20))
            keys.append(ApplicationSearchKey(text: spacedPinyin, weight: 25))
            keys.append(ApplicationSearchKey(text: initials(for: spacedPinyin), weight: 35))
        }

        if let bundleIdentifier, !bundleIdentifier.isEmpty {
            keys.append(ApplicationSearchKey(text: normalize(bundleIdentifier), weight: 60))
        }

        keys.sort { $0.weight < $1.weight }

        var seen: Set<String> = []
        seen.reserveCapacity(keys.count)
        return keys.filter { !$0.text.isEmpty && seen.insert($0.text).inserted }
    }

    static func normalize(_ text: String, keepingSpaces: Bool = false) -> String {
        guard !text.isEmpty else { return "" }

        // Fast path for pure ASCII strings (avoids CFString folding and CharacterSet lookups).
        if isPureASCII(text) {
            return normalizeASCII(text, keepingSpaces: keepingSpaces)
        }

        let folded = text.folding(
            options: [.diacriticInsensitive, .caseInsensitive, .widthInsensitive],
            locale: .current
        )
        var result = String.UnicodeScalarView()
        result.reserveCapacity(folded.unicodeScalars.count)

        var previousWasSpace = true
        for scalar in folded.unicodeScalars {
            if CharacterSet.alphanumerics.contains(scalar) {
                result.append(scalar)
                previousWasSpace = false
            } else if keepingSpaces, !previousWasSpace {
                result.append(" ")
                previousWasSpace = true
            }
        }

        if keepingSpaces, result.last == " " {
            result.removeLast()
        }

        return String(result)
    }

    private static func normalizeASCII(_ text: String, keepingSpaces: Bool) -> String {
        var bytes: [UInt8] = []
        bytes.reserveCapacity(text.utf8.count)
        var previousWasSpace = true

        for byte in text.utf8 {
            if byte >= 65 && byte <= 90 { // A-Z -> a-z
                bytes.append(byte + 32)
                previousWasSpace = false
            } else if (byte >= 97 && byte <= 122) || (byte >= 48 && byte <= 57) { // a-z, 0-9
                bytes.append(byte)
                previousWasSpace = false
            } else if keepingSpaces, !previousWasSpace {
                bytes.append(32) // ' '
                previousWasSpace = true
            }
        }

        if keepingSpaces, bytes.last == 32 {
            bytes.removeLast()
        }

        return String(decoding: bytes, as: UTF8.self)
    }

    private static func isPureASCII(_ text: String) -> Bool {
        text.utf8.allSatisfy { $0 < 128 }
    }

    private static func compactWhitespace(_ text: String) -> String {
        guard text.utf8.contains(32) else { return text }
        var bytes: [UInt8] = []
        bytes.reserveCapacity(text.utf8.count)
        for byte in text.utf8 where byte != 32 {
            bytes.append(byte)
        }
        return String(decoding: bytes, as: UTF8.self)
    }

    private static func pinyinSearchText(for text: String) -> String {
        text
            .applyingTransform(.mandarinToLatin, reverse: false)?
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
            ?? text
    }

    private static func initials(for text: String) -> String {
        guard !text.isEmpty else { return "" }
        var result = String.UnicodeScalarView()
        var atWordStart = true

        for scalar in text.unicodeScalars {
            if scalar == " " {
                atWordStart = true
            } else if atWordStart {
                result.append(scalar)
                atWordStart = false
            }
        }

        return String(result)
    }
}

nonisolated enum ApplicationSearchMatcher {
    static func filter(
        _ applications: [InstalledApplication],
        normalizedQuery: String
    ) -> [InstalledApplication] {
        guard !normalizedQuery.isEmpty else { return applications }

        var scored: [(index: Int, application: InstalledApplication, score: Int)] = []
        scored.reserveCapacity(min(applications.count, 32))

        for (index, application) in applications.enumerated() {
            if let score = score(application, normalizedQuery: normalizedQuery) {
                scored.append((index, application, score))
            }
        }

        scored.sort { lhs, rhs in
            if lhs.score != rhs.score {
                return lhs.score < rhs.score
            }
            return lhs.index < rhs.index
        }

        return scored.map(\.application)
    }

    static func score(_ application: InstalledApplication, normalizedQuery: String) -> Int? {
        var bestScore: Int?
        for key in searchKeys(for: application) {
            // Early exit: if current bestScore is already lower than this key's minimum possible score.
            if let bestScore, key.weight >= bestScore {
                continue
            }
            guard let score = key.score(for: normalizedQuery) else { continue }
            bestScore = min(bestScore ?? score, score)
        }

        return bestScore
    }

    private static func searchKeys(for application: InstalledApplication) -> [ApplicationSearchKey] {
        if !application.searchKeys.isEmpty {
            return application.searchKeys
        }

        return ApplicationSearchIndex.keys(name: application.name, bundleIdentifier: application.bundleIdentifier)
    }
}

private extension ApplicationSearchKey {
    nonisolated func score(for query: String) -> Int? {
        if text == query {
            return weight
        }

        if text.hasPrefix(query) {
            return weight + 1
        }

        if text.hasWordPrefix(query) {
            return weight + 2
        }

        if let range = text.range(of: query, options: .literal) {
            return weight + 10 + text.distance(from: text.startIndex, to: range.lowerBound)
        }

        if text.isSubsequenceMatch(for: query) {
            return weight + 100
        }

        return nil
    }
}

private extension String {
    /// Zero-allocation check for whether any space-delimited word starts with `query`.
    nonisolated func hasWordPrefix(_ query: String) -> Bool {
        let queryUTF8 = query.utf8
        let queryCount = queryUTF8.count
        guard queryCount > 0 else { return false }

        let bytes = utf8
        var index = bytes.startIndex
        let end = bytes.endIndex

        while index < end {
            // Skip spaces
            while index < end, bytes[index] == 32 {
                bytes.formIndex(after: &index)
            }
            guard index < end else { break }

            // Check if word starting at `index` starts with `queryUTF8`
            var scan = index
            var qIndex = queryUTF8.startIndex
            var matched = true
            while qIndex < queryUTF8.endIndex {
                if scan == end || bytes[scan] == 32 || bytes[scan] != queryUTF8[qIndex] {
                    matched = false
                    break
                }
                bytes.formIndex(after: &scan)
                queryUTF8.formIndex(after: &qIndex)
            }
            if matched {
                return true
            }

            // Advance to next space
            while index < end, bytes[index] != 32 {
                bytes.formIndex(after: &index)
            }
        }

        return false
    }

    nonisolated func isSubsequenceMatch(for query: String) -> Bool {
        let sourceScalars = unicodeScalars
        let queryScalars = query.unicodeScalars
        var sourceIndex = sourceScalars.startIndex
        let sourceEnd = sourceScalars.endIndex

        for queryScalar in queryScalars {
            var found = false
            while sourceIndex < sourceEnd {
                let current = sourceScalars[sourceIndex]
                sourceScalars.formIndex(after: &sourceIndex)
                if current == queryScalar {
                    found = true
                    break
                }
            }
            if !found {
                return false
            }
        }

        return true
    }
}
