import QuartzCore
import UIKit

/// One clock for a steps card that opens, its list and the rows around it.
private enum StepsMotion {
    static let duration = 0.46
    @MainActor static let curve = CAMediaTimingFunction(controlPoints: 0.32, 0.72, 0, 1)
}

/// The layout of a toggle lands at once (D103); this moves the layers from
/// their old places and unfolds the toggled row.
@MainActor
final class TranscriptToggleMotion {
    private var motionDuration = 0.3
    private var motionTimingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.8, 0.2, 1)
    /// A steps card that opens: pictures of its header, chevron and footer, which stay at its edges
    /// while the list moves between them.
    private var opening: (window: StepsWindow, header: UIView, chevron: UIView, footer: UIView)?
    private static let motionKey = "toggleMotion"
    private let id: String
    private let started = Date()
    private var oldItems: [String: (frame: CGRect, snapshot: UIView)] = [:]
    private var animatedLayers: [CALayer] = []
    private weak var toggledCell: UICollectionViewCell?
    private var mask: CALayer?
    private var hasRun = false

    init(id: String, opens window: StepsWindow?, in view: UICollectionView, itemID: (IndexPath) -> String?) {
        self.id = id
        if let window, let cell = view.visibleCells.first(where: { view.indexPath(for: $0).flatMap(itemID) == id }) {
            opening = Self.pictures(of: cell, window: window)
            window.closedShift = nil
        }
        for cell in view.visibleCells {
            guard let indexPath = view.indexPath(for: cell), let item = itemID(indexPath),
                  let snapshot = cell.snapshotView(afterScreenUpdates: false) else { continue }
            snapshot.isUserInteractionEnabled = false
            snapshot.accessibilityElementsHidden = true
            oldItems[item] = (
                frame: cell.frame.offsetBy(dx: 0, dy: -view.contentOffset.y),
                snapshot: snapshot
            )
        }
    }

    private static func pictures(
        of cell: UICollectionViewCell, window: StepsWindow
    ) -> (window: StepsWindow, header: UIView, chevron: UIView, footer: UIView)? {
        func picture(_ rect: CGRect) -> UIView? {
            let view = cell.resizableSnapshotView(from: rect, afterScreenUpdates: false, withCapInsets: .zero)
            view?.frame = rect
            view?.isUserInteractionEnabled = false
            view?.accessibilityElementsHidden = true
            return view
        }
        let size = cell.bounds.size
        let top = StepRowMetrics.headerHeight, bottom = StepRowMetrics.footerHeight, slot: CGFloat = 20
        let slotX = size.width - StepRowMetrics.padding - (StepRowMetrics.trailingSlot + slot) / 2
        guard let header = picture(CGRect(x: 0, y: 0, width: size.width, height: top)),
              let chevron = picture(CGRect(x: slotX, y: (top - slot) / 2, width: slot, height: slot)),
              let footer = picture(CGRect(x: 0, y: size.height - bottom, width: size.width, height: bottom)) else { return nil }
        return (window, header, chevron, footer)
    }

    static func shifts(from old: CGRect, to new: CGRect) -> (above: CGFloat, below: CGFloat) {
        (old.minY - new.minY, old.maxY - new.maxY)
    }

    func run(in view: UICollectionView, itemID: (IndexPath) -> String?) {
        guard !hasRun, Date().timeIntervalSince(started) < 0.5 else { return }
        var current: [String: (cell: UICollectionViewCell, frame: CGRect)] = [:]
        for cell in view.visibleCells {
            guard let indexPath = view.indexPath(for: cell), let item = itemID(indexPath) else { continue }
            current[item] = (
                cell: cell,
                frame: cell.frame.offsetBy(dx: 0, dy: -view.contentOffset.y)
            )
        }
        guard let toggled = current[id], let oldToggle = oldItems[id],
              abs(toggled.frame.height - oldToggle.frame.height) >= 0.5 else { return }
        hasRun = true
        toggledCell = toggled.cell

        if let opening, opening.window.closedShift != nil {
            motionDuration = StepsMotion.duration
            motionTimingFunction = StepsMotion.curve
        }

        let shifts = Self.shifts(from: oldToggle.frame, to: toggled.frame)
        for (item, row) in current {
            animate(row.cell.layer, from: item == id || row.frame.minY < toggled.frame.minY ? shifts.above : shifts.below)
        }
        // Rows that the open one pushed out of the viewport still slide away.
        for (item, old) in oldItems where current[item] == nil {
            let shift = old.frame.minY < oldToggle.frame.minY ? shifts.above : shifts.below
            old.snapshot.frame = old.frame.offsetBy(dx: 0, dy: view.contentOffset.y - shift)
            view.addSubview(old.snapshot)
            animate(old.snapshot.layer, from: shift)
        }

        let mask = CALayer()
        mask.backgroundColor = UIColor.black.cgColor
        mask.cornerRadius = 12
        mask.anchorPoint = .zero
        mask.frame = CGRect(x: 0, y: 0, width: toggled.cell.bounds.width, height: 4000)
        mask.position = .zero
        toggled.cell.layer.mask = mask
        self.mask = mask
        let height = CABasicAnimation(keyPath: "bounds.size.height")
        height.fromValue = oldToggle.frame.height
        height.toValue = toggled.frame.height
        height.duration = motionDuration
        height.timingFunction = motionTimingFunction
        mask.add(height, forKey: Self.motionKey)
        animatedLayers.append(mask)

        if let opening, let shift = opening.window.closedShift {
            // The card itself moves, so its own header is above the edge until the end.
            animate(toggled.cell.contentView.layer, from: shift)
            opening.footer.frame.origin.y = toggled.frame.height - opening.footer.bounds.height
            for picture in [opening.header, opening.chevron, opening.footer] { toggled.cell.addSubview(picture) }
            animate(opening.footer.layer, from: oldToggle.frame.height - toggled.frame.height)
            opening.chevron.transform = CGAffineTransform(rotationAngle: .pi / 2)
            animate(opening.chevron.layer, "transform.rotation.z", from: 0, to: CGFloat.pi / 2)
            return finishLater()
        }

        let snapshot = oldToggle.snapshot
        snapshot.frame = CGRect(x: 0, y: 0, width: toggled.cell.bounds.width, height: oldToggle.frame.height)
        snapshot.alpha = 0
        toggled.cell.addSubview(snapshot)
        let opacity = CABasicAnimation(keyPath: "opacity")
        opacity.fromValue = 1
        opacity.toValue = 0
        // A closing row stays visible until the rows below have covered it.
        opacity.duration = toggled.frame.height < oldToggle.frame.height ? 0.25 : 0.15
        opacity.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        snapshot.layer.add(opacity, forKey: Self.motionKey)
        animatedLayers.append(snapshot.layer)
        finishLater()
    }

    private func finishLater() {
        Task { @MainActor [weak self, motionDuration] in
            try? await Task.sleep(for: .seconds(motionDuration))
            self?.finish()
        }
    }

    private func animate(_ layer: CALayer, from shift: CGFloat) {
        guard abs(shift) >= 0.5 else { return }
        animate(layer, "transform.translation.y", from: shift, to: 0, isAdditive: true)
    }

    private func animate(_ layer: CALayer, _ keyPath: String, from: CGFloat, to: CGFloat, isAdditive: Bool = false) {
        let animation = CABasicAnimation(keyPath: keyPath)
        animation.fromValue = from
        animation.toValue = to
        animation.isAdditive = isAdditive
        animation.duration = motionDuration
        animation.timingFunction = motionTimingFunction
        layer.add(animation, forKey: Self.motionKey)
        animatedLayers.append(layer)
    }

    func finish() {
        for layer in animatedLayers { layer.removeAnimation(forKey: Self.motionKey) }
        animatedLayers.removeAll()
        for item in oldItems.values { item.snapshot.removeFromSuperview() }
        if let cell = toggledCell, let mask, cell.layer.mask === mask { cell.layer.mask = nil }
        mask = nil
        oldItems.removeAll()
        if let opening {
            for picture in [opening.header, opening.chevron, opening.footer] { picture.removeFromSuperview() }
        }
        opening = nil
    }
}
