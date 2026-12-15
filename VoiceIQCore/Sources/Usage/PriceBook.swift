import Foundation

/// Token prices, USD per one million tokens. The AssemblyAI LLM Gateway
/// charges the providers' list prices (llm-gateway.assemblyai.com/v1/models,
/// read 2026-11-28: gpt-6-luna $0.10 in, $0.01 cached, $0.50 out), so its
/// rows, labelled `assemblyai/<model>`, price from the same table. Speech on
/// AssemblyAI is billed per hour and booked with its cost
/// (`TokenUsage.reportedCostUSD`). The Gemini rows price what builds before
/// 0.8.0 booked.
///
/// Models are matched by prefix, longest first, so a dated suffix
/// (`-preview-09-2026`) still resolves.
public struct ModelPrice: Equatable, Sendable {
    public var textIn: Double
    public var audioIn: Double
    public var imageIn: Double
    public var cachedIn: Double
    public var textOut: Double
    public var audioOut: Double

    public init(textIn: Double, audioIn: Double? = nil, imageIn: Double? = nil,
                cachedIn: Double = 0, textOut: Double, audioOut: Double? = nil) {
        self.textIn = textIn
        self.audioIn = audioIn ?? textIn
        self.imageIn = imageIn ?? textIn
        self.cachedIn = cachedIn
        self.textOut = textOut
        self.audioOut = audioOut ?? textOut
    }

    public func cost(_ usage: TokenUsage) -> Double {
        let perMillion = Double(usage.textIn) * textIn
            + Double(usage.audioIn) * audioIn
            + Double(usage.imageIn) * imageIn
            + Double(usage.cachedIn) * cachedIn
            + (Double(usage.cacheWrite5m) * 0.25 + Double(usage.cacheWrite1h)) * textIn
            + Double(usage.textOut + usage.thoughtOut) * textOut
            + Double(usage.audioOut) * audioOut
        return perMillion / 1_000_000
    }
}

public enum PriceBook {
    /// Gemini 3.8 Flash doubles on 2027-01-01 per the pricing page.
    static let flash38Increase = Calendar(identifier: .gregorian)
        .date(from: DateComponents(timeZone: TimeZone(identifier: "UTC"), year: 2027, month: 1, day: 1))!

    static func prices(at date: Date) -> [(prefix: String, price: ModelPrice)] {
        let late = date >= flash38Increase
        return [
            ("gemini-3.8-flash", late
                ? ModelPrice(textIn: 1.50, cachedIn: 0.15, textOut: 7.50)
                : ModelPrice(textIn: 0.75, cachedIn: 0.075, textOut: 3.75)),
            // Gemini Transcribe 1, read 2026-12-11: 25 audio tokens a second.
            ("gemini-transcribe-1", ModelPrice(textIn: 1.25, audioIn: GeminiPrices.transcribeAudioIn,
                                               textOut: GeminiPrices.transcribeTextOut)),
            (GeminiLiveTranscription.model, ModelPrice(textIn: 2.50, audioIn: 2.50, textOut: 15.00)),
            ("gemini-3.5-transcribe-live", ModelPrice(textIn: 3.50, audioIn: 3.50, textOut: 21.00)),
            ("gemini-3.5-transcribe", ModelPrice(textIn: 2.00, audioIn: 2.00, textOut: 12.00)),
            ("gemini-3.5-flash-lite", ModelPrice(textIn: 0.30, cachedIn: 0.03, textOut: 2.50)), // LLM Gateway, 2026-11-28
            ("gemini-3.1-flash-lite", ModelPrice(textIn: 0.25, audioIn: 0.50, cachedIn: 0.025, textOut: 1.50)),
            ("gemini-3-flash", ModelPrice(textIn: 0.50, audioIn: 1.00, cachedIn: 0.05, textOut: 3.00)),
            ("gemini-2.5-flash-lite", ModelPrice(textIn: 0.10, audioIn: 0.30, textOut: 0.40)),
            ("gemini-2.5-flash", ModelPrice(textIn: 0.30, audioIn: 1.00, cachedIn: 0.03, textOut: 2.50)),
            // developers.openai.com/api/docs/pricing, Standard, copied 2026-09-28.
            ("gpt-6.1-terra", ModelPrice(textIn: 1.00, cachedIn: 0.05, textOut: 5.00)), // copied 2026-10-27
            ("gpt-6-astra", ModelPrice(textIn: 10.00, cachedIn: 1.00, textOut: 50.00)), // copied 2026-10-21
            ("gpt-6-luna", ModelPrice(textIn: 0.10, cachedIn: 0.01, textOut: 0.50)),
            ("gpt-6-sol", ModelPrice(textIn: 2.00, cachedIn: 0.20, textOut: 10.00)),
            ("gpt-4o-transcribe-diarize", ModelPrice(textIn: 2.50, audioIn: 2.50, textOut: 10.00)),
            // platform.claude.com/docs/en/about-claude/pricing, Standard, copied
            // 2026-10-29, rechecked 2026-10-30. Haiku 5.5 is the price for
            // prompts up to 100k tokens; cache reads are 0.1x input on Haiku
            // and 0.05x on Sonnet and Opus. Writes are 1.25x (5 min) or 2x
            // (1 hour) input on all three; `cost` adds that surcharge.
            ("claude-haiku-5-5", ModelPrice(textIn: 0.10, cachedIn: 0.01, textOut: 0.50)),
            ("claude-sonnet-5-5", ModelPrice(textIn: 2.00, cachedIn: 0.10, textOut: 10.00)),
            ("claude-opus-5-5", ModelPrice(textIn: 4.00, cachedIn: 0.20, textOut: 20.00)),
        ]
    }

    /// Transcription models billed per audio minute, USD. None is called
    /// since 0.7.12; these price rows booked by older builds.
    static let perMinute: [(prefix: String, price: Double)] = [
        ("gpt-live-transcribe", 0.017),
        ("gpt-transcribe", 0.0045),
        ("gpt-4o-mini-transcribe", 0.003),
        ("gpt-4o-transcribe", 0.006),
        ("whisper-1", 0.006),
        // ElevenLabs, elevenlabs.io/pricing/api (copied 2026-11-12): the same
        // rate on every plan, hours included in a plan not subtracted.
        ("scribe_v3", 0.20 / 60),
        ("scribe_v3_live", 0.22 / 60),
        ("scribe_v2_realtime", 0.22 / 60),
        ("scribe_v2", 0.20 / 60),
    ]

    public static func perMinutePrice(for model: String) -> Double? {
        let id = model.lowercased().split(separator: "/").last.map(String.init) ?? model.lowercased()
        return perMinute.filter { id.hasPrefix($0.prefix) }.max { $0.prefix.count < $1.prefix.count }?.price
    }

    /// Price for a model ID, or nil when the pricing page has no entry.
    public static func price(for model: String, at date: Date = Date()) -> ModelPrice? {
        // Rows are labelled `assemblyai/<id>`, and those booked through the
        // removed gateways `google/<id>`; the list price is the same.
        let id = model.lowercased().split(separator: "/").last.map(String.init) ?? model.lowercased()
        return prices(at: date)
            .filter { id.hasPrefix($0.prefix) }
            .max { $0.prefix.count < $1.prefix.count }?
            .price
    }

    /// Cost in USD, or nil for a model with no price entry.
    public static func cost(model: String, usage: TokenUsage, at date: Date = Date()) -> Double? {
        price(for: model, at: date)?.cost(usage)
    }
}
