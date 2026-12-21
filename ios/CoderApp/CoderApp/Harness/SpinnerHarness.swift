#if DEBUG
import CoderModels
import DesignKit
import SwiftUI

/// `Debug-Spinners`: the working spinner in list rows. The first row's chat
/// flips between running and waiting every `-CoderSpinnerFlipMs` (default
/// 1500); below it 150 rows, every fourth running, to scroll through cell
/// reuse. `-CoderSpinnerUpdateMs <n>` retitles every row each n ms, as watch
/// events re-render rows. `-CoderSpinnerPushMs <n>` pushes a page over the
/// list and pops it again every n ms, as opening a chat and backing out does.
struct HarnessSpinners: View {
    @State private var isRunning = true
    @State private var revision = 0
    @State private var path: [Int] = []
    private let flip = Duration.milliseconds(Self.number("CoderSpinnerFlipMs") ?? 1500)
    private let update = Self.number("CoderSpinnerUpdateMs").map(Duration.milliseconds)
    private let push = Self.number("CoderSpinnerPushMs").map(Duration.milliseconds)

    var body: some View {
        NavigationStack(path: $path) {
            List {
                Section {
                    row("Flips", status: isRunning ? .running : .waiting)
                }
                Section {
                    ForEach(0..<150, id: \.self) { index in
                        row("Row \(index)", status: index % 4 == 0 ? .running : .waiting)
                    }
                }
            }
            .navigationDestination(for: Int.self) { page in
                Text(verbatim: "Page \(page)")
            }
        }
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(for: flip)
                isRunning.toggle()
            }
        }
        .task {
            guard let update else { return }
            while !Task.isCancelled {
                try? await Task.sleep(for: update)
                revision += 1
            }
        }
        .task {
            guard let push else { return }
            while !Task.isCancelled {
                try? await Task.sleep(for: push)
                if path.isEmpty { path = [revision] } else { path = [] }
            }
        }
    }

    private func row(_ title: String, status: ChatStatus) -> some View {
        HStack(spacing: CoderMetrics.space12) {
            ChatStatusGlyph(status)
            Text(verbatim: update == nil ? title : "\(title) \(revision)")
        }
    }

    private static func number(_ key: String) -> Int? {
        let value = UserDefaults.standard.integer(forKey: key)
        return value == 0 ? nil : value
    }
}
#endif
