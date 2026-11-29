import assert from "node:assert/strict";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import test from "node:test";

import { createProject, installPackedCreator, run } from "./Utils/packedCreator.js";

test("a packed creator refreshes both skills with bundled docs in an existing game", { timeout: 120000 }, (t) => {
	const root = fs.mkdtempSync(path.join(os.tmpdir(), "krf-packed-skill-"));
	t.after(() => fs.rmSync(root, { recursive: true, force: true }));
	const packed = installPackedCreator(root);
	const project = createProject(packed, path.join(root, "work"), "my-game", ["--no-git"]);
	const manifest = fs.readFileSync(path.join(project, "package.json"), "utf8");
	assert.equal(JSON.parse(manifest).scripts["skill:update"], "npx --yes create-krf@latest --update-skill");
	fs.writeFileSync(path.join(project, ".agents/skills/krf/SKILL.md"), "local edits");
	const result = run(packed.bin, ["--update-skill"], project);
	assert.match(result.stdout, /Updated both skills/);
	for (const folder of [".agents/skills/krf", ".claude/skills/krf"]) {
		assert.match(fs.readFileSync(path.join(project, folder, "SKILL.md"), "utf8"), /npm run skill:update/);
		assert.ok(fs.existsSync(path.join(project, folder, "references/docs/actions/guide.md")));
	}
	const backup = fs.readdirSync(path.join(project, "build")).find((folder) => folder.startsWith("krf-skill-"));
	assert.equal(fs.readFileSync(path.join(project, "build", backup, "previous/.agents/skills/krf/SKILL.md"), "utf8"), "local edits");
	assert.equal(fs.readFileSync(path.join(project, "package.json"), "utf8"), manifest);
});
