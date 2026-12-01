/// A process identifier as a run names the process it launched: a positive number, sent as a number or as its digits.
/// Anything else, `null` or a placeholder such as `""` or `0`, throws, so `Lenient` reads it as no process.
struct ProcessNumber: Decodable, Sendable {
    init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        let number = (try? container.decode(Int.self)) ?? (try? container.decode(String.self)).flatMap { Int($0) }
        guard let number, number > 0 else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "no process identifier")
        }
    }
}
