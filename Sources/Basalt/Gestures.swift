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
            if event.deltaX > 0 { navigator.goBack() } else { navigator.goForward() }
            return true
        case .otherMouseDown, .otherMouseUp:
            guard event.buttonNumber == 3 || event.buttonNumber == 4 else { return false }
            if event.type == .otherMouseUp, !isBlocked() { if event.buttonNumber == 3 { navigator.goBack() } else { navigator.goForward() } }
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
            if wasSwiping { navigator.release(nil) }
            return wasSwiping
        }
        if event.phase == .began {
            let isAllowed = NSEvent.isSwipeTrackingFromScrollEventsEnabled && !isBlocked() && !isOverRow(event.locationInWindow, in: window)
            swipe.begin(back: isAllowed && navigator.canGoBack, forward: isAllowed && navigator.canGoForward)
        }
        switch swipe.move(event.scrollingDeltaX, event.scrollingDeltaY, isOver: event.phase == .ended, isInertia: event.momentumPhase != []) {
        case .pass: return false
        case .swallow: return true
        case .follow(let direction, let part):
            navigator.pull(direction, part)
            return true
        case .finish(let direction):
            NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
            navigator.release(direction)
            return true
        case .cancel:
            navigator.release(nil)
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
    /// Столько нужно провести, чтобы переход состоялся сам собой.
    static let distance = 240.0

    private var state = State.idle
    private var x = 0.0, y = 0.0, speed = 0.0
    private var back = false, forward = false

    mutating func begin(back: Bool, forward: Bool) {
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
            // Хватает половины пути или короткого, но резкого движения. Повёл обратно, значит передумал.
            let push = direction == .back ? speed : -speed
            return part(direction) >= 0.5 && push > -4 || part(direction) > 0.15 && push > 12 ? .finish(direction) : .cancel
        }
    }

    mutating func abort() -> Bool {
        defer { state = .spent }
        if case .swiping = state { return true } else { return false }
    }

    private func part(_ direction: Direction) -> Double { min(max((direction == .back ? x : -x) / Self.distance, 0), 1) }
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

/// Стрелка, которая выезжает из-за края вслед за пальцами. Заливается цветом, когда уже можно отпускать.
struct SwipeArrow: View {
    @Environment(Navigator.self) private var navigator
    @Environment(Preferences.self) private var preferences

    var body: some View {
        let swipe = navigator.swipe
        ZStack {
            if let swipe {
                let isBack = swipe.direction == .back, isReady = swipe.part >= 0.5
                Image(systemName: isBack ? "chevron.left" : "chevron.right")
                    .font(.system(size: 17, weight: .bold))
                    .foregroundStyle(isReady && preferences.accentRGB.prefersBlackText ? .black : .white)
                    .frame(width: 46, height: 46)
                    .background(isReady ? AnyShapeStyle(preferences.accentColor) : AnyShapeStyle(Color(white: 0.2)), in: .circle)
                    .shadow(color: .black.opacity(0.4), radius: 10)
                    .offset(x: (isBack ? 1 : -1) * (-56 + 80 * min(swipe.part * 2, 1)))
                    .frame(maxWidth: .infinity, alignment: isBack ? .leading : .trailing)
                    .transition(.opacity)
                    .animation(.easeOut(duration: 0.12), value: isReady)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
