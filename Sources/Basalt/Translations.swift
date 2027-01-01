import Foundation

/// Переводы интерфейса. Каждый блок: русский текст из кода, английский, немецкий. {1}, {2} — места подстановки.
/// Полноту проверяет scripts/check-translations.py.
enum Translations {
    static let table: [String: (english: String, german: String)] = {
        var result: [String: (english: String, german: String)] = [:]
        for block in source.components(separatedBy: "\n\n") {
            let lines = block.split(separator: "\n").map(String.init)
            if lines.count == 3 { result[lines[0]] = (lines[1], lines[2]) }
        }
        return result
    }()

    private static let source = #"""
Basalt скопирует файлы Apple и проверит их подпись. Займёт около 70 МБ
Basalt will copy Apple's files and check their signature. Takes about 70 MB
Basalt kopiert die Dateien von Apple und prüft ihre Signatur. Braucht etwa 70 MB

Basalt соберёт случайный вид. Нажимай, пока не понравится
Basalt puts together a random look. Keep clicking until you like it
Basalt stellt einen zufälligen Stil zusammen. Klick, bis er dir gefällt

Basalt только спрашивает у GitHub, есть ли новая версия. Ставишь её ты сам
Basalt only asks GitHub whether there is a new version. You decide when to install it
Basalt fragt nur bei GitHub nach einer neuen Version. Installieren musst du sie selbst

Basalt хранит свою копию
Basalt keeps its own copy
Basalt speichert eine eigene Kopie

DirectX 12 не установился
DirectX 12 was not installed
DirectX 12 wurde nicht installiert

DirectX 12 не установлен
DirectX 12 is not installed
DirectX 12 ist nicht installiert

DirectX 12 установлен
DirectX 12 is installed
DirectX 12 ist installiert

DirectX 12: осталось одно нажатие
DirectX 12: one click left
DirectX 12: nur noch ein Klick

Mac и Windows
Mac and Windows
Mac und Windows

Rosetta от Apple не установилась. Проверь интернет и попробуй ещё раз.
Apple's Rosetta was not installed. Check your internet and try again.
Rosetta von Apple wurde nicht installiert. Prüfe dein Internet und versuch es noch mal.

Steam готов
Steam is ready
Steam ist bereit

Steam загружает список твоих игр. В первый раз это занимает несколько минут.
Steam is loading the list of your games. The first time this takes a few minutes.
Steam lädt die Liste deiner Spiele. Beim ersten Mal dauert das ein paar Minuten.

Steam закроется, загрузки остановятся. Чтобы снова играть, нужно будет ввести пароль. Скачанные игры останутся на месте.
Steam will close and downloads will stop. To play again you will need to enter your password. Downloaded games stay where they are.
Steam wird geschlossen, Downloads halten an. Zum Weiterspielen brauchst du dein Passwort. Geladene Spiele bleiben erhalten.

Steam не запускается
Steam does not start
Steam startet nicht

Steam не открылся
Steam didn’t open
Steam wurde nicht geöffnet

Steam подключён
Steam connected
Steam verbunden

Windows и старые Mac
Windows and older Macs
Windows und ältere Macs

{1} в папке «Загрузки». Можно просто перетащить его сюда.
{1} in your Downloads folder. You can also just drag it here.
{1} im Ordner „Downloads“. Du kannst sie auch einfach hierher ziehen.

{1} ГБ
{1} GB
{1} GB

{1} из {2}
{1} of {2}
{1} von {2}

{1} КБ/с
{1} KB/s
{1} KB/s

{1} МБ
{1} MB
{1} MB

{1} МБ/с
{1} MB/s
{1} MB/s

{1} мин
{1} min
{1} Min.

{1} ч
{1} h
{1} Std.

{1} ч {2} мин
{1} h {2} min
{1} Std. {2} Min.

{1}, в среднем {2} FPS
{1}, {2} FPS on average
{1}, im Schnitt {2} FPS

{1}, память {2}, macOS {3}
{1}, {2} memory, macOS {3}
{1}, {2} Arbeitsspeicher, macOS {3}

«Баланс» и «Быстро» действуют не во всех играх. Подсказка для остальных и отдельный выбор есть на странице игры, кнопка «Настройки игры».
“Balanced” and “Speed” don't work in every game. For the others there is a tip, and for each game its own choice, on the game's page under “Game settings”.
„Ausgewogen“ und „Tempo“ wirken nicht in jedem Spiel. Einen Tipp für die anderen und eine eigene Wahl gibt es auf der Spielseite unter „Spieleinstellungen“.

Аметист
Amethyst
Amethyst

Анимация под курсором
Animation on hover
Animation unter dem Mauszeiger

Античит этой игры не пускает Windows-версию на Mac.
This game’s anti-cheat blocks the Windows version on a Mac.
Der Anti-Cheat dieses Spiels blockiert die Windows-Version auf dem Mac.

Античит этой игры не работает на Mac.
This game’s anti-cheat doesn’t work on a Mac.
Der Anti-Cheat dieses Spiels funktioniert auf dem Mac nicht.

Арт игры
Game art
Spielgrafik

Базальт
Basalt
Basalt

Баланс
Balanced
Ausgewogen

Без анимации
None
Keine

Без входа игры Windows не запустятся. Пароль вводишь в окне Steam, Basalt его не видит.
Windows games won't start without signing in. You enter the password in the Steam window, Basalt never sees it.
Ohne Anmeldung starten Windows-Spiele nicht. Das Passwort gibst du im Steam-Fenster ein, Basalt sieht es nicht.

Без картинки
No picture
Kein Bild

Без фона
No background
Kein Hintergrund

Библиотека видна, игры для Mac уже можно запускать.
Your library is here, and Mac games are ready to play.
Deine Bibliothek ist da, und Mac-Spiele kannst du schon starten.

Большая картинка сверху
Big picture at the top
Großes Bild oben

Больше всего часов
Most played
Am meisten gespielt

Больше кадров, картинка мягче
More frames, softer picture
Mehr Bilder, weicheres Bild

Большие
Large
Groß

Быстрее, почти без потерь
Faster, almost no loss
Schneller, fast ohne Verlust

Быстро
Speed
Tempo

В игре
Play time
Spielzeit

В игре {1}
Play time: {1}
Spielzeit: {1}

В избранное
Add to favorites
Zu Favoriten hinzufügen

В настройках самой игры поставь разрешение поменьше, например {1}×{2}, и убавь тени и текстуры.
In the game's own settings, pick a lower resolution such as {1}×{2}, and turn down shadows and textures.
Wähle in den Einstellungen des Spiels eine kleinere Auflösung, etwa {1}×{2}, und reduziere Schatten und Texturen.

В первый раз Steam обновляется, это может занять несколько минут.
The first time Steam updates itself, which can take several minutes.
Beim ersten Mal aktualisiert sich Steam, das kann mehrere Minuten dauern.

Steam скачивает обновление: {1}. Потом откроется окно входа.
Steam is downloading an update: {1}. Then the sign-in window opens.
Steam lädt ein Update: {1}. Danach öffnet sich das Anmeldefenster.

В прошлый раз Basalt закрылся из-за сбоя
Basalt crashed last time
Basalt ist letztes Mal abgestürzt

Вернуть
Restore
Einblenden

Вернуть {1}
Restore {1}
{1} einblenden

Вернуть все
Restore all
Alle einblenden

Вернуть исходный вид
Restore the original look
Ursprüngliches Aussehen wiederherstellen

Вести журнал
Keep a log
Protokoll führen

Вид
Shape
Form

Вино
Wine
Wein

Вместе с ним поставится Rosetta от Apple. Нажимая кнопку, ты принимаешь её лицензию.
Apple's Rosetta will be installed with it. By clicking the button you accept its licence.
Dabei wird Rosetta von Apple installiert. Mit dem Klick akzeptierst du dessen Lizenz.

Внутри журнал Basalt, сообщения Steam и сведения о Mac. Имени, почты и паролей там нет.
Contains the Basalt log, Steam messages and details about the Mac. No name, email or passwords.
Enthält das Basalt-Protokoll, Steam-Meldungen und Angaben zum Mac. Kein Name, keine E-Mail, keine Passwörter.

Войди в Apple ID, подойдёт бесплатный, и загрузка начнётся сама. Файл весит {1}.
Sign in with your Apple ID, a free one is enough, and the download starts by itself. The file is {1}.
Melde dich mit deiner Apple-ID an, eine kostenlose genügt, dann startet der Download von selbst. Die Datei hat {1}.

Войди в Steam
Sign in to Steam
Melde dich bei Steam an

Войти
Sign in
Anmelden

Войти в Steam
Sign in to Steam
Bei Steam anmelden

Вперёд
Forward
Vor

Время в игре
Play time
Spielzeit

Все игры
All games
Alle Spiele

Всё в порядке, можно играть.
All good, you can play.
Alles in Ordnung, du kannst spielen.

Вход сохранён. Steam сейчас закрыт и откроется сам вместе с игрой.
You stay signed in. Steam is closed now and will open by itself with a game.
Du bleibst angemeldet. Steam ist gerade geschlossen und öffnet sich mit einem Spiel von selbst.

Выбери {1}
Choose {1}
Wähle {1}

Выбери скачанный файл
Choose the downloaded file
Wähle die geladene Datei

Выбрать
Choose
Auswählen

Выбрать другую
Choose another
Anderes wählen

Выбрать файл
Choose file
Datei wählen

Выйти
Sign out
Abmelden

Выйти из Steam?
Sign out of Steam?
Von Steam abmelden?

Выйти не получилось: Steam не закрылся. Закрой его сам и попробуй ещё раз.
Could not sign out: Steam did not close. Close it yourself and try again.
Abmelden nicht möglich: Steam wurde nicht beendet. Schließ es selbst und versuch es noch mal.

Выхожу из Steam
Signing out of Steam
Steam-Abmeldung läuft

Выше: {1}
Move up: {1}
Nach oben: {1}

Вышла версия {1}
Version {1} is out
Version {1} ist da

Главная
Home
Startseite

Главная и меню
Home and menu
Start und Menü

Готова к игре
Ready to play
Spielbereit

Готовлю
Preparing
Vorbereiten

Готово
Done
Fertig

Готовые стили
Ready-made styles
Fertige Stile

Градиент
Gradient
Verlauf

Графит
Graphite
Graphit

Для знатоков
For experts
Für Kenner

Для игр примерно до 2012 года. Сетевые игры не затрагивает: античит принял бы это за взлом
For games from before about 2012. Online games are left alone: anti-cheat would mistake it for a hack
Für Spiele bis etwa 2012. Onlinespiele bleiben unberührt: Anti-Cheat würde es für einen Hack halten

Добро пожаловать в Basalt
Welcome to Basalt
Willkommen bei Basalt

Должна идти плавно
Should run smoothly
Sollte flüssig laufen

Ей нужен DirectX 12. Подключи его в настройках Basalt, раздел «Игры».
It needs DirectX 12. Connect it in Basalt settings, under “Games”.
Es braucht DirectX 12. Verbinde es in den Basalt-Einstellungen unter „Spiele“.

Если Steam о чём-то спросит, ответь в его окне.
If Steam asks something, answer in its window.
Wenn Steam etwas fragt, antworte in seinem Fenster.

Если Steam просит войти или обновиться, загляни в его окно.
If Steam wants you to sign in or update, check its window.
Wenn Steam eine Anmeldung oder ein Update verlangt, schau in sein Fenster.

Если что-то не работает
If something doesn't work
Wenn etwas nicht funktioniert

Есть для Mac, но ты ещё не играл
On Mac, not played yet
Für Mac, noch nicht gespielt

Есть родная версия для Mac
There is a native Mac version
Es gibt eine native Mac-Version

Есть родная версия для Mac. Установит её Steam.
There’s a native Mac version. Steam will install it.
Es gibt eine native Mac-Version. Steam installiert sie.

Журнал удалён
Log deleted
Protokoll gelöscht

Загляни в окно Steam: возможно, он ждёт ответа или обновляет игру.
Check the Steam window: it may be waiting for an answer or updating the game.
Schau ins Steam-Fenster: Vielleicht wartet es auf eine Antwort oder aktualisiert das Spiel.

Загрузка не началась? Открыть все загрузки Apple
Download did not start? Open all Apple downloads
Download startet nicht? Alle Apple-Downloads öffnen

Загрузкой управляет Steam для Windows.
Steam for Windows manages the download.
Steam für Windows verwaltet den Download.

Загрузкой управляет Steam.
Steam manages the download.
Steam verwaltet den Download.

Закат
Sunset
Abendrot

Закончи игру и перезапусти Basalt, когда будет удобно.
Finish your game and restart Basalt when it suits you.
Spiel in Ruhe zu Ende und starte Basalt neu, wenn es dir passt.

Закрывать окно Steam во время игры
Close the Steam window while playing
Steam-Fenster beim Spielen schließen

Закрываю Steam и стираю сохранённый вход.
Closing Steam and removing the saved sign-in.
Steam wird geschlossen und die gespeicherte Anmeldung gelöscht.

Закрыто
Closed
Geschlossen

Закрыть
Close
Schließen

Занимает {1} вместе с играми
Uses {1} including games
Belegt {1} einschließlich Spielen

Занимают {1}
{1} in total
Insgesamt {1}

Запускаю
Starting
Wird gestartet

Запускаю Steam
Starting Steam
Steam wird gestartet

Запущен, нужно войти
Running, sign-in needed
Läuft, Anmeldung nötig

Здесь будут игры, которые ты установишь.
Games you install will appear here.
Hier erscheinen die Spiele, die du installierst.

Здесь пока пусто
Nothing here yet
Noch nichts hier

Значки
Badges
Symbole

Золото
Gold
Gold

Игра
Game
Spiel

Игра всё равно откроется
The game will still open
Das Spiel öffnet sich trotzdem

Игра запущена
The game is running
Das Spiel läuft

Игра откроется через Steam.
The game will open through Steam.
Das Spiel wird über Steam geöffnet.

Игра пока не открылась
The game has not opened yet
Das Spiel hat sich noch nicht geöffnet

Игра сразу закрылась
The game closed right away
Das Spiel wurde sofort beendet

Играть
Play
Spielen

Играть можно
Playable
Spielbar

Игре тяжело на этом Mac
Too heavy for this Mac
Zu schwer für diesen Mac

Игры
Games
Spiele

Игры для Windows
Windows games
Windows-Spiele

Игры и настройки на месте. Если это повторяется, собери отчёт и отправь его разработчику.
Your games and settings are safe. If it happens again, create a report and send it to the developer.
Spiele und Einstellungen sind noch da. Wenn es wieder passiert, erstell einen Bericht und schick ihn dem Entwickler.

Игры могут работать хуже. Закрой Basalt и открой ещё раз.
Games may run worse. Close Basalt and open it again.
Spiele laufen vielleicht schlechter. Schließ Basalt und öffne es noch mal.

Идёт игра
A game is running
Ein Spiel läuft

Идёт нормально
Runs fine
Läuft ordentlich

Идёт плавно
Runs smoothly
Läuft flüssig

Избранное
Favorites
Favoriten

Избранное и скрытые игры останутся
Favorites and hidden games stay
Favoriten und ausgeblendete Spiele bleiben

Иначе он не сможет обновляться. Закрой Basalt, перетащи его из папки, куда скачал, в «Программы» и открой уже оттуда. Игры и настройки сохранятся.
Otherwise it can't update. Close Basalt, drag it from the folder you downloaded it to into Applications, and open it from there. Your games and settings stay.
Sonst kann es sich nicht aktualisieren. Schließ Basalt, zieh es aus dem Download-Ordner in „Programme“ und öffne es von dort. Spiele und Einstellungen bleiben erhalten.

Как в системе
Same as system
Wie im System

Как играть
How to play
So spielst du

Как у всех
Same as others
Wie alle

Картинка
Picture
Bild

Карточки
Cards
Karten

Кварц
Quartz
Quarz

Кнопки и подсветка берут оттенок из обложки
Buttons and glow take their colour from the cover
Knöpfe und Leuchten übernehmen die Farbe des Covers

Короткие записи о работе программы и ошибках. Хранятся только на этом Mac 14 дней, никуда не отправляются
Short notes about what the app does and its errors. Kept only on this Mac for 14 days, never sent anywhere
Kurze Notizen über das Programm und Fehler. Bleiben 14 Tage nur auf diesem Mac, werden nirgendwohin gesendet

Красиво
Quality
Schön

Круглые
Round
Rund

Лайм
Lime
Limette

Лес
Forest
Wald

Лицензия Apple для DirectX 12
Apple licence for DirectX 12
Apple-Lizenz für DirectX 12

Лёд
Ice
Eis

Магма
Magma
Magma

Маленькие
Small
Klein

Меньше минуты
Under a minute
Unter 1 Min.

Меню слева
Side menu
Seitenmenü

Меню у верхнего края экрана сменит язык после перезапуска Basalt.
The menu bar at the top of the screen changes language after you restart Basalt.
Die Menüleiste am oberen Bildschirmrand wechselt die Sprache nach einem Neustart von Basalt.

Менять не обязательно
You don't have to change these
Muss man nicht ändern

Местами были рывки
Stuttered in places
Stellenweise Ruckler

Минимум
Minimal
Minimal

Может подтормаживать
May stutter
Kann ruckeln

Можно пользоваться Basalt, установка идёт в фоне.
You can keep using Basalt while it installs in the background.
Du kannst Basalt weiter nutzen, die Installation läuft im Hintergrund.

Мягкая
Gentle
Sanft

Мягкие
Soft
Weich

Мята
Mint
Minze

На диске
On disk
Belegt

На этом Mac уже есть Steam. Можно сразу посмотреть библиотеку, а остальное сделать потом.
This Mac already has Steam. You can look at the library right away and do the rest later.
Auf diesem Mac gibt es schon Steam. Du kannst die Bibliothek sofort ansehen und den Rest später machen.

Назад
Back
Zurück

Название
Name
Name

Найти игру
Find a game
Spiel suchen

Настраиваю под этот Mac
Tuning for this Mac
Anpassung an diesen Mac

настройка Windows
setting up Windows
Windows einrichten

Настройки
Settings
Einstellungen

Настройки игры
Game settings
Spieleinstellungen

Настройки…
Settings…
Einstellungen …

Не больше 30 кадров: Mac меньше греется и дольше держит заряд
No more than 30 frames: the Mac stays cooler and the battery lasts longer
Höchstens 30 Bilder: Der Mac bleibt kühler und der Akku hält länger

Не видишь новую игру?
Missing a new game?
Neues Spiel fehlt?

Не запускалась
Never played
Nie gespielt

Не запустится
Won’t run
Läuft nicht

Не запустится на Mac
Won’t run on a Mac
Läuft nicht auf dem Mac

Не знаешь, что выбрать?
Can't decide?
Keine Idee?

Не удалось взять эту картинку. Выбери другую.
Couldn’t use this picture. Choose another one.
Dieses Bild lässt sich nicht verwenden. Wähle ein anderes.

Не удалось прочитать библиотеку Steam. Открой Steam, дождись загрузки библиотеки и нажми «Обновить».
Couldn’t read your Steam library. Open Steam, wait for the library to load, then click “Refresh”.
Deine Steam-Bibliothek konnte nicht gelesen werden. Öffne Steam, warte, bis die Bibliothek geladen ist, und klicke auf „Aktualisieren“.

Не удалось скачать {1}. Проверь интернет и нажми «Повторить»: загрузка продолжится с того же места.
Could not download {1}. Check your internet and click “Try again”: the download continues where it stopped.
{1} konnte nicht geladen werden. Prüfe dein Internet und klick auf „Erneut versuchen“: Der Download geht dort weiter.

Не установлена
Not installed
Nicht installiert

Недавние
Recent
Zuletzt gespielt

Неон
Neon
Neon

Нет аккаунта?
No account?
Kein Konto?

Нет данных
No data
Keine Daten

Нет связи со Steam
No connection to Steam
Keine Verbindung zu Steam

Ниже: {1}
Move down: {1}
Nach unten: {1}

Ничего не нашлось
Nothing found
Nichts gefunden

Новые игры, которым он нужен, включат его сами
Newer games that need it turn it on by themselves
Neuere Spiele, die es brauchen, schalten es selbst ein

Ночь
Night
Nacht

Нужен многим новым играм. Его делает Apple и раздаёт бесплатно, ставится один раз для всех игр.
Many newer games need it. Apple makes it and gives it away for free, you install it once for all games.
Viele neuere Spiele brauchen es. Apple stellt es kostenlos bereit, du installierst es einmal für alle Spiele.

Нужна версия {1}
You need version {1}
Du brauchst Version {1}

Нужно войти в Steam
Sign in to Steam
Bei Steam anmelden

О программе
About
Über Basalt

Обложки
Covers
Cover

Обновить
Refresh
Aktualisieren

Обновить библиотеку
Refresh library
Bibliothek aktualisieren

Обновиться не вышло. Попробуй позже или скачай новую версию со страницы на GitHub.
The update did not work. Try again later or download the new version from the GitHub page.
Das Update hat nicht geklappt. Versuch es später noch mal oder lade die neue Version von der GitHub-Seite.

Обновление готово
The update is ready
Das Update ist bereit

Обновление не установилось
The update was not installed
Das Update wurde nicht installiert

Обновления приходят с GitHub
Updates come from GitHub
Updates kommen von GitHub

Обновляю
Refreshing
Wird aktualisiert

Обновляю Basalt
Updating Basalt
Basalt wird aktualisiert

Общая настройка
Shared setting
Gemeinsame Einstellung

Обычно
Normal
Normal

Обычно это занимает до минуты.
This usually takes up to a minute.
Das dauert meist bis zu einer Minute.

Обычно это старые или служебные записи
Usually old or technical entries
Meist alte oder technische Einträge

Обычный
Standard
Standard

Океан
Ocean
Ozean

Она быстрее той, что стоит сейчас.
It is faster than the one installed now.
Sie ist schneller als die installierte.

Она быстрее, но для неё нужен обычный Steam для Mac. Можно играть и в Windows-версию.
It is faster but needs the regular Steam for Mac. You can also play the Windows version.
Sie ist schneller, braucht aber das normale Steam für Mac. Du kannst auch die Windows-Version spielen.

Освободится {1}.
This frees up {1}.
Dadurch werden {1} frei.

Освобождает память. Steam остаётся работать в фоне
Frees memory. Steam keeps running in the background
Macht Speicher frei. Steam läuft im Hintergrund weiter

осталось {1} мин
{1} min left
noch {1} Min.

осталось {1} с
{1} s left
noch {1} s

осталось {1} ч {2} мин
{1} h {2} min left
noch {1} Std. {2} Min.

осталось несколько секунд
a few seconds left
noch ein paar Sekunden

Остановить
Stop
Stoppen

Откроется Steam для Windows. Пароль вводишь в его окне, Basalt его не видит.
Steam for Windows will open. You enter your password in its window, and Basalt never sees it.
Steam für Windows wird geöffnet. Du gibst dein Passwort in dessen Fenster ein, Basalt sieht es nicht.

Откроется окно Steam. Пароль вводишь в нём, Basalt его не видит.
The Steam window will open. You enter the password there, Basalt never sees it.
Das Steam-Fenster öffnet sich. Dort gibst du das Passwort ein, Basalt sieht es nicht.

Открой Steam, чтобы он обновил список игр.
Open Steam so it can update your game list.
Öffne Steam, damit es deine Spieleliste aktualisiert.

Открой игру и нажми на сердце, чтобы она появилась здесь.
Open a game and click the heart to see it here.
Öffne ein Spiel und klicke auf das Herz, damit es hier erscheint.

Открываю
Opening
Wird geöffnet

Открываю Steam
Opening Steam
Steam wird geöffnet

Открываю игру
Opening the game
Spiel wird geöffnet

Открыто
Open
Geöffnet

Открыть
Open
Öffnen

Открыть «Программы»
Open Applications
„Programme“ öffnen

Открыть сайт Apple
Open Apple's website
Apple-Website öffnen

Отмена
Cancel
Abbrechen

Отметь в окне Steam «Запомнить меня», чтобы не входить каждый раз.
Tick “Remember me” in the Steam window so you don't have to sign in every time.
Setz im Steam-Fenster das Häkchen „Angemeldet bleiben“, dann musst du dich nicht jedes Mal anmelden.

Отчёт для разработчика
Report for the developer
Bericht für den Entwickler

Отчёт не сохранился
The report was not saved
Der Bericht wurde nicht gespeichert

Оформление
Appearance
Aussehen

Первый запуск бывает долгим. Если Steam о чём-то спросил, ответь в его окне.
The first start can take a while. If Steam asked something, answer in its window.
Der erste Start kann dauern. Wenn Steam etwas gefragt hat, antworte in seinem Fenster.

Перезапусти Mac и попробуй ещё раз. Если не поможет, собери отчёт в настройках.
Restart the Mac and try again. If that doesn't help, create a report in settings.
Starte den Mac neu und versuch es noch mal. Wenn das nicht hilft, erstell in den Einstellungen einen Bericht.

Перезапустить
Restart
Neu starten

Перенеси Basalt в «Программы»
Move Basalt to Applications
Verschiebe Basalt in „Programme“

Перенеси Basalt в папку «Программы» и открой оттуда: здесь macOS не даст его заменить.
Move Basalt to the Applications folder and open it from there: macOS won't let it be replaced here.
Verschiebe Basalt in den Ordner „Programme“ und öffne es von dort: Hier lässt macOS es nicht ersetzen.

Плотно
Tight
Eng

Повторить
Try again
Erneut versuchen

подготовка Windows
preparing Windows
Windows vorbereiten

Поддержку DirectX 12 сделала Apple. Файлы бесплатные, но с условиями: только на компьютерах Apple, для проверки и оценки игр, без продажи. Полный текст ниже.
Apple made the DirectX 12 support. The files are free but have conditions: only on Apple computers, for testing and evaluating games, not for sale. The full text is below.
Die DirectX-12-Unterstützung stammt von Apple. Die Dateien sind kostenlos, aber mit Bedingungen: nur auf Apple-Computern, zum Testen und Bewerten von Spielen, kein Verkauf. Der volle Text steht unten.

Подействует при следующем запуске.
Takes effect at the next start.
Wirkt beim nächsten Start.

Подключаюсь
Connecting
Verbinde

Подключить
Connect
Verbinden

Подробнее
Details
Details

Подтверди удаление в окне Steam.
Confirm the removal in the Steam window.
Bestätige das Löschen im Steam-Fenster.

Подтверди установку в окне Steam.
Confirm the installation in the Steam window.
Bestätige die Installation im Steam-Fenster.

Позже
Later
Später

Пока ничего не скрыто. Чтобы скрыть игру, нажми на карточку правой кнопкой.
Nothing is hidden yet. To hide a game, right-click its card.
Noch nichts ausgeblendet. Klicke mit der rechten Maustaste auf eine Karte, um ein Spiel auszublenden.

Показать Steam
Show Steam
Steam zeigen

Показать в Finder
Show in Finder
Im Finder zeigen

Показать журнал
Show log
Protokoll zeigen

Показать игры
Show games
Spiele zeigen

Показать игры {1}
Show games of {1}
Spiele von {1} zeigen

Показать окно Steam
Show the Steam window
Steam-Fenster zeigen

Показывать FPS в игре
Show FPS in games
FPS im Spiel anzeigen

Полночь
Midnight
Mitternacht

Поменяй что-то одно и попробуй снова.
Change one thing and try again.
Ändere eine Sache und versuch es noch mal.

Помогает играм примерно до 2012 года
Helps games from before about 2012
Hilft Spielen bis etwa 2012

Попробовать ещё раз
Try again
Noch mal versuchen

Попробуй ещё раз или выбери другую папку.
Try again or choose another folder.
Versuch es noch mal oder wähl einen anderen Ordner.

Попробуй ещё раз. Если не поможет, открой настройки игры и смени способ запуска.
Try again. If that doesn't help, open the game settings and change how it starts.
Versuch es noch mal. Wenn das nicht hilft, ändere in den Spieleinstellungen die Startart.

Порядок
Order
Reihenfolge

Последний запуск
Last played
Zuletzt gespielt

Последний запуск {1}
Last played {1}
Zuletzt gespielt: {1}

Последняя игра
Last played game
Zuletzt gespieltes Spiel

При запуске открывать
Open at start
Beim Start öffnen

Принимаю, установить
Accept and install
Akzeptieren und installieren

Приятной игры!
Have fun!
Viel Spaß!

Проверить обновления
Check for updates
Nach Updates suchen

Проверь интернет и попробуй ещё раз. Basalt продолжает работать как раньше.
Check your internet and try again. Basalt keeps working as before.
Prüfe dein Internet und versuch es noch mal. Basalt läuft weiter wie bisher.

Проверь интернет. Если он работает, открой Steam и посмотри, что он пишет.
Check your internet. If it works, open Steam and see what it says.
Prüfe dein Internet. Wenn es funktioniert, öffne Steam und schau, was dort steht.

Проверь, что приложение Steam установлено на этом Mac.
Check that the Steam app is installed on this Mac.
Prüfe, ob die Steam-App auf diesem Mac installiert ist.

Проверять обновления раз в день
Check for updates once a day
Einmal täglich nach Updates suchen

Проверяю
Checking
Wird geprüft

Проверяю обновление
Checking the update
Update wird geprüft

Просторно
Roomy
Weit

Прочитать список Steam заново
Read the Steam list again
Steam-Liste neu einlesen

Прятать игры без обложки
Hide games without a cover
Spiele ohne Cover ausblenden

Радужный перелив
Rainbow shimmer
Regenbogenschimmer

Размер
Size
Größe

Размер на диске
Size on disk
Größe auf der Festplatte

Размыть картинку
Blur the picture
Bild weichzeichnen

Разработчик не указал, какая видеокарта нужна, поэтому оценить нельзя.
The developer did not say which graphics card is needed, so there is no estimate.
Der Entwickler nennt keine Grafikkarte, daher gibt es keine Schätzung.

распаковка
unpacking
Entpacken

Распаковываю
Unpacking
Wird entpackt

Распаковываю и проверяю подпись Apple.
Unpacking and checking Apple's signature.
Wird entpackt, die Signatur von Apple wird geprüft.

Расстояние
Spacing
Abstand

Родная версия для Mac, самый быстрый вариант.
Native Mac version, the fastest option.
Native Mac-Version, die schnellste Variante.

Ряды с играми
Game rows
Spielereihen

Сам выберет
Automatic
Automatisch

Самая чёткая картинка
The sharpest picture
Das schärfste Bild

Сапфир
Sapphire
Saphir

Сброс
Reset
Zurücksetzen

Сбросить
Reset
Zurücksetzen

Свайп двумя пальцами вправо или ⌘[
Swipe right with two fingers or ⌘[
Mit zwei Fingern nach rechts wischen oder ⌘[

Сверяю подпись, чтобы не поставить подделку.
Verifying the signature so that no fake gets installed.
Die Signatur wird geprüft, damit keine Fälschung installiert wird.

Свой цвет
Custom color
Eigene Farbe

Своя картинка
Own picture
Eigenes Bild

Сейчас программа закроется и откроется снова.
The app will close and open again in a moment.
Das Programm schließt sich gleich und öffnet sich wieder.

Сейчас стоит {1}. Загрузка {2}.
You have {1}. The download is {2}.
Installiert ist {1}. Download {2}.

Серверы с защитой VAC могут не пустить на Mac.
Servers protected by VAC may refuse a Mac.
VAC-geschützte Server lassen Macs eventuell nicht zu.

Скачай файл у Apple
Download the file from Apple
Lade die Datei von Apple

Скачанные
Downloaded
Installiert

Скачать Steam для Mac
Get Steam for Mac
Steam für Mac laden

Скачивается
Downloading
Wird geladen

Скачивается, {1}%
Downloading, {1}%
Wird geladen, {1} %

Скачиваю обновление
Downloading the update
Update wird geladen

Скорее не потянет
Probably too heavy
Wohl zu schwer

Скрытые игры
Hidden games
Ausgeblendete Spiele

Скрыть
Hide
Ausblenden

Скрыть из библиотеки
Hide from library
In der Bibliothek ausblenden

Слива
Plum
Pflaume

Случайная
Random
Zufällig

Смотрю требования игры в магазине Steam.
Looking up the game’s requirements in the Steam store.
Die Anforderungen des Spiels werden im Steam-Shop abgerufen.

Сначала закрой игру
Close the game first
Beende zuerst das Spiel

Соберёт журнал в один файл без личных данных. Отправляешь его ты сам
Puts the log into one file without personal data. You send it yourself
Packt das Protokoll ohne persönliche Daten in eine Datei. Verschicken musst du sie selbst

Собираю библиотеку
Collecting your library
Bibliothek wird gesammelt

Собрать отчёт
Create report
Bericht erstellen

Сортировка
Sort by
Sortierung

Сортировка: {1}
Sort by: {1}
Sortierung: {1}

Список игр
Game list
Spieleliste

Способ запуска
How it starts
Startart

Средние
Medium
Mittel

Ставлю Rosetta
Installing Rosetta
Rosetta wird installiert

Ставлю Steam
Installing Steam
Steam wird installiert

Стиль {1}
{1} style
Stil {1}

Стоит Windows-версия. У игры есть и родная для Mac, она быстрее.
The Windows version is installed. There’s also a native Mac version, which is faster.
Die Windows-Version ist installiert. Es gibt auch eine native Mac-Version, die schneller ist.

Столько кадров в секунду игра показала на твоём Mac в прошлый раз.
That is how many frames per second the game showed on your Mac last time.
So viele Bilder pro Sekunde zeigte das Spiel zuletzt auf deinem Mac.

Страница на GitHub
GitHub page
GitHub-Seite

Строгие
Sharp
Eckig

Считаю
Estimating
Wird geschätzt

Счётчик кадров в углу экрана
A frame counter in the corner of the screen
Ein Bildzähler in der Bildschirmecke

Твоя библиотека
Your library
Deine Bibliothek

Текст поверх фона читается легче
Makes text over the background easier to read
Text auf dem Hintergrund ist leichter lesbar

Кадров в секунду
Frames per second
Bilder pro Sekunde

Только Windows
Windows only
Nur Windows

Только значки
Icons only
Nur Symbole

Ты играл {1}
You played for {1}
Du hast {1} gespielt

Тёмный
Dark
Dunkel

У тебя последняя версия
You have the latest version
Du hast die neueste Version

Убрать из избранного
Remove from favorites
Aus Favoriten entfernen

Углы
Corners
Ecken

Удалить
Delete
Löschen

Удалить {1}
Delete {1}
{1} löschen

Удалить «{1}»?
Delete “{1}”?
„{1}“ löschen?

Удалить журнал
Delete log
Protokoll löschen

Удалить игру
Delete game
Spiel löschen

Удалить с диска…
Delete from disk…
Von der Festplatte löschen …

Удаляю
Deleting
Wird gelöscht

Удиви меня
Surprise me
Überrasch mich

Уже нашлось игр: {1}. Остальные появятся сами.
Games found so far: {1}. The rest will appear by themselves.
Bisher gefundene Spiele: {1}. Der Rest erscheint von selbst.

Узкое меню
Narrow menu
Schmales Menü

Ускорение старых игр
Speed up old games
Alte Spiele beschleunigen

Ускорять старые вычисления
Speed up older math
Ältere Berechnungen beschleunigen

Устанавливаю DirectX 12
Installing DirectX 12
DirectX 12 wird installiert

Установить
Install
Installieren

установка Steam
installing Steam
Steam installieren

Установка идёт через Steam для Windows.
Steam for Windows will install it.
Die Installation läuft über Steam für Windows.

Файл {1} скачался с ошибкой. Попробуй ещё раз.
The file {1} was damaged during download. Try again.
Die Datei {1} wurde fehlerhaft geladen. Versuche es erneut.

Файл не открылся. Возможно, он скачался не до конца. Скачай его ещё раз.
The file did not open. The download may be incomplete. Download it again.
Die Datei lässt sich nicht öffnen. Vielleicht wurde sie nicht ganz geladen. Lade sie noch einmal.

Файл обновления не прошёл проверку подписи, поэтому Basalt его не поставил. Попробуй позже.
The update failed the signature check, so Basalt did not install it. Try again later.
Das Update hat die Signaturprüfung nicht bestanden, deshalb hat Basalt es nicht installiert. Versuch es später noch mal.

Фон
Background
Hintergrund

Хочешь быстрее?
Want it faster?
Soll es schneller sein?

Цвет кнопок
Button colour
Farbe der Knöpfe

Цвет от игры
Colour from the game
Farbe vom Spiel

Цвет фона
Background colour
Hintergrundfarbe

Цвета
Colors
Farben

Цветная рамка и блики, когда наводишь на обложку
A coloured frame and glints when you point at a cover
Farbiger Rahmen und Glanz, wenn du auf ein Cover zeigst

Число игр
Game count
Anzahl der Spiele

Читаю библиотеку
Reading your library
Bibliothek wird gelesen

Что важнее?
What matters more?
Was ist wichtiger?

Что показывать
What to show
Was angezeigt wird

Что-то пошло не так. Попробуй ещё раз, а если не поможет, собери отчёт в настройках.
Something went wrong. Try again, and if that doesn't help, create a report in settings.
Etwas ist schiefgelaufen. Versuch es noch mal, und wenn das nicht hilft, erstell in den Einstellungen einen Bericht.

Чёрный
Black
Schwarz

Широкие
Wide
Breit

Шла нормально
Ran fine
Lief ordentlich

Шла плавно
Ran smoothly
Lief flüssig

Эта сборка обновляется только вручную
This build can only be updated by hand
Dieser Build lässt sich nur von Hand aktualisieren

Это версия {1}, а Basalt работает с {2}. Скачай её по кнопке ниже.
This is version {1}, but Basalt works with {2}. Download that one with the button below.
Das ist Version {1}, Basalt arbeitet aber mit {2}. Lade sie mit dem Knopf unten.

Это не тот файл. Нужен {1} с сайта Apple.
This is not the right file. You need {1} from Apple's website.
Das ist die falsche Datei. Du brauchst {1} von der Apple-Website.

Этот Mac
This Mac
Dieser Mac

Язык
Language
Sprache

Янтарь
Amber
Bernstein

Яркая
Vivid
Kräftig

Яркий
Vivid
Kräftig

Яркость
Brightness
Helligkeit

В папке пока пусто
This folder is empty
Dieser Ordner ist noch leer

В папку
Add to Folder
In Ordner

Во что сыграем?
What shall we play?
Was spielen wir?

Все
All
Alle

Вся история
Full history
Ganzer Verlauf

Вчера
Yesterday
Gestern

Выбрать игры
Choose games
Spiele auswählen

Здесь будут игры, в которые ты играл, последние сверху.
Games you have played will show up here, latest first.
Hier erscheinen Spiele, die du gespielt hast, die letzten zuerst.

Игр: {1}
Games: {1}
Spiele: {1}

Игры в папке
Games in this folder
Spiele im Ordner

Игры останутся в библиотеке
The games stay in your library
Die Spiele bleiben in deiner Bibliothek

Изменить
Edit
Bearbeiten

Изменить папку
Edit folder
Ordner bearbeiten

Изменить папку…
Edit Folder…
Ordner bearbeiten…

История
History
Verlauf

Когда-то давно
A long time ago
Vor langer Zeit

На этой неделе
This week
Diese Woche

Новая папка
New folder
Neuer Ordner

Новая папка…
New Folder…
Neuer Ordner…

Опустить ниже
Move Down
Nach unten

Папки
Folders
Ordner

Перетащи обложку на папку в меню слева или выбери игры списком.
Drag a cover onto the folder in the sidebar or pick games from a list.
Zieh ein Cover auf den Ordner in der Seitenleiste oder wähle Spiele aus einer Liste.

Поднять выше
Move Up
Nach oben

Сегодня
Today
Heute

Сохранить
Save
Speichern

Точно удалить?
Delete for sure?
Wirklich löschen?

Удалить папку
Delete folder
Ordner löschen

сыграно {1} ч
{1} h played
{1} Std. gespielt

↩ играть или открыть · ⌘↩ страница игры
↩ play or open · ⌘↩ game page
↩ spielen oder öffnen · ⌘↩ Spielseite

Игра скрыта
Game hidden
Spiel ausgeblendet

Скрыто: {1}
Hidden: {1}
Ausgeblendet: {1}

Вернуть можно и позже: Настройки, раздел «Игры»
You can bring it back later in Settings, under Games
Später zurückholen: Einstellungen, Bereich „Spiele“

Отменить
Undo
Rückgängig

Занимает {1}
Takes up {1}
Belegt {1}

Установлена
Installed
Installiert

Steam закрыт и откроется сам вместе с игрой
Steam is closed and will open by itself with a game
Steam ist geschlossen und öffnet sich zusammen mit einem Spiel

Steam открыт
Steam is open
Steam ist geöffnet

Steam подключается. Игры появятся здесь сами.
Steam is being connected. Your games will show up here by themselves.
Steam wird verbunden. Deine Spiele erscheinen hier von selbst.

Steam подключён, игр в библиотеке: {1}.
Steam is connected, games in your library: {1}.
Steam ist verbunden, Spiele in deiner Bibliothek: {1}.

Войти в аккаунт
Sign in
Anmelden

Всё готово
All set
Alles bereit

Готовлю загрузку
Preparing the download
Download wird vorbereitet

Готовлю запуск игр
Getting ready to run games
Spielstart wird vorbereitet

Загрузка около {1}, на диске около 3 ГБ.
About {1} to download, about 3 GB on disk.
Download etwa {1}, etwa 3 GB auf der Festplatte.

Игры для Mac
Mac games
Spiele für Mac

Игры для Windows и для Mac из твоего Steam. Обычный Steam для этого не нужен.
Windows and Mac games from your Steam. You don't need the regular Steam for this.
Windows- und Mac-Spiele aus deinem Steam. Das normale Steam brauchst du dafür nicht.

Их запускает обычный Steam, он уже есть на этом Mac.
The regular Steam runs them, and it is already on this Mac.
Sie laufen über das normale Steam, das schon auf diesem Mac ist.

Магазины
Stores
Stores

Не обязательно. Родные версии быстрее, но для них нужен обычный Steam для Mac.
Optional. Native versions are faster, but they need the regular Steam for Mac.
Nicht nötig. Native Versionen sind schneller, brauchen aber das normale Steam für Mac.

Нужен многим новым играм. Сначала подключи Steam, потом его можно будет добавить здесь.
Many new games need it. Connect Steam first, then you can add it here.
Viele neue Spiele brauchen es. Verbinde zuerst Steam, dann kannst du es hier hinzufügen.

Остался вход
Now sign in
Jetzt anmelden

Открыть «Магазины»
Open Stores
Stores öffnen

Подключи магазин, и его игры появятся в общей библиотеке.
Connect a store and its games join your library.
Verbinde einen Store, und seine Spiele kommen in deine Bibliothek.

Показать, как идёт
Show progress
Fortschritt zeigen

Появится позже
Coming later
Kommt später

Продолжить
Continue
Weiter

Скачать
Download
Herunterladen

Скачиваю Steam
Downloading Steam
Steam wird geladen

Смотреть игры
See my games
Spiele ansehen

Собрать библиотеку
Collect your library
Bibliothek sammeln

Убрать библиотеку
Remove library
Bibliothek entfernen

Установить Steam
Install Steam
Steam installieren

Установка не закончилась
Setup did not finish
Installation nicht abgeschlossen

Чтобы запускать их, поставь Steam от Basalt.
To run them, install Steam through Basalt.
Um sie zu starten, installiere Steam über Basalt.

DirectX 12 после этого нужно будет добавить заново.
You will need to add DirectX 12 again afterwards.
DirectX 12 musst du danach neu hinzufügen.

Steam не удалился
Steam was not removed
Steam wurde nicht entfernt

Игры и сохранения ({1}) попадут в Корзину.
Games and saves ({1}) go to the Trash.
Spiele und Spielstände ({1}) kommen in den Papierkorb.

Игры и сохранения попадут в Корзину.
Games and saves go to the Trash.
Spiele und Spielstände kommen in den Papierkorb.

Игры подхватятся, когда вернёшь Steam.
Your games come back when you reinstall Steam.
Deine Spiele sind wieder da, wenn du Steam neu installierst.

Он не закрылся. Закрой его сам и попробуй ещё раз.
It did not close. Close it yourself and try again.
Es hat sich nicht geschlossen. Schließ es selbst und versuch es noch einmal.

Они попадут в Корзину. Место освободится, когда ты её очистишь.
They go to the Trash. The space is freed when you empty it.
Sie kommen in den Papierkorb. Der Platz wird frei, wenn du ihn leerst.

Освободится {1}. Игры подхватятся, когда вернёшь Steam.
Frees {1}. Your games come back when you reinstall Steam.
Macht {1} frei. Deine Spiele sind wieder da, wenn du Steam neu installierst.

Оставить игры и сохранения
Keep games and saves
Spiele und Spielstände behalten

Перезапусти Mac и попробуй ещё раз.
Restart your Mac and try again.
Starte den Mac neu und versuch es noch einmal.

После установки они появятся сами
They will be back after the install
Nach der Installation sind sie wieder da

Твои игры и сохранения на месте
Your games and saves are still here
Deine Spiele und Spielstände sind noch da

Удалится только Steam для игр Windows: обычный Steam, папки и избранное останутся. Вернуть его можно в любой момент, понадобится только войти снова.
Only Steam for Windows games is removed: the regular Steam, folders and favorites stay. You can bring it back any time and only need to sign in again.
Nur Steam für Windows-Spiele wird entfernt: Das normale Steam, Ordner und Favoriten bleiben. Du kannst es jederzeit zurückholen und musst dich nur neu anmelden.

Удалить Steam
Remove Steam
Steam entfernen

Удалить Steam?
Remove Steam?
Steam entfernen?

Удалить всё
Remove everything
Alles entfernen

Удалить игры и сохранения?
Remove games and saves?
Spiele und Spielstände entfernen?

Удаляю Steam
Removing Steam
Steam wird entfernt

Загрузка Steam на паузе
Steam download is paused
Steam-Download ist pausiert

Загрузка на паузе
Download paused
Download pausiert

Отменить загрузку
Cancel download
Download abbrechen

Пауза
Pause
Pause

Продолжим с этого места, даже если закрыть Basalt.
It picks up from here, even if you quit Basalt.
Es geht hier weiter, auch wenn du Basalt beendest.

Если окна не видно или оно чёрное
If the window is missing or black
Falls das Fenster fehlt oder schwarz ist

Открыть заново
Reopen
Neu öffnen

Steam работает
Steam is running
Steam läuft

Закроются и все процессы Windows
Closes all Windows processes too
Schließt auch alle Windows-Prozesse

Закрываю Steam
Closing Steam
Steam wird geschlossen

Закрыть Steam
Close Steam
Steam schließen

Занимает {1} памяти
Uses {1} of memory
Belegt {1} Arbeitsspeicher

Наигрался? Закрой его, чтобы не нагружал Mac
Done playing? Close it to free up your Mac
Fertig gespielt? Schließ es, um den Mac zu entlasten

Сейчас идёт игра. Закрыть его можно после неё.
A game is running. You can close Steam after it.
Gerade läuft ein Spiel. Danach kannst du Steam schließen.

Basalt добавит название игры, код ошибки, свой журнал, сообщения Steam и графики и сведения о Mac. Твоего имени, почты и паролей там нет. Отчёт сохранится файлом и сам никуда не отправится.
Basalt adds the game's title, the error code, its own log, messages from Steam and the graphics, and details about your Mac. Your name, email and passwords are not in it. The report is saved as a file and is not sent anywhere by itself.
Basalt fügt den Titel des Spiels, den Fehlercode, sein eigenes Protokoll, Meldungen von Steam und der Grafik und Angaben zum Mac hinzu. Dein Name, deine E-Mail und Passwörter sind nicht dabei. Der Bericht wird als Datei gespeichert und nicht von selbst verschickt.

Steam не установился
Steam was not installed
Steam wurde nicht installiert

Steam спросит, куда её поставить
Steam will ask where to put it
Steam fragt dann nach dem Speicherort

«{1}» закрылась из-за ошибки
“{1}” closed because of an error
„{1}“ wurde wegen eines Fehlers beendet

«{1}» не запустилась из-за ошибки
“{1}” did not start because of an error
„{1}“ ist wegen eines Fehlers nicht gestartet

«{1}» не отвечает
“{1}” is not responding
„{1}“ reagiert nicht

«{1}» не отвечала, и Basalt её закрыл
“{1}” was not responding, so Basalt closed it
„{1}“ hat nicht reagiert und wurde von Basalt beendet

Вернуть Steam
Bring Steam back
Steam zurückholen

Версия для Windows, Basalt запустит её сам.
The Windows version. Basalt takes care of running it.
Die Windows-Version. Basalt kümmert sich um den Start.

Включи их там для Basalt
Turn them on there for Basalt
Schalte sie dort für Basalt ein

Вместе с ней один раз поставится Steam для игр Windows: загрузка около {1}, на диске около 3 ГБ.
Steam for Windows games is installed along with it, just once: about {1} to download, about 3 GB on disk.
Dazu wird einmalig Steam für Windows-Spiele installiert: Download etwa {1}, etwa 3 GB auf der Festplatte.

Всё, что игра не сохранила, пропадёт. Если она не ответит за 15 секунд, Basalt закроет её сам.
Anything the game has not saved will be lost. If it does not respond within 15 seconds, Basalt will close it.
Alles, was das Spiel nicht gespeichert hat, geht verloren. Reagiert es 15 Sekunden lang nicht, beendet Basalt es selbst.

Вылетает
Crashes
Stürzt ab

Другое
Something else
Etwas anderes

Если она не ответит за 15 секунд, Basalt закроет её сам.
If it does not respond within 15 seconds, Basalt will close it.
Reagiert es 15 Sekunden lang nicht, beendet Basalt es selbst.

Журнал выключен, поэтому подробностей будет меньше.
The log is turned off, so there will be fewer details.
Das Protokoll ist ausgeschaltet, daher gibt es weniger Details.

Завершить
Quit
Beenden

Завершить «{1}»?
Quit “{1}”?
„{1}“ beenden?

Завершить игру
Quit game
Spiel beenden

Зависает
Freezes
Friert ein

Закрываю
Closing
Wird beendet

Закрываю игру
Closing the game
Das Spiel wird beendet

Игра на месте. Верни Steam и войди, тогда она снова запустится. Загрузка около {1}.
The game is still here. Bring Steam back and sign in, and it will run again. About {1} to download.
Das Spiel ist noch da. Hol Steam zurück und melde dich an, dann läuft es wieder. Download etwa {1}.

Игра не закрылась
The game did not close
Das Spiel wurde nicht beendet

Игра не отвечает
The game is not responding
Das Spiel reagiert nicht

Игра скачалась, можно играть
Downloaded and ready to play
Geladen und spielbereit

Картинка или звук
Picture or sound
Bild oder Ton

Картинка не меняется уже 15 секунд. Если игра загружается, подожди ещё.
The picture has not changed for 15 seconds. If the game is loading, wait a little longer.
Das Bild steht seit 15 Sekunden still. Falls das Spiel gerade lädt, warte noch etwas.

Когда это случилось? Можно не заполнять
When did it happen? You can leave this empty
Wann ist es passiert? Du kannst das Feld leer lassen

Можно собрать отчёт, он поможет разобраться, что пошло не так.
You can create a report that helps find out what went wrong.
Du kannst einen Bericht erstellen. Er hilft herauszufinden, was schiefging.

Не запускается
Does not start
Startet nicht

Не помогло?
Still not working?
Hat nicht geholfen?

Не удалось обновить файлы для игр Windows
Could not update the files for Windows games
Die Dateien für Windows-Spiele konnten nicht aktualisiert werden

Не устанавливать игру
Do not install the game
Spiel nicht installieren

Низкая
Low
Gering

Низкая производительность
Low performance
Geringe Leistung

Нормальная
Fair
Mittel

Нормальная производительность
Fair performance
Mittlere Leistung

Нужен DirectX 12
Needs DirectX 12
Braucht DirectX 12

Нужен Steam
Needs Steam
Braucht Steam

Нужно дополнение
Needs an add-on
Erweiterung nötig

Нужно дополнение (DirectX 12)
Needs an add-on (DirectX 12)
Erweiterung nötig (DirectX 12)

Общие
General
Allgemein

Открыть настройки Mac
Open Mac settings
Mac-Einstellungen öffnen

Перезапусти Mac: так она закроется точно. Сохранения останутся.
Restart your Mac: that will close it for sure. Your saves will stay.
Starte den Mac neu, dann ist es sicher beendet. Deine Spielstände bleiben.

Подождать
Wait
Warten

Поиск по всем играм: ⌘K
Search all games: ⌘K
Alle Spiele durchsuchen: ⌘K

После него Steam сразу предложит установить игру. Пароль вводишь в его окне, Basalt его не видит.
Steam offers to install the game right after that. You type your password in the Steam window, Basalt never sees it.
Danach bietet Steam gleich an, das Spiel zu installieren. Das Passwort gibst du im Steam-Fenster ein, Basalt sieht es nicht.

Потом установим «{1}»
Next up: “{1}”
Danach kommt „{1}“

Производительность
Performance
Leistung

Для игр, которые ставишь из Basalt, пока он открыт
For games you install from Basalt, while it is open
Für Spiele, die du über Basalt installierst, solange es geöffnet ist

Сначала Steam, потом игра
Steam first, then the game
Erst Steam, dann das Spiel

Собери отчёт об этой игре
Create a report about this game
Erstelle einen Bericht zu diesem Spiel

Сообщать, когда игра скачалась
Tell me when a game has downloaded
Melden, wenn ein Spiel geladen ist

Сообщить о проблеме
Report a problem
Problem melden

Сохранить отчёт
Save report
Bericht speichern

Тормозит
Runs slowly
Ruckelt

Уведомления
Notifications
Mitteilungen

Уведомления выключены в настройках Mac
Notifications are turned off in Mac settings
Mitteilungen sind in den Mac-Einstellungen aus

Файлы Steam от Basalt изменены. Удали его в «Магазинах» и установи ещё раз.
Steam's files inside Basalt have been changed. Remove Steam in Stores and install it again.
Die Steam-Dateien in Basalt wurden verändert. Entferne Steam unter „Stores“ und installiere es neu.

Хорошая
Good
Gut

Хорошая производительность
Good performance
Gute Leistung

Что пошло не так?
What went wrong?
Was ist schiefgelaufen?

Это бесплатное дополнение от Apple. Добавить его можно будет, когда появится Steam.
It is a free add-on from Apple. You can add it once Steam is installed.
Das ist eine kostenlose Erweiterung von Apple. Du kannst sie hinzufügen, sobald Steam installiert ist.

Это оценка по требованиям игры для средних настроек. На деле бывает и лучше, и хуже.
This is an estimate from the game's requirements at medium settings. It can turn out better or worse.
Das ist eine Schätzung nach den Anforderungen des Spiels bei mittleren Einstellungen. Es kann besser oder schlechter laufen.

Это оценка по требованиям игры, а не замер. Поиграй, и Basalt покажет, сколько кадров в секунду она выдаёт на самом деле.
This is an estimate from the game's requirements, not a measurement. Play it, and Basalt will show how many frames per second it really gets.
Das ist eine Schätzung nach den Anforderungen, keine Messung. Spiel eine Runde, dann zeigt Basalt, wie viele Bilder pro Sekunde es wirklich schafft.

Окно входа не появилось, поэтому открываю Steam ещё раз.
The sign-in window did not appear, so Steam is being opened again.
Das Anmeldefenster ist nicht erschienen, daher wird Steam noch einmal geöffnet.

В первый раз это может занять пару минут.
The first time can take a couple of minutes.
Beim ersten Mal kann das ein paar Minuten dauern.

Steam готовит место и считает размер
Steam is setting aside space and working out the size
Steam reserviert Platz und berechnet die Größe

В очереди
In the queue
Wartet

Готовится
Preparing
Wird vorbereitet

На паузе
Paused
Pausiert

Открыть {1}
Open {1}
{1} öffnen

Показать в Steam
Show in Steam
In Steam zeigen

Скачана, Steam раскладывает файлы
Downloaded, Steam is putting the files in place
Geladen, Steam legt die Dateien ab

Уже скачаны
Already downloaded
Bereits installiert

Устанавливается
Installing
Wird installiert

ещё {1}
{1} more
+{1}

меньше минуты
under a minute
unter 1 Min.

около {1} мин
about {1} min
ca. {1} Min.

около {1} ч
about {1} h
ca. {1} Std.

около {1} ч {2} мин
about {1} h {2} min
ca. {1} Std. {2} Min.

Steam ждёт ответа сервера
Steam is waiting for its server
Steam wartet auf den Server

ждёт сервер
waiting for server
wartet auf Server

После игры загрузку можно продолжить
You can resume the download after the game
Nach dem Spiel kannst du den Download fortsetzen

Продолжаю загрузку
Resuming the download
Der Download geht weiter

Ставлю на паузу
Pausing
Wird pausiert

Не рисовать лишние кадры
Skip frames your screen cannot show
Keine überflüssigen Bilder berechnen

Экран их всё равно не покажет, а Mac греется меньше. Для игр с DirectX 9–11
You would never see them, and your Mac stays cooler. For DirectX 9–11 games
Der Bildschirm zeigt sie ohnehin nicht, und der Mac bleibt kühler. Für Spiele mit DirectX 9–11

Меньше нагрузки на Mac
Less load on your Mac
Weniger Last für den Mac

Для простых игр с DirectX 9 и старше. Тяжёлые игры могут стать медленнее
For simple games with DirectX 9 and older. Heavy games may get slower
Für einfache Spiele mit DirectX 9 und älter. Anspruchsvolle Spiele können langsamer werden

Прятать Basalt во время игры
Hide Basalt while you play
Basalt beim Spielen ausblenden

Для игр Windows, через 5 секунд после старта. Вернётся сам, когда игра закончится, а раньше его можно открыть из Dock
For Windows games, 5 seconds after the start. It comes back when the game ends, or open it from the Dock sooner
Bei Windows-Spielen, 5 Sekunden nach dem Start. Nach dem Spiel kommt es zurück, früher öffnest du es über das Dock

Оверлей Steam в играх
Steam overlay in games
Steam-Overlay in Spielen

Чат и друзья по Shift+Tab. Занимает лишнюю память. Подействует, когда Steam откроется заново
Chat and friends on Shift+Tab. Uses extra memory. Takes effect when Steam is opened again
Chat und Freunde mit Umschalt+Tab. Braucht zusätzlichen Speicher. Gilt, sobald Steam neu geöffnet wird

Параметры запуска
Launch options
Startoptionen

Например, -windowed
For example, -windowed
Zum Beispiel -windowed

Для этой игры проверенных подсказок пока нет.
No tested suggestions for this game yet.
Für dieses Spiel gibt es noch keine geprüften Vorschläge.

В окне
Windowed
Im Fenster

Без заставки
Skip the intro
Ohne Vorspann

Через DirectX 11
Use DirectX 11
Mit DirectX 11

Картинка поменьше, кадров больше
Smaller picture, more frames
Kleineres Bild, mehr Bilder pro Sekunde

Диагностика
Diagnostics
Diagnose

Базовая
Basic
Basis

Какая игра шла, её FPS, вылеты и ошибки Basalt и Steam. Без имени аккаунта и почты
Which game ran, its FPS, crashes, and Basalt and Steam errors. No account name or email
Welches Spiel lief, FPS, Abstürze und Fehler von Basalt und Steam. Ohne Kontonamen und E-Mail

Расширенная
Extended
Erweitert

Помогает понять, почему падают кадры: нагрев, память, процессор. При ошибке добавляет последние записи журнала
Helps find why frames drop: heat, memory, processor. After an error it adds the latest log entries
Hilft zu verstehen, warum die Bildrate einbricht: Hitze, Speicher, Prozessor. Bei Fehlern kommen die letzten Protokolleinträge dazu

Всё остаётся на этом Mac
Everything stays on this Mac
Alles bleibt auf diesem Mac

Никуда не отправляется. Каждую запись можно посмотреть
Nothing is sent anywhere. You can view every record
Nichts wird gesendet. Du kannst jeden Eintrag ansehen

Посмотреть
View
Ansehen

Что записано
What is recorded
Was gespeichert ist

Здесь всё целиком, ничего не спрятано. Записи старше 30 дней удаляются сами.
This is everything, nothing is hidden. Records older than 30 days are deleted automatically.
Hier steht alles, nichts ist versteckt. Einträge, die älter als 30 Tage sind, werden automatisch gelöscht.

Пока пусто. Записи появятся после игры или ошибки.
Nothing yet. Records appear after a game or an error.
Noch leer. Einträge erscheinen nach einem Spiel oder einem Fehler.

Ошибка Basalt или Steam
Basalt or Steam error
Fehler in Basalt oder Steam

Как экран
Match the screen
Wie der Bildschirm

{1} кадров в секунду
{1} frames per second
{1} Bilder pro Sekunde

Не больше {1}: столько показывает экран
Up to {1}, as many as the screen shows
Höchstens {1}, so viele zeigt der Bildschirm

Без предела
No limit
Ohne Grenze

Экран показывает до {1}, поэтому разницы не будет, а Mac нагреется сильнее
The screen shows up to {1}, so you won't see a difference and the Mac gets warmer
Der Bildschirm zeigt bis zu {1}. Du siehst keinen Unterschied, aber der Mac wird wärmer

Не больше {1}. Это предел, быстрее от него игра не станет
Up to {1}. This is a limit, it doesn't make the game faster
Höchstens {1}. Das ist eine Grenze, schneller wird das Spiel dadurch nicht

Для игр с DirectX 12 предел кадров выбирай в настройках самой игры.
For DirectX 12 games, set the frame limit in the game's own settings.
Bei Spielen mit DirectX 12 stellst du die Grenze im Spiel selbst ein.

Готово. Подействует при следующем запуске.
Done. It takes effect at the next start.
Fertig. Es gilt ab dem nächsten Start.

Видеокарта не успевает. Картинка поменьше добавит кадров.
The graphics chip can't keep up. A smaller picture gives more frames.
Der Grafikchip kommt nicht hinterher. Ein kleineres Bild bringt mehr Bilder pro Sekunde.

Кадры скачут. С пределом 30 игра пойдёт ровнее.
The frame rate jumps around. A limit of 30 makes the game steadier.
Die Bildrate schwankt. Mit einer Grenze von 30 läuft das Spiel ruhiger.

Mac перегрелся. С пределом 30 он будет греться меньше.
The Mac got too hot. With a limit of 30 it stays cooler.
Der Mac wurde zu heiß. Mit einer Grenze von 30 bleibt er kühler.

Не хватило памяти. Перед игрой закрой браузер и другие программы.
There wasn't enough memory. Close the browser and other apps before you play.
Der Speicher hat nicht gereicht. Schließe vor dem Spielen den Browser und andere Programme.

Помогло: было {1} FPS, стало {2}.
It helped: from {1} to {2} FPS.
Es hat geholfen: von {1} auf {2} FPS.

Помогло: кадры больше не скачут.
It helped: the frame rate is steady now.
Es hat geholfen: Die Bildrate ist jetzt ruhig.

Помогло: Mac больше не перегревается.
It helped: the Mac no longer overheats.
Es hat geholfen: Der Mac wird nicht mehr zu heiß.

Помогло: памяти теперь хватает.
It helped: there is enough memory now.
Es hat geholfen: Der Speicher reicht jetzt.

Не помогло: было {1} FPS, стало {2}.
It didn't help: from {1} to {2} FPS.
Es hat nicht geholfen: von {1} auf {2} FPS.

Предел 30 не помог.
The limit of 30 didn't help.
Die Grenze von 30 hat nicht geholfen.

Уменьшить
Make it smaller
Verkleinern

Поставить 30
Set to 30
Auf 30 stellen

Понятно
Got it
Verstanden

Вернуть как было
Undo
Rückgängig machen

Как открывать
How to open
Öffnen als

Как решит игра
Let the game decide
Das Spiel entscheidet

Весь экран
Full screen
Vollbild

Окно во весь экран
Borderless window
Randloses Fenster

Размер или окно уже заданы в параметрах запуска, они важнее.
The size or window is already set in the launch options. They come first.
Größe oder Fenster stehen schon in den Startoptionen. Diese gehen vor.

«Баланс» и «Быстро» работают только на весь экран.
“Balanced” and “Speed” only work in full screen.
„Ausgewogen“ und „Tempo“ wirken nur im Vollbild.

Только игру
Only the game
Nur das Spiel

Сохранения и настройки останутся
Saves and settings stay
Spielstände und Einstellungen bleiben

Начисто
Everything
Alles

Ищу сохранения и настройки…
Looking for saves and settings…
Suche Spielstände und Einstellungen…

Отдельных сохранений не нашёл. Остатки папки игры уйдут в Корзину
No separate saves found. What is left of the game folder goes to the Trash
Keine eigenen Spielstände gefunden. Reste des Spielordners kommen in den Papierkorb

Сохранения и настройки ({1}) уйдут в Корзину
Saves and settings ({1}) go to the Trash
Spielstände und Einstellungen ({1}) kommen in den Papierkorb

Копия в облаке Steam останется
The copy in the Steam cloud stays
Die Kopie in der Steam-Cloud bleibt

Дальше Steam попросит подтвердить удаление. Игра останется в библиотеке, её можно поставить снова.
Steam will ask you to confirm. The game stays in your library and can be installed again.
Steam fragt dann noch einmal nach. Das Spiel bleibt in der Bibliothek und lässt sich wieder installieren.

Сохранения остались на месте
The saves are still there
Die Spielstände sind noch da

Игра удалена, но её сохранения и настройки убрать не получилось.
The game is gone, but its saves and settings couldn't be removed.
Das Spiel ist gelöscht, aber seine Spielstände und Einstellungen ließen sich nicht entfernen.

Памяти теперь хватает
There is enough memory now
Jetzt ist genug Speicher frei

Игре может не хватить памяти
The game may run short of memory
Dem Spiel könnte der Speicher ausgehen

В прошлый раз «{1}» занимала до {2}, а сейчас свободно {3}.
Last time “{1}” used up to {2}, and {3} is free right now.
Letztes Mal brauchte „{1}“ bis zu {2}, gerade sind {3} frei.

Свободная память
Free memory
Freier Speicher

Закрой, что сейчас не нужно: замираний может стать меньше. Если в программе что-то не сохранено, она сначала спросит.
Close what you don't need right now: the game may freeze less often. An app with unsaved work will ask first.
Schließe, was du gerade nicht brauchst: Das Spiel stockt dann vielleicht seltener. Apps mit ungesicherter Arbeit fragen vorher nach.

Больше не показывать
Don't show again
Nicht mehr anzeigen

Включить снова можно в настройках, в разделе «Для знатоков»
You can turn this back on in the settings, under “For experts”
In den Einstellungen unter „Für Kenner“ lässt es sich wieder einschalten

Закрывается…
Closing…
Wird beendet…

Ждёт ответа
Needs an answer
Wartet auf dich

Закрыть {1}
Close {1}
{1} schließen

Проверять память перед игрой
Check memory before a game
Speicher vor dem Spiel prüfen

Если игре может не хватить памяти, покажу, какие программы её занимают
If a game may run short of memory, Basalt shows which apps are using it
Könnte der Speicher knapp werden, zeigt Basalt, welche Apps ihn belegen

Последние запуски
Recent sessions
Zuletzt gespielt

Играл {1}
Played {1}
{1} gespielt

Дополнительно
More options
Weitere Optionen

Если игра не запускается или глючит
If the game won't start or misbehaves
Falls das Spiel nicht startet oder spinnt

Устанавливаю Steam
Installing Steam
Steam wird installiert

Обычно это занимает пару минут. Ничего нажимать не нужно.
This usually takes a couple of minutes. You don't need to do anything.
Das dauert meist ein paar Minuten. Du musst nichts tun.

Один раз установи Steam и войди в него. Потом здесь появятся твои игры.
Install Steam once and sign in. Your games will then appear here.
Installiere Steam einmal und melde dich an. Danach erscheinen deine Spiele hier.

Подключить Steam
Connect Steam
Steam verbinden

Не хватает места на диске. Нужно 8 ГБ свободных: освободи место и нажми «Повторить».
Not enough disk space. 8 GB must be free: make room and click “Try again”.
Zu wenig Speicherplatz. 8 GB müssen frei sein: Schaffe Platz und klicke auf „Erneut versuchen“.

Незнакомая версия файла {1}. Обнови Basalt и попробуй ещё раз.
Unknown version of {1}. Update Basalt and try again.
Unbekannte Version von {1}. Aktualisiere Basalt und versuch es noch einmal.

Не получилось: {1}. Нажми «Повторить», а если не поможет, собери отчёт в настройках.
This didn't work: {1}. Click “Try again”. If that doesn't help, create a report in the settings.
Das hat nicht geklappt: {1}. Klicke auf „Erneut versuchen“. Hilft das nicht, erstelle einen Bericht in den Einstellungen.
"""#
}
