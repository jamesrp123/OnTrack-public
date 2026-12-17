import Foundation
import Vision

enum NutritionLabel {
    static func estimate(from image: Data) throws -> MacroGrams? {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["en-US"]
        try VNImageRequestHandler(data: image).perform([request])
        let observations = (request.results ?? []).sorted { $0.boundingBox.midY > $1.boundingBox.midY }
        var rows: [[VNRecognizedTextObservation]] = []
        for observation in observations {
            // Vision may split a nutrient name and its quantity across the label.
            if let anchor = rows.last?.first?.boundingBox,
               abs(anchor.midY - observation.boundingBox.midY) < min(anchor.height, observation.boundingBox.height) * 0.5 {
                rows[rows.count - 1].append(observation)
            } else {
                rows.append([observation])
            }
        }
        let lines = rows.map { row in
            row.sorted { $0.boundingBox.minX < $1.boundingBox.minX }
                .compactMap { $0.topCandidates(1).first?.string }.joined(separator: " ")
        }
        return macrosPerServing(in: lines)
    }

    // Multi-column and per-100-g labels need the owner to select the correct basis.
    static func macrosPerServing(in lines: [String]) -> MacroGrams? {
        let label = lines.joined(separator: " ").lowercased()
        guard label.contains("serving"),
              !label.replacingOccurrences(of: "servings per container", with: "").contains("per container"),
              label.range(of: #"100\s*g\b"#, options: .regularExpression) == nil else { return nil }
        let pattern = /^(protein|total carbohydrate[s]?|total fat)\s*[:\-]?\s*(\d+(?:[.,]\d+)?)\s*g(?:rams?)?\b(?:\s+\d+(?:\.\d+)?%)?$/
        var values: [String: [Double]] = [:]
        for line in lines {
            let text = line.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
            if let match = text.wholeMatch(of: pattern),
               let grams = Double(match.2.replacingOccurrences(of: ",", with: ".")), grams.isFinite {
                values[String(match.1).replacingOccurrences(of: "carbohydrates", with: "carbohydrate"), default: []].append(grams)
            }
        }
        func single(_ name: String) -> Double? { values[name]?.count == 1 ? values[name]?.first : nil }
        let macros = MacroGrams(protein: single("protein"), carbs: single("total carbohydrate"), fat: single("total fat"))
        return macros.valid ? macros : nil
    }
}
