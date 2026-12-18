import CoreGraphics

let desktopModifierCodes: [CGKeyCode: CGEventFlags] = [55: .maskCommand, 56: .maskShift, 58: .maskAlternate, 59: .maskControl]

func desktopModifierFlags(_ keys: Set<CGKeyCode>) -> CGEventFlags {
    keys.reduce(into: CGEventFlags()) { flags, key in flags.formUnion(desktopModifierCodes[key] ?? []) }
}

func desktopScrollDeltas(_ dx: Int, _ dy: Int, reducedMotion: Bool) -> [(Int, Int)] {
    let steps = reducedMotion ? 1 : min(12, max(1, (max(abs(dx), abs(dy)) + 39) / 40))
    var movedX = 0
    var movedY = 0
    var deltas: [(Int, Int)] = []
    for step in 1...steps {
        let remaining = 1 - Double(step) / Double(steps)
        let eased = 1 - remaining * remaining * remaining
        let nextX = Int((Double(dx) * eased).rounded())
        let nextY = Int((Double(dy) * eased).rounded())
        if nextX != movedX || nextY != movedY {
            deltas.append((nextX - movedX, nextY - movedY))
            movedX = nextX
            movedY = nextY
        }
    }
    return deltas
}
