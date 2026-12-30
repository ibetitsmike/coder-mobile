import Foundation

private final class DeepStackBox<T>: @unchecked Sendable {
    nonisolated(unsafe) var body: (() -> T)?
    nonisolated(unsafe) var result: T?
}

enum MarkdownNesting {
    /// Deeper levels show as their text. Each level indents the text, so more would leave no width on a phone.
    static let maxBlocks = 8
    /// Deeper levels show as their text.
    static let maxInlines = 32
    /// Delimiters that can nest. Up to this many cannot fill the main thread's stack.
    static let shallowDelimiters = 64
    static let maxDelimiters = 50_000
    static func delimiters(_ source: String) -> Int {
        var count = 0, previous: UInt8?, beforePrevious: UInt8?
        for byte in source.utf8 {
            if [62, 42, 95, 126, 91].contains(byte) || (byte == 32 || byte == 9 || byte == 10)
                && (previous == 45 || previous == 43
                    || (previous == 46 || previous == 41) && beforePrevious.map { (0x30...0x39).contains($0) } == true) { count += 1 }
            beforePrevious = previous; previous = byte
        }
        return count
    }

    static func onDeepStack<T>(_ body: () -> T) -> T {
        let box = DeepStackBox<T>(), semaphore = DispatchSemaphore(value: 0)
        // The caller waits, so the box is not shared afterward; body must not return a Document.
        withoutActuallyEscaping(body) { body in
            box.body = body
            let thread = Thread {
                box.result = box.body!()
                box.body = nil
                semaphore.signal()
            }
            thread.stackSize = 512 << 20
            // The main thread waits for it.
            thread.qualityOfService = .userInteractive
            thread.start()
            semaphore.wait()
        }
        let result = box.result!
        box.result = nil
        return result
    }
}
