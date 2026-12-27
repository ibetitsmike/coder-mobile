import Foundation

public enum FileScripts {
    public static func browse() throws -> Data {
        let common = Bundle.module.url(forResource: "common", withExtension: "sh", subdirectory: "scripts")!
        let browse = Bundle.module.url(forResource: "browse", withExtension: "sh", subdirectory: "scripts")!
        var data = try Data(contentsOf: common)
        data.append(try Data(contentsOf: browse))
        return data
    }
}
