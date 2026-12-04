import Foundation

/// A `multipart/form-data` body of text fields and one file.
struct MultipartForm: Sendable {
    enum Part: Sendable {
        case field(name: String, value: String)
        case file(name: String, fileName: String, contentType: String, data: Data)
    }

    let boundary: String
    private(set) var parts: [Part] = []

    init(boundary: String = "ezi-boundary-\(UUID().uuidString)") {
        self.boundary = boundary
    }

    var contentType: String { "multipart/form-data; boundary=\(boundary)" }

    mutating func addField(_ name: String, _ value: String) {
        parts.append(.field(name: name, value: value))
    }

    mutating func addFile(_ name: String, fileName: String, contentType: String, data: Data) {
        parts.append(.file(name: name, fileName: fileName, contentType: contentType, data: data))
    }

    func body() -> Data {
        var body = Data()
        for part in parts {
            body.append("--\(boundary)\r\n")
            switch part {
            case let .field(name, value):
                body.append("Content-Disposition: form-data; name=\"\(Self.quoted(name))\"\r\n\r\n")
                body.append(value)
            case let .file(name, fileName, contentType, data):
                body.append(
                    "Content-Disposition: form-data; name=\"\(Self.quoted(name))\"; filename=\"\(Self.quoted(fileName))\"\r\n"
                )
                body.append("Content-Type: \(contentType)\r\n\r\n")
                body.append(data)
            }
            body.append("\r\n")
        }
        body.append("--\(boundary)--\r\n")
        return body
    }

    /// Escapes the characters that would end a quoted header parameter or the header line.
    private static func quoted(_ value: String) -> String {
        value
            .replacingOccurrences(of: "\r", with: "%0D")
            .replacingOccurrences(of: "\n", with: "%0A")
            .replacingOccurrences(of: "\"", with: "%22")
    }
}

extension UploadForm {
    /// The screenshot form: the image in `file`, `kind=screenshot` and the thread id.
    func multipart(data: Data, boundary: String = "ezi-boundary-\(UUID().uuidString)") -> MultipartForm {
        var form = MultipartForm(boundary: boundary)
        form.addFile("file", fileName: file.fileName, contentType: file.contentType, data: data)
        form.addField("kind", kind.rawValue)
        form.addField("threadId", threadId)
        return form
    }

    /// The form for a screenshot file: `screenshot.jpg` or `screenshot.png` with its type.
    static func screenshot(threadId: String, fileExtension: String) -> UploadForm? {
        switch fileExtension.lowercased() {
        case "jpg", "jpeg":
            return UploadForm(file: File(fileName: "screenshot.jpg", contentType: "image/jpeg"), threadId: threadId)
        case "png":
            return UploadForm(file: File(fileName: "screenshot.png", contentType: "image/png"), threadId: threadId)
        default:
            return nil
        }
    }
}

private extension Data {
    mutating func append(_ text: String) {
        append(Data(text.utf8))
    }
}
