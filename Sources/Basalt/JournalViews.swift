import SwiftUI
import WindowsEngine

/// Сообщение об ошибке внизу окна. Висит, пока его не закроют: такое легко пропустить.
struct ProblemBanner: View {
    @Environment(EngineStore.self) private var engine
    @Environment(Preferences.self) private var preferences

    var body: some View {
        let problems = Problems.shared
        ZStack {
            if let problem = problems.current {
                HStack(alignment: .top, spacing: 14) {
                    Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 18)).foregroundStyle(.yellow)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(problem.title).font(.system(size: 14, weight: .semibold))
                        Text(problem.detail).font(.system(size: 13)).foregroundStyle(.white.opacity(0.78)).fixedSize(horizontal: false, vertical: true)
                        HStack(spacing: 10) {
                            if preferences.keepsJournal { Button(tr("Собрать отчёт")) { Task { await Health.saveReport(engine) } }.buttonStyle(QuietButton(height: 30)) }
                            Button(tr("Закрыть")) { problems.current = nil }.buttonStyle(QuietButton(height: 30))
                        }
                        .padding(.top, 6)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(18)
                .frame(width: 480)
                .background(Color(white: 0.14), in: .rect(cornerRadius: 18, style: .continuous))
                .overlay { RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(.white.opacity(0.14)).allowsHitTesting(false) }
                .shadow(color: .black.opacity(0.45), radius: 28, y: 10)
                .padding([.horizontal, .bottom], 24)
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .accessibilityElement(children: .contain)
            }
        }
        .animation(.smooth(duration: 0.35), value: problems.current)
    }
}

/// Журнал в настройках: выключатель и три действия.
struct JournalPanel: View {
    @Environment(EngineStore.self) private var engine
    @Environment(Preferences.self) private var preferences
    @State private var isErased = false

    private func show() { NSWorkspace.shared.activateFileViewerSelecting([Journal.shared.location]) }

    var body: some View {
        @Bindable var preferences = preferences
        Panel(title: tr("Если что-то не работает")) {
            Switch(tr("Вести журнал"), tr("Короткие записи о работе программы и ошибках. Хранятся только на этом Mac 14 дней, никуда не отправляются"), $preferences.values.keepsJournal)
            if preferences.keepsJournal {
                Line(tr("Отчёт для разработчика"), tr("Соберёт журнал в один файл без личных данных. Отправляешь его ты сам")) {
                    Button(tr("Собрать отчёт")) { Task { await Health.saveReport(engine) } }.buttonStyle(QuietButton())
                }
            }
            HStack(spacing: 10) {
                Button(tr("Показать журнал"), action: show).buttonStyle(QuietButton())
                Button(isErased ? tr("Журнал удалён") : tr("Удалить журнал")) {
                    Journal.shared.erase()
                    isErased = true
                }
                .buttonStyle(QuietButton()).disabled(isErased)
            }
        }
    }
}
