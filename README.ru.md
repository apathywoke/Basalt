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

1. Открой Basalt и нажми **«Начать»**.
2. Войди в Steam в его окне. Пароль Basalt не видит.
3. Выбери игру и играй.

Играм с DirectX 12 нужен ещё бесплатный Game Porting Toolkit 3.0 от Apple. Basalt покажет, где его взять.

## Ограничения

Это ранняя версия, пойдут не все игры. Игры со строгим античитом (EasyAntiCheat, BattlEye) не работают. Пока поддерживается только Steam.

## Сборка

```bash
scripts/build-app.sh
```

Нужен Swift 6.2. Приложение появится в `build/`.

---

Основано на [Wine](https://www.winehq.org), [сборках Gcenx для macOS](https://github.com/Gcenx/macOS_Wine_builds) и [DXMT](https://github.com/3Shain/dxmt). Не связано с Valve, Apple и Microsoft.

Лицензия [GPL-3.0](LICENSE). Папка `Engine` под [LGPL-2.1 или новее](Engine/LICENSE), подробности в [пояснении](Engine/NOTICE.md).
