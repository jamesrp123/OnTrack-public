import CoreGraphics
import PDFKit

/// Splits two-column journal pages into a single top-to-bottom reading order, so a guideline
/// section reads on a phone by scrolling straight down at column width.
/// Rectangles are in PDF page space (origin bottom left), like `PDFPage.bounds(for:)`.
struct GuidelineColumnStrip: Identifiable, Equatable {
    let id: Int
    let page: Int  // Zero-based page index.
    let rect: CGRect
    let fullWidth: Bool
    var highlight: CGRect? = nil
}

enum GuidelineColumnFlow {
    /// The end of the assigned reading: the next section's heading in the same PDF.
    struct Stop {
        let page: Int  // Zero-based.
        let heading: CGRect
    }

    static func heading(_ location: GuidelinePDFLocation, on page: PDFPage) -> CGRect? {
        let h = location.heading
        guard h.count == 4 else { return nil }
        let box = page.bounds(for: .cropBox)
        return CGRect(x: box.minX + h[0] * box.width, y: box.maxY - h[3] * box.height,
                      width: (h[2] - h[0]) * box.width, height: (h[3] - h[1]) * box.height)
    }

    /// Reading-order strips from the assigned heading to the next one.
    /// Without a stop, the flow continues for `pageLimit` pages.
    static func strips(document: PDFDocument, start: GuidelinePDFLocation, stop: Stop?,
                       pageLimit: Int = 12) -> [GuidelineColumnStrip] {
        let first = start.page - 1
        guard first >= 0, first < document.pageCount, let startPage = document.page(at: first) else { return [] }
        let startHeading = heading(start, on: startPage)
        let last = min(document.pageCount - 1, stop.map { max($0.page, first) } ?? first + pageLimit - 1)
        var result: [GuidelineColumnStrip] = []
        var started = startHeading == nil
        for index in first...last {
            guard let page = document.page(at: index) else { continue }
            var regions = layout(of: page)
            if index == first, let startHeading {
                let top = start.startTop.map { page.bounds(for: .cropBox).maxY - $0 * page.bounds(for: .cropBox).height }
                    ?? startHeading.maxY
                if let at = regions.firstIndex(where: { contains($0.rect, startHeading) }) {
                    var region = regions[at]
                    let margin: CGFloat = 6
                    let cut = min(region.rect.maxY, max(top, startHeading.maxY) + margin)
                    region.rect = CGRect(x: region.rect.minX, y: region.rect.minY,
                                         width: region.rect.width, height: cut - region.rect.minY)
                    region.highlight = startHeading
                    regions = [region] + regions.dropFirst(at + 1)
                    started = true
                }
            }
            if !started { continue }
            if let stop, index == stop.page {
                if let at = regions.firstIndex(where: { contains($0.rect, stop.heading) }) {
                    var region = regions[at]
                    let cut = max(region.rect.minY, stop.heading.maxY + 2)
                    region.rect = CGRect(x: region.rect.minX, y: cut,
                                         width: region.rect.width, height: region.rect.maxY - cut)
                    regions = Array(regions.prefix(at))
                    if region.rect.height > 8 { regions.append(region) }
                }
                appendStrips(regions, page: index, to: &result)
                break
            }
            appendStrips(regions, page: index, to: &result)
        }
        return result
    }

    struct Region {
        var rect: CGRect
        let fullWidth: Bool
        var highlight: CGRect? = nil
    }

    private static func appendStrips(_ regions: [Region], page: Int, to result: inout [GuidelineColumnStrip]) {
        for region in regions where region.rect.height > 4 {
            // Join the pieces of one table or figure so no seam runs through it.
            if region.fullWidth, let last = result.last, last.page == page, last.fullWidth, last.highlight == nil,
               region.highlight == nil, abs(last.rect.minY - region.rect.maxY) < 6 {
                result[result.count - 1] = GuidelineColumnStrip(id: last.id, page: page, rect: last.rect.union(region.rect),
                                                                fullWidth: true)
                continue
            }
            result.append(GuidelineColumnStrip(id: result.count, page: page, rect: region.rect,
                                               fullWidth: region.fullWidth, highlight: region.highlight))
        }
    }

    private static func contains(_ region: CGRect, _ heading: CGRect) -> Bool {
        let center = CGPoint(x: heading.minX + min(heading.width, 20) / 2, y: heading.midY)
        return region.insetBy(dx: -2, dy: -2).contains(center)
    }

    /// Regions of one page in reading order: full-width bands stay whole; two-column bands
    /// become the left column, then the right column. A page without two columns stays whole.
    /// Text lines find the columns; a low-resolution render finds anything (tables, figures,
    /// shading) that crosses the gutter and trims blank space around each region.
    static func layout(of page: PDFPage) -> [Region] {
        let box = page.bounds(for: .cropBox)
        guard page.rotation % 180 == 0, box.width < box.height else { return [Region(rect: box, fullWidth: true)] }
        // Running heads and footers sit in the page margins.
        let bodyTop = box.maxY - box.height * 0.068, bodyBottom = box.minY + box.height * 0.025
        let whole = [Region(rect: CGRect(x: box.minX, y: bodyBottom, width: box.width, height: bodyTop - bodyBottom),
                            fullWidth: true)]
        guard let lines = page.selection(for: box)?.selectionsByLine(), let ink = InkMap(page: page) else { return whole }
        let mid = box.midX
        let slack = box.width * 0.03
        var left: [CGRect] = [], right: [CGRect] = [], wide: [CGRect] = []
        for line in lines {
            let r = line.bounds(for: page).intersection(box)
            guard !r.isNull, r.width > 1, r.height > 1, r.height < 30, r.maxY <= bodyTop + 2, r.minY >= bodyBottom - 2,
                  !(line.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
            if r.maxX <= mid + slack { left.append(r) }
            else if r.minX >= mid - slack { right.append(r) }
            else { wide.append(r) }
        }
        guard left.count >= 6, right.count >= 6 else { return whole }
        let leftEdge = (left + wide).map(\.minX).min()!, rightEdge = (right + wide).map(\.maxX).max()!
        let leftEnd = left.map(\.maxX).max()!, rightStart = right.map(\.minX).min()!
        let splitX = (leftEnd + rightStart) / 2
        guard rightStart - leftEnd > 4, splitX > box.minX + box.width * 0.35, splitX < box.minX + box.width * 0.65 else { return whole }

        // Rows that belong to something spanning both columns.
        var spanning = [Bool](repeating: false, count: ink.rows)
        for row in 0..<ink.rows where ink.inkCount(row: row, from: splitX - 3, to: splitX + 3) >= 6 { spanning[row] = true }
        for r in wide {
            for row in ink.rows(from: r.minY, to: r.maxY) { spanning[row] = true }
        }
        // Close small gaps inside one table or figure, then grow each band to the blank rows around it.
        let gap = 30
        var row = 0, lastSpan = -1000
        while row < ink.rows {
            if spanning[row] {
                if row - lastSpan > 1 && row - lastSpan <= gap { for fill in (lastSpan + 1)..<row { spanning[fill] = true } }
                lastSpan = row
            }
            row += 1
        }
        var bands: [(top: Int, bottom: Int)] = []  // Row indices, top to bottom (inclusive).
        row = 0
        while row < ink.rows {
            guard spanning[row] else { row += 1; continue }
            var top = row, bottom = row
            while bottom + 1 < ink.rows && spanning[bottom + 1] { bottom += 1 }
            while top > 0 && ink.hasInk(row: top - 1, from: leftEdge, to: rightEdge) && row - top < 40 { top -= 1 }
            var grow = 0
            while bottom + 1 < ink.rows && ink.hasInk(row: bottom + 1, from: leftEdge, to: rightEdge) && grow < 40 { bottom += 1; grow += 1 }
            if let last = bands.last, top <= last.bottom + 1 { bands[bands.count - 1].bottom = max(last.bottom, bottom) }
            else { bands.append((top, bottom)) }
            row = bottom + 1
        }

        var regions: [Region] = []
        let margin: CGFloat = 4
        func add(_ x0: CGFloat, _ x1: CGFloat, top: CGFloat, bottom: CGFloat, fullWidth: Bool) {
            let top = min(top, bodyTop), bottom = max(bottom, bodyBottom)
            guard top - bottom > 4, let span = ink.inkSpan(from: x0, to: x1, top: top, bottom: bottom) else { return }
            let lo = max(box.minX, x0 - margin), hi = min(box.maxX, x1 + margin)
            let t = min(top, span.top + margin), b = max(bottom, span.bottom - margin)
            regions.append(Region(rect: CGRect(x: lo, y: b, width: hi - lo, height: t - b), fullWidth: fullWidth))
        }
        func coverage(_ lines: [CGRect], top: CGFloat, bottom: CGFloat) -> CGFloat {
            let spans = lines.compactMap { r -> (CGFloat, CGFloat)? in
                let a = max(bottom, r.minY), b = min(top, r.maxY)
                return b > a ? (a, b) : nil
            }.sorted { $0.0 < $1.0 }
            var covered: CGFloat = 0, reach = bottom
            for (a, b) in spans where b > reach { covered += b - max(a, reach); reach = b }
            return covered / max(1, top - bottom)
        }
        func columns(top: CGFloat, bottom: CGFloat) {
            // A tall band with little running text in either column is a figure: keep it whole.
            if top - bottom > 80, coverage(left, top: top, bottom: bottom) < 0.35,
               coverage(right, top: top, bottom: bottom) < 0.35 {
                add(leftEdge, rightEdge, top: top, bottom: bottom, fullWidth: true)
                return
            }
            add(leftEdge, leftEnd, top: top, bottom: bottom, fullWidth: false)
            add(rightStart, rightEdge, top: top, bottom: bottom, fullWidth: false)
        }
        var cursor = bodyTop
        for band in bands {
            let top = ink.y(ofRowTop: band.top), bottom = ink.y(ofRowBottom: band.bottom)
            if top < bodyBottom || bottom > bodyTop { continue }
            if cursor > top { columns(top: cursor, bottom: max(bodyBottom, top)) }
            add(leftEdge, rightEdge, top: min(cursor, top), bottom: bottom, fullWidth: true)
            cursor = min(cursor, bottom)
        }
        columns(top: cursor, bottom: bodyBottom)
        return regions
    }

    /// A one-pixel-per-point grayscale render of the page, used only for layout.
    private struct InkMap {
        let box: CGRect
        let rows: Int
        let columns: Int
        let pixels: [UInt8]

        init?(page: PDFPage) {
            let box = page.bounds(for: .cropBox)
            let rows = Int(box.height.rounded(.up)), columns = Int(box.width.rounded(.up))
            guard rows > 0, columns > 0 else { return nil }
            var buffer = [UInt8](repeating: 255, count: rows * columns)
            let drawn: Bool = buffer.withUnsafeMutableBytes { raw in
                guard let context = CGContext(data: raw.baseAddress, width: columns, height: rows, bitsPerComponent: 8,
                                              bytesPerRow: columns, space: CGColorSpaceCreateDeviceGray(),
                                              bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
                context.setFillColor(gray: 1, alpha: 1)
                context.fill(CGRect(x: 0, y: 0, width: columns, height: rows))
                page.draw(with: .cropBox, to: context)
                return true
            }
            guard drawn else { return nil }
            self.box = box; self.rows = rows; self.columns = columns
            pixels = buffer
        }

        // Row 0 is the top of the page.
        func y(ofRowTop row: Int) -> CGFloat { box.maxY - CGFloat(row) }
        func y(ofRowBottom row: Int) -> CGFloat { box.maxY - CGFloat(row + 1) }
        func rows(from bottom: CGFloat, to top: CGFloat) -> ClosedRange<Int> {
            let first = max(0, Int(box.maxY - top)), last = min(rows - 1, Int(box.maxY - bottom))
            return first <= last ? first...last : first...first
        }
        func hasInk(row: Int, from x0: CGFloat, to x1: CGFloat) -> Bool {
            let a = max(0, Int(x0 - box.minX)), b = min(columns - 1, Int(x1 - box.minX))
            guard a <= b, row >= 0, row < rows else { return false }
            let base = row * columns
            for x in a...b where pixels[base + x] < 245 { return true }
            return false
        }
        func inkCount(row: Int, from x0: CGFloat, to x1: CGFloat) -> Int {
            let a = max(0, Int(x0 - box.minX)), b = min(columns - 1, Int(x1 - box.minX))
            guard a <= b, row >= 0, row < rows else { return 0 }
            let base = row * columns
            return (a...b).filter { pixels[base + $0] < 245 }.count
        }
        /// The page-space top and bottom of the ink between two heights, if any.
        func inkSpan(from x0: CGFloat, to x1: CGFloat, top: CGFloat, bottom: CGFloat) -> (top: CGFloat, bottom: CGFloat)? {
            let range = rows(from: bottom, to: top)
            guard let first = range.first(where: { hasInk(row: $0, from: x0, to: x1) }),
                  let last = range.reversed().first(where: { hasInk(row: $0, from: x0, to: x1) }) else { return nil }
            return (y(ofRowTop: first), y(ofRowBottom: last))
        }
    }

    /// Draws one strip at `width` points, with the start heading tinted.
    static func draw(_ strip: GuidelineColumnStrip, of page: PDFPage, width: CGFloat, in context: CGContext) {
        let box = page.bounds(for: .cropBox)
        let scale = width / strip.rect.width
        let height = strip.rect.height * scale
        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.saveGState()
        context.clip(to: CGRect(x: 0, y: 0, width: width, height: height))
        // Page space (origin bottom left) into a top-left image context.
        context.translateBy(x: 0, y: height)
        context.scaleBy(x: scale, y: -scale)
        context.translateBy(x: -(strip.rect.minX - box.minX), y: -(strip.rect.minY - box.minY))
        page.draw(with: .cropBox, to: context)
        if let highlight = strip.highlight {
            context.setBlendMode(.multiply)
            context.setFillColor(CGColor(red: 1, green: 0.85, blue: 0.2, alpha: 0.5))
            context.fill(highlight.offsetBy(dx: -box.minX, dy: -box.minY).insetBy(dx: -2, dy: -2))
        }
        context.restoreGState()
    }
}
