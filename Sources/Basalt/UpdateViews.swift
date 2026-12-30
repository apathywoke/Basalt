import SwiftUI
import WindowsEngine

/// Плашка внизу окна: вышла новая версия, ход загрузки, готово.
struct UpdateBanner: View {
    @Environment(Preferences.self) private var preferences

    var body: some View {
        let updates = Updates.shared
        ZStack {
            if !updates.isHidden, isWorthShowing(updates.state) {
                content(updates)
                    .padding(20)
                    .frame(width: 480, alignment: .leading)
                    .background(Color(white: 0.14), in: .rect(cornerRadius: 18, style: .continuous))
                    .overlay { RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(.white.opacity(0.14)).allowsHitTesting(false) }
                    .shadow(color: .black.opacity(0.45), radius: 28, y: 10)
                    .padding([.horizontal, .bottom], 24)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .accessibilityElement(children: .contain)
            }
        }
        .animation(.smooth(duration: 0.35), value: updates.state)
    }

    /// Проверку и ответ «у тебя последняя версия» показывают настройки, там их и попросили.
    private func isWorthShowing(_ state: Updates.State) -> Bool {
        switch state {
        case .idle, .checking, .upToDate, .failed: false
        case .needsMoving, .found, .downloading, .unpacking, .ready, .installing: true
        }
    }

    @ViewBuilder private func content(_ updates: Updates) -> some View {
        switch updates.state {
        case .needsMoving:
            VStack(alignment: .leading, spacing: 14) {
                heading(tr("Перенеси Basalt в «Программы»"), tr("Иначе он не сможет обновляться. Закрой Basalt, перетащи его из папки, куда скачал, в «Программы» и открой уже оттуда. Игры и настройки сохранятся."))
                HStack(spacing: 12) {
                    Button(tr("Открыть «Программы»")) { NSWorkspace.shared.open(URL(filePath: "/Applications")) }.buttonStyle(PrimaryButton())
                    Button(tr("Позже")) { updates.close() }.buttonStyle(QuietButton(height: 44))
                }
            }
        case .found(let release): found(release, updates)
        case .downloading(let progress):
            DownloadPanel(title: tr("Скачиваю обновление"), progress: progress.total > 0 ? progress : nil) { updates.cancelDownload() }
        case .unpacking: DownloadPanel(title: tr("Проверяю обновление"), progress: nil, note: tr("Сверяю подпись, чтобы не поставить подделку."))
        case .installing: DownloadPanel(title: tr("Обновляю Basalt"), progress: nil, note: tr("Сейчас программа закроется и откроется снова."))
        case .ready:
            VStack(alignment: .leading, spacing: 14) {
                heading(tr("Обновление готово"), tr("Закончи игру и перезапусти Basalt, когда будет удобно."))
                HStack(spacing: 12) {
                    Button(tr("Перезапустить")) { updates.install() }.buttonStyle(PrimaryButton())
                    Button(tr("Позже")) { updates.later() }.buttonStyle(QuietButton(height: 44))
                }
            }
        case .idle, .checking, .upToDate, .failed: EmptyView()
        }
    }

    private func heading(_ title: String, _ detail: String?) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 44, height: 44).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: 17, weight: .bold))
                if let detail { Text(detail).font(.system(size: 13)).foregroundStyle(.white.opacity(0.72)).fixedSize(horizontal: false, vertical: true) }
            }
        }
    }

    private func found(_ release: Release, _ updates: Updates) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            heading(tr("Вышла версия \(release.version)"), tr("Сейчас стоит \(Updates.version). Загрузка \(release.size.shortSizeText)."))
            if !release.notes.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    // Плашка не должна закрыть всё окно. Полный список есть на GitHub.
                    ForEach(Array(release.notes.prefix(6).enumerated()), id: \.offset) { _, note in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Circle().fill(preferences.accentColor).frame(width: 5, height: 5).offset(y: -2)
                            Text(note).font(.system(size: 13)).foregroundStyle(.white.opacity(0.88)).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
            HStack(spacing: 12) {
                Button(tr("Обновить")) { updates.install() }.buttonStyle(PrimaryButton())
                Button(tr("Позже")) { updates.later() }.buttonStyle(QuietButton(height: 44))
            }
        }
    }
}

/// Версия, проверка обновлений и сведения о Mac в настройках.
struct AboutPanel: View {
    @Environment(Preferences.self) private var preferences
    @Environment(EngineStore.self) private var engine

    static let page = URL(string: "https://github.com/apathywoke/Basalt")!

    var body: some View {
        @Bindable var preferences = preferences
        let updates = Updates.shared
        Panel(title: tr("О программе")) {
            Line("Basalt \(Updates.version)", status(updates)) {
                if updates.state == .checking { ProgressView().controlSize(.small) }
                Button(tr("Проверить обновления")) { updates.check() }.buttonStyle(QuietButton())
                    .disabled(!updates.isAvailable || !canCheck(updates.state) || engine.isPlaying)
            }
            if updates.isAvailable {
                Switch(tr("Проверять обновления раз в день"), tr("Basalt только спрашивает у GitHub, есть ли новая версия. Ставишь её ты сам"), $preferences.values.checksUpdates)
            }
            let mac = MacInfo.current
            Line(tr("Этот Mac"), tr("\(mac.chip), память \(mac.memory), macOS \(mac.system)")) {
                Button(tr("Страница на GitHub")) { NSWorkspace.shared.open(Self.page) }.buttonStyle(QuietButton())
            }
        }
    }

    private func canCheck(_ state: Updates.State) -> Bool {
        switch state {
        case .idle, .needsMoving, .upToDate, .failed: true
        default: false
        }
    }

    private func status(_ updates: Updates) -> String {
        guard updates.isAvailable else { return tr("Эта сборка обновляется только вручную") }
        return switch updates.state {
        case .needsMoving: tr("Перенеси Basalt в папку «Программы» и открой оттуда: здесь macOS не даст его заменить.")
        case .idle: updates.needsMoving ? tr("Перенеси Basalt в папку «Программы» и открой оттуда: здесь macOS не даст его заменить.") : tr("Обновления приходят с GitHub")
        case .checking: tr("Проверяю")
        case .upToDate: tr("У тебя последняя версия")
        case .found(let release): tr("Вышла версия \(release.version)")
        case .downloading, .unpacking, .installing, .ready: tr("Обновляю Basalt")
        case .failed(let text): text
        }
    }
}
