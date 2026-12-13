import Foundation

/// Standard USD list prices per million text tokens. Source links, tier and reference choices are
/// documented in docs/product/token-history-pricing.md. Prices are estimates, independent of subscriptions.
public enum TokenHistoryPricing {
    private struct Rate {
        let input: Double
        let output: Double
        init(_ input: Double, _ output: Double) { self.input = input; self.output = output }
        var mean: Double { (input + output) / 2 }
    }

    private static let rates: [String: Rate] = [
        "gpt-6.2-astra": .init(8,40), "gpt-6.2-sol": .init(2,10),
        "gpt-6.1-sol": .init(2,10), "gpt-6.1-terra": .init(1,5),
        "gpt-6-astra": .init(10,50), "gpt-6-sol": .init(2,10), "gpt-6-luna": .init(0.1,0.5),
        "gpt-5.6-sol": .init(5,30), "gpt-5.6-terra": .init(2,12), "gpt-5.6-luna": .init(0.2,1.2),
        "gpt-5.5": .init(5,30), "gpt-5.4": .init(2.5,15), "gpt-5.4-mini": .init(0.75,4.5),
        "gpt-5.3-codex": .init(1.75,14), "gpt-5.2": .init(1.75,14),
        "gemini-4-neon": .init(3,15), "gemini-4-argon": .init(2,10), "gemini-3.8-flash": .init(0.75,3.75),
        "gemini-3.1-pro": .init(2,12), "gemini-2.5-pro": .init(1.25,10),
        "gemini-2.5-flash": .init(0.3,2.5), "gemini-2.5-flash-lite": .init(0.1,0.4),
        "kimi-k3.1-pro": .init(2,10), "kimi-k3": .init(3,15), "kimi-k2.7-code": .init(0.95,4),
        "kimi-k2.6": .init(0.95,4), "kimi-k2.5": .init(0.6,3),
        "deepseek-flash": .init(0.30,1.20), "deepseek-v4-pro": .init(1.32,3.96),
        "composer-2.5": .init(0.5,2.5), "composer-2.5-fast": .init(3,15),
        "grok-4.7": .init(2,6), "grok-4.6": .init(2,6), "grok-4.5": .init(2,6),
        "swe-2.1": .init(2,10), "swe-2": .init(3,15), "swe-2-flash": .init(0.1,0.5),
        "swe-1.6": .init(0.5,2.5), "swe-1.7": .init(0.5,2.5),
        "claude-fable-5-2": .init(8,40), "claude-fable-5-1": .init(10,50),
        "claude-opus-5-5": .init(4,20), "claude-sonnet-5-5": .init(2,10), "claude-sonnet-5": .init(2,10),
        "claude-haiku-5-5": .init(0.1,0.5), "claude-opus-4-7": .init(5,25),
        "claude-opus-4-6": .init(5,25), "claude-opus-4-5": .init(5,25), "claude-opus-4-1": .init(15,75),
        "claude-sonnet-4-6": .init(3,15), "claude-sonnet-4-5": .init(3,15), "claude-haiku-4-5": .init(1,5),
        "minimax-m2.7": .init(0.3,1.2), "minimax-m2.5": .init(0.3,1.2), "big-pickle": .init(0,0)
    ]

    public static func mean(for raw: String?) -> Double? {
        guard var id = raw?.lowercased().split(separator: "/").last.map(String.init) else { return nil }
        id = id.replacingOccurrences(of: " ", with: "-")
        if ["deepseek-v4-flash","deepseek-v4-flash-vision-exp"].contains(id) { id = "deepseek-flash" }
        if id.hasPrefix("claude-") { id = id.replacingOccurrences(of: ".", with: "-") }
        if id.hasPrefix("swe-") {
            for suffix in ["-medium","-high","-xhigh","-max","-low"] where id.hasSuffix(suffix) { id.removeLast(suffix.count); break }
        }
        if id.hasSuffix("-preview") { id.removeLast("-preview".count) }
        if let split = id.lastIndex(of: "-"), id[split...].count == 9, id[id.index(after: split)...].allSatisfy(\.isNumber) {
            id = String(id[..<split])
        }
        return rates[id]?.mean
    }

    // Daily aggregate sources omit the model. Keep their disclosed reference models explicit.
    public static let codexReference = rates["gpt-6.2-sol"]!.mean
    public static let antigravityReference = rates["gemini-4-neon"]!.mean
    public static let dshReference = (rates["deepseek-flash"]!.mean + rates["deepseek-v4-pro"]!.mean) / 2

    public static func estimate(_ tokens: Int64, model: String?) -> Double? {
        guard tokens >= 0 else { return nil }
        return tokens == 0 ? 0 : mean(for: model).map { Double(tokens) / 1_000_000 * $0 }
    }
}
