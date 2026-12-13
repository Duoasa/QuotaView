import AppKit
import SwiftUI

private extension NSAttributedString.Key {
    static let islandInlineCode = NSAttributedString.Key("QuotaView.islandInlineCode")
    static let islandCodeBlock = NSAttributedString.Key("QuotaView.islandCodeBlock")
    static let islandBlockQuote = NSAttributedString.Key("QuotaView.islandBlockQuote")
}

private final class IslandMarkdownLayoutManager: NSLayoutManager {
    private static let inlineCodeFill = NSColor(srgbRed: 0.78, green: 0.89, blue: 1.0, alpha: 0.11)
    private static let inlineCodeStroke = NSColor(srgbRed: 0.78, green: 0.89, blue: 1.0, alpha: 0.14)
    private static let codeBlockFill = NSColor(white: 0.075, alpha: 1)
    private static let codeBlockStroke = NSColor(white: 1, alpha: 0.08)
    private static let blockQuoteBar = NSColor(white: 1, alpha: 0.24)

    override func drawBackground(forGlyphRange glyphsToShow: NSRange, at origin: CGPoint) {
        // TextKit paints the selection and marked ranges in this pass, above our fills.
        defer { super.drawBackground(forGlyphRange: glyphsToShow, at: origin) }
        guard let storage = textStorage, glyphsToShow.length > 0 else { return }
        let charRange = characterRange(forGlyphRange: glyphsToShow, actualGlyphRange: nil)
        guard charRange.length > 0 else { return }

        drawCodeBlocks(in: storage, charRange: charRange, visibleGlyphs: glyphsToShow, origin: origin)
        drawBlockQuotes(in: storage, charRange: charRange, visibleGlyphs: glyphsToShow, origin: origin)
        drawInlineCodePills(in: storage, charRange: charRange, visibleGlyphs: glyphsToShow, origin: origin)
    }

    private func drawCodeBlocks(
        in storage: NSTextStorage,
        charRange: NSRange,
        visibleGlyphs: NSRange,
        origin: CGPoint
    ) {
        storage.enumerateAttribute(.islandCodeBlock, in: charRange, options: []) { value, attrRange, _ in
            guard (value as? Bool) == true, attrRange.length > 0 else { return }
            let runGlyphs = glyphRange(forCharacterRange: attrRange, actualCharacterRange: nil)
            let clippedRun = NSIntersectionRange(runGlyphs, visibleGlyphs)
            guard clippedRun.length > 0 else { return }

            var unionRect = NSRect.null
            var containerWidth: CGFloat = 0
            var leftIndent: CGFloat = 0
            if let style = storage.attribute(.paragraphStyle, at: attrRange.location, effectiveRange: nil) as? NSParagraphStyle {
                leftIndent = max(0, style.firstLineHeadIndent - 10)
            }
            enumerateLineFragments(forGlyphRange: clippedRun) { lineRect, usedRect, container, lineGlyphRange, _ in
                containerWidth = container.size.width
                let charIdx = self.characterIndexForGlyph(at: lineGlyphRange.location)
                let style = storage.attribute(.paragraphStyle, at: charIdx, effectiveRange: nil) as? NSParagraphStyle
                let isLastLine = NSMaxRange(lineGlyphRange) >= NSMaxRange(runGlyphs)
                let bottomTrim = isLastLine ? (style?.paragraphSpacing ?? 0) : 0
                let effectiveLine = NSRect(
                    x: lineRect.minX,
                    y: lineRect.minY,
                    width: container.size.width,
                    height: max(usedRect.height, lineRect.height - bottomTrim)
                )
                unionRect = unionRect.isNull ? effectiveLine : unionRect.union(effectiveLine)
            }
            guard !unionRect.isNull, containerWidth > leftIndent + 12 else { return }
            let box = NSRect(
                x: origin.x + leftIndent,
                y: origin.y + max(0, unionRect.minY - 4),
                width: containerWidth - leftIndent,
                height: unionRect.height + 8
            )
            let path = NSBezierPath(roundedRect: box, xRadius: 8, yRadius: 8)
            Self.codeBlockFill.setFill()
            path.fill()
            let strokePath = NSBezierPath(roundedRect: box.insetBy(dx: 0.25, dy: 0.25), xRadius: 7.75, yRadius: 7.75)
            strokePath.lineWidth = 0.5
            Self.codeBlockStroke.setStroke()
            strokePath.stroke()
        }
    }

    private func drawBlockQuotes(
        in storage: NSTextStorage,
        charRange: NSRange,
        visibleGlyphs: NSRange,
        origin: CGPoint
    ) {
        storage.enumerateAttribute(.islandBlockQuote, in: charRange, options: []) { value, attrRange, _ in
            guard (value as? Bool) == true, attrRange.length > 0 else { return }
            let runGlyphs = glyphRange(forCharacterRange: attrRange, actualCharacterRange: nil)
            let clippedRun = NSIntersectionRange(runGlyphs, visibleGlyphs)
            guard clippedRun.length > 0 else { return }

            var minY = CGFloat.greatestFiniteMagnitude
            var maxY: CGFloat = 0
            enumerateLineFragments(forGlyphRange: clippedRun) { lineRect, usedRect, _, lineGlyphRange, _ in
                let charIdx = self.characterIndexForGlyph(at: lineGlyphRange.location)
                let style = storage.attribute(.paragraphStyle, at: charIdx, effectiveRange: nil) as? NSParagraphStyle
                let isLastLine = NSMaxRange(lineGlyphRange) >= NSMaxRange(runGlyphs)
                let bottomTrim = isLastLine ? (style?.paragraphSpacing ?? 0) : 0
                minY = min(minY, lineRect.minY + 1)
                maxY = max(maxY, max(usedRect.maxY, lineRect.maxY - bottomTrim) - 1)
            }
            guard maxY > minY else { return }
            let bar = NSRect(x: origin.x + 2, y: origin.y + minY, width: 2, height: maxY - minY)
            Self.blockQuoteBar.setFill()
            NSBezierPath(roundedRect: bar, xRadius: 1, yRadius: 1).fill()
        }
    }

    private func drawInlineCodePills(
        in storage: NSTextStorage,
        charRange: NSRange,
        visibleGlyphs: NSRange,
        origin: CGPoint
    ) {
        storage.enumerateAttribute(.islandInlineCode, in: charRange, options: []) { value, attrRange, _ in
            guard (value as? Bool) == true, attrRange.length > 0 else { return }
            let runGlyphs = glyphRange(forCharacterRange: attrRange, actualCharacterRange: nil)
            let clippedRun = NSIntersectionRange(runGlyphs, visibleGlyphs)
            guard clippedRun.length > 0 else { return }

            enumerateLineFragments(forGlyphRange: clippedRun) { lineRect, usedRect, container, lineGlyphRange, _ in
                let lineRun = NSIntersectionRange(clippedRun, lineGlyphRange)
                guard lineRun.length > 0 else { return }
                let trimmed = self.trimmedInlineCodeGlyphRange(lineRun, in: storage)
                guard trimmed.length > 0 else { return }

                let glyphRect = self.boundingRect(forGlyphRange: trimmed, in: container)
                let firstGlyphX = lineRect.minX + self.location(forGlyphAt: trimmed.location).x
                let leftX = max(glyphRect.minX, max(usedRect.minX, firstGlyphX))
                let rightX = min(glyphRect.maxX, usedRect.maxX)
                guard rightX > leftX else { return }

                let firstChar = self.characterIndexForGlyph(at: trimmed.location)
                let font = (storage.attribute(.font, at: firstChar, effectiveRange: nil) as? NSFont)
                    ?? NSFont.monospacedSystemFont(ofSize: IslandTaskDetailMetrics.codeFont, weight: .medium)
                let baselineY = lineRect.minY + self.location(forGlyphAt: trimmed.location).y
                let topY = max(lineRect.minY, baselineY - font.ascender - 2.2)
                let bottomY = min(lineRect.maxY, baselineY - font.descender + 2.0)
                guard bottomY > topY else { return }

                let padX: CGFloat = 2.5
                let pillMinX = max(origin.x, origin.x + leftX - padX)
                let pillMaxX = min(origin.x + container.size.width, origin.x + rightX + padX)
                guard pillMaxX > pillMinX else { return }

                let pillRect = NSRect(
                    x: pillMinX,
                    y: origin.y + topY,
                    width: pillMaxX - pillMinX,
                    height: bottomY - topY
                )
                let fillPath = NSBezierPath(roundedRect: pillRect, xRadius: 4, yRadius: 4)
                Self.inlineCodeFill.setFill()
                fillPath.fill()

                let strokePath = NSBezierPath(roundedRect: pillRect.insetBy(dx: 0.25, dy: 0.25), xRadius: 3.75, yRadius: 3.75)
                strokePath.lineWidth = 0.5
                Self.inlineCodeStroke.setStroke()
                strokePath.stroke()
            }
        }
    }

    private func trimmedInlineCodeGlyphRange(_ range: NSRange, in storage: NSTextStorage) -> NSRange {
        let nsString = storage.string as NSString
        var start = range.location
        var end = NSMaxRange(range)
        while start < end {
            let charIdx = characterIndexForGlyph(at: start)
            guard charIdx < nsString.length else { break }
            let scalar = nsString.character(at: charIdx)
            if scalar == 0x20 || scalar == 0x09 || scalar == 0x0A || scalar == 0x0D {
                start += 1
            } else {
                break
            }
        }
        while end > start {
            let charIdx = characterIndexForGlyph(at: end - 1)
            guard charIdx < nsString.length else { break }
            let scalar = nsString.character(at: charIdx)
            if scalar == 0x20 || scalar == 0x09 || scalar == 0x0A || scalar == 0x0D {
                end -= 1
            } else {
                break
            }
        }
        return NSRange(location: start, length: max(0, end - start))
    }
}

// Reuses the public Codex answer verbatim as Markdown input. Parsing and layout
// live in the detail-metrics cache, never in an animation or polling callback.
final class IslandMarkdownResultLayout {
    let text: NSAttributedString
    let height: CGFloat
    let width: CGFloat

    convenience init(source: String, width: CGFloat) {
        self.init(text: Self.render(source), width: width)
    }

    convenience init(plainText: String, width: CGFloat) {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 5
        paragraph.lineBreakMode = .byWordWrapping
        self.init(text: NSAttributedString(string: plainText, attributes: [
            .font: NSFont.systemFont(ofSize: IslandTaskDetailMetrics.bodyFont, weight: .regular),
            .foregroundColor: NSColor(white: 0.72, alpha: 1), .paragraphStyle: paragraph
        ]), width: width)
    }

    private init(text: NSAttributedString, width: CGFloat) {
        self.width = max(40, width)
        self.text = text
        let storage = NSTextStorage(attributedString: text)
        let manager = IslandMarkdownLayoutManager()
        let container = NSTextContainer(size: NSSize(width: self.width, height: .greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        manager.addTextContainer(container)
        storage.addLayoutManager(manager)
        manager.ensureLayout(for: container)
        let endsWithCodeBlock = text.length > 0
            && (text.attribute(.islandCodeBlock, at: text.length - 1, effectiveRange: nil) as? Bool) == true
        let bottomPad: CGFloat = endsWithCodeBlock ? 5 : 2
        height = max(20, ceil(manager.usedRect(for: container).height) + bottomPad)
    }

    private static func render(_ source: String) -> NSAttributedString {
        // Codex stores this citation metadata after its visible answer. Keep the
        // source intact in the trace, but do not expose its internal XML as prose.
        var visible = source
        while let start = visible.range(of: "<oai-mem-citation>") {
            let end = visible.range(of: "</oai-mem-citation>", range: start.upperBound..<visible.endIndex)?.upperBound ?? visible.endIndex
            visible.removeSubrange(start.lowerBound..<end)
        }
        let parsed = (try? AttributedString(markdown: visible,
            options: .init(interpretedSyntax: .full))) ?? AttributedString(visible)
        let result = NSMutableAttributedString(string: "")
        var previousBlock: Int?
        var previousRow: Int?
        var previousListItem: Int?
        var previousParagraphStyle: NSParagraphStyle?

        for run in parsed.runs {
            let intents = run.presentationIntent?.components ?? []
            let block = intents.first?.identity
            let row = intents.first { intent in
                switch intent.kind { case .tableRow, .tableHeaderRow: true; default: false }
            }?.identity
            let listItemIndices = intents.indices.filter {
                if case .listItem = intents[$0].kind { return true }
                return false
            }
            let innermostListItem = listItemIndices.first.map { intents[$0] }
            let listDepth = listItemIndices.count

            let paragraph = NSMutableParagraphStyle()
            paragraph.lineSpacing = 5
            paragraph.paragraphSpacing = 8
            paragraph.lineBreakMode = .byWordWrapping

            var size: CGFloat = IslandTaskDetailMetrics.bodyFont
            var heading = false
            var quote = false
            var bold = run.inlinePresentationIntent?.contains(.stronglyEmphasized) == true
            let inlineCode = run.inlinePresentationIntent?.contains(.code) == true
            var codeBlock = false
            var baseIndent: CGFloat = 0

            for intent in intents {
                switch intent.kind {
                case .header(let level):
                    size = level == 1 ? 14 : (level == 2 ? 13 : 12.5)
                    bold = true
                    heading = true
                    paragraph.paragraphSpacing = 6
                    if result.length > 0 { paragraph.paragraphSpacingBefore = 4 }
                case .codeBlock:
                    codeBlock = true
                    paragraph.lineSpacing = 3
                    paragraph.paragraphSpacing = 10
                    if result.length > 0 { paragraph.paragraphSpacingBefore = 4 }
                case .blockQuote:
                    quote = true
                    size = 12
                    baseIndent += 12
                default:
                    break
                }
            }

            var prefix = ""
            if let innerIdx = listItemIndices.first,
               case .listItem(let ordinal) = intents[innerIdx].kind {
                let immediateListKind = intents[(innerIdx + 1)...].first {
                    $0.kind == .orderedList || $0.kind == .unorderedList
                }?.kind
                let ordered = immediateListKind == .orderedList
                let bullet = listDepth == 1 ? "•" : (listDepth == 2 ? "◦" : "▪")
                prefix = ordered ? "\(ordinal).\t" : "\(bullet)\t"
                let nestingIndent = CGFloat(max(0, listDepth - 1)) * 16
                let markerWidth: CGFloat = ordered ? (ordinal >= 10 ? 22 : 16) : 14
                paragraph.firstLineHeadIndent = baseIndent + nestingIndent
                paragraph.headIndent = baseIndent + nestingIndent + markerWidth
                paragraph.tabStops = [NSTextTab(textAlignment: .left, location: paragraph.headIndent)]
                if listDepth > 1 {
                    paragraph.paragraphSpacing = 5
                }
            } else {
                paragraph.firstLineHeadIndent = baseIndent
                paragraph.headIndent = baseIndent
            }

            if codeBlock {
                paragraph.firstLineHeadIndent += 10
                paragraph.headIndent += 10
                paragraph.tailIndent = -10
            }

            let isNewBlock = block != previousBlock
            if isNewBlock {
                if result.length > 0 {
                    let separatorStyle = previousParagraphStyle ?? paragraph
                    result.append(NSAttributedString(string: row != nil && row == previousRow ? "\t" : "\n",
                        attributes: [.font: NSFont.systemFont(ofSize: IslandTaskDetailMetrics.bodyFont), .paragraphStyle: separatorStyle]))
                }
                if innermostListItem?.identity == previousListItem {
                    prefix = ""
                    if listDepth > 0 {
                        paragraph.firstLineHeadIndent = paragraph.headIndent
                    }
                }
                previousBlock = block; previousRow = row; previousListItem = innermostListItem?.identity
            } else {
                prefix = ""
            }
            previousParagraphStyle = paragraph

            let code = inlineCode || codeBlock
            let isLink = run.link != nil && IslandResultLink.destination(run.link!) != nil
            var font = code ? NSFont.monospacedSystemFont(ofSize: IslandTaskDetailMetrics.codeFont, weight: bold ? .semibold : .medium)
                : NSFont.systemFont(ofSize: size, weight: bold ? .semibold : (isLink ? .medium : .regular))
            if run.inlinePresentationIntent?.contains(.emphasized) == true {
                font = NSFontManager.shared.convert(font, toHaveTrait: .italicFontMask)
            }
            // Clear multi-tier color hierarchy over the dark detail surface:
            // headings (0.98) > bold (0.95) > inline/block code (cool tint) > prose (0.72) > quotes (0.54) / bullets (0.46).
            let color: NSColor = if codeBlock {
                NSColor(srgbRed: 0.82, green: 0.86, blue: 0.91, alpha: 1)
            } else if inlineCode {
                NSColor(srgbRed: 0.78, green: 0.89, blue: 1.0, alpha: 1)
            } else if heading {
                NSColor(white: 0.98, alpha: 1)
            } else if bold {
                NSColor(white: 0.95, alpha: 1)
            } else if quote {
                NSColor(white: 0.54, alpha: 1)
            } else {
                NSColor(white: 0.72, alpha: 1)
            }
            var attributes: [NSAttributedString.Key: Any] = [
                .font: font, .foregroundColor: color, .paragraphStyle: paragraph
            ]
            if codeBlock {
                attributes[.islandCodeBlock] = true
            } else if inlineCode {
                attributes[.islandInlineCode] = true
            }
            if quote {
                attributes[.islandBlockQuote] = true
            }
            if run.inlinePresentationIntent?.contains(.strikethrough) == true {
                attributes[.strikethroughStyle] = NSUnderlineStyle.single.rawValue
                attributes[.foregroundColor] = NSColor(white: 0.50, alpha: 1)
            }
            if let link = run.link, IslandResultLink.destination(link) != nil {
                attributes[.link] = link
                attributes[.foregroundColor] = NSColor(srgbRed: 0.42, green: 0.74, blue: 1.0, alpha: 1)
            }
            if !prefix.isEmpty {
                var prefixAttributes: [NSAttributedString.Key: Any] = [
                    .font: NSFont.systemFont(ofSize: IslandTaskDetailMetrics.bodyFont, weight: .medium),
                    .foregroundColor: NSColor(white: listDepth > 1 ? 0.38 : 0.46, alpha: 1),
                    .paragraphStyle: paragraph
                ]
                if quote { prefixAttributes[.islandBlockQuote] = true }
                result.append(NSAttributedString(string: prefix, attributes: prefixAttributes))
            }
            result.append(NSAttributedString(string: String(parsed[run.range].characters), attributes: attributes))
        }
        // Paragraph spacing separates blocks; it must not reserve blank space
        // below the last line and force a short answer into the two-row card.
        if result.length > 0,
           let style = result.attribute(.paragraphStyle, at: result.length - 1, effectiveRange: nil) as? NSParagraphStyle,
           let trailing = style.mutableCopy() as? NSMutableParagraphStyle {
            trailing.paragraphSpacing = 0
            let range = (result.string as NSString).paragraphRange(for: NSRange(location: result.length - 1, length: 0))
            result.addAttribute(.paragraphStyle, value: trailing, range: range)
        }
        return result
    }
}

enum IslandResultLink {
    static func destination(_ url: URL) -> URL? {
        if ["https", "http"].contains(url.scheme?.lowercased() ?? "") { return url.host == nil ? nil : url }
        // Codex local references can be absolute Markdown paths with a :line
        // suffix. Reveal the target in Finder without invoking an executable.
        guard url.isFileURL || (url.scheme == nil && url.path.hasPrefix("/")) else { return nil }
        let path = url.path.replacingOccurrences(of: #":\d+(?::\d+)?$"#, with: "", options: .regularExpression)
        return URL(fileURLWithPath: path)
    }
    static func open(_ url: URL) {
        guard let destination = destination(url) else { return }
        if destination.isFileURL { NSWorkspace.shared.activateFileViewerSelecting([destination]) }
        else { NSWorkspace.shared.open(destination) }
    }
}

private final class IslandResultTextView: NSTextView, NSTextViewDelegate {
    private let resultStorage: NSTextStorage
    private var renderedLayout: IslandMarkdownResultLayout?
    init() {
        // This designated initializer does not create a text system for nil.
        // Wire and retain the actual display stack, independently of the
        // temporary stack used to measure the cached result above.
        let storage = NSTextStorage()
        let manager = IslandMarkdownLayoutManager()
        let container = NSTextContainer(size: NSSize(width: 40, height: CGFloat.greatestFiniteMagnitude))
        manager.addTextContainer(container)
        storage.addLayoutManager(manager)
        resultStorage = storage
        super.init(frame: .zero, textContainer: container)
        drawsBackground = false; isEditable = false; isSelectable = true
        isRichText = true; importsGraphics = false
        textContainerInset = .zero
        textContainer?.lineFragmentPadding = 0
        textContainer?.widthTracksTextView = false
        textContainer?.heightTracksTextView = false
        isHorizontallyResizable = false; isVerticallyResizable = false
        linkTextAttributes = [
            .foregroundColor: NSColor(srgbRed: 0.42, green: 0.74, blue: 1.0, alpha: 1),
            .cursor: NSCursor.pointingHand
        ]
        selectedTextAttributes = [
            .backgroundColor: NSColor(srgbRed: 0.35, green: 0.65, blue: 1.0, alpha: 0.30)
        ]
        delegate = self
    }
    required init?(coder: NSCoder) { fatalError() }
    func configure(_ layout: IslandMarkdownResultLayout) {
        guard renderedLayout !== layout else { return }
        renderedLayout = layout
        textContainer?.containerSize = NSSize(width: layout.width, height: .greatestFiniteMagnitude)
        resultStorage.setAttributedString(layout.text)
        invalidateIntrinsicContentSize()
    }
    func textView(_ textView: NSTextView, clickedOnLink link: Any, at charIndex: Int) -> Bool {
        if let url = link as? URL { IslandResultLink.open(url) }
        else if let text = link as? String, let url = URL(string: text) { IslandResultLink.open(url) }
        return true
    }
}

struct IslandMarkdownResultView: NSViewRepresentable {
    let layout: IslandMarkdownResultLayout
    func makeNSView(context: Context) -> NSTextView { IslandResultTextView() }
    func updateNSView(_ view: NSTextView, context: Context) { (view as? IslandResultTextView)?.configure(layout) }
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSTextView, context: Context) -> CGSize? {
        CGSize(width: layout.width, height: layout.height)
    }
}
