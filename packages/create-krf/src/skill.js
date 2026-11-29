import { randomUUID } from "node:crypto";
import fs from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";
import { createConsumer, findProjectRoot, KRF_RUNTIME, KrfToolError, readKrfDependency, renderTemplates, writeNewDirectory } from "@kevmp/krf-tools";

const TEMPLATE = fileURLToPath(new URL("../templates/agents/_agents/skills/krf/", import.meta.url));
const FOLDERS = [".agents/skills/krf", ".claude/skills/krf"];

function stat(file) {
	try {
		return fs.lstatSync(file);
	} catch (error) {
		if (error.code === "ENOENT") return undefined;
		throw error;
	}
}

function assertDirectoryPath(root, relative) {
	let directory = root;
	for (const segment of relative.split("/")) {
		directory = path.join(directory, segment);
		const entry = stat(directory);
		if (entry && (!entry.isDirectory() || entry.isSymbolicLink())) {
			throw new KrfToolError("UnsafeSkillPath", `Expected a directory without links at ${directory}.`, { hint: "Nothing was written." });
		}
	}
}

/** Refresh only the two generated skills. Keep the previous trees as a recoverable backup. */
export function updateSkill(cwd, { templateRoot = TEMPLATE } = {}) {
	const root = findProjectRoot(cwd);
	const { version } = readKrfDependency(createConsumer(root));
	if (version !== KRF_RUNTIME.version) {
		throw new KrfToolError("SkillVersionMismatch", `This create-krf release describes KRF ${KRF_RUNTIME.version}; the project uses ${version}.`, {
			hint: `Run npx --yes create-krf@<version> --update-skill with a creator release that ships KRF ${version}. Nothing was written.`,
		});
	}

	for (const folder of ["build", ...FOLDERS]) assertDirectoryPath(root, folder);
	const files = renderTemplates([templateRoot], { runtime: KRF_RUNTIME });
	if (!files.has("references/docs/actions/guide.md")) {
		throw new KrfToolError("SkillDocsMissing", "This create-krf installation has no bundled reference docs.", {
			hint: "Use a packed or published create-krf release. Nothing was written.",
		});
	}

	const workspace = path.join(root, "build", `krf-skill-${randomUUID()}`);
	const backup = path.join(workspace, "previous");
	writeNewDirectory(workspace, new Map(FOLDERS.flatMap((folder) => [...files].map(([file, contents]) => [`next/${folder}/${file}`, contents]))));
	const moved = [];
	const installed = [];
	try {
		for (const folder of FOLDERS) {
			const destination = path.join(root, folder);
			if (stat(destination)) {
				const previous = path.join(backup, folder);
				fs.mkdirSync(path.dirname(previous), { recursive: true });
				fs.renameSync(destination, previous);
				moved.push({ destination, previous });
			}
			fs.mkdirSync(path.dirname(destination), { recursive: true });
			fs.renameSync(path.join(workspace, "next", folder), destination);
			installed.push({ destination, folder });
		}
	} catch (error) {
		for (const { destination, folder } of installed.reverse()) fs.renameSync(destination, path.join(workspace, "next", folder));
		for (const { destination, previous } of moved.reverse()) fs.renameSync(previous, destination);
		throw new KrfToolError("SkillUpdateFailed", `Could not update the skills: ${error.message}`, { cause: error, hint: "The previous skill folders were restored." });
	}
	fs.rmSync(path.join(workspace, "next"), { recursive: true });
	if (moved.length === 0) fs.rmdirSync(workspace);
	return { root, version, backup: moved.length > 0 ? backup : undefined };
}
