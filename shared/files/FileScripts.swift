import Foundation

public enum FileScripts {
    public static func browse() throws -> Data {
        try script("browse")
    }

    public static func change() throws -> Data {
        try script("change")
    }

    private static func script(_ name: String) throws -> Data {
        let common = Bundle.module.url(forResource: "common", withExtension: "sh", subdirectory: "scripts")!
        let selected = Bundle.module.url(forResource: name, withExtension: "sh", subdirectory: "scripts")!
        var data = try Data(contentsOf: common)
        data.append(try Data(contentsOf: selected))
        return data
    }
}
