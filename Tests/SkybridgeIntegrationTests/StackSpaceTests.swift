import CoreGraphics
import SkybridgeCore
import Testing
@testable import Skybridge

@MainActor
private final class FakeNeighbors: StackSpaceSystem {
    final class Window: SiloHandle {
        var rect: CGRect
        var minimumWidth: CGFloat = 0
        var stuck = false, gone = false
        /// An app that undoes every move.
        var stubborn = false
        var moves = 0
        init(_ rect: CGRect) { self.rect = rect }
        var frame: CGRect? { gone ? nil : rect }
        var isGone: Bool { gone }
        func place(_ frame: CGRect, quick: Bool) {
            guard !stuck else { return }
            moves += 1
            rect = CGRect(x: frame.minX, y: frame.minY, width: max(minimumWidth, frame.width), height: frame.height)
        }
        func raise() {}
        func lift() {}
    }
    var isTrusted = true
    var pointerIsDown = false
    var displays = [CGRect(x: 0, y: 0, width: 1920, height: 1080)]
    var windows: [UInt32: Window] = [:]
    var unreachable: Set<UInt32> = []
    func add(_ id: UInt32, _ rect: CGRect) -> Window {
        let window = Window(rect)
        windows[id] = window
        return window
    }
    func neighbors() -> [StackNeighbor] {
        windows.sorted { $0.key < $1.key }.filter { !$0.value.gone }.map {
            StackNeighbor(binding: WindowBinding(processID: 5, windowID: $0.key), frame: $0.value.rect)
        }
    }
    func handle(for binding: WindowBinding, avoiding: [any SiloHandle]) -> (any SiloHandle)? {
        unreachable.contains(binding.windowID) ? nil : windows[binding.windowID]
    }
}

@MainActor @Suite struct StackSpaceTests {
    // As on the Mac mini, in Accessibility coordinates: menu bar 30, Dock 70.
    private let display = CGRect(x: 0, y: 0, width: 1920, height: 1080)
    private let area = CGRect(x: 0, y: 30, width: 1920, height: 980)
    private var column: CGRect { StackLayout.column(in: area, width: StackLayout.width) }
    private var space: CGRect { StackLayout.remainder(of: area, column: column) }

    private final class Disk { var moves: [StackMove] = [] }
    private func make(_ system: FakeNeighbors, _ disk: Disk = Disk()) -> StackSpace {
        var time = 0.0
        return StackSpace(system: system, load: { disk.moves }, save: { disk.moves = $0 },
                          now: { time += 0.25; return time })
    }
    private func settle(_ stack: StackSpace, looks: Int = 12) {
        for _ in 0..<looks { stack.look(space: space, display: display) }
    }

    @Test func theSectionIsClearOfTheMenuBarAndDockAndNextToTheRest() {
        for area in [area, CGRect(x: -1440, y: 34, width: 1440, height: 840), CGRect(x: 0, y: 25, width: 1280, height: 700)] {
            for width in [100.0, 300, 5000] {
                let column = StackLayout.column(in: area, width: width)
                let space = StackLayout.remainder(of: area, column: column)
                #expect(area.insetBy(dx: 0, dy: SourceStack.margin).contains(column))
                #expect(space.maxX < column.minX && space.minX == area.minX && space.width >= area.width * 0.55)
            }
        }
    }

    @Test func windowsInTheWayMoveLeftAndShrinkOnlyIfTheyMust() {
        let system = FakeNeighbors()
        let wide = system.add(1, area), small = system.add(2, CGRect(x: 1500, y: 100, width: 400, height: 300))
        let clear = system.add(3, CGRect(x: 100, y: 100, width: 800, height: 600))
        let other = system.add(4, CGRect(x: 2000, y: 100, width: 800, height: 600))
        let show = system.add(5, display)
        settle(make(system))
        #expect(wide.rect == CGRect(x: 0, y: 30, width: space.width, height: 980))
        #expect(small.rect == CGRect(x: space.maxX - 400, y: 100, width: 400, height: 300))
        #expect(clear.moves == 0 && other.moves == 0 && show.moves == 0 && wide.moves == 1)
    }

    @Test func nothingMovesDuringADragOrBeforeAWindowRests() {
        let system = FakeNeighbors()
        let stack = make(system)
        let window = system.add(1, CGRect(x: 1500, y: 100, width: 400, height: 300))
        system.pointerIsDown = true
        settle(stack)
        #expect(window.moves == 0)
        system.pointerIsDown = false
        for step in 0..<5 {
            window.rect.origin.x = 1500 - CGFloat(step)
            stack.look(space: space, display: display)
        }
        #expect(window.moves == 0)
        settle(stack)
        #expect(window.moves == 1 && window.rect.maxX <= space.maxX)
    }

    @Test func turningTheStackOffPutsWindowsBack() {
        let system = FakeNeighbors(), disk = Disk()
        let stack = make(system, disk)
        let shrunk = system.add(1, area), shifted = system.add(2, CGRect(x: 1500, y: 100, width: 400, height: 300))
        let placed = system.add(3, CGRect(x: 1400, y: 500, width: 500, height: 300))
        let first = shifted.rect
        settle(stack)
        #expect(disk.moves.count == 3)
        // The person puts one somewhere else, and nudges the narrowed one.
        placed.rect.origin = CGPoint(x: 50, y: 50)
        shrunk.rect.origin.y += 10
        stack.release()
        #expect(stack.confirm() == 0)
        #expect(shrunk.rect == area && shifted.rect == first && placed.rect.origin == CGPoint(x: 50, y: 50))
        #expect(disk.moves.isEmpty)
    }

    @Test func draggingBackInKeepsTheFirstPlaceButANewSizeReplacesIt() {
        let system = FakeNeighbors()
        let stack = make(system)
        let window = system.add(1, area)
        settle(stack)
        window.rect.origin.x += 200
        settle(stack)
        stack.release()
        #expect(window.rect == area)
        settle(stack)
        let zoomed = CGRect(x: 0, y: 30, width: 1920, height: 700)
        window.rect = zoomed
        settle(stack)
        #expect(window.rect.maxX <= space.maxX)
        stack.release()
        #expect(window.rect == zoomed)
    }

    @Test func aLateWindowListIsNotTakenForANewSize() {
        let system = FakeNeighbors(), disk = Disk()
        var time = 0.0
        let stack = StackSpace(system: system, load: { [] }, save: { disk.moves = $0 }, now: { time })
        let window = system.add(1, CGRect(x: 54, y: 32, width: 1605, height: 977))
        let first = window.rect
        stack.look(space: space, display: display, settled: true)
        let beside = window.rect
        // Seen live: already moved, not yet narrower.
        window.rect = CGRect(x: 0, y: 32, width: 1605, height: 977)
        for _ in 0..<5 { time += 0.01; stack.look(space: space, display: display, settled: true) }
        window.rect = beside
        time += 1
        stack.look(space: space, display: display)
        #expect(window.moves == 1 && disk.moves.first?.original == first)
        stack.release()
        #expect(window.rect == first)
    }

    @Test func aCrashIsRepairedAtTheNextLaunch() {
        let system = FakeNeighbors(), disk = Disk()
        let window = system.add(1, area), reused = system.add(2, area)
        settle(make(system, disk))
        #expect(window.rect != area)
        // The number now belongs to another window.
        reused.rect = CGRect(x: 10, y: 60, width: 640, height: 480)
        make(system, disk).recover()
        #expect(window.rect == area && reused.rect.width == 640 && disk.moves.isEmpty)
    }

    @Test func aFileSomeoneElseWroteCannotPutAWindowJustAnywhere() {
        let displays = [display, CGRect(x: 1920, y: 0, width: 1440, height: 900)]
        func move(_ place: CGRect) -> StackMove { StackMove(processID: 1, windowID: 1, original: place, fitted: area) }
        let real = [CGRect(x: 54, y: 32, width: 1605, height: 977), CGRect(x: 2000, y: 40, width: 800, height: 600),
                    CGRect(x: -700, y: 60, width: 800, height: 600)].map(move)
        let made = [CGRect(x: 9000, y: 9000, width: 800, height: 600), CGRect(x: 0, y: 0, width: 90000, height: 90000),
                    CGRect(x: 10, y: 10, width: 2, height: 2), CGRect(x: 0, y: 0, width: CGFloat.infinity, height: 600)].map(move)
        #expect(StackMove.plausible(made + real, displays: displays) == real)
        #expect(StackMove.plausible(real, displays: []).isEmpty)
        #expect(StackMove.plausible(Array(repeating: real[0], count: 5000), displays: displays).count == 200)

        // At launch such an entry is dropped and the window stays where it is.
        let system = FakeNeighbors(), disk = Disk()
        let window = system.add(1, CGRect(x: 100, y: 100, width: 700, height: 500))
        disk.moves = [StackMove(processID: 5, windowID: 1,
                                original: CGRect(x: 9000, y: 9000, width: 700, height: 500), fitted: window.rect)]
        make(system, disk).recover()
        #expect(window.rect.minX == 100 && disk.moves.isEmpty)
    }

    @Test func aWindowThatSlipsAfterItIsPutBackIsMovedOnceMore() {
        let system = FakeNeighbors()
        let stack = make(system)
        let window = system.add(1, CGRect(x: 54, y: 32, width: 1605, height: 977))
        let first = window.rect
        settle(stack)
        stack.release()
        window.rect.origin.x = 0
        #expect(stack.confirm() == 0 && window.rect == first)
        // Once the Stack is on again, the old places no longer count.
        settle(stack)
        let beside = window.rect
        #expect(stack.confirm() == 0 && window.rect == beside)
    }

    @Test func windowsThatWillNotFitAreNotFought() {
        let system = FakeNeighbors()
        let stack = make(system)
        let large = system.add(1, area), stuck = system.add(2, area), hidden = system.add(3, area)
        large.minimumWidth = 1700
        stuck.stuck = true
        system.unreachable = [3]
        settle(stack, looks: 40)
        #expect(large.moves == 1 && large.rect.minX == 0)
        #expect(stuck.rect == area && hidden.moves == 0)
        stack.release()
        #expect(large.rect == area)
    }

    @Test func anAppThatKeepsMovingItsWindowBackWins() {
        let system = FakeNeighbors()
        let stack = make(system)
        let window = system.add(1, area)
        for _ in 0..<40 {
            if window.moves > 0 { window.rect = area }
            stack.look(space: space, display: display)
        }
        #expect(window.moves <= StackSpace.patience)
    }
}
