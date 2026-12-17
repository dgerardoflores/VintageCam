import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif

final class PresetXMLReader: NSObject, XMLParserDelegate {
    var fields: [String: String] = [:]
    var curves: [String: [Double]] = [:]
    var name: String?
    private var stack: [String] = []
    private var buffer = ""

    private func local(_ name: String) -> String { name.split(separator: ":").last.map(String.init) ?? name }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?, attributes: [String: String]) {
        stack.append(elementName)
        buffer = ""
        for (key, value) in attributes where key.hasPrefix("crs:") {
            fields[local(key)] = value
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) { buffer += string }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        let text = buffer.trimmingCharacters(in: .whitespacesAndNewlines)
        let key = local(elementName)
        if key == "li", let parent = stack.reversed().map(local).first(where: { LightroomPreset.curveKeys.contains($0) }) {
            let parts = text.split(separator: ",").compactMap { Double($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
            if parts.count == 2 { curves[parent, default: []].append(contentsOf: parts) }
        } else if key == "li", stack.map(local).contains("Name"), !text.isEmpty {
            if name == nil || name!.isEmpty { name = text }
        } else if elementName.hasPrefix("crs:"), !text.isEmpty {
            if key == "Name" { name = text } else { fields[key] = text }
        }
        if !stack.isEmpty { stack.removeLast() }
        buffer = ""
    }
}
