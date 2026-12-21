import CoderModels
import Foundation

func decodeFixture<T: Decodable>(_ type: T.Type, _ object: Any) -> T {
    let data = try! JSONSerialization.data(withJSONObject: object)
    do {
        return try WireJSON.decoder.decode(T.self, from: data)
    } catch {
        fatalError("Test fixture for \(T.self) does not decode: \(error)")
    }
}
