import SwiftUI
import UniformTypeIdentifiers
import WindowsEngine

extension DownloadProgress {
    var percentText: String { "\(Int(part * 100))%" }

    /// «112 МБ из 266 МБ»
    var sizeText: String { tr("\(received.shortSizeText) из \(total.shortSizeText)") }

    /// «6,7 МБ/с»
    var speedText: String? {
        speed.map { value in
            let megabytes = value / 1_000_000
            return megabytes >= 0.1 ? tr("\(megabytes.formatted(.number.precision(.fractionLength(megabytes < 10 ? 1 : 0)).locale(Translator.shared.locale))) МБ/с")
                : tr("\(max(Int(value / 1000), 1)) КБ/с")
        }
    }

    var timeText: String? {
        guard let secondsLeft else { return nil }
        let seconds = Int(secondsLeft.rounded(.up))
        // Секунды важны только в конце, а раньше они лишь мельтешат.
        if seconds < 10 { return tr("осталось несколько секунд") }
        if seconds < 60 { return tr("осталось \(seconds / 5 * 5) с") }
        if seconds < 3600 { return tr("осталось \(Int((Double(seconds) / 60).rounded())) мин") }
        return tr("осталось \(seconds / 3600) ч \(seconds % 3600 / 60) мин")
    }

    var detailText: String { [sizeText, speedText, timeText].compactMap(\.self).joined(separator: " · ") }
}

/// Загрузка на виду: что качается, сколько процентов, с какой скоростью и сколько ещё ждать.
struct DownloadPanel: View {
    let title: String
    /// `nil`: загрузка кончилась, идёт установка, её длину заранее не знаем.
    let progress: DownloadProgress?
    var note: String?
    var cancel: (() -> Void)?
    @Environment(Preferences.self) private var preferences
    @Environment(\.gameTint) private var gameTint

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(.system(size: 14, weight: .semibold))
                Spacer()
                if let progress {
                    Text(progress.percentText).font(.system(size: 22, weight: .bold)).monospacedDigit().contentTransition(.numericText())
                }
            }
            ProgressTrack(part: progress?.part, color: (gameTint ?? preferences.accentRGB).color)
            HStack {
                Text(progress?.detailText ?? note ?? tr("Обычно это занимает до минуты."))
                    .font(.system(size: 12)).monospacedDigit().foregroundStyle(.white.opacity(0.7))
                Spacer()
                if let cancel { Button(tr("Остановить"), action: cancel).buttonStyle(QuietButton(height: 28)) }
            }
            .frame(minHeight: 28)
        }
        .padding(16)
        .background(.white.opacity(0.05), in: .rect(cornerRadius: 14, style: .continuous))
        .animation(.linear(duration: 0.25), value: progress)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
        .accessibilityValue(progress.map { "\($0.percentText), \($0.detailText)" } ?? "")
    }
}

/// Полоса загрузки. Без доли по ней просто бежит свет.
struct ProgressTrack: View {
    let part: Double?
    let color: Color
    var height: CGFloat = 8
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isPageShown) private var isPageShown

    var body: some View {
        Capsule().fill(.white.opacity(0.14)).frame(height: height)
            .overlay {
                GeometryReader { proxy in
                    if let part {
                        Capsule().fill(color).frame(width: max(proxy.size.width * part, height))
                    } else {
                        TimelineView(.animation(minimumInterval: 1 / 30, paused: reduceMotion || !isPageShown)) { context in
                            let place = context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.6) / 1.6
                            Capsule().fill(color).frame(width: proxy.size.width * 0.3).offset(x: reduceMotion ? 0 : proxy.size.width * (place * 1.3 - 0.3))
                        }
                    }
                }
            }
            .clipShape(.capsule)
            .accessibilityHidden(true)
    }
}

/// DirectX 12 в любом состоянии. Одинаков в настройках и на странице игры, которой он нужен.
struct DirectX12Row: View {
    /// На странице игры важнее сказать, зачем он ей.
    var isNeeded = false
    @Environment(EngineStore.self) private var engine
    @Environment(Navigator.self) private var navigator

    var body: some View {
        switch engine.directX12 {
        case .ready:
            Line(tr("DirectX 12 установлен"), tr("Новые игры, которым он нужен, включат его сами")) {
                Button(tr("Удалить")) { engine.disconnectDirectX12() }.buttonStyle(QuietButton()).disabled(engine.isPlaying)
            }
        case .found:
            Line(tr("DirectX 12: осталось одно нажатие"), tr("Basalt скопирует файлы Apple и проверит их подпись. Займёт около 70 МБ")) {
                Button(tr("Подключить")) { engine.connectDirectX12() }.buttonStyle(QuietButton()).disabled(engine.isPlaying)
            }
        case .connecting:
            DownloadPanel(title: tr("Устанавливаю DirectX 12"), progress: nil, note: tr("Распаковываю и проверяю подпись Apple."))
        case .failed(let text): DirectX12Steps(title: tr("DirectX 12 не установился"), detail: text, isError: true)
        case .missing:
            DirectX12Steps(title: isNeeded ? tr("Нужно дополнение (DirectX 12)") : tr("DirectX 12 не установлен"),
                           detail: tr("Нужен многим новым играм. Его делает Apple и раздаёт бесплатно, ставится один раз для всех игр."))
        }
    }
}

/// Два шага: скачать у Apple и отдать файл Basalt. Файл можно выбрать или перетащить.
private struct DirectX12Steps: View {
    let title: String
    let detail: String
    var isError = false
    @Environment(EngineStore.self) private var engine
    @Environment(Navigator.self) private var navigator
    @Environment(Preferences.self) private var preferences
    @Environment(\.gameTint) private var gameTint
    @State private var isTargeted = false

    var body: some View {
        let isLocked = engine.isPlaying || engine.phase != .ready
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: 14, weight: .semibold))
                Text(detail).font(.system(size: 12)).foregroundStyle(isError ? AnyShapeStyle(.yellow) : AnyShapeStyle(.white.opacity(0.65)))
                    .fixedSize(horizontal: false, vertical: true)
            }
            step(1, tr("Скачай файл у Apple"), tr("Войди в Apple ID, подойдёт бесплатный, и загрузка начнётся сама. Файл весит \(DirectX12.downloadSize.shortSizeText).")) {
                Button(tr("Открыть сайт Apple")) { NSWorkspace.shared.open(DirectX12.download) }.buttonStyle(QuietButton())
            }
            step(2, tr("Выбери скачанный файл"), tr("\(DirectX12.fileName) в папке «Загрузки». Можно просто перетащить его сюда.")) {
                Button(tr("Выбрать файл")) { choose() }.buttonStyle(QuietButton())
            }
            Link(tr("Загрузка не началась? Открыть все загрузки Apple"), destination: DirectX12.allDownloads)
                .font(.system(size: 12)).foregroundStyle(.white.opacity(0.6)).help(tr("Нужна версия \(DirectX12.version)"))
        }
        .padding(16)
        .background(.white.opacity(isTargeted ? 0.12 : 0.05), in: .rect(cornerRadius: 14, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder((gameTint ?? preferences.accentRGB).color, style: StrokeStyle(lineWidth: 2, dash: [7, 5])).opacity(isTargeted ? 1 : 0).allowsHitTesting(false)
        }
        .dropDestination(for: URL.self) { files, _ in
            guard !isLocked, let file = files.first(where: \.isFileURL) else { return false }
            navigator.license = file
            return true
        } isTargeted: { isTargeted = $0 && !isLocked }
        .disabled(isLocked)
        .animation(.easeOut(duration: 0.15), value: isTargeted)
    }

    private func step(_ number: Int, _ title: String, _ detail: String, @ViewBuilder control: () -> some View) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text("\(number)").font(.system(size: 12, weight: .bold)).frame(width: 24, height: 24).background(.white.opacity(0.14), in: .circle)
            Line(title, detail, control: control)
        }
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.diskImage]
        panel.directoryURL = .downloadsDirectory
        panel.message = tr("Выбери \(DirectX12.fileName)")
        panel.prompt = tr("Выбрать")
        panel.begin { answer in
            if answer == .OK, let file = panel.url { navigator.license = file }
        }
    }
}

/// Лицензия Apple перед установкой. Принимает её сам человек.
struct LicenseDialog: View {
    /// Образ, который выбрал человек.
    let file: URL
    @Environment(EngineStore.self) private var engine
    @Environment(Navigator.self) private var navigator
    @State private var text = AttributedString()

    var body: some View {
        Dialog(width: 580, close: { navigator.license = nil }) {
            Text(tr("Лицензия Apple для DirectX 12")).font(.system(size: 20, weight: .bold))
            Text(tr("Поддержку DirectX 12 сделала Apple. Файлы бесплатные, но с условиями: только на компьютерах Apple, для проверки и оценки игр, без продажи. Полный текст ниже."))
                .font(.system(size: 14)).foregroundStyle(.white.opacity(0.78)).fixedSize(horizontal: false, vertical: true)
            ScrollView {
                Text(text).font(.system(size: 11)).foregroundStyle(.white.opacity(0.8))
                    .frame(maxWidth: .infinity, alignment: .leading).padding(14)
            }
            .frame(height: 220)
            .background(.black.opacity(0.3), in: .rect(cornerRadius: 12, style: .continuous))
            HStack(spacing: 12) {
                Spacer()
                Button(tr("Отмена")) { navigator.license = nil }.buttonStyle(QuietButton(height: 44)).keyboardShortcut(.cancelAction)
                Button(tr("Принимаю, установить")) {
                    navigator.license = nil
                    engine.installDirectX12(from: file)
                }
                .buttonStyle(PrimaryButton()).disabled(text.characters.isEmpty)
            }
            .padding(.top, 6)
        }
        .task {
            // Без текста лицензии соглашаться не с чем, поэтому и кнопка без него не работает.
            if let data = try? Data(contentsOf: engine.directX12License),
               let rich = try? NSAttributedString(data: data, options: [.documentType: NSAttributedString.DocumentType.rtf], documentAttributes: nil) {
                text = AttributedString(rich.string)
            }
        }
    }
}
