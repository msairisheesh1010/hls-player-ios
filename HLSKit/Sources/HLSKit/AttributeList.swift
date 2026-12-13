import Foundation

/// Parses an HLS attribute list such as
/// `BANDWIDTH=2000000,CODECS="avc1.640028,mp4a.40.2",RESOLUTION=1280x720`.
///
/// The tricky part is that quoted values may themselves contain commas (CODECS does),
/// so a plain `split(separator: ",")` would break them apart. This walks the string once,
/// tracking whether it is inside quotes. Quotes are removed from the returned values.
public enum AttributeList {
    public static func parse<S: StringProtocol>(_ text: S) -> [String: String] {
        var result: [String: String] = [:]
        var key = ""
        var value = ""
        var readingKey = true
        var inQuotes = false

        func commit() {
            let k = key.trimmingCharacters(in: .whitespaces)
            if !k.isEmpty { result[k] = value }
            key = ""
            value = ""
            readingKey = true
        }

        for ch in text {
            if readingKey {
                if ch == "=" {
                    readingKey = false
                } else if ch != "," {
                    key.append(ch)
                }
                continue
            }
            if ch == "\"" {
                inQuotes.toggle()
                continue
            }
            if ch == "," && !inQuotes {
                commit()
                continue
            }
            value.append(ch)
        }
        if !readingKey { commit() }
        return result
    }
}
