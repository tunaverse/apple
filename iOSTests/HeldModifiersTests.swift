import Testing

private let start = ContinuousClock.now

private extension HeldModifiers {
    mutating func tap(_ modifier: KeyRow.Modifier, at time: Duration = .zero) {
        fingerDown(modifier)
        fingerUp(modifier, at: start + time)
    }
}

@MainActor struct HeldModifiersTests {
    private var held = HeldModifiers()

    @Test mutating func aTapHoldsForOneKeyAndASecondTapLetsGo() {
        held.tap(.control)
        #expect(held.state(of: .control) == .once)
        held.used(upTo: held.presses[0].number)
        #expect(held.state(of: .control) == .free)
        held.tap(.control)
        held.tap(.control, at: .seconds(1))
        #expect(held.state(of: .control) == .free)
    }

    @Test mutating func aDoubleTapLocksUntilTheNextTap() {
        held.tap(.control)
        held.tap(.control, at: .milliseconds(200))
        #expect(held.state(of: .control) == .locked)
        held.used(upTo: held.presses[0].number)
        #expect(held.state(of: .control) == .locked)
        held.tap(.control, at: .seconds(1))
        #expect(held.state(of: .control) == .free)
    }

    @Test mutating func twoTapsWithAKeyBetweenAreTwoHolds() {
        held.tap(.control)
        held.used(upTo: held.presses[0].number)
        held.tap(.control, at: .milliseconds(200))
        #expect(held.state(of: .control) == .once)
    }

    @Test mutating func aFingerHoldsForEveryKeyTillItIsUp() {
        held.fingerDown(.control)
        #expect(held.presses[0].isLocked)
        held.used(upTo: held.presses[0].number)
        #expect(held.state(of: .control) == .once)
        held.fingerUp(.control, at: start)
        #expect(held.state(of: .control) == .free)
    }

    @Test mutating func aUseToldAfterTheFingerIsUpLetsGo() {
        held.fingerDown(.control)
        let press = held.presses[0].number
        held.fingerUp(.control, at: start)
        held.used(upTo: press)
        #expect(held.state(of: .control) == .free)
    }

    @Test mutating func aPressThatBecomesAScrollChangesNothing() {
        held.fingerDown(.control)
        held.fingerCancelled(.control)
        #expect(held.state(of: .control) == .free)
        held.tap(.meta)
        held.fingerDown(.meta)
        held.fingerCancelled(.meta)
        #expect(held.state(of: .meta) == .once)
    }

    @Test mutating func aUseToldLateLeavesALaterPress() {
        held.tap(.control)
        let press = held.presses[0].number
        held.tap(.meta)
        held.used(upTo: press)
        #expect(held.state(of: .control) == .free)
        #expect(held.state(of: .meta) == .once)
    }
}
