import SteamLibrary
import SwiftUI
import WindowsEngine

/// Первый запуск и экран после выхода: поставить движок, войти в Steam, дождаться библиотеки. Одна кнопка на каждом шаге.
struct WelcomeView: View {
    @Environment(LibraryStore.self) private var store
    @Environment(EngineStore.self) private var engine
    @Environment(Navigator.self) private var navigator
    @Environment(Preferences.self) private var preferences
    /// Установку начали здесь, поэтому окно входа откроем сами.
    @State private var isGuiding = false

    private enum Stage: Int { case engine, signIn, library }

    private var stage: Stage {
        if engine.phase != .ready { return .engine }
        return engine.connection == .signedIn ? .library : .signIn
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 26) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 96, height: 96).accessibilityHidden(true)
                VStack(spacing: 8) {
                    Text(tr("Добро пожаловать в Basalt")).font(.system(size: 30, weight: .bold)).accessibilityAddTraits(.isHeader)
                    Text(tr("Игры из Steam на твоём Mac, даже те, что сделаны для Windows."))
                        .font(.system(size: 15)).foregroundStyle(.white.opacity(0.75)).multilineTextAlignment(.center)
                }
                VStack(spacing: 10) {
                    step(.engine, tr("Подготовить Mac"), engineText) { engineControls }
                    step(.signIn, tr("Войти в Steam"), tr("Откроется окно Steam. Пароль вводишь в нём, Basalt его не видит.")) { signInControls }
                    step(.library, tr("Увидеть свои игры"), tr("Библиотека появится здесь сама.")) { ProgressTrack(part: nil, color: preferences.accentColor) }
                }
                if !store.candidates.isEmpty { existing }
            }
            .frame(maxWidth: 560)
            .padding(.horizontal, 32).padding(.vertical, 56)
            .frame(maxWidth: .infinity)
        }
        .scrollIndicators(.never)
        .defaultScrollAnchor(.center, for: .alignment)
        .background { Backdrop(game: nil) }
        .background { Color.clear.contentShape(.rect).gesture(WindowDragGesture()) }
        .animation(.smooth(duration: 0.3), value: stage)
        .onChange(of: engine.phase) { _, phase in
            if case .installing = phase { isGuiding = true }
            if phase == .ready, isGuiding, !engine.steam.isRunning { engine.showSteam(preferences.values) }
        }
    }

    private func step(_ own: Stage, _ title: String, _ detail: String, @ViewBuilder controls: () -> some View) -> some View {
        let isDone = own.rawValue < stage.rawValue, isCurrent = own == stage
        return HStack(alignment: .top, spacing: 16) {
            ZStack {
                Circle().fill(isDone || isCurrent ? AnyShapeStyle(preferences.accentColor) : AnyShapeStyle(.white.opacity(0.12)))
                if isDone { Image(systemName: "checkmark").font(.system(size: 13, weight: .bold)) } else {
                    Text("\(own.rawValue + 1)").font(.system(size: 14, weight: .bold))
                }
            }
            .foregroundStyle((isDone || isCurrent) && preferences.accentRGB.prefersBlackText ? .black : .white)
            .frame(width: 30, height: 30)
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.system(size: 16, weight: .semibold))
                    if isCurrent { Text(detail).font(.system(size: 13)).foregroundStyle(.white.opacity(0.72)).fixedSize(horizontal: false, vertical: true) }
                }
                .frame(minHeight: 30)
                if isCurrent { controls() }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(16)
        .background(.white.opacity(isCurrent ? 0.09 : 0.035), in: .rect(cornerRadius: 16, style: .continuous))
        .opacity(isCurrent || isDone ? 1 : 0.6)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(isDone ? tr("\(title), готово") : title)
    }

    // MARK: Движок

    private var engineText: String {
        tr("Basalt поставит движок для игр Windows и сам Steam: загрузка \(EngineInstaller.downloadSize.shortSizeText), на диске около 2 ГБ.")
    }

    @ViewBuilder private var engineControls: some View {
        switch engine.phase {
        case .missing, .ready:
            start(tr("Начать"), "arrow.down.to.line")
            if !EngineInstaller.hasRosetta { Text(GameStatus.rosettaNote).font(.system(size: 12)).foregroundStyle(.white.opacity(0.62)) }
        case .installing(let step, let progress): EngineProgress(step: step, progress: progress)
        case .failed(let text):
            Text(text).font(.system(size: 13)).foregroundStyle(.yellow).fixedSize(horizontal: false, vertical: true)
            start(tr("Повторить"), "arrow.clockwise")
        }
    }

    private func start(_ title: String, _ symbol: String) -> some View {
        Button { engine.installEngine() } label: { Label(title, systemImage: symbol) }
            .buttonStyle(PrimaryButton())
    }

    // MARK: Вход

    @ViewBuilder private var signInControls: some View {
        switch engine.connection {
        case .leaving, .library: DownloadPanel(title: engine.connection.title, progress: nil)
        case .connecting:
            DownloadPanel(title: tr("Открываю Steam"), progress: nil, note: tr("В первый раз Steam обновляется, это может занять пару минут."))
        case .signedOut, .saved, .offline, .signedIn:
            HStack(spacing: 14) {
                Button { engine.showSteam(preferences.values) } label: { Label(engine.steam.isRunning ? tr("Показать окно Steam") : tr("Войти в Steam"), systemImage: "person.crop.circle") }
                    .buttonStyle(PrimaryButton())
                Link(tr("Нет аккаунта?"), destination: URL(string: "https://store.steampowered.com/join")!).font(.system(size: 13)).foregroundStyle(.white.opacity(0.75))
            }
            Text(tr("Отметь в окне Steam «Запомнить меня», чтобы не входить каждый раз.")).font(.system(size: 12)).foregroundStyle(.white.opacity(0.62))
        }
    }

    /// На Mac уже есть обычный Steam: его библиотеку можно посмотреть сразу.
    private var existing: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(tr("На этом Mac уже есть Steam. Можно сразу посмотреть библиотеку, а остальное сделать потом."))
                .font(.system(size: 13)).foregroundStyle(.white.opacity(0.72)).fixedSize(horizontal: false, vertical: true)
            ForEach(store.candidates) { account in
                HStack(spacing: 12) {
                    Avatar(url: account.avatar, size: 34)
                    Text(account.displayName).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                    Spacer()
                    Button(tr("Показать игры")) { Task { await store.connect(account) } }.buttonStyle(QuietButton())
                        .accessibilityLabel(tr("Показать игры \(account.displayName)"))
                }
            }
        }
        .padding(16)
        .background(.white.opacity(0.035), in: .rect(cornerRadius: 16, style: .continuous))
    }
}

/// Ход установки движка: одинаков на первом экране и в настройках.
struct EngineProgress: View {
    let step: EngineStep
    let progress: DownloadProgress?
    @Environment(EngineStore.self) private var engine

    var body: some View {
        let steps = EngineStep.allCases.filter { $0 != .rosetta }, number = steps.firstIndex(of: step).map { $0 + 1 }
        DownloadPanel(title: tr(ready: step.rawValue), progress: progress,
                      note: number.map { tr("Шаг \($0) из \(steps.count). Можно пользоваться Basalt, установка идёт в фоне.") },
                      cancel: step == .download ? { engine.stopInstallation() } : nil)
    }
}
