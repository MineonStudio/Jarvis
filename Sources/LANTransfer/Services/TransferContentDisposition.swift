import Foundation

func transferContentDisposition(name: String, inline: Bool) -> String {
    let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789!#$&+-.^_|~")
    let encoded = name.addingPercentEncoding(withAllowedCharacters: allowed) ?? "file"
    let ext = (name as NSString).pathExtension
    let reserved = CharacterSet(charactersIn: "\"\\")
    let printableASCII: (Unicode.Scalar) -> Bool = { value in
        value.value > 31 && value.value < 127 && !reserved.contains(value)
    }
    let asciiSafe = name.unicodeScalars.allSatisfy(printableASCII)
    let asciiExtension = ext.unicodeScalars.allSatisfy(printableASCII) ? ext : ""
    let asciiName = asciiSafe ? name : (asciiExtension.isEmpty ? "file" : "file.\(asciiExtension)")
    let kind = inline ? "inline" : "attachment"
    return "\(kind); filename=\"\(asciiName)\"; filename*=UTF-8''\(encoded)"
}
