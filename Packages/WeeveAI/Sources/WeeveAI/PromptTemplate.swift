import Foundation

/// Prompts live as versioned `.md` resources in `Prompts/`, not as string
/// literals in code. That keeps them reviewable in diffs, editable without
/// touching Swift, and testable in isolation.
public struct PromptTemplate: Sendable {
    public let raw: String

    public init(raw: String) {
        self.raw = raw
    }

    public init(resource: String) throws {
        guard let url = Bundle.module.url(forResource: resource, withExtension: "md") else {
            throw PromptError.missingResource(resource)
        }
        raw = try String(contentsOf: url, encoding: .utf8)
    }

    /// Replaces `{{key}}` placeholders. Throws if any placeholder is left
    /// unresolved, so a renamed variable fails loudly in tests instead of
    /// silently shipping a broken prompt.
    public func render(_ values: [String: String]) throws -> String {
        var rendered = raw
        for (key, value) in values {
            rendered = rendered.replacingOccurrences(of: "{{\(key)}}", with: value)
        }
        if let range = rendered.range(of: #"\{\{[a-zA-Z0-9_]+\}\}"#, options: .regularExpression) {
            throw PromptError.unresolvedPlaceholder(String(rendered[range]))
        }
        return rendered
    }
}

public enum PromptError: Error, Equatable {
    case missingResource(String)
    case unresolvedPlaceholder(String)
}
