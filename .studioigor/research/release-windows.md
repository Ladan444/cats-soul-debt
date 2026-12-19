# Windows x64 — проверка локальной сборки, 2026-12-20

- [Godot 4.7.2: пути Windows](https://github.com/godotengine/godot/blob/4.7.2-stable/platform/windows/os_windows.cpp) — `get_user_data_dir()` использует `get_data_path()` и `APPDATA`, кэш — `LOCALAPPDATA`. Для проверки распакованного EXE задавать обе переменные только дочернему процессу. Запуск шаблона с `--quit-after` сам по себе не изолирует сохранения.
- [Лицензия Godot](https://github.com/godotengine/godot/blob/4.7.2-stable/LICENSE.txt) и [уведомления о сторонних компонентах](https://github.com/godotengine/godot/blob/4.7.2-stable/COPYRIGHT.txt) — вкладывать в архив вместе с источниками звука и лицензиями шрифтов.
- `export_presets.cfg` проекта: `Windows Desktop`, `embed_pck=true`, x86_64, включены JSON. Проверять файлы маршрутов и рыбалки внутри EXE, целостность архива и запуск из распакованной папки без проекта.
- Прогон на машине разработчика не закрывает проверку на чистом ПК. Перед публикацией остаются плейтест автора, проверка лицензий и решение по временной графике.
