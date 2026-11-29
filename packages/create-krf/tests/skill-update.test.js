import assert from "node:assert/strict";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import test from "node:test";
import { fileURLToPath } from "node:url";
import { KRF_RUNTIME } from "@kevmp/krf-tools";

import { copySkillDocs } from "../scripts/skill-docs.js";
import { runCreator } from "../src/cli.js";
import { updateSkill } from "../src/skill.js";

const FOLDERS = [".agents/skills/krf", ".claude/skills/krf"];

function fixture(t) {
	const base = fs.mkdtempSync(path.join(os.tmpdir(), "krf-skill-update-"));
	t.after(() => fs.rmSync(base, { recursive: true, force: true }));
	const root = path.join(base, "game");
	const templateRoot = path.join(base, "template");
	fs.mkdirSync(root);
	fs.cpSync(fileURLToPath(new URL("../templates/agents/_agents/skills/krf/", import.meta.url)), templateRoot, { recursive: true });
	copySkillDocs({ destination: path.join(templateRoot, "references/docs") });
	const write = (file, contents) => {
		fs.mkdirSync(path.dirname(path.join(root, file)), { recursive: true });
		fs.writeFileSync(path.join(root, file), contents);
	};
	write("package.json", '{"name":"my-game"}\n');
	write("wally.toml", `[dependencies]\nKRF = "kevmp/krf@=${KRF_RUNTIME.version}"\n`);
	return { root, templateRoot, write, read: (file) => fs.readFileSync(path.join(root, file), "utf8") };
}

test("updates both skills, removes stale references, and backs up each copy's local edits", (t) => {
	const f = fixture(t);
	for (const folder of FOLDERS) {
		f.write(`${folder}/SKILL.md`, `custom ${folder}`);
		f.write(`${folder}/references/obsolete.md`, "old reference");
	}
	f.write("AGENTS.md", "game instructions");
	f.write("CLAUDE.md", "custom Claude instructions");
	f.write("src/server/Game.luau", "game code");
	const before = ["package.json", "wally.toml", "AGENTS.md", "CLAUDE.md", "src/server/Game.luau"].map((file) => [file, f.read(file)]);
	const result = updateSkill(path.join(f.root, "src/server"), f);
	for (const folder of FOLDERS) {
		assert.match(f.read(`${folder}/SKILL.md`), /npm run skill:update/);
		assert.ok(f.read(`${folder}/references/docs/actions/guide.md`).length > 0);
		assert.equal(fs.existsSync(path.join(f.root, folder, "references/obsolete.md")), false);
		assert.equal(fs.readFileSync(path.join(result.backup, folder, "SKILL.md"), "utf8"), `custom ${folder}`);
		assert.equal(fs.readFileSync(path.join(result.backup, folder, "references/obsolete.md"), "utf8"), "old reference");
	}
	assert.equal(f.read(`${FOLDERS[0]}/SKILL.md`), f.read(`${FOLDERS[1]}/SKILL.md`));
	for (const [file, contents] of before) assert.equal(f.read(file), contents, file);
});

test("installs missing skill copies without creating a backup", (t) => {
	const f = fixture(t);
	assert.equal(updateSkill(f.root, f).backup, undefined);
	for (const folder of FOLDERS) assert.match(f.read(`${folder}/SKILL.md`), /describe KRF/);
});

test("the lockfile wins over the manifest and a version mismatch writes nothing", (t) => {
	const f = fixture(t);
	f.write("wally.lock", '[[package]]\nname = "kevmp/krf"\nversion = "0.2.1"\n');
	f.write(`${FOLDERS[0]}/SKILL.md`, "keep me");
	assert.throws(() => updateSkill(f.root, f), { code: "SkillVersionMismatch" });
	assert.equal(f.read(`${FOLDERS[0]}/SKILL.md`), "keep me");
	assert.equal(fs.existsSync(path.join(f.root, "build")), false);
});

test("refuses an incomplete skill bundle before changing the project", (t) => {
	const f = fixture(t);
	const incomplete = path.join(f.templateRoot, "references/docs");
	fs.rmSync(incomplete, { recursive: true });
	assert.throws(() => updateSkill(f.root, f), { code: "SkillDocsMissing" });
	assert.equal(fs.existsSync(path.join(f.root, "build")), false);
});

test("restores both previous copies if installation of the second copy fails", (t) => {
	const f = fixture(t);
	for (const folder of FOLDERS) f.write(`${folder}/SKILL.md`, `original ${folder}`);
	const rename = fs.renameSync;
	t.mock.method(fs, "renameSync", (from, to) => {
		if (from.includes(`${path.sep}next${path.sep}.claude${path.sep}`)) throw new Error("simulated write failure");
		return rename(from, to);
	});
	assert.throws(() => updateSkill(f.root, f), { code: "SkillUpdateFailed" });
	for (const folder of FOLDERS) assert.equal(f.read(`${folder}/SKILL.md`), `original ${folder}`);
});

test("refuses linked skill paths without touching their targets", (t) => {
	const f = fixture(t);
	const outside = path.join(f.templateRoot, "outside");
	fs.mkdirSync(outside);
	fs.writeFileSync(path.join(outside, "keep.txt"), "keep me");
	fs.symlinkSync(outside, path.join(f.root, ".agents"), process.platform === "win32" ? "junction" : "dir");
	assert.throws(() => updateSkill(f.root, f), { code: "UnsafeSkillPath" });
	assert.equal(fs.readFileSync(path.join(outside, "keep.txt"), "utf8"), "keep me");
	assert.equal(fs.existsSync(path.join(f.root, "build")), false);
});

test("--update-skill rejects a project name before creating a project or prompting", async (t) => {
	const f = fixture(t);
	let stderr = "";
	const code = await runCreator(["new-game", "--update-skill"], {
		cwd: f.root, interactive: true, stdout() {}, stderr(text) { stderr += text; },
	});
	assert.equal(code, 2);
	assert.match(stderr, /without a project name/);
	assert.equal(fs.existsSync(path.join(f.root, "new-game")), false);
});
