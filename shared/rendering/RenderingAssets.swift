import Foundation

public enum RenderingAssets {
    public static let shiki = Bundle.module.url(forResource: "shiki", withExtension: nil)!
    public static let mermaid = Bundle.module.url(forResource: "mermaid", withExtension: nil)!
    public static let remend = Bundle.module.url(forResource: "remend", withExtension: nil)!
    public static let fileTypes = Bundle.module.url(forResource: "filetypes", withExtension: "json")!
}
