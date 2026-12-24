# Blender MCP

[English](README.md) · **Русский**

Из корня репозитория выполните `npm ci --ignore-scripts --prefix Tools/blender-mcp`.
Зарегистрируйте сервер в OpenCode: `opencode mcp add blender -- node Tools/blender-mcp/server.mjs`.
Если Blender установлен не в `D:\SteamLibrary\steamapps\common\Blender`, укажите
полный путь к исполняемому файлу в переменной окружения сервера `BLENDER_EXE`.

Каждый вызов запускает отдельный фоновый процесс. `get_scene_info` анализирует
файл, `render_preview` рендерит активную камеру в новый PNG, а
`execute_blender_code` выполняет доверенный Python-код с файловыми правами
текущего пользователя. Для вывода результатов используйте `print`;
сохранение и экспорт выполняйте явно. Запросы к одному серверу обрабатываются
последовательно.

Исходные файлы `.blend` хранятся локально у автора и исключены из Git.
