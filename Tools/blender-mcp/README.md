# Blender MCP

**English** · [Русский](README.ru.md)

Run `npm ci --ignore-scripts --prefix Tools/blender-mcp` from the repository root.
Register with OpenCode: `opencode mcp add blender -- node Tools/blender-mcp/server.mjs`.
If Blender isn't in `D:\SteamLibrary\steamapps\common\Blender`, set `BLENDER_EXE`
to the full executable path in the server environment.

Each call starts a separate background process. `get_scene_info` inspects a file,
`render_preview` renders its active camera to a new PNG, and `execute_blender_code`
runs trusted Python with the current user's filesystem permissions. Use `print`
for results and save or export explicitly. Requests within one server are serialized.
Source `.blend` files are local to the author and excluded from Git.
