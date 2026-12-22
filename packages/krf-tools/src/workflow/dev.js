import fs from "node:fs";
import path from "node:path";

import { startAutoCapture } from "../world/watch.js";
import { ExitCode, KrfToolError } from "../errors.js";
import { readPlaceLayout } from "./place-layout.js";
import { HYBRID_START_PROJECT_FILE, projectForPlace, runDirectory, writeServeProject } from "./project.js";
import { DEFAULT_ROJO_PORT, assertPortAvailable, startRojoServe } from "./rojo.js";
import { openInStudio, placeOpenInStudio, resolveStudio } from "./studio.js";
import { buildPlace } from "./tools.js";

function relative(project, file) {
	return path.relative(project.root, file).split(path.sep).join("/");
}

function preparePlace(system, project, options, io) {
	if (project.mode === "full") {
		if (placeOpenInStudio(system, project.place)) {
			io.stdout(`Roblox Studio already has ${relative(project, project.place)} open, so it was not rebuilt.\n`);
			return { place: project.place, open: false };
		}
		fs.mkdirSync(path.dirname(project.place), { recursive: true });
		buildPlace(system, project, project.placeProject, project.place);
		io.stdout(`Built ${relative(project, project.place)} from ${relative(project, project.placeProject)}.\n`);
		return { place: project.place, open: true };
	}

	const place = options.place === undefined ? project.place : path.resolve(project.root, options.place);
	if (placeOpenInStudio(system, place)) {
		io.stdout(`Roblox Studio already has ${relative(project, place)} open.\n`);
		return { place, open: false };
	}
	if (fs.existsSync(place)) {
		io.stdout(`Using your Studio place ${relative(project, place)}; npm run dev never rebuilds it.\n`);
		return { place, open: true, reused: true };
	}
	if (options.place !== undefined) {
		throw new KrfToolError("PlaceMissing", `${relative(project, place)} does not exist.`, { hint: "Pass the .rbxl file that holds your world, or omit --place to create one from the starter world." });
	}
	buildPlace(system, project, project.placeProject, place);
	io.stdout(`Created ${relative(project, place)} from ${HYBRID_START_PROJECT_FILE}. Save your world in it; npm run dev never rebuilds it.\n`);
	return { place, open: true };
}

function selectPlace(project, options) {
	if (project.mode !== "full") return project;
	const layout = readPlaceLayout(project);
	if (!layout.placeProjects) {
		if (options.place !== undefined) {
			throw new KrfToolError("InvalidOption", "Add named Rojo projects in places/ and set krf.startPlace before using --place.", { exitCode: ExitCode.usage });
		}
		return project;
	}
	return projectForPlace(project, options.place ?? layout.startPlace, layout);
}

export async function runDev(system, base, options, io) {
	const project = selectPlace(base, options);
	const port = options.port ?? DEFAULT_ROJO_PORT;
	await assertPortAvailable(port, options.port !== undefined);
	const studio = options.open ? resolveStudio(system, options.studioPath) : undefined;
	const prepared = preparePlace(system, project, options, io);

	let directory;
	let serve;
	let removeInterrupt;
	let stopping = false;
	let autoCapture;
	if (options.syncback) {
		autoCapture = startAutoCapture(system, project, prepared.place, io, {
			watch: system.watch,
			onDeclaredChange() {
				// A reconnect reads the served project, including service properties.
				try {
					writeServeProject(system, project, autoCapture.scope, directory);
				} catch (error) {
					serve.child.kill();
					throw error;
				}
			},
		});
	}

	try {
		let file = project.codeProject;
		if (autoCapture?.scope) {
			directory = runDirectory(project, "serve");
			file = writeServeProject(system, project, autoCapture.scope, directory);
			if (project.mode === "hybrid" && (!prepared.open || prepared.reused)) {
				io.stdout("Captured folders do not sync from disk. To import changes before saving, restart with npm run dev -- --no-syncback, connect Rojo, save, then restart with capture enabled.\n");
			} else if (!prepared.open) {
				io.stdout("Saving could overwrite world files changed on disk since the last build. Close the place and restart npm run dev to rebuild first.\n");
			}
		}
		serve = startRojoServe(system, project, file, port);
		removeInterrupt = system.onInterrupt(() => {
			stopping = true;
			serve.child.kill();
		});
		const readyPort = await serve.ready;
		io.stdout(`Rojo is serving ${relative(project, file)} on localhost:${readyPort}.
`);
		serve.child.stdout.on("data", (chunk) => io.stdout(chunk.toString()));
		serve.child.stderr.on("data", (chunk) => io.stderr(chunk.toString()));

		if (studio !== undefined && prepared.open) {
			const opened = await openInStudio(system, studio, prepared.place);
			if (!opened.ok) {
				io.stderr(`Roblox Studio did not open ${relative(project, prepared.place)}: ${opened.detail}. Open it yourself.
`);
			} else {
				io.stdout(`Opened ${relative(project, prepared.place)} in Roblox Studio.
`);
			}
		} else if (prepared.open) {
			io.stdout(`Open ${relative(project, prepared.place)} in Roblox Studio.
`);
		}

		io.stdout(
			`In Studio, open the Rojo plugin, connect to localhost:${readyPort}, then press Play. If the plugin is missing or older than Rojo 7.7, run rojo plugin install.
Press Ctrl+C to stop Rojo; Studio stays open.
`,
		);

		const code = await serve.exited;
		if (stopping) return ExitCode.ok;
		throw new KrfToolError("RojoServeFailed", `rojo serve stopped unexpectedly with code ${code}.`);
	} catch (error) {
		if (!stopping) serve?.child.kill();
		throw error;
	} finally {
		autoCapture?.stop();
		removeInterrupt?.();
		if (directory) fs.rmSync(directory, { recursive: true, force: true });
	}
}
