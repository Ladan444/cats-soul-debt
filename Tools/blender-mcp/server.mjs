import { McpServer } from "@modelcontextprotocol/sdk/server/mcp.js";
import { StdioServerTransport } from "@modelcontextprotocol/sdk/server/stdio.js";
import { z } from "zod";
import { spawn } from "node:child_process";
import { mkdtemp, writeFile, rm } from "node:fs/promises";
import { tmpdir } from "node:os";
import path from "node:path";

const blender = process.env.BLENDER_EXE || String.raw`D:\SteamLibrary\steamapps\common\Blender\blender.exe`;
const server = new McpServer({name:"blender",version:"1.0.0"});
const blend = z.string().regex(/\.blend$/i).optional().describe("Project-relative or absolute .blend file; defaults to factory scene");
let queue = Promise.resolve();

async function run(file, code, signal) {
  signal.throwIfAborted();
  const dir = await mkdtemp(path.join(tmpdir(), "csd-bpy-"));
  try {
    const script = path.join(dir, "run.py");
    await writeFile(script, `import bpy, sys, os, json\nsys.path.insert(0, os.getcwd())\n${code}\n`);
    const args = ["-b","--factory-startup","--disable-autoexec"];
    if (file) args.push(path.resolve(file));
    args.push("--python-exit-code","1","--python",script);
    return await new Promise((resolve,reject) => {
      const child = spawn(blender,args,{windowsHide:true,stdio:["ignore","pipe","pipe"],
        env:{...process.env,PYTHONIOENCODING:"utf-8"}});
      const stop = () => child.kill();
      signal.addEventListener("abort",stop,{once:true});
      if (signal.aborted) stop();
      let output = "";
      for (const stream of [child.stdout,child.stderr]) {
        stream.setEncoding("utf8").on("data",chunk => output = (output + chunk).slice(-24000));
      }
      child.on("error",reject);
      child.on("close",status => {
        signal.removeEventListener("abort",stop);
        resolve({isError:status !== 0,content:[{type:"text",text:output.trim() || `Exit: ${status}`}]});
      });
    });
  } finally { await rm(dir,{recursive:true,force:true}); }
}
function submit(file,code,signal) {
  const job = queue.then(() => run(file,code,signal));
  queue = job.catch(() => {});
  return job;
}
server.registerTool("get_scene_info",{description:"Inspect a .blend in background without saving.",inputSchema:{blend}},
  ({blend},{signal}) => submit(blend,`
s = bpy.context.scene
print(json.dumps(dict(version=bpy.app.version_string, file=bpy.data.filepath, scene=s.name,
    objects=len(s.objects), materials=len(bpy.data.materials), camera=s.camera.name if s.camera else None,
    sample=[(o.name,o.type) for o in list(s.objects)[:20]]), ensure_ascii=False))`,signal));
server.registerTool("execute_blender_code",{
  description:"Run Python with bpy in a fresh background Blender process in the project root. Print results. Save/export explicitly to persist changes. No GUI state.",
  inputSchema:{blend,code:z.string().min(1)}},({blend,code},{signal}) => submit(blend,code,signal));
server.registerTool("render_preview",{description:"Render active camera to a new PNG without saving the scene.",
  inputSchema:{blend:z.string().regex(/\.blend$/i),output:z.string().regex(/\.png$/i),width:z.number().int().min(64).max(2048).default(640)}},
  ({blend,output,width},{signal}) => submit(blend,`
r = bpy.context.scene.render
r.filepath = ${JSON.stringify(path.resolve(output))}
if os.path.exists(r.filepath): raise FileExistsError(r.filepath)
r.resolution_y = max(4, round(r.resolution_y * ${width} / r.resolution_x))
r.resolution_x = ${width}
r.resolution_percentage = 100
r.image_settings.file_format = "PNG"
bpy.ops.render.render(write_still=True)
print(r.filepath)`,signal));
await server.connect(new StdioServerTransport());
