/// A JSON value that's there and not `null`, whatever it holds: for a field whose presence alone says something.
/// Decoding `null` throws, so `Lenient` reads it as none.
struct Present: Decodable, Sendable {
    init(from decoder: any Decoder) throws {
        let value = try decoder.singleValueContainer()
        if value.decodeNil() {
            throw DecodingError.valueNotFound(Present.self, .init(codingPath: decoder.codingPath, debugDescription: "null names nothing"))
        }
    }
}
