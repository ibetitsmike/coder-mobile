import Foundation

extension Data {
    func child(_ name: Data) -> Data {
        let bytes = [UInt8](self)
        let separator: [UInt8] = bytes == [47] ? [] : [47]
        return Data(bytes + separator + [UInt8](name))
    }

    func parentPath() -> Data? {
        let bytes = [UInt8](self)
        if bytes == [47] { return nil }
        guard let slash = bytes.lastIndex(of: 47) else { return Data() }
        if slash == 0 { return Data([47]) }
        return Data(bytes[..<slash])
    }
}
