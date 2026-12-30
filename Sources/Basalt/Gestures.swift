import AppKit
import SwiftUI

/// Жесты и кнопки, которых нет в самом SwiftUI: свайп между страницами, щипок и боковые кнопки мыши.
@MainActor
final class Gestures {
    private let navigator: Navigator
    private let preferences: Preferences
    /// Поверх окна вопрос или экран запуска: листать нечего.
    var isBlocked: () -> Bool = { false }

    private var monitor: Any?
    private var swipe = Swipe()
    private var pinch = Pinch()

    init(_ navigator: Navigator, _ preferences: Preferences) { (self.navigator, self.preferences) = (navigator, preferences) }

    func start() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.scrollWheel, .magnify, .swipe, .otherMouseDown, .otherMouseUp]) { [weak self] event in
            // Свои окна есть и у системы, например выбор цвета. Их не трогаем.
            guard let self, let window = event.window, window.styleMask.contains(.titled), !(window is NSPanel) else { return event }
            return self.handle(event, in: window) ? nil : event
        }
    }

    /// `true`: событие наше, дальше ему идти незачем.
    func handle(_ event: NSEvent, in window: NSWindow) -> Bool {
        switch event.type {
        case .scrollWheel: return scroll(event, in: window)
        case .magnify: return magnify(event)
        // Свайп тремя пальцами, если он выбран в настройках macOS.
        case .swipe:
            guard !isBlocked(), event.deltaX != 0 else { return false }
            navigator.turn(event.deltaX > 0 ? .back : .forward)
            return true
        case .otherMouseDown, .otherMouseUp:
            guard event.buttonNumber == 3 || event.buttonNumber == 4 else { return false }
            if event.type == .otherMouseUp, !isBlocked() { navigator.turn(event.buttonNumber == 3 ? .back : .forward) }
            return true
        default: return false
        }
    }

    private func scroll(_ event: NSEvent, in window: NSWindow) -> Bool {
        // Колесо мыши фаз не присылает, им только прокручивают.
        guard event.hasPreciseScrollingDeltas else { return false }
        if event.phase == .cancelled {
            // Жест прервала сама macOS: переходить не нужно.
            let wasSwiping = swipe.abort()
            if wasSwiping { navigator.release(false) }
            return wasSwiping
        }
        if event.phase == .began {
            let isAllowed = NSEvent.isSwipeTrackingFromScrollEventsEnabled && !isBlocked() && !isOverRow(event.locationInWindow, in: window)
            swipe.begin(back: isAllowed && navigator.canGoBack, forward: isAllowed && navigator.canGoForward, distance: max(navigator.page.frame.width, 400))
        }
        switch swipe.move(event.scrollingDeltaX, event.scrollingDeltaY, isOver: event.phase == .ended, isInertia: event.momentumPhase != []) {
        case .pass: return false
        case .swallow: return true
        case .follow(let direction, let part):
            navigator.pull(direction, part)
            return true
        case .finish:
            navigator.release(true)
            return true
        case .cancel:
            navigator.release(false)
            return true
        }
    }

    /// Ряды с играми на главной листаются вбок сами. Под страницей игры они не в счёт.
    func isOverRow(_ point: NSPoint, in window: NSWindow) -> Bool {
        guard navigator.game == nil, let content = window.contentView else { return false }
        func search(_ view: NSView) -> Bool {
            if let scroll = view as? NSScrollView, let document = scroll.documentView, document.frame.width > scroll.contentView.bounds.width + 1,
               scroll.convert(scroll.bounds, to: nil).contains(point) { return true }
            return view.subviews.contains(where: search)
        }
        return search(content)
    }

    private func magnify(_ event: NSEvent) -> Bool {
        guard !isBlocked(), navigator.game == nil, navigator.screen != .settings else { return false }
        if event.phase == .began { pinch = Pinch() }
        let steps = pinch.add(event.magnification)
        if steps != 0 { resize(by: steps) }
        return true
    }

    private func resize(by steps: Int) {
        let sizes = CardSize.allCases, now = sizes.firstIndex(of: .nearest(to: preferences.cardWidth)) ?? 1
        let next = min(max(now + steps, 0), sizes.count - 1)
        guard next != now else { return }
        NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now)
        withAnimation(.smooth(duration: 0.3)) { preferences.cardWidth = sizes[next].value }
    }
}

/// Решает, что значит движение двух пальцев: прокрутка это или переход между страницами.
struct Swipe {
    enum Direction { case back, forward }
    enum Answer: Equatable { case pass, swallow, follow(Direction, Double), finish(Direction), cancel }

    private enum State { case idle, unsure, scrolling, swiping(Direction), spent }
    /// Ширина страницы: она едет за пальцами один к одному.
    private var distance = 240.0

    private var state = State.idle
    private var x = 0.0, y = 0.0, speed = 0.0
    private var back = false, forward = false

    mutating func begin(back: Bool, forward: Bool, distance: Double = 240) {
        self.distance = distance
        (self.back, self.forward, x, y, speed) = (back, forward, 0, 0, 0)
        state = back || forward ? .unsure : .scrolling
    }

    mutating func move(_ dx: Double, _ dy: Double, isOver: Bool, isInertia: Bool) -> Answer {
        // Пальцы уже убраны, а события по инерции ещё идут. После свайпа они прокрутили бы новую страницу.
        if isInertia { if case .spent = state { return .swallow } else { return .pass } }
        x += dx
        y += dy
        if dx != 0 { speed = dx }
        switch state {
        case .idle, .scrolling, .spent: return .pass
        case .unsure:
            guard !isOver, abs(x) + abs(y) > 10 else { return .pass }
            // Небольшой наклон прощаем, но прокрутку вниз со свайпом не путаем.
            let direction: Direction = x > 0 ? .back : .forward
            guard abs(x) > abs(y) * 1.8, direction == .back ? back : forward else {
                state = .scrolling
                return .pass
            }
            state = .swiping(direction)
            return .follow(direction, part(direction))
        case .swiping(let direction):
            guard isOver else { return .follow(direction, part(direction)) }
            state = .spent
            // Хватает трети пути или короткого, но резкого движения. Повёл обратно, значит передумал.
            let push = direction == .back ? speed : -speed
            return part(direction) >= 0.33 && push > -4 || part(direction) > 0.04 && push > 8 ? .finish(direction) : .cancel
        }
    }

    mutating func abort() -> Bool {
        defer { state = .spent }
        if case .swiping = state { return true } else { return false }
    }

    private func part(_ direction: Direction) -> Double { min(max((direction == .back ? x : -x) / distance, 0), 1) }
}

/// Щипок двигает размер ступенями, поэтому копим его, пока не наберётся на ступень.
struct Pinch {
    private var total = 0.0
    static let step = 0.22

    mutating func add(_ amount: Double) -> Int {
        total += amount
        let steps = Int(total / Self.step)
        total -= Double(steps) * Self.step
        return steps
    }
}
