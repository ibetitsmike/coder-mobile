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

func keepBothName(_ name: Data, _ number: Int) -> Data {
    let bytes = [UInt8](name)
    let split: Int
    if let dot = bytes.lastIndex(of: 46), dot > 0, dot < bytes.count - 1 {
        split = dot
    } else {
        split = bytes.count
    }
    var result = Data(bytes[..<split])
    result.append(Data(" (\(number))".utf8))
    result.append(Data(bytes[split...]))
    return result
}
