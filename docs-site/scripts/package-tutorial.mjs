import { execFileSync } from "node:child_process";
import fs from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";
import { buildProjectFiles } from "../../packages/create-krf/src/create.js";
import { writeNewDirectory } from "../../packages/krf-tools/src/files.js";

const repository = fileURLToPath(new URL("../../", import.meta.url));
const downloads = path.join(repository, "docs-site/static/tutorial");
const companion = path.join(downloads, "companion");
const build = path.join(repository, "build/tutorial-downloads");
const starter = path.resolve(build, "my-game");
if (!starter.startsWith(path.resolve(repository, "build") + path.sep)) throw new Error("Starter must stay in build/");
fs.rmSync(starter, { recursive: true, force: true });
writeNewDirectory(starter, buildProjectFiles({
	target: starter,
	name: "my-game",
	options: { mode: "full", ci: false, agents: false },
	git: false,
}));
for (const file of ["src/server/EnemyActors.luau", "world/Workspace/Enemies.rbxm"]) {
	const destination = path.join(starter, file);
	fs.mkdirSync(path.dirname(destination), { recursive: true });
	fs.copyFileSync(path.join(companion, file), destination);
}
const startup = path.join(starter, "src/server/Startup.server.luau");
const source = fs.readFileSync(startup, "utf8");
if (!source.includes("PlayerActors.Start()")) throw new Error("Starter startup no longer starts PlayerActors");
fs.writeFileSync(startup, source
	.replace("local PlayerActors =", "local EnemyActors = require(script.Parent.EnemyActors)\nlocal PlayerActors =")
	.replace("PlayerActors.Start()", "PlayerActors.Start()\nEnemyActors.Start()"));

const archive = `
import pathlib, sys, zipfile
source, destination, prefix = pathlib.Path(sys.argv[1]), sys.argv[2], sys.argv[3]
with zipfile.ZipFile(destination, "w", zipfile.ZIP_DEFLATED) as output:
    for file in sorted(source.rglob("*"), key=lambda file: file.relative_to(source).as_posix()):
        if file.is_file():
            name = file.relative_to(source).as_posix()
            entry = zipfile.ZipInfo(prefix + name, (1980, 1, 1, 0, 0, 0))
            entry.compress_type = zipfile.ZIP_DEFLATED
            entry.create_system = 3
            entry.external_attr = 0o100644 << 16
            output.writestr(entry, file.read_bytes())
`;
const python = process.platform === "win32" ? "python" : "python3";
for (const [directory, filename, prefix] of [[starter, "starter.zip", "my-game/"], [companion, "companion.zip", ""]]) {
	execFileSync(python, ["-c", archive, directory, path.join(downloads, filename), prefix]);
	console.log(`Wrote ${path.relative(repository, path.join(downloads, filename))}`);
}
