import Foundation
@testable import WindowsEngine

/// Как открывать игру и на каком она движке.
func checkWindowModes(_ check: (String, Bool) -> Void) throws {
    let (display, pane) = ((width: 1710, height: 1112), (width: 1440, height: 900))
    check("режим окна для Unity", GameKind.unity.arguments(for: .window, screen: display, window: pane) == ["-screen-fullscreen", "0", "-screen-width", "1440", "-screen-height", "900"]
        && GameKind.unity.arguments(for: .borderless, screen: display, window: pane).suffix(2) == ["-window-mode", "borderless"])
    check("режим окна для движков Valve и Unreal", GameKind.goldSource.arguments(for: .window, screen: display, window: pane) == ["-windowed", "-w", "1440", "-h", "900"] && GameKind.goldSource.arguments(for: .full, screen: display, window: pane) == ["-full"]
        && GameKind.unreal.arguments(for: .window, screen: display, window: pane) == ["-windowed", "-ResX=1440", "-ResY=900"])
    check("после окна весь экран снова полного размера", GameKind.unity.arguments(for: .full, screen: display, window: pane).contains("1710") && GameKind.oldUnity.arguments(for: .borderless, screen: display, window: pane).first == "-popupwindow")
    let shelf = URL.temporaryDirectory.appending(path: "basalt-kinds-\(UUID().uuidString)"), ancient = shelf.appending(path: "ancient"), plain = shelf.appending(path: "plain")
    defer { try? FileManager.default.removeItem(at: shelf) }
    try FileManager.default.createDirectory(at: ancient.appending(path: "INSIDE_Data"), withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: plain.appending(path: "Game_Data"), withIntermediateDirectories: true)
    try Data().write(to: ancient.appending(path: "INSIDE_Data/mainData"))
    check("старую Unity без app.info узнаём", GameKind(folder: ancient) == .oldUnity && UnityGame.isUnity(ancient) && UnityGame(folder: ancient) == nil)
    check("чужую папку _Data за Unity не принимаем", GameKind(folder: plain) == nil && !UnityGame.isUnity(plain))
    check("окно без рамки предлагаем только Unity", GameKind.unity.windowModes.contains(.borderless) && !GameKind.source.windowModes.contains(.borderless) && !GameKind.unreal.windowModes.contains(.borderless))
    check("«Как решит игра» не вмешивается, но отменяет прошлый выбор", GameKind.allKinds.allSatisfy { $0.arguments(for: .auto, screen: display, window: pane).isEmpty && !$0.arguments(for: .auto, screen: display, window: pane, isReset: true).isEmpty })
    check("своё окно в параметрах узнаём", ["-windowed", "-screen-width 1280", "-ResX=1280", "-novid -w 800"].allSatisfy(LaunchArguments.setsWindow) && !["-novid", "-dx11", "+name window", ""].contains(where: LaunchArguments.setsWindow))
    let common = #"c:\program files (x86)\steam\steamapps\common\"#
    check("служебные файлы Steam не игра", WindowsSteam.game(running: common + #"steamworks shared\_commonredist\vcredist\2022\vc_redist.x64.exe /quiet"#) == nil
        && WindowsSteam.game(running: common + #"steamworks shared\_commonredist\directx\jun2010\dxsetup.exe"#) == nil)
    check("а сама игра узнаётся", WindowsSteam.game(running: common + #"inside\inside.exe"#) == "inside" && WindowsSteam.game(running: #"c:\windows\notepad.exe"#) == nil)
}
