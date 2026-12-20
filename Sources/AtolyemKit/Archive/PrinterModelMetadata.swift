import Foundation

final class PrinterModelMetadata: NSObject, XMLParserDelegate {
    private var current: [String: String]?
    private(set) var models: [Int: String] = [:]
    private(set) var invalid = false

    func parser(_ parser: XMLParser, didStartElement element: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String]) {
        if element == "plate" {
            if current != nil { invalid = true }
            current = [:]
        } else if element == "metadata", current != nil, let key = attributes["key"], let value = attributes["value"] {
            if current?[key] != nil { invalid = true }
            current?[key] = value
        }
    }

    func parser(_ parser: XMLParser, didEndElement element: String, namespaceURI: String?, qualifiedName: String?) {
        guard element == "plate" else { return }
        defer { current = nil }
        guard let text = current?["index"], let index = Int(text), (1...999).contains(index),
              let model = current?["printer_model_id"], models[index] == nil else { invalid = true; return }
        models[index] = model
    }
}
