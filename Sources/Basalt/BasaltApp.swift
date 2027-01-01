import SwiftUI
import WindowsEngine

@main
enum Launcher {
    @MainActor static func main() {
        #if DEBUG
        Snapshots.sweep()
        if CommandLine.arguments.count > 1 {
            Journal.shared.move(to: .temporaryDirectory.appending(path: "basalt-check-logs"))
            Notices.shared.defaults = nil
        }
        if Snapshots.checksClicks { return Snapshots.runClickChecks() }
        if let folder = Snapshots.checksLanguages { return Snapshots.runLanguages(into: folder) }
        if let folder = Snapshots.checksMenu { return Snapshots.runMenu(into: folder) }
        if let folder = Snapshots.checksPath { return Snapshots.runPath(into: folder) }
        if Snapshots.checksLiveLoads { return Snapshots.runLiveLoads() }
        if let folder = Snapshots.loadsFolder { return Snapshots.runLoads(into: folder) }
        if let list = Snapshots.signInFolder { return Snapshots.runSignIn(list) }
        if Snapshots.checksMemory { return Snapshots.runMemory() }
        if Snapshots.checksPause { return Snapshots.runPause() }
        if let folder = Snapshots.checksStores { return Snapshots.runStores(into: folder) }
        if let folder = Snapshots.directX12Folder { return Snapshots.runDirectX12(into: folder) }
        if let folder = Snapshots.growFolder { return Snapshots.runGrow(into: folder) }
        if let folder = Snapshots.requestedFolder { return Snapshots.run(into: folder) }
        // Проверка, которой эта сборка ещё не знает. Раньше вместо неё открывался обычный Basalt с настоящими данными.
        if let name = CommandLine.arguments.dropFirst().first(where: { $0.hasPrefix("--") }) {
            print("незнакомая проверка: \(name)") // не текст
            exit(2)
        }
        #endif
        let preferences = Preferences()
        preferences.saveMenuLanguage()
        Journal.shared.isOn = preferences.keepsJournal
        Diagnostics.shared.set(Diagnostics.level(preferences.values))
        Journal.shared.onFailure = { area, what, code in Task { @MainActor in Diagnostics.shared.failed(area, what, code) } }
        Health.start()
        BasaltApp.main()
    }
}

struct BasaltApp: App {
    @State private var store = LibraryStore()
    @State private var preferences = Preferences()
    @State private var navigator = Navigator()
    @State private var engine = EngineStore()
    @State private var speed = SpeedStore()

    var body: some Scene {
        Window("Basalt", id: "main") {
            RootView()
                .environment(store)
                .environment(preferences)
                .environment(navigator)
                .environment(engine)
                .environment(speed)
                .frame(minWidth: 960, minHeight: 620)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1280, height: 820)
        .commands {
            CommandGroup(replacing: .appSettings) {
                Button(tr("Настройки…")) { navigator.show(.settings) }.keyboardShortcut(",")
            }
            CommandGroup(after: .toolbar) {
                let isLocked = navigator.hasDialog || engine.launch != nil || engine.tight != nil
                Button(tr("Найти игру")) { navigator.isSearching = true }.keyboardShortcut("k").disabled(isLocked)
                Button(tr("Назад")) { navigator.turn(.back) }.keyboardShortcut("[").disabled(isLocked || !navigator.canGoBack)
                Button(tr("Вперёд")) { navigator.turn(.forward) }.keyboardShortcut("]").disabled(isLocked || !navigator.canGoForward)
                Divider()
                Button(tr("Обновить библиотеку")) { Task { await store.reload() } }
                    .keyboardShortcut("r").disabled(store.account == nil)
            }
        }
    }
}

private struct LoadKey: Equatable { let isOn: Bool, games: Int }

struct RootView: View {
    @Environment(LibraryStore.self) private var store
    @Environment(Preferences.self) private var preferences
    @Environment(Navigator.self) private var navigator
    @Environment(EngineStore.self) private var engine
    @Environment(SpeedStore.self) private var speed
    @Environment(\.scenePhase) private var scenePhase
    @State private var macGames = MacGames()
    @State private var gestures: Gestures?
    @State private var keeper = ArtKeeper()
    private let notices = Notices.shared
    @State private var hiding = Hiding()

    /// Через сколько секунд проверять состояние. `nil`: не проверять.
    private var pace: Double? {
        if engine.isLaunching { return 1 }
        if engine.isPlaying { return 5 }
        // Впереди окно Steam, а Basalt ждёт входа или загрузки: следим дальше, иначе ничего не продолжится само.
        if engine.isExpecting { return 2 }
        guard scenePhase == .active else { return notices.isWaiting || Loads.shared.isMoving ? 15 : nil }
        if store.account == nil || store.isCollecting { return 2 }
        return navigator.game != nil ? 2 : 5
    }

    private func hideWhilePlaying() {
        hiding.isOn = preferences.hidesWhilePlaying
        hiding.update(isPlaying: engine.isPlaying)
        if engine.isHung { hiding.callAttention() }
    }

    /// Как часто смотреть на загрузки. Пока качается, цифры живые, а во время игры лишнего не читаем.
    private var loadPace: Double? {
        if engine.isPlaying || engine.isLaunching { return 15 }
        if scenePhase == .active { return Loads.shared.isMoving ? 2 : 4 }
        return Loads.shared.isMoving || notices.isWaiting ? 5 : nil
    }

    var body: some View {
        MainView()
        .overlay(alignment: .bottom) {
            VStack(spacing: 0) {
                UpdateBanner()
                GameNotice()
                ProblemBanner()
            }
        }
        .modifier(KeepsArt(keeper: keeper))
        .task {
            keeper.isPlaying = { [engine] in engine.isPlaying || engine.isLaunching }
            await keeper.watch()
        }
        .foregroundStyle(.white)
        .tint(preferences.accentColor)
        .preferredColorScheme(.dark)
        .task {
            navigator.restart(at: preferences.startScreen.screen)
            engine.requiredDirectX = { [speed] in speed.entries[$0]?.directX }
            macGames.watch(started: { folder in
                if let id = store.game(inFolder: folder) { engine.nativeStarted(id) }
            }, ended: { folder, seconds in
                if let id = store.game(inFolder: folder) { engine.history.add(id, seconds: seconds) }
            })
            let gestures = Gestures(navigator, preferences)
            gestures.isBlocked = { [navigator, engine] in navigator.hasDialog || engine.launch != nil || engine.tight != nil }
            gestures.start()
            self.gestures = gestures
            Updates.shared.isBusy = { [engine] in
                if case .installing = engine.phase { return true }
                return engine.isPlaying || engine.isLaunching || engine.directX12 == .connecting
            }
            Updates.shared.start(checks: preferences.checksUpdates)
            notices.isOn = preferences.notifiesDownloads
            notices.name = { [store] id in store.games.first { $0.id == id }?.name }
            notices.open = { [store, navigator] id in if let game = store.games.first(where: { $0.id == id }) { navigator.open(game) } }
            // Сначала смотрим, что скачано: от этого зависит большая картинка на главной.
            await engine.look()
            _ = await store.followLoads(engine)
            await store.start()
            notices.start()
            await engine.start()
        }
        // Следим за тем, что скачано, удалено и запущено. Во время игры только за ней и редко, чтобы не мешать.
        .task(id: pace) {
            while let pace, !Task.isCancelled {
                try? await Task.sleep(for: .seconds(pace))
                guard !Task.isCancelled else { continue }
                await engine.refresh(games: store.games, settings: preferences.values)
                hideWhilePlaying()
                if engine.connection == .signedIn { await store.followEngine() }
                guard !engine.isPlaying, store.account != nil else { continue }
                await store.refreshInstalls()
                await store.reloadIfChanged()
            }
        }
        .task(id: loadPace) {
            while let loadPace, !Task.isCancelled {
                if store.account != nil, !(await store.followLoads(engine)).isEmpty {
                    // Докачалась: сразу переносим её к готовым, не дожидаясь общей проверки.
                    await engine.refresh(games: store.games, settings: preferences.values)
                    await store.refreshInstalls()
                }
                try? await Task.sleep(for: .seconds(loadPace))
            }
        }
        .task(id: preferences.checksUpdates) {
            while preferences.checksUpdates, !Task.isCancelled {
                await Tips.shared.refresh()
                try? await Task.sleep(for: .seconds(6 * 3600))
            }
        }
        // Вышли из Steam: чужая библиотека на экране не остаётся.
        .onChange(of: engine.connection) { old, new in
            if new == .leaving { navigator.isSettingUp = false }
            // Steam от Basalt удалили, а такой же аккаунт есть в обычном Steam: его библиотека остаётся.
            if old == .leaving, new == .library {
                store.findAccounts()
                if store.candidates.contains(where: { $0.id == store.account?.id }) { Task { await store.reload() }; return }
            }
            if old == .leaving, new == .signedOut || new == .library {
                navigator.restart(at: .stores)
                store.disconnect()
            }
        }
        // Установка кончилась: дальше нужен человек, поэтому окно входа открываем сами.
        .onChange(of: engine.phase) { _, phase in
            if case .installing = phase { navigator.isSettingUp = true }
            if phase == .ready, navigator.isSettingUp, !engine.steam.isRunning, !engine.steam.hasSavedLogin || engine.wanted != nil { engine.showSteam(preferences.values) }
        }
        .onChange(of: preferences.checksUpdates) { _, isOn in Updates.shared.setChecks(isOn) }
        .onChange(of: engine.isPlaying) { _, _ in hideWhilePlaying() }
        .onChange(of: engine.cleaned) { _, game in if let game { preferences.forget(game) } }
        .onChange(of: preferences.notifiesDownloads) { _, isOn in notices.isOn = isOn }
        .onChange(of: Diagnostics.level(preferences.values)) { _, level in Diagnostics.shared.set(level) }
        .onChange(of: preferences.keepsJournal) { _, isOn in
            if !isOn { Journal.shared.note("программа", "журнал выключили") }
            Journal.shared.isOn = isOn
            if isOn { Health.mark() } else { Health.unmark() }
        }
        .onChange(of: navigator.game) { _, game in speed.open(game) }
        .task(id: LoadKey(isOn: preferences.showsSpeed, games: store.games.count)) {
            while preferences.showsSpeed, !store.games.isEmpty, !Task.isCancelled {
                await speed.load(store.speedOrder(engine))
                try? await Task.sleep(for: .seconds(600))
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await store.reload() } }
        }
    }
}
