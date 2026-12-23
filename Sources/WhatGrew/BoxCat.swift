import SwiftUI

// Pomemo と同じ56pxの黒猫。箱の棒グラフが WhatGrew の目印になる。
enum Sprites {
    static let box = frames("BoxCat", side: 56)
    private static let menu = frames("MenuCat", side: 18)

    private static func frames(_ name: String, side: Int) -> [CGImage] {
        guard let url = Bundle.module.url(forResource: name, withExtension: "png", subdirectory: "sprites"),
            let source = CGImageSourceCreateWithURL(url as CFURL, nil),
            let sheet = CGImageSourceCreateImageAtIndex(source, 0, nil), sheet.height == side
        else { return [] }
        return (0..<sheet.width / side).compactMap {
            sheet.cropping(to: CGRect(x: $0 * side, y: 0, width: side, height: side))
        }
    }

    // メニューバーの明暗にはOSが合わせる。ドットをにじませずに拡大する。
    static func menuBar(filled: Bool) -> NSImage? {
        let index = filled ? 1 : 0
        guard menu.indices.contains(index) else {
            return NSImage(systemSymbolName: filled ? "shippingbox.fill" : "shippingbox", accessibilityDescription: "WhatGrew")
        }
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { rect in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            context.interpolationQuality = .none
            context.draw(menu[index], in: rect)
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "WhatGrew"
        return image
    }
}

struct BoxCat: View {
    // Packaging/icon.py が書き出すコマの順番。
    enum Pose: Int { case waiting, left, right, sleeping, happy }

    @ObservedObject var model: Model
    var size: CGFloat = 28
    @Environment(\.accessibilityReduceMotion) private var reduced

    @MainActor static func pose(_ model: Model, tick: Int = 0) -> Pose {
        if model.busy { return [.waiting, .left, .waiting, .right][tick % 4] }
        if model.deadline != nil { return .happy }
        return model.date != nil && model.step == 0 && model.menuTargets.isEmpty ? .sleeping : .waiting
    }

    var body: some View {
        Group {
            // 動くのは計測中だけなので、待機中はタイマーを使わない。
            if model.busy && !reduced {
                TimelineView(.periodic(from: .now, by: 0.35)) { clock in
                    frame(tick: Int(clock.date.timeIntervalSinceReferenceDate / 0.35))
                }
            } else {
                frame(tick: 0)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    @ViewBuilder private func frame(tick: Int) -> some View {
        let index = Self.pose(model, tick: tick).rawValue
        if Sprites.box.indices.contains(index) {
            Image(decorative: Sprites.box[index], scale: 1).interpolation(.none).resizable()
        } else {
            Image(systemName: "shippingbox.fill").resizable().scaledToFit()
        }
    }
}
