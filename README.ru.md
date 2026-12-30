<p align="center"><img src="Icons/final-plain.png" width="128" alt="Иконка Basalt"></p>

# Basalt

[English](README.md) · **Русский**

Windows-игры из твоего Steam на Mac с чипом Apple. Бесплатно, без рекламы и телеметрии.

![Главная](Screenshots/ru-home.png)

| ![Библиотека](Screenshots/ru-library.png) | ![Страница игры](Screenshots/ru-game.png) |
| --- | --- |

- Ставит всё нужное одной кнопкой
- Показывает всю библиотеку Steam, Steam для Mac не нужен
- Оценивает FPS до установки, а после игры показывает настоящий
- Поддерживает DirectX 9–12

**Нужны:** M1 или новее, macOS 26, 8 ГБ свободного места, аккаунт Steam.

## Как начать

1. Скачай Basalt в разделе [Releases](https://github.com/apathywoke/Basalt/releases), распакуй, перенеси в «Программы» и открой. В первый раз macOS его остановит, что делать, написано [ниже](#первый-запуск).
2. Нажми **«Начать»** и дождись установки.
3. Войди в Steam в его окне. Пароль Basalt не видит.
4. Выбери игру и играй.

Играм с DirectX 12 нужен ещё бесплатный Game Porting Toolkit 3.0 от Apple. Basalt покажет, где его взять.

## Первый запуск

Basalt не проверен Apple, поэтому macOS один раз его остановит:

1. Открой Basalt и нажми **«Готово»** в предупреждении.
2. Открой **Системные настройки → Конфиденциальность и безопасность**, прокрути вниз и нажми **«Всё равно открыть»** рядом с Basalt.
3. Подтверди паролем или Touch ID.

Делай так только с копией, скачанной с этой страницы.

## Ограничения

Это ранняя версия, пойдут не все игры. Игры со строгим античитом (EasyAntiCheat, BattlEye) не работают. Пока поддерживается только Steam.

## Сборка

```bash
scripts/build-app.sh
```

Нужен Swift 6.2. Приложение появится в `build/`. Своя сборка сама не обновляется: для этого нужен ключ подписи автора.

## Выпуск новой версии

1. Поменяй `VERSION`, напиши новости в `Notes/<версия>.txt` (`[en]`, `[ru]`, `[de]`) и сохрани в `main`.
2. `scripts/check-updates.sh` прогонит пробное обновление на копиях.
3. `scripts/release.sh` соберёт, подпишет и обновит `appcast.xml`. `scripts/release.sh publish` ещё и выложит на GitHub, но сначала спросит.

В самый первый раз `scripts/make-key.sh` создаёт ключ подписи. Закрытая часть остаётся в твоей Связке ключей. Сделай копию: без неё никого обновить не получится.

---

Основано на [Wine](https://www.winehq.org), [сборках Gcenx для macOS](https://github.com/Gcenx/macOS_Wine_builds) и [DXMT](https://github.com/3Shain/dxmt). Обновления ставит [Sparkle](https://sparkle-project.org). Не связано с Valve, Apple и Microsoft.

Лицензия [GPL-3.0](LICENSE). Папка `Engine` под [LGPL-2.1 или новее](Engine/LICENSE), подробности в [пояснении](Engine/NOTICE.md).
