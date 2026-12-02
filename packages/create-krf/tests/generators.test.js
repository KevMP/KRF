import assert from "node:assert/strict";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import test from "node:test";
import { KRF_RUNTIME, runGenerator, writeNewDirectory } from "@kevmp/krf-tools";

import { buildProjectFiles } from "../src/create.js";

const CANCEL = Symbol("cancel");

const STARTUP = "src/server/Startup.server.luau";
const CLIENT_STARTUP = "src/client/Startup.client.luau";
const REQUESTS = "src/shared/ActionRequests";
const POLICIES = "src/client/ActionInputPolicies";
const REQUIREMENTS = "src/shared/ActionRequirements";
const PREDICTIONS = "src/client/ActionPredictionPolicies";

const EVERY_KIND = [
	["tag", "--name", "Stunned", "--duration", "2"],
	["resource", "--name", "Stamina", "--max", "50"],
	["action", "--name", "Fireball", "--requestable", "--auto-grant", "--blocked-tag", "Stunned", "--cost", "Stamina=10"],
	["action", "--name", "Guard", "--recipe", "held", "--requestable"],
	["action", "--name", "Shield", "--recipe", "toggle", "--requestable"],
	["action", "--id", "Combat.Meditate", "--recipe", "channel", "--duration", "0.5"],
	["controller", "--name", "Cooldowns", "--depends-on", "ResourceController"],
	["command", "--name", "CastSpell"],
	["hint", "--name", "ImpactFx"],
	["hint", "--name", "Ping", "--direction", "ClientToServer"],
	["domain", "--name", "ComboState"],
	["presentation", "--name", "FireballFlash", "--source-id", "Fireball"],
];

test("game Controllers can depend on built-in MovementController without consumer registration glue", async (t) => {
	const root = newProject(t);
	const result = await generate(root, ["controller", "--name", "Traversal", "--depends-on", "MovementController", "--yes"]);
	assert.equal(result.code, 0, result.stderr);
	assert.match(readTree(root)["src/server/Controllers/Traversal.luau"], /dependsOn = \{ "MovementController" \}/);
});

function newProject(t, mode = "full") {
	const parent = fs.mkdtempSync(path.join(os.tmpdir(), "krf-generate-"));
	t.after(() => fs.rmSync(parent, { recursive: true, force: true }));
	const root = path.join(parent, "my-game");
	writeNewDirectory(root, buildProjectFiles({ target: root, name: "my-game", options: { mode, ci: false, agents: false }, git: false }));
	return root;
}

function removeClientCatalog(root, name, option) {
	fs.rmSync(path.join(root, "src/client", name), { recursive: true });
	const startup = path.join(root, CLIENT_STARTUP);
	fs.writeFileSync(startup, fs.readFileSync(startup, "utf8")
		.replace(`local ${name} = require(script.Parent.${name})\n`, "")
		.replace(`\t${option} = ${name},\n`, ""));
}

function installMovementPredictionRuntime(root) {
	const target = path.join(root, `Packages/_Index/kevmp_krf@${KRF_RUNTIME.version}/krf/src/client/Movement`);
	fs.mkdirSync(target, { recursive: true });
	fs.copyFileSync(new URL("../../../src/client/Movement/MovementPredictionValidator.luau", import.meta.url), path.join(target, "MovementPredictionValidator.luau"));
}

test("createMovementPrediction previews, wires a typed Action-keyed map once and refuses duplicate IDs", async (t) => {
	const root = newProject(t);
	installMovementPredictionRuntime(root);
	const before = readTree(root);
	const argv = ["movement-prediction", "--action-id", "Combat.Dash", "--yes", "--json"];
	const preview = await generate(root, [...argv, "--dry-run"]);
	assert.equal(preview.code, 0, preview.stderr);
	assert.deepEqual(readTree(root), before);
	const result = await generate(root, argv);
	assert.equal(result.code, 0, result.stderr);
	const after = readTree(root);
	assert.deepEqual(changedFiles(before, after), ["src/client/MovementPredictions/Combat/Dash.luau", "src/client/MovementPredictions/init.luau", CLIENT_STARTUP]);
	assert.match(after["src/client/MovementPredictions/Combat/Dash.luau"], /local Dash: KRF\.MovementPredictions = \{\n\t\["Combat\.Dash"\] = \{/);
	assert.match(after["src/client/MovementPredictions/Combat/Dash.luau"], /predict = function\(_context: KRF\.ActionPredictionCheckContext\): KRF\.MotionSpec\?/);
	assert.match(after["src/client/MovementPredictions/Combat/Dash.luau"], /return nil/);
	assert.match(after["src/client/MovementPredictions/init.luau"], /: KRF\.MovementPredictions = mergeDescendants\(script\)/);
	assert.match(after[CLIENT_STARTUP], /movementPredictions = MovementPredictions,/);
	assert.equal(result.json.warnings.length, 2);
	assert.equal((await generate(root, argv)).code, 3);
	const duplicate = await generate(root, [...argv, "--name", "OtherDash"]);
	assert.equal(duplicate.json.error.code, "DuplicateId");
	assert.deepEqual(readTree(root), after);
	const second = await generate(root, ["movement-prediction", "--action-id", "Blink", "--yes"]);
	assert.equal(second.code, 0, second.stderr);
	assert.deepEqual(changedFiles(after, readTree(root)), ["src/client/MovementPredictions/Blink.luau"]);
});

test("createMovementPrediction emits every motion recipe without changing Action definitions or policies", async (t) => {
	const root = newProject(t);
	installMovementPredictionRuntime(root);
	await generate(root, ["action", "--name", "Dash", "--requestable", "--yes"]);
	for (const motion of ["Impulse", "Velocity", "Force", "Position"]) {
		const result = await generate(root, ["movement-prediction", "--action-id", "Dash", "--motion", motion, "--dry-run", "--yes", "--json"]);
		assert.equal(result.code, 0, result.stderr);
		assert.deepEqual(result.json.warnings, []);
		const created = await generate(root, ["movement-prediction", "--action-id", motion, "--motion", motion, "--yes"]);
		assert.equal(created.code, 0, created.stderr);
		assert.match(readTree(root)[`src/client/MovementPredictions/${motion}.luau`], new RegExp(`kind = "${motion}"`));
	}
});

test("createMovementPrediction rejects invalid options and published runtimes without Movement before writing", async (t) => {
	const root = newProject(t);
	const manifest = path.join(root, "wally.toml");
	const currentManifest = fs.readFileSync(manifest, "utf8");
	fs.writeFileSync(manifest, currentManifest.replace(`@=${KRF_RUNTIME.version}`, "@=0.3.0"));
	const before = readTree(root);
	const unsupported = await generate(root, ["movement-prediction", "--action-id", "Dash", "--yes", "--json"]);
	assert.equal(unsupported.json.error.code, "MovementPredictionRuntimeUnsupported");
	assert.deepEqual(readTree(root), before);
	fs.writeFileSync(manifest, currentManifest);
	installMovementPredictionRuntime(root);
	const installed = readTree(root);
	for (const flags of [["--action-id", "../Dash"], ["--action-id", "Dash", "--motion", "Teleport"], ["--action-id", "Dash", "--id", "Blink"]]) {
		const result = await generate(root, ["movement-prediction", ...flags, "--yes", "--json"]);
		assert.equal(result.code, 2, result.stderr);
		assert.deepEqual(readTree(root), installed);
	}
});

test("createMovementPrediction preserves customized maps and reports map merging instructions", async (t) => {
	const root = newProject(t);
	installMovementPredictionRuntime(root);
	await generate(root, ["movement-prediction", "--action-id", "Dash", "--yes"]);
	const loader = path.join(root, "src/client/MovementPredictions/init.luau");
	fs.writeFileSync(loader, "return {}\n");
	const result = await generate(root, ["movement-prediction", "--action-id", "Blink", "--yes", "--json"]);
	assert.equal(result.code, 5, result.stderr);
	assert.equal(fs.readFileSync(loader, "utf8"), "return {}\n");
	assert.match(result.json.manual[0].lines.join("\n"), /for actionId, definition in require[\s\S]*\[actionId\] = definition/);
});

function readTree(root) {
	const files = {};
	for (const entry of fs.readdirSync(root, { recursive: true, withFileTypes: true })) {
		if (!entry.isFile()) continue;
		const full = path.join(entry.parentPath, entry.name);
		files[path.relative(root, full).split(path.sep).join("/")] = fs.readFileSync(full, "utf8");
	}
	return files;
}

function source(root) {
	return Object.fromEntries(Object.entries(readTree(root)).filter(([file]) => file.startsWith("src/")));
}

function changedFiles(before, after) {
	return [...new Set([...Object.keys(before), ...Object.keys(after)])].filter((file) => before[file] !== after[file]).sort();
}

function scriptedPrompts(answers) {
	const asked = [];
	const answer = (options) => {
		asked.push(options.message);
		if (!(options.message in answers)) throw new Error(`Unexpected prompt: ${options.message}`);
		const value = Array.isArray(answers[options.message]) ? answers[options.message].shift() : answers[options.message];
		if (value === undefined) throw new Error(`No answer left for: ${options.message}`);
		if (options.validate && value !== CANCEL) {
			const problem = options.validate(value);
			if (problem) throw new Error(`Validation failed: ${problem}`);
		}
		return Promise.resolve(value);
	};
	return { asked, prompts: { intro() {}, text: answer, select: answer, confirm: answer, multiselect: answer, isCancel: (value) => value === CANCEL } };
}

async function generate(root, argv, options = {}) {
	let stdout = "";
	let stderr = "";
	const code = await runGenerator(["create", ...argv], {
		cwd: options.cwd ?? root,
		interactive: options.prompts !== undefined,
		prompts: options.prompts,
		stdout: (text) => (stdout += text),
		stderr: (text) => (stderr += text),
	});
	return { code, stdout, stderr, json: argv.includes("--json") ? JSON.parse(stdout) : undefined };
}

test("createAction --name Fireball --yes writes one typed factory that the Actions loader already loads", async (t) => {
	const root = newProject(t);
	const before = readTree(root);
	const result = await generate(root, ["action", "--name", "Fireball", "--yes"]);
	assert.equal(result.code, 0, result.stderr);

	const after = readTree(root);
	assert.deepEqual(changedFiles(before, after), ["src/server/Actions/Fireball.luau"]);
	assert.equal(
		after["src/server/Actions/Fireball.luau"],
		`--!strict
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local KRF = require(ReplicatedStorage.Packages.KRF)

function Fireball(): KRF.ActionDefinition
	return {
		id = "Fireball",
		visibility = "ServerOnly",
		onStart = function(context: KRF.ActionExecutionContext): ()
			context:End()
		end,
	}
end

return Fireball
`,
	);
	assert.match(result.stdout, /^Created src\/server\/Actions\/Fireball\.luau\. It loads on the next build\.$/m);
	assert.match(result.stdout, /Fireball is not auto-granted/);
	assert.equal(result.stderr, "");
});

test("first use of each catalog creates its loader and wires Startup once; later definitions only add a file", async (t) => {
	const root = newProject(t);
	for (const argv of EVERY_KIND) {
		const result = await generate(root, [...argv, "--yes"]);
		assert.equal(result.code, 0, `${argv.join(" ")}\n${result.stdout}${result.stderr}`);
	}

	const tree = readTree(root);
	for (const folder of ["Controllers", "Commands", "Hints", "ReplicationDomains"]) {
		assert.match(tree[`src/server/${folder}/init.luau`], /= requireDescendants\(script\)$/m, folder);
	}
	assert.match(tree[STARTUP], /^local Commands = require\(script\.Parent\.Commands\)\nlocal Controllers = require\(script\.Parent\.Controllers\)\nlocal Hints = require\(script\.Parent\.Hints\)\nlocal PlayerActors/m);
	assert.match(tree[STARTUP], /KRF\.Server\.Init\(\{\n\thints = Hints,\n\tcommands = Commands,\n\tcontrollers = Controllers,\n\tproperties = Properties,\n\ttags = Tags,\n\tresources = Resources,\n\tactions = Actions,\n\treplicationDomains = ReplicationDomains,\n\tactionRequestSchemas = ActionRequests,\n\}\)/);
	assert.ok(tree["src/server/Actions/Combat/Meditate.luau"].includes('id = "Combat.Meditate"'));
	assert.match(tree[`${REQUESTS}/Fireball.luau`], /^local Fireball: KRF\.ActionRequestSchemas = \{\n\tFireball = \{\},\n\}$/m);
	assert.match(tree[`${REQUESTS}/Guard.luau`], /\tGuard = \{\n\t\tstop = \{\},\n\t\tallowInputInterrupt = true,\n\t\trequiresClientRelease = true,\n\t\tonDisconnect = "Interrupt",\n\t\},\n\}/);
	assert.match(tree[`${POLICIES}/Guard.luau`], /^local Guard: KRF\.ActionInputPolicies = \{\n\tGuard = \{ activation = "WhileDown" \},\n\}$/m);
	assert.equal(tree[`${REQUESTS}/init.luau`], readTree(newProject(t))[`${REQUESTS}/init.luau`]);
	assert.match(tree["src/server/Commands/CastSpell.luau"], /authorize = function[^\n]*\n\t\treturn false, "NotImplemented"/);
	assert.match(tree["src/server/Hints/Ping.luau"], /authorize = function[^\n]*\n\t\treturn false, "NotImplemented"/);
	assert.doesNotMatch(tree["src/server/Hints/ImpactFx.luau"], /authorize|receive/);
	assert.match(tree["src/server/ReplicationDomains/ComboState.luau"], /audience = "Owner"/);

	const startupBefore = tree[STARTUP];
	const second = await generate(root, ["controller", "--name", "Threat", "--yes"]);
	assert.equal(second.code, 0, second.stderr);
	assert.equal(readTree(root)[STARTUP], startupBefore);
});

test("createPresentation installs a missing client catalog once and loads later definitions from the same folder", async (t) => {
	const root = newProject(t);
	removeClientCatalog(root, "Presentations", "presentations");
	const before = readTree(root);
	const argv = ["presentation", "--name", "SwingHighlight", "--id", "Combat.SwingHighlight", "--source-id", "Sword.Swing", "--yes", "--json"];
	const preview = await generate(root, [...argv, "--dry-run"]);
	assert.equal(preview.code, 0, preview.stderr);
	assert.deepEqual(readTree(root), before);

	const result = await generate(root, argv);
	assert.equal(result.code, 0, result.stderr);
	assert.equal(result.json.status, "created");

	const after = readTree(root);
	assert.deepEqual(changedFiles(before, after), ["src/client/Presentations/Combat/SwingHighlight.luau", "src/client/Presentations/init.luau", CLIENT_STARTUP]);
	assert.match(after["src/client/Presentations/init.luau"], /: \{ KRF\.PresentationDefinition \} = requireDescendants\(script\)/);
	assert.match(after["src/client/Presentations/Combat/SwingHighlight.luau"], /local SwingHighlight: KRF\.PresentationDefinition = /);
	assert.match(after["src/client/Presentations/Combat/SwingHighlight.luau"], /entry = \{ event = KRF\.PresentationEvents\.Action\.Started, id = "Sword\.Swing" \}/);
	assert.match(after["src/client/Presentations/Combat/SwingHighlight.luau"], /create = function\(context: KRF\.PresentationContext\): \(\)[\s\S]*context:Finish\(\)/);
	assert.match(after[CLIENT_STARTUP], /local Presentations = require\(script\.Parent\.Presentations\)/);
	assert.match(after[CLIENT_STARTUP], /KRF\.Client\.Init\(\{[\s\S]*\tpresentations = Presentations,/);

	const next = await generate(root, ["presentation", "--name", "WorldBurst", "--event", "Hint.Received", "--source-id", "World.Impact", "--yes"]);
	assert.equal(next.code, 0, next.stderr);
	const final = readTree(root);
	assert.deepEqual(changedFiles(after, final), ["src/client/Presentations/WorldBurst.luau"]);
	assert.match(final["src/client/Presentations/WorldBurst.luau"], /KRF\.PresentationEvents\.Hint\.Received/);
});

test("createPresentation leaves a custom client startup alone and reports where to wire it", async (t) => {
	const root = newProject(t);
	const startup = readTree(root)[CLIENT_STARTUP].replace("KRF.Client.Init({", "KRF.Client.Init(table.freeze({").replace("\n})", "\n}))");
	fs.writeFileSync(path.join(root, CLIENT_STARTUP), startup);

	const result = await generate(root, ["presentation", "--name", "StatusGlow", "--event", "Tag.Added", "--source-id", "Blocking", "--yes", "--json"]);
	assert.equal(result.code, 5, result.stderr);
	assert.equal(result.json.status, "manual-wiring-required");
	assert.equal(readTree(root)[CLIENT_STARTUP], startup);
	assert.match(JSON.stringify(result.json.manual), /KRF\.Client\.Init/);
});

test("createPresentation rejects an invalid event or missing selector before writing", async (t) => {
	const root = newProject(t);
	const before = readTree(root);
	for (const options of [["--event", "Action.Unknown", "--source-id", "Swing"], []]) {
		const result = await generate(root, ["presentation", "--name", "Highlight", ...options, "--yes", "--json"]);
		assert.notEqual(result.code, 0);
		assert.equal(result.json.error.code, "InvalidOption");
		assert.deepEqual(readTree(root), before);
	}
});


test("createPresentation refuses a published runtime without Presentation before editing startup", async (t) => {
	const root = newProject(t);
	const manifest = path.join(root, "wally.toml");
	fs.writeFileSync(manifest, fs.readFileSync(manifest, "utf8").replace(`kevmp/krf@=${KRF_RUNTIME.version}`, "kevmp/krf@=0.2.1"));
	const before = readTree(root);
	const result = await generate(root, ["presentation", "--name", "SwingHighlight", "--source-id", "Sword.Swing", "--yes", "--json"]);
	assert.notEqual(result.code, 0);
	assert.equal(result.json.error.code, "PresentationRuntimeUnsupported");
	assert.deepEqual(readTree(root), before);
});

test("Full and Hybrid projects get identical generated source", async (t) => {
	const full = newProject(t, "full");
	const hybrid = newProject(t, "hybrid");
	for (const argv of EVERY_KIND) {
		await generate(full, [...argv, "--yes"]);
		await generate(hybrid, [...argv, "--yes"]);
	}
	assert.deepEqual(source(hybrid), source(full));
});

test("the same request produces the same bytes in every fresh project", async (t) => {
	const first = newProject(t);
	const second = newProject(t);
	for (const argv of EVERY_KIND) {
		await generate(first, [...argv, "--yes"]);
		await generate(second, [...argv, "--yes"]);
	}
	assert.deepEqual(readTree(second), readTree(first));
});

test("--requestable writes request and policy modules; a customized request loader stays byte-for-byte unchanged", async (t) => {
	const root = newProject(t);
	const before = readTree(root);
	const requested = await generate(root, ["action", "--name", "Fireball", "--requestable", "--yes"]);
	assert.equal(requested.code, 0, requested.stderr);
	assert.deepEqual(changedFiles(before, readTree(root)), [`${PREDICTIONS}/Fireball.luau`, "src/server/Actions/Fireball.luau", `${REQUESTS}/Fireball.luau`, `${REQUIREMENTS}/Fireball.luau`]);
	assert.match(requested.stdout, /Loadout\.Equip\("AbilitySlot1", "Fireball"\) in src\/client\/Controls\/Loadout\.luau/);

	const loader = `${REQUESTS}/init.luau`;
	const customized = readTree(root)[loader].replace("mergeDescendants(script)", "table.freeze(mergeDescendants(script.Parent.MyRequests))");
	fs.writeFileSync(path.join(root, loader), customized);

	const result = await generate(root, ["action", "--name", "Guard", "--recipe", "held", "--requestable", "--yes", "--json"]);
	assert.equal(result.code, 5);
	assert.equal(result.json.status, "manual-wiring-required");
	assert.equal(fs.readFileSync(path.join(root, loader), "utf8"), customized);
	assert.deepEqual(
		result.json.changes.map((change) => [change.change, change.path]),
		[
			["create", "src/server/Actions/Guard.luau"],
			["create", `${REQUIREMENTS}/Guard.luau`],
			["create", `${POLICIES}/Guard.luau`],
			["create", `${PREDICTIONS}/Guard.luau`],
		],
	);
	assert.deepEqual(result.json.manual, [
		{
			file: REQUESTS,
			instruction: "Add this entry to the ActionRequestSchemas your project passes to KRF.",
			lines: ["\tGuard = {", "\t\tstop = {},", "\t\tallowInputInterrupt = true,", "\t\trequiresClientRelease = true,", '\t\tonDisconnect = "Interrupt",', "\t},"],
		},
	]);
});

test("request parameters get schemas, and input policies get producers that return a matching payload", async (t) => {
	const root = newProject(t);
	const result = await generate(root, ["action", "--name", "Guard", "--recipe", "held", "--requestable", "--start-field", "Element:Enum(Fire|Ice)", "--stop-field", "Direction:Array(F32,3)", "--yes"]);
	assert.equal(result.code, 0, result.stderr);
	assert.match(result.stdout, /Return the parameters input sends from the producers in src\/client\/ActionInputPolicies\/Guard\.luau\./);

	const tree = readTree(root);
	assert.match(tree[`${REQUESTS}/Guard.luau`], /\tGuard = \{\n\t\tstart = KRF\.Schema\.Struct\(\{\n\t\t\tElement = KRF\.Schema\.Enum\(\{ "Fire", "Ice" \}\),\n\t\t\}\),\n\t\tstop = \{\n\t\t\tparameters = KRF\.Schema\.Struct\(\{\n\t\t\t\tDirection = KRF\.Schema\.Array\(KRF\.Schema\.F32, 3\),\n\t\t\t\}\),\n\t\t\},/);
	assert.equal(
		tree[`${POLICIES}/Guard.luau`].split("\n").slice(5).join("\n"),
		`local Guard: KRF.ActionInputPolicies = {
	Guard = {
		activation = "WhileDown",
		startParameters = function(_context: KRF.ActionInputContext): {
			Element: "Fire" | "Ice",
		}
			return {
				Element = "Fire",
			}
		end,
		stopParameters = function(_context: KRF.ActionInputContext): {
			Direction: { number },
		}
			return {
				Direction = {},
			}
		end,
	},
}

return Guard
`,
	);

	const oneShot = await generate(root, ["action", "--name", "Bolt", "--requestable", "--start-field", "Target:Optional(U32)", "--yes"]);
	assert.equal(oneShot.code, 0, oneShot.stderr);
	assert.match(readTree(root)[`${POLICIES}/Bolt.luau`], /\tBolt = \{\n\t\tstartParameters = function\(_context: KRF\.ActionInputContext\): \{\n\t\t\tTarget: number\?,\n\t\t\}\n\t\t\treturn \{\}\n\t\tend,\n\t\},/);
});

test("a toggle Action stops on the next press, without requiring a release", async (t) => {
	const root = newProject(t);
	const plain = await generate(root, ["action", "--name", "Shield", "--recipe", "toggle", "--requestable", "--yes"]);
	assert.equal(plain.code, 0, plain.stderr);

	let tree = readTree(root);
	assert.match(tree["src/server/Actions/Shield.luau"], /\t\tonStopRequested = function\(context: KRF\.ActionExecutionContext\): \(\)\n\t\t\tcontext:End\(\)\n\t\tend,/);
	assert.doesNotMatch(tree["src/server/Actions/Shield.luau"], /onStart/);
	assert.match(tree[`${REQUESTS}/Shield.luau`], /\tShield = \{\n\t\tstop = \{\},\n\t\},/);
	assert.match(tree[`${POLICIES}/Shield.luau`], /\tShield = \{ activation = "Toggle" \},/);

	const withParameters = await generate(root, ["action", "--name", "Ward", "--recipe", "toggle", "--requestable", "--stop-field", "Strength:U8", "--on-disconnect", "Interrupt", "--yes"]);
	assert.equal(withParameters.code, 0, withParameters.stderr);
	assert.match(withParameters.stdout, /Return the parameters input sends from the producers in src\/client\/ActionInputPolicies\/Ward\.luau\./);

	tree = readTree(root);
	assert.match(tree[`${REQUESTS}/Ward.luau`], /\t\t\},\n\t\tallowInputInterrupt = true,\n\t\tonDisconnect = "Interrupt",\n\t\},/);
	assert.doesNotMatch(tree[`${REQUESTS}/Ward.luau`], /requiresClientRelease/);
	assert.match(tree[`${POLICIES}/Ward.luau`], /\t\tactivation = "Toggle",\n\t\tstopParameters = function/);
});

test("--requestable keeps the start rules in one shared module that the definition and the client prediction policy both read", async (t) => {
	const root = newProject(t);
	const before = readTree(root);
	const result = await generate(root, [
		"action",
		"--name",
		"Fireball",
		"--requestable",
		"--blocked-tag",
		"Stunned",
		"--requirement",
		"Energy:min=30",
		"--cost",
		"Energy=20",
		"--active-tag",
		"Focused",
		"--yes",
	]);
	assert.equal(result.code, 0, result.stderr);

	const tree = readTree(root);
	assert.deepEqual(changedFiles(before, tree), [
		`${PREDICTIONS}/Fireball.luau`,
		"src/server/Actions/Fireball.luau",
		`${REQUESTS}/Fireball.luau`,
		`${REQUIREMENTS}/Fireball.luau`,
	]);
	assert.equal(
		tree[`${REQUIREMENTS}/Fireball.luau`],
		`--!strict
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local KRF = require(ReplicatedStorage.Packages.KRF)

local FireballRequirements: KRF.ActionPredictionPolicy = {
	blockedTags = { "Stunned" },
	resourceRequirements = { Energy = { min = 30 } },
	costs = { Energy = 20 },
}

return FireballRequirements
`,
	);
	assert.equal(
		tree["src/server/Actions/Fireball.luau"],
		`--!strict
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local KRF = require(ReplicatedStorage.Packages.KRF)
local FireballRequirements = require(ReplicatedStorage.Shared.ActionRequirements.Fireball)

function Fireball(): KRF.ActionDefinition
	return {
		id = "Fireball",
		visibility = "ClientVisible",
		requiredTags = FireballRequirements.requiredTags,
		blockedTags = FireballRequirements.blockedTags,
		resourceRequirements = FireballRequirements.resourceRequirements,
		costs = FireballRequirements.costs,
		activeTags = { "Focused" },
		onStart = function(context: KRF.ActionExecutionContext): ()
			context:End()
		end,
	}
end

return Fireball
`,
	);
	assert.equal(
		tree[`${PREDICTIONS}/Fireball.luau`],
		`--!strict
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local KRF = require(ReplicatedStorage.Packages.KRF)
local FireballRequirements = require(ReplicatedStorage.Shared.ActionRequirements.Fireball)

local Fireball: KRF.ActionPredictionPolicies = {
	Fireball = FireballRequirements,
}

return Fireball
`,
	);
	assert.equal(tree[`${PREDICTIONS}/init.luau`], tree[`${POLICIES}/init.luau`].replace("policies: KRF.ActionInputPolicies", "entries: KRF.ActionPredictionPolicies").replace("return policies", "return entries"));
	assert.match(tree[CLIENT_STARTUP], /^local ActionInputPolicies = require\(script\.Parent\.ActionInputPolicies\)\nlocal ActionPredictionPolicies = require\(script\.Parent\.ActionPredictionPolicies\)$/m);
	assert.match(tree[CLIENT_STARTUP], /\tactionInputPolicies = ActionInputPolicies,\n\tactionPredictionPolicies = ActionPredictionPolicies,\n\tpresentations = Presentations,\n\}\)/);
	assert.match(result.stdout, /Fireball's Tag gates, Resource requirements and costs live in src\/shared\/ActionRequirements\/Fireball\.luau\./);

	const startupBefore = tree[CLIENT_STARTUP];
	const second = await generate(root, ["action", "--name", "Blink", "--requestable", "--yes"]);
	assert.equal(second.code, 0, second.stderr);
	assert.deepEqual(changedFiles(tree, readTree(root)), [`${PREDICTIONS}/Blink.luau`, "src/server/Actions/Blink.luau", `${REQUESTS}/Blink.luau`, `${REQUIREMENTS}/Blink.luau`]);
	assert.equal(readTree(root)[CLIENT_STARTUP], startupBefore);
	assert.match(readTree(root)[`${REQUIREMENTS}/Blink.luau`], /^local BlinkRequirements: KRF\.ActionPredictionPolicy = \{\}$/m);

	const serverOnly = await generate(root, ["action", "--name", "Meteor", "--cost", "Energy=50", "--yes"]);
	assert.equal(serverOnly.code, 0, serverOnly.stderr);
	assert.match(readTree(root)["src/server/Actions/Meteor.luau"], /\t\tcosts = \{ Energy = 50 \},/);
	assert.equal(fs.existsSync(path.join(root, REQUIREMENTS, "Meteor.luau")), false);
	assert.equal(fs.existsSync(path.join(root, PREDICTIONS, "Meteor.luau")), false);
});

test("a runtime without Action prediction keeps a requestable Action's start rules inline and writes no prediction policy", async (t) => {
	const root = newProject(t);
	removeClientCatalog(root, "ActionPredictionPolicies", "actionPredictionPolicies");
	fs.rmSync(path.join(root, REQUIREMENTS), { recursive: true });
	removeClientCatalog(root, "Presentations", "presentations");
	const focus = path.join(root, "src/server/Actions/Focus.luau");
	fs.writeFileSync(focus, fs.readFileSync(focus, "utf8")
		.replace("local FocusRequirements = require(ReplicatedStorage.Shared.ActionRequirements.Focus)\n", "")
		.replace("blockedTags = FocusRequirements.blockedTags", 'blockedTags = { "Focused" }'));
	const manifest = path.join(root, "wally.toml");
	fs.writeFileSync(manifest, fs.readFileSync(manifest, "utf8").replace(KRF_RUNTIME.version, "0.2.1"));
	const result = await generate(root, ["action", "--name", "Fireball", "--requestable", "--cost", "Energy=20", "--yes"]);
	assert.equal(result.code, 0, result.stderr);

	const tree = readTree(root);
	assert.match(tree["src/server/Actions/Fireball.luau"], /\t\tcosts = \{ Energy = 20 \},/);
	assert.doesNotMatch(tree["src/server/Actions/Fireball.luau"], /Requirements/);
	assert.equal(Object.keys(tree).some((file) => file.startsWith(`${REQUIREMENTS}/`) || file.startsWith(`${PREDICTIONS}/`)), false);
	assert.doesNotMatch(tree[CLIENT_STARTUP], /actionPredictionPolicies/);
	assert.doesNotMatch(result.stdout, /ActionRequirements/);
});

test("a customized client startup gets the prediction policy entry as manual wiring instead of an edit", async (t) => {
	const root = newProject(t);
	removeClientCatalog(root, "ActionPredictionPolicies", "actionPredictionPolicies");
	const customized = readTree(root)[CLIENT_STARTUP].replace("KRF.Client.Init({", "KRF.Client.Init(table.freeze({").replace("\n})\n", "\n}))\n");
	fs.writeFileSync(path.join(root, CLIENT_STARTUP), customized);

	const result = await generate(root, ["action", "--name", "Fireball", "--requestable", "--yes", "--json"]);
	assert.equal(result.code, 5);
	assert.equal(result.json.status, "manual-wiring-required");
	assert.equal(fs.readFileSync(path.join(root, CLIENT_STARTUP), "utf8"), customized);
	assert.equal(fs.existsSync(path.join(root, PREDICTIONS)), false);
	assert.deepEqual(result.json.manual, [
		{
			file: PREDICTIONS,
			instruction: "Add this entry to the ActionPredictionPolicies your project passes to KRF.",
			lines: ["local FireballRequirements = require(ReplicatedStorage.Shared.ActionRequirements.Fireball)", "\tFireball = FireballRequirements,"],
		},
	]);
});

test("createPresentation predicts an Action.Started entry when its Action has a prediction policy, unless --no-predict", async (t) => {
	const root = newProject(t);
	await generate(root, ["action", "--name", "Fireball", "--requestable", "--yes"]);
	await generate(root, ["action", "--name", "Meteor", "--yes"]);

	const predicted = await generate(root, ["presentation", "--name", "FireballCast", "--source-id", "Fireball", "--yes"]);
	assert.equal(predicted.code, 0, predicted.stderr);
	assert.match(predicted.stdout, /FireballCast is predicted, so create also runs on the caster's client/);

	const ended = await generate(root, ["presentation", "--name", "FireballEnd", "--event", "Action.Ended", "--source-id", "Fireball", "--yes"]);
	const optedOut = await generate(root, ["presentation", "--name", "FireballPlain", "--source-id", "Fireball", "--no-predict", "--yes"]);
	const unpredicted = await generate(root, ["presentation", "--name", "MeteorCast", "--source-id", "Meteor", "--yes"]);
	for (const result of [ended, optedOut, unpredicted]) assert.equal(result.code, 0, result.stderr);

	const tree = readTree(root);
	assert.match(tree["src/client/Presentations/FireballCast.luau"], /\tentry = \{ event = KRF\.PresentationEvents\.Action\.Started, id = "Fireball" \},\n\tpredict = true,\n\tcreate/);
	for (const name of ["FireballEnd", "FireballPlain", "MeteorCast"]) {
		assert.doesNotMatch(tree[`src/client/Presentations/${name}.luau`], /predict/, name);
	}
	assert.doesNotMatch(unpredicted.stdout, /is predicted/);
	assert.match(tree[CLIENT_STARTUP], /\tactionPredictionPolicies = ActionPredictionPolicies,\n\tpresentations = Presentations,\n\}\)/);
});

test("an Action whose request another module already declares gets a warning instead of a second declaration", async (t) => {
	const root = newProject(t);
	const focusRequests = `${REQUESTS}/Focus.luau`;
	const focusSource = readTree(root)[focusRequests];
	fs.writeFileSync(path.join(root, focusRequests), focusSource.replace("\n}\n\nreturn", '\n\t["Combat.Dash"] = {},\n}\n\nreturn'));

	const declared = await generate(root, ["action", "--name", "Dash", "--id", "Combat.Dash", "--requestable", "--yes", "--json"]);
	assert.equal(declared.code, 0, declared.stderr);
	assert.deepEqual(declared.json.warnings, [`${focusRequests} already declares Combat.Dash; it was left unchanged.`]);
	assert.deepEqual(
		declared.json.changes.map((change) => change.path),
		["src/server/Actions/Combat/Dash.luau", `${REQUIREMENTS}/Combat/Dash.luau`, `${PREDICTIONS}/Combat/Dash.luau`],
	);
});

test("a customized Startup stays unchanged; the loader is still created and the exact lines are reported", async (t) => {
	const root = newProject(t);
	const customized = readTree(root)[STARTUP].replace("KRF.Server.Init({", "KRF.Server.Init(table.freeze({").replace("\n})\n", "\n}))\n");
	fs.writeFileSync(path.join(root, STARTUP), customized);

	const result = await generate(root, ["controller", "--name", "Cooldowns", "--yes", "--json"]);
	assert.equal(result.code, 5);
	assert.equal(fs.readFileSync(path.join(root, STARTUP), "utf8"), customized);
	assert.deepEqual(
		result.json.changes.map((change) => change.path),
		["src/server/Controllers/Cooldowns.luau", "src/server/Controllers/init.luau"],
	);
	assert.deepEqual(result.json.manual, [
		{
			file: STARTUP,
			instruction: "Require the Controllers loader with the other requires and pass it to KRF.Server.Init as controllers.",
			lines: ["local Controllers = require(script.Parent.Controllers)", "\tcontrollers = Controllers,"],
		},
	]);

	const human = await generate(root, ["command", "--name", "CastSpell", "--yes"]);
	assert.equal(human.code, 5);
	assert.match(human.stdout, /^Created src\/server\/Commands\/CastSpell\.luau\. Finish wiring it by hand:\n {2}created src\/server\/Commands\/init\.luau\n\nsrc\/server\/Startup\.server\.luau: Require the Commands loader[^\n]*\n {4}local Commands = require\(script\.Parent\.Commands\)\n {4}\tcommands = Commands,\n/);
});

test("rerunning a request reports already-exists and writes nothing, so no require or request entry is duplicated", async (t) => {
	const root = newProject(t);
	await generate(root, ["controller", "--name", "Cooldowns", "--yes"]);
	await generate(root, ["action", "--name", "Fireball", "--requestable", "--yes"]);
	const before = readTree(root);

	for (const argv of [
		["controller", "--name", "Cooldowns"],
		["action", "--name", "Fireball", "--requestable"],
	]) {
		const result = await generate(root, [...argv, "--yes", "--json"]);
		assert.equal(result.code, 3);
		assert.equal(result.json.status, "already-exists");
		assert.deepEqual(result.json.changes, []);
	}
	assert.deepEqual(readTree(root), before);
	assert.equal(before[STARTUP].match(/require\(script\.Parent\.Controllers\)/g).length, 1);
	assert.equal(Object.keys(before).filter((file) => file.startsWith(`${REQUESTS}/`) && /\tFireball = /.test(before[file])).length, 1);
});

test("refuses duplicate IDs and case-colliding paths before writing anything", async (t) => {
	const root = newProject(t);
	const before = readTree(root);

	const duplicate = await generate(root, ["action", "--name", "Fireball", "--id", "Focus", "--yes"]);
	assert.equal(duplicate.code, 1);
	assert.match(duplicate.stderr, /src\/server\/Actions\/Focus\.luau already defines the Action 'Focus'/);

	const collision = await generate(root, ["tag", "--output", "src/server/tags/Rooted.luau", "--yes"]);
	assert.equal(collision.code, 1);
	assert.match(collision.stderr, /NameConflict|already uses the name/);

	const wrongCatalog = await generate(root, ["tag", "--output", "src/server/Actions/Rooted.luau", "--yes"]);
	assert.equal(wrongCatalog.code, 2);
	assert.match(wrongCatalog.stderr, /inside src\/server\/Actions, which holds actions/);

	assert.deepEqual(readTree(root), before);
});

test("--output outside every loaded folder writes the file and reports created-not-loaded without a request entry", async (t) => {
	const root = newProject(t);
	const result = await generate(root, ["action", "--output", "src/server/Library/Fireball.luau", "--requestable", "--yes", "--json"]);
	assert.equal(result.code, 4);
	assert.equal(result.json.status, "created-not-loaded");
	assert.deepEqual(result.json.changes, [{ path: "src/server/Library/Fireball.luau", change: "create" }, { path: `${REQUIREMENTS}/Fireball.luau`, change: "create" }]);
	assert.deepEqual(result.json.manual, [
		{ file: `${REQUESTS}/Fireball.luau`, instruction: "Once Fireball loads, create this module returning its ActionRequestSchemas entry.", lines: ["\tFireball = {},"] },
		{ file: `${PREDICTIONS}/Fireball.luau`, instruction: "Once Fireball loads, create this module returning its ActionPredictionPolicies entry.", lines: ["local FireballRequirements = require(ReplicatedStorage.Shared.ActionRequirements.Fireball)", "\tFireball = FireballRequirements,"] },
	]);
	assert.equal(fs.existsSync(path.join(root, REQUESTS, "Fireball.luau")), false);

	const nested = await generate(root, ["action", "--output", "src/server/Actions/Combat/Slash.luau", "--yes"]);
	assert.equal(nested.code, 0, nested.stderr);
});

test("--dry-run plans every change and writes nothing", async (t) => {
	const root = newProject(t);
	const before = readTree(root);
	const result = await generate(root, ["controller", "--name", "Cooldowns", "--dry-run", "--json"]);
	assert.equal(result.code, 0);
	assert.equal(result.json.status, "dry-run");
	assert.equal(result.json.outcome, "created");
	assert.deepEqual(
		result.json.changes.map((change) => [change.change, change.path]),
		[
			["create", "src/server/Controllers/Cooldowns.luau"],
			["create", "src/server/Controllers/init.luau"],
			["edit", STARTUP],
		],
	);
	assert.deepEqual(readTree(root), before);

	const human = await generate(root, ["action", "--name", "Fireball", "--dry-run"]);
	assert.match(human.stdout, /^Dry run: would create the Action Fireball \(created\)\. Nothing was written\.\n {2}would create src\/server\/Actions\/Fireball\.luau\n/);
	assert.deepEqual(readTree(root), before);
});

test("--json prints exactly one result object for successes, partial results and errors", async (t) => {
	const root = newProject(t);
	const created = await generate(root, ["tag", "--name", "Stunned", "--yes", "--json"]);
	assert.deepEqual(Object.keys(created.json), ["status", "kind", "name", "id", "file", "changes", "manual", "next", "warnings"]);
	assert.equal(created.json.file, "src/server/Tags/Stunned.luau");

	const warned = await generate(root, ["action", "--name", "Fireball", "--blocked-tag", "Silenced", "--yes", "--json"]);
	assert.equal(warned.code, 0);
	assert.deepEqual(warned.json.warnings, ["Tag 'Silenced' is not defined in src/server/Tags; KRF rejects startup until it is."]);
	assert.match(warned.stderr, /^warning: Tag 'Silenced'/);

	for (const argv of [["tag", "--json"], ["tag", "--name", "bad", "--json"], ["tag", "--name", "Rooted", "--bogus", "--json"]]) {
		const failed = await generate(root, argv);
		assert.equal(failed.code, 2, argv.join(" "));
		assert.equal(failed.json.status, "error");
		assert.equal(typeof failed.json.error.code, "string");
		assert.notEqual(failed.stderr, "");
	}
});

async function wizardMatchesFlags(t, kind, answers, flags) {
	const wizardRoot = newProject(t);
	const scripted = scriptedPrompts(answers);
	const wizard = await generate(wizardRoot, [kind], { prompts: scripted.prompts });
	assert.equal(wizard.code, 0, wizard.stderr);
	for (const [message, answer] of Object.entries(answers)) {
		if (Array.isArray(answer)) assert.deepEqual(answer, [], `unused answers for: ${message}`);
		assert.ok(scripted.asked.includes(message), `never asked: ${message}`);
	}

	const flagRoot = newProject(t);
	const flagged = await generate(flagRoot, [kind, ...flags]);
	assert.equal(flagged.code, 0, flagged.stderr);
	assert.deepEqual(readTree(wizardRoot), readTree(flagRoot));
	return { asked: scripted.asked, root: wizardRoot, stdout: wizard.stdout };
}

test("the Action wizard names each field, lets lists be typed, and writes what the equivalent flags write", async (t) => {
	const { asked, root, stdout } = await wizardMatchesFlags(
		t,
		"action",
		{
			"name (module and file name, such as Fireball)": "Fireball",
			"id (blank: Fireball; a namespace such as Combat.Fireball is allowed)": "Combat.Fireball",
			"recipe (which lifecycle hook ends the Action)": "channel",
			"duration (seconds the Action runs)": "2",
			"autoGrant (every Actor can use the Action without a grant)": false,
			"requiredTags (Tags the Actor must have for the Action to start; comma separated, blank for none; this project has Focused)": "",
			"blockedTags (Tags that stop the Action from starting; comma separated, blank for none; this project has Focused)": "Focused, Stunned",
			"interruptingTags (Tags whose addition interrupts the running Action; comma separated, blank for none; this project has Focused)": "",
			"activeTags (Tags applied while the Action runs, removed when the Action ends; comma separated, blank for none; this project has Focused)": "Focused",
			"activeTags.Focused.duration (seconds; blank: until the Action ends)": "2",
			"appliedTags (Tags applied when the Action starts; comma separated, blank for none; this project has Focused)": "Burning",
			"appliedTags.Burning.duration (seconds; blank: the Tag's default duration)": "",
			"resourceRequirements (Resources that must be at a certain level for the Action to start; comma separated, blank for none; this project has Energy)": "Energy",
			"resourceRequirements.Energy.min (lowest amount allowed; blank to skip)": "10",
			"resourceRequirements.Energy.max (highest amount allowed; blank to skip)": "",
			"resourceRequirements.Energy.minPercent (lowest percent of the Resource's maximum, 0-100; blank to skip)": "",
			"resourceRequirements.Energy.maxPercent (highest percent of the Resource's maximum, 0-100; blank to skip)": "90",
			"costs (Resources spent when the Action starts; comma separated, blank for none; this project has Energy)": "Energy",
			"costs.Energy (an amount such as 10, or a percent of the Resource's range such as 25%)": "25%",
			"costs.Energy.multiplierProperty (a Property whose value multiplies the cost; blank for none; this project has EnergyRegen, JumpPower, WalkSpeed)": "",
			"locks (lock names held while the Action runs; Actions that share a lock never run at the same time; comma separated, blank for none)": "Hands",
			"interruptibleBy (Actions allowed to end this Action and take over its locks; comma separated, blank for none; this project has Focus)": "Focus",
			"hooks (extra lifecycle hook stubs; space to select, enter to confirm)": [["onEnd", "canBeInterruptedBy"]],
			"requestable (players can request the Action from the client)": true,
			"visibility (who can see the Action)": "ServerOnly",
			"start field name (parameters the client sends when requesting the Action; blank to finish)": ["Target", ""],
			"start.Target type": "U32",
			"start.Target optional (the field can be left out)": true,
			"stop (the client can request a Stop; a Stop does not end the Action by itself, onStopRequested decides what happens)": true,
			"stop.parameters field name (parameters the client sends with a Stop; blank to finish)": [""],
			"allowInputInterrupt (client input can interrupt the Action)": false,
			"onDisconnect (what happens to the Action when the requesting player leaves)": "Interrupt",
		},
		[
			"--name",
			"Fireball",
			"--id",
			"Combat.Fireball",
			"--recipe",
			"channel",
			"--duration",
			"2",
			"--blocked-tag",
			"Focused",
			"--blocked-tag",
			"Stunned",
			"--active-tag",
			"Focused:2",
			"--applied-tag",
			"Burning",
			"--requirement",
			"Energy:min=10,maxPercent=0.9",
			"--cost",
			"Energy:percent=0.25",
			"--lock",
			"Hands",
			"--interruptible-by",
			"Focus",
			"--hook",
			"onEnd",
			"--hook",
			"canBeInterruptedBy",
			"--requestable",
			"--visibility",
			"ServerOnly",
			"--start-field",
			"Target:Optional(U32)",
			"--client-stop",
			"--on-disconnect",
			"Interrupt",
		],
	);

	assert.ok(asked.every((message) => /^[A-Za-z.]+( [a-z ]+)? \(/.test(message) || / type$/.test(message)), "every question starts with the field it sets");
	const action = readTree(root)["src/server/Actions/Combat/Fireball.luau"];
	assert.match(action, /visibility = "ServerOnly",/);
	assert.match(action, /onStopRequested = function\(_context: KRF\.ActionExecutionContext, _request: KRF\.ActionStopRequest\): \(\) end,/);
	assert.match(stdout, /A Stop request does not end Combat\.Fireball by itself\. Decide what Stop does in onStopRequested in src\/server\/Actions\/Combat\/Fireball\.luau; call context:End\(\) there to end it\./);
});

test("the Tag, Resource and replication domain wizards ask for each field and write what the equivalent flags write", async (t) => {
	await wizardMatchesFlags(
		t,
		"tag",
		{
			"name (module and file name, such as Fireball)": "Burning",
			"id (blank: Burning; a namespace such as Combat.Burning is allowed)": "",
			"visibility (who can see the Tag)": "ServerOnly",
			"duplicateBehavior (what adding the Tag again does)": "Stack",
			"maxStacks (most stacks of the Tag allowed; blank for no limit)": "3",
			"defaultDuration (seconds the Tag lasts; blank: until removed)": "",
			"tickInterval (seconds between onTick calls; blank for no onTick)": "0.5",
			"properties (properties the Tag modifies while active; comma separated, blank for none; this project has EnergyRegen, JumpPower, WalkSpeed)": "WalkSpeed, EnergyRegen",
			"properties.WalkSpeed.set (replace the property with this value; blank to adjust the property instead)": "",
			"properties.WalkSpeed.add (amount added; blank to skip)": "",
			"properties.WalkSpeed.multiply (multiplier; blank to skip)": "0.5",
			"properties.WalkSpeed.min (lowest value allowed; blank to skip)": "4",
			"properties.WalkSpeed.max (highest value allowed; blank to skip)": "",
			"properties.EnergyRegen.set (replace the property with this value; blank to adjust the property instead)": "0",
		},
		["--name", "Burning", "--duplicate-behavior", "Stack", "--max-stacks", "3", "--tick-interval", "0.5", "--property", "WalkSpeed:multiply=0.5,min=4", "--property", "EnergyRegen:set=0"],
	);

	await wizardMatchesFlags(
		t,
		"resource",
		{
			"name (module and file name, such as Fireball)": "Mana",
			"id (blank: Mana; a namespace such as Combat.Mana is allowed)": "",
			"max (the Resource's maximum)": "property",
			"max.propertyName (a registered Property ID; this project has EnergyRegen, JumpPower, WalkSpeed)": "MaxMana",
			"min (the Resource's minimum; none means 0)": "none",
			"initialValue (the Resource's starting value; blank: the maximum)": "0",
			"regen.rate (how much the Resource regenerates per second)": "value",
			"regen.rate.value": "2",
			"visibility (who can see the Resource)": "ClientVisible",
			"autoAssign (every Actor gets the Resource automatically)": true,
		},
		["--name", "Mana", "--max", "MaxMana", "--initial", "0", "--regen", "2", "--visibility", "ClientVisible"],
	);

	await wizardMatchesFlags(
		t,
		"domain",
		{
			"name (module and file name, such as Fireball)": "ComboState",
			"id (blank: ComboState; a namespace such as Combat.ComboState is allowed)": "",
			"audience (which players receive the domain)": "All",
			"state field name (replicated state; blank to finish)": ["Count", "Bonus", ""],
			"state.Count type": "Array",
			"state.Count maxLength (most items the list holds)": "4",
			"state.Count[] type (each item in state.Count)": "Array",
			"state.Count[] maxLength (most items the list holds)": "2",
			"state.Count[][] type (each item in state.Count[])": "Enum",
			"state.Count[][] values (allowed names, comma separated)": "Fire, Ice",
			"state.Count optional (the field can be left out)": false,
			"state.Bonus type": "Map",
			"state.Bonus maxEntries (most entries the lookup table holds)": "2",
			"state.Bonus[key] type (each key in state.Bonus)": "String",
			"state.Bonus[key] maxBytes (longest text allowed, in bytes)": "8",
			"state.Bonus[value] type (each value in state.Bonus)": "Boolean",
			"state.Bonus optional (the field can be left out)": false,
			"events ID (a replicated event such as Finisher; blank to finish)": ["Finisher", ""],
			"events.Finisher.payload field name (data the event carries; blank to finish)": ["Damage", ""],
			"events.Finisher.payload.Damage type": "U16",
			"events.Finisher.payload.Damage optional (the field can be left out)": false,
		},
		["--name", "ComboState", "--audience", "All", "--state-field", "Count:Array(Array(Enum(Fire|Ice),2),4)", "--state-field", "Bonus:Map(String(8),Boolean,2)", "--event", "Finisher(Damage:U16)"],
	);
});

test("createProperty writes a registered Property, and references to unregistered Properties warn", async (t) => {
	const { root, stdout } = await wizardMatchesFlags(
		t,
		"property",
		{
			"name (module and file name, such as Fireball)": "MaxMana",
			"id (blank: MaxMana; a namespace such as Combat.MaxMana is allowed)": "",
			"defaultBaseValue (the Property's value on an Actor before Tag modifiers)": "100",
			"autoAssign (every Actor gets the Property automatically)": false,
		},
		["--name", "MaxMana", "--default", "100"],
	);
	assert.equal(
		readTree(root)["src/server/Properties/MaxMana.luau"],
		`--!strict
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local KRF = require(ReplicatedStorage.Packages.KRF)

local MaxMana: KRF.PropertyDefinition = {
	id = "MaxMana",
	defaultBaseValue = 100,
}

return MaxMana
`,
	);
	assert.match(stdout, /MaxMana is not auto-assigned\. Give it to an Actor with ActorRuntime\.RegisterActor\(model, \{ properties = \{ MaxMana = value \} \}\)/);

	const assigned = await generate(root, ["property", "--name", "Defense", "--default", "5", "--auto-assign", "--yes"]);
	assert.equal(assigned.code, 0, assigned.stderr);
	assert.match(readTree(root)["src/server/Properties/Defense.luau"], /\tdefaultBaseValue = 5,\n\tautoAssign = true,\n\}/);
	assert.doesNotMatch(assigned.stdout, /not auto-assigned/);

	const registered = await generate(root, ["resource", "--name", "Mana", "--max", "MaxMana", "--regen", "WalkSpeed", "--yes", "--json"]);
	assert.deepEqual(registered.json.warnings, []);

	const unregistered = [
		["tag", "--name", "Armored", "--property", "Armor:add=5", "--yes", "--json"],
		["resource", "--name", "Stamina", "--max", "MaxStamina", "--yes", "--json"],
		["action", "--name", "Blink", "--cost", "Energy:amount=5,multiplierProperty=BlinkCost", "--yes", "--json"],
	];
	for (const [argv, id] of unregistered.map((argv, index) => [argv, ["Armor", "MaxStamina", "BlinkCost"][index]])) {
		const result = await generate(root, argv);
		assert.equal(result.code, 0, result.stderr);
		assert.deepEqual(result.json.warnings, [`Property '${id}' is not defined in src/server/Properties; KRF rejects startup until it is.`]);
	}
});

test("the wizard rejects an out-of-range percent at the question itself", async (t) => {
	const root = newProject(t);
	const { prompts } = scriptedPrompts({
		"interruptingTags (Tags whose addition interrupts the running Action; comma separated, blank for none; this project has Focused)": "",
		"resourceRequirements (Resources that must be at a certain level for the Action to start; comma separated, blank for none; this project has Energy)": "Energy",
		"resourceRequirements.Energy.min (lowest amount allowed; blank to skip)": "",
		"resourceRequirements.Energy.max (highest amount allowed; blank to skip)": "",
		"resourceRequirements.Energy.minPercent (lowest percent of the Resource's maximum, 0-100; blank to skip)": "",
		"resourceRequirements.Energy.maxPercent (highest percent of the Resource's maximum, 0-100; blank to skip)": "150",
	});
	const before = readTree(root);
	const result = await generate(
		root,
		["action", "--name", "Fireball", "--id", "Fireball", "--recipe", "instant", "--auto-grant", "--required-tag", "Focused", "--blocked-tag", "Focused", "--active-tag", "Focused", "--applied-tag", "Focused"],
		{ prompts },
	);
	assert.equal(result.code, 1);
	assert.match(result.stderr, /Validation failed: Enter a number of at most 100\./);
	assert.deepEqual(readTree(root), before);
});

test("the wizard skips what flags already answered and never asks with --yes", async (t) => {
	const root = newProject(t);
	const partial = scriptedPrompts({
		"direction (who sends the Hint)": "ClientToServer",
		"mode (which sends of the Hint are delivered)": "Latest",
		"payload field name (data the Hint carries; blank to finish)": ["Sent", ""],
		"payload.Sent type": "F64",
		"payload.Sent optional (the field can be left out)": false,
		"authorize (which players may send the Hint)": "AnyReadyClient",
	});
	const result = await generate(root, ["hint", "--name", "Ping", "--id", "Net.Ping", "--target", "None"], { prompts: partial.prompts });
	assert.equal(result.code, 0, result.stderr);
	assert.deepEqual(partial.asked, [
		"direction (who sends the Hint)",
		"mode (which sends of the Hint are delivered)",
		"payload field name (data the Hint carries; blank to finish)",
		"payload.Sent type",
		"payload.Sent optional (the field can be left out)",
		"payload field name (data the Hint carries; blank to finish)",
		"authorize (which players may send the Hint)",
	]);
	assert.match(readTree(root)["src/server/Hints/Net/Ping.luau"], /Sent = KRF\.Schema\.F64,[\s\S]*authorize = KRF\.HintAuthorization\.AnyReadyClient,/);

	const silent = scriptedPrompts({});
	const yes = await generate(root, ["domain", "--name", "ComboState", "--yes"], { prompts: silent.prompts });
	assert.equal(yes.code, 0, yes.stderr);
	assert.deepEqual(silent.asked, []);
});

test("manual wiring for customized projects always includes code to add and where it goes", async (t) => {
	const root = newProject(t);
	const loader = "src/server/Actions/init.luau";
	fs.writeFileSync(path.join(root, loader), readTree(root)[loader].replace("requireDescendants(script)", "table.clone(require(script.List))"));
	const customLoader = await generate(root, ["action", "--id", "Combat.Fireball", "--yes", "--json"]);
	assert.equal(customLoader.code, 5);
	assert.deepEqual(customLoader.json.manual, [
		{
			file: loader,
			instruction: "This loader is customized, so the generator did not edit it. Add the new module to the list it returns; actions is the starter's name for that list, so use your own name if it differs.",
			lines: ["table.insert(actions, require(script.Combat.Fireball))"],
		},
	]);

	const startup = readTree(root)[STARTUP].replace("\ttags = Tags,", "\ttags = { Focused },");
	fs.writeFileSync(path.join(root, STARTUP), startup);
	const customField = await generate(root, ["tag", "--name", "Stunned", "--yes", "--json"]);
	assert.equal(customField.code, 5);
	assert.deepEqual(customField.json.manual, [
		{
			file: STARTUP,
			instruction:
				"tags in KRF.Server.Init is customized, so the generator cannot tell where that list is built. Require the module with the other requires, then add Stunned to the list you pass as tags.",
			lines: ["local Stunned = require(script.Parent.Tags.Stunned)"],
		},
	]);
	assert.equal(readTree(root)[STARTUP], startup);

	for (const result of [customLoader, customField]) {
		for (const step of result.json.manual) assert.notDeepEqual(step.lines, [], step.instruction);
	}
});

test("cancelling the wizard or omitting the name without a terminal writes nothing", async (t) => {
	const root = newProject(t);
	const before = readTree(root);

	const cancelled = await generate(root, ["resource"], { prompts: scriptedPrompts({ "name (module and file name, such as Fireball)": "Stamina", "id (blank: Stamina; a namespace such as Combat.Stamina is allowed)": "", "max (the Resource's maximum)": CANCEL }).prompts });
	assert.equal(cancelled.code, 130);
	assert.match(cancelled.stderr, /Cancelled\. No files were written/);

	const nameless = await generate(root, ["resource", "--max", "10"]);
	assert.equal(nameless.code, 2);
	assert.match(nameless.stderr, /A name is required when not running interactively\.\nPass it with --name, for example: npm run createResource -- --name Example/);

	assert.deepEqual(readTree(root), before);
});

test("runs from any directory inside the project and refuses an unsupported KRF version", async (t) => {
	const root = newProject(t);
	const nested = await generate(root, ["tag", "--name", "Stunned", "--yes"], { cwd: path.join(root, "src", "client") });
	assert.equal(nested.code, 0, nested.stderr);
	assert.equal(fs.existsSync(path.join(root, "src/server/Tags/Stunned.luau")), true);

	fs.writeFileSync(path.join(root, "wally.toml"), readTree(root)["wally.toml"].replace(/@=[\d.]+/, "@=9.0.0"));
	const before = readTree(root);
	const unsupported = await generate(root, ["tag", "--name", "Rooted", "--yes"]);
	assert.equal(unsupported.code, 1);
	assert.match(unsupported.stderr, /this project uses 9\.0\.0/);
	assert.deepEqual(readTree(root), before);
});

test("--help documents each generator's flags", async (t) => {
	const root = newProject(t);
	const help = await generate(root, ["action", "--help"]);
	assert.equal(help.code, 0);
	for (const flag of ["--name", "--id", "--output", "--recipe", "--duration", "--requestable", "--auto-grant", "--active-tag", "--blocked-tag", "--interrupting-tag", "--cost", "--dry-run", "--json", "--yes"]) {
		assert.match(help.stdout, new RegExp(flag), flag);
	}
	assert.match(help.stdout, /npm run createAction -- --name Fireball/);

	const unknown = await generate(root, ["spell", "--name", "Fireball"]);
	assert.equal(unknown.code, 2);
});


function installInterruptingTagsRuntime(root) {
	const target = path.join(root, `Packages/_Index/kevmp_krf@${KRF_RUNTIME.version}/krf/src/server/Action`);
	fs.mkdirSync(target, { recursive: true });
	fs.copyFileSync(new URL("../../../src/server/Action/types.luau", import.meta.url), path.join(target, "types.luau"));
}

test("interrupting Tags stay server-only, warn about unknown Tags and support repeated flags", async (t) => {
	for (const requestable of [false, true]) {
		const root = newProject(t);
		installInterruptingTagsRuntime(root);
		const result = await generate(root, ["action", "--name", "Channel", "--recipe", "held", "--blocked-tag", "Stunned",
			"--interrupting-tag", "Stunned", "--interrupting-tag", "Rooted", ...(requestable ? ["--requestable"] : []), "--yes", "--json"]);
		assert.equal(result.code, 0, result.stderr);
		const tree = readTree(root);
		assert.match(tree["src/server/Actions/Channel.luau"], /interruptingTags = \{ "Stunned", "Rooted" \}/);
		assert.deepEqual(result.json.warnings, [
			"Tag 'Stunned' is not defined in src/server/Tags; KRF rejects startup until it is.",
			"Tag 'Rooted' is not defined in src/server/Tags; KRF rejects startup until it is.",
		]);
		if (requestable) {
			assert.doesNotMatch(tree[`${REQUIREMENTS}/Channel.luau`], /interruptingTags/);
			assert.doesNotMatch(tree[`${PREDICTIONS}/Channel.luau`], /interruptingTags/);
			assert.doesNotMatch(tree[`${REQUESTS}/Channel.luau`], /interruptingTags/);
		}
	}
});

test("interrupting Tags refuse absent or older installed runtimes before writing", async (t) => {
	const root = newProject(t);
	const argv = ["action", "--name", "Channel", "--interrupting-tag", "Stunned", "--yes", "--json"];
	const before = readTree(root);
	const absent = await generate(root, argv);
	assert.equal(absent.json.error.code, "InterruptingTagsRuntimeUnsupported");
	assert.deepEqual(readTree(root), before);
	const directory = path.join(root, `Packages/_Index/kevmp_krf@${KRF_RUNTIME.version}/krf/src/server/Action`);
	fs.mkdirSync(directory, { recursive: true });
	fs.writeFileSync(path.join(directory, "types.luau"), "export type ActionDefinition = { blockedTags: { string }? }\n");
	const older = readTree(root);
	const refused = await generate(root, argv);
	assert.equal(refused.json.error.code, "InterruptingTagsRuntimeUnsupported");
	assert.deepEqual(readTree(root), older);
});

test("the Action wizard accepts interruption Tags independently of start gates", async (t) => {
	const root = newProject(t);
	installInterruptingTagsRuntime(root);
	const scripted = scriptedPrompts({
		"id (blank: Channel; a namespace such as Combat.Channel is allowed)": "",
		"requiredTags (Tags the Actor must have for the Action to start; comma separated, blank for none; this project has Focused)": "",
		"blockedTags (Tags that stop the Action from starting; comma separated, blank for none; this project has Focused)": "",
		"interruptingTags (Tags whose addition interrupts the running Action; comma separated, blank for none; this project has Focused)": "Stunned, Rooted",
		"activeTags (Tags applied while the Action runs, removed when the Action ends; comma separated, blank for none; this project has Focused)": "",
		"appliedTags (Tags applied when the Action starts; comma separated, blank for none; this project has Focused)": "",
		"resourceRequirements (Resources that must be at a certain level for the Action to start; comma separated, blank for none; this project has Energy)": "",
		"costs (Resources spent when the Action starts; comma separated, blank for none; this project has Energy)": "",
		"locks (lock names held while the Action runs; Actions that share a lock never run at the same time; comma separated, blank for none)": "",
		"hooks (extra lifecycle hook stubs; space to select, enter to confirm)": [[]],
		"requestable (players can request the Action from the client)": false,
	});
	const result = await generate(root, ["action", "--name", "Channel", "--recipe", "held", "--auto-grant", "--visibility", "ServerOnly"], { prompts: scripted.prompts });
	assert.equal(result.code, 0, result.stderr);
	assert.match(readTree(root)["src/server/Actions/Channel.luau"], /interruptingTags = \{ "Stunned", "Rooted" \}/);
	assert.doesNotMatch(readTree(root)["src/server/Actions/Channel.luau"], /blockedTags|requiredTags/);
});
