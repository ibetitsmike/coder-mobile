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

func fileLocation(_ folder: Data, _ name: Data) -> (folder: Data, name: Data) {
    let bytes = [UInt8](name)
    guard let slash = bytes.lastIndex(of: 47) else { return (folder, name) }
    let parent = Data(bytes[..<slash])
    let actualFolder = parent.isEmpty ? folder : folder.child(parent)
    return (actualFolder, Data(bytes[(slash + 1)...]))
}
