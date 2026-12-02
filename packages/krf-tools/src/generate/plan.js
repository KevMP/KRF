import { ExitCode, KrfToolError } from "../errors.js";
import {
	ACTION_INPUT_POLICIES_FOLDER,
	ACTION_PREDICTION_POLICIES_FOLDER,
	ACTION_REQUESTS_FOLDER,
	ACTION_REQUIREMENTS_FOLDER,
	BUILT_IN_CONTROLLER_KEYS,
	BUILT_IN_PROPERTY_IDS,
	CATALOGS,
	CLIENT_STARTUP,
	KEYBINDS_FILE,
	KINDS,
	LOADOUT_FILE,
	MERGE_DESCENDANTS_FILE,
	REQUIRE_DESCENDANTS_FILE,
} from "./catalogs.js";
import { assertPathAvailable, definitionId, findDefinition } from "./consumer.js";
import {
	actionPolicyEntry,
	actionRequestEntry,
	mapEntryLines,
	needsInputPolicy,
	renderDefinition,
	renderLoader,
	renderMapLoader,
	renderMapModule,
	renderRequirements,
} from "./modules.js";
import { isIdentifier, luaKey, luaString } from "./luau.js";
import { addCatalog, readStartup, startupLines, wiringOf } from "./startup.js";

const CATALOG_LOADER = /\brequireDescendants\(script\)/;
const MAP_LOADER = /\bmergeDescendants\(script\)/;

const isInside = (file, folder) => folder !== undefined && file.startsWith(`${folder}/`);

function loaderState(consumer, folder, pattern = CATALOG_LOADER) {
	const source = consumer.read(`${folder}/init.luau`);
	if (source !== undefined) return pattern.test(source) ? "recognized" : "custom";
	return consumer.list(folder).some((entry) => /^init\./.test(entry.name)) ? "custom" : "missing";
}

function catalogFolders(consumer) {
	const startups = new Map();

	return new Map(KINDS.map((kind) => {
		const catalog = CATALOGS[kind];
		const target = catalog.startup;
		if (!startups.has(target)) {
			const source = consumer.read(target.file);
			startups.set(target, source === undefined ? undefined : readStartup(source, target));
		}

		const startup = startups.get(target);
		const wiring = wiringOf(startup, catalog.field);
		return [kind, { startup, wiring, folder: wiring.folder ?? catalog.defaultFolder }];
	}));
}

function definedIds(consumer, folder) {
	return new Set(consumer.luauFiles(folder).map((file) => definitionId(consumer.read(file) ?? "")));
}

function matchesIn(consumer, folder, pattern) {
	const found = new Set();
	for (const file of consumer.luauFiles(folder)) {
		for (const match of (consumer.read(file) ?? "").matchAll(pattern)) found.add(match[1]);
	}
	return found;
}

export function projectCatalog(consumer) {
	const folders = catalogFolders(consumer);
	const folder = (kind) => folders.get(kind).folder;
	const ids = (kind) => [...definedIds(consumer, folder(kind))].filter(Boolean).sort();

	const locks = new Set();
	for (const list of matchesIn(consumer, folder("action"), /\blocks = \{([^}]*)\}/g)) {
		for (const lock of list.matchAll(/"([^"]+)"/g)) locks.add(lock[1]);
	}

	return Object.freeze({
		tag: ids("tag"),
		resource: ids("resource"),
		action: ids("action"),
		controller: [...BUILT_IN_CONTROLLER_KEYS, ...ids("controller")],
		lock: [...locks].sort(),
		property: [...new Set([...BUILT_IN_PROPERTY_IDS, ...ids("property")])].sort(),
	});
}

function referenceWarnings(consumer, request, folders) {
	const warnings = [];
	const missing = (kind, ids, extra = []) => {
		const folder = folders.get(kind).folder;
		const defined = definedIds(consumer, folder);
		for (const id of ids) {
			if (!defined.has(id) && !extra.includes(id)) {
				warnings.push(`${CATALOGS[kind].label} '${id}' is not defined in ${folder}; KRF rejects startup until it is.`);
			}
		}
	};

	if (request.kind === "action") {
		const { options } = request;
		missing("tag", [...new Set([...options.requiredTags, ...options.blockedTags, ...options.interruptingTags, ...options.activeTags.map((entry) => entry.id), ...options.appliedTags.map((entry) => entry.id)])]);
		missing("resource", [...new Set([...options.requirements.map((entry) => entry.resource), ...options.costs.map((entry) => entry.resource)])]);
		missing("action", options.interruptibleBy, [request.id]);
		missing("property", [...new Set(options.costs.map((entry) => entry.cost.multiplierProperty).filter(Boolean))], BUILT_IN_PROPERTY_IDS);
	}
	if (request.kind === "tag") missing("property", request.options.properties.map((entry) => entry.property), BUILT_IN_PROPERTY_IDS);
	if (request.kind === "resource") {
		const { options } = request;
		const sources = [options.max, options.min, options.regen].filter((source) => source?.propertyName !== undefined);
		missing("property", [...new Set(sources.map((source) => source.propertyName))], BUILT_IN_PROPERTY_IDS);
	}
	if (request.kind === "controller") missing("controller", request.options.dependsOn, BUILT_IN_CONTROLLER_KEYS);
	if (request.kind === "movement-prediction") {
		for (const [folder, field] of [[ACTION_REQUESTS_FOLDER, "actionRequestSchemas"], [ACTION_PREDICTION_POLICIES_FOLDER, "actionPredictionPolicies"]]) {
			if (findMapEntry(consumer, folder, request.id) === undefined) {
				warnings.push(`No '${request.id}' entry was found in ${folder}; Movement prediction requires ${field} for that Action ID. Check customized catalogs manually.`);
			}
		}
	}
	return warnings;
}

function nextSteps(request, file, { requirements, predict }) {
	const { id, options } = request;
	switch (request.kind) {
		case "movement-prediction":
			return [
				`Implement predict in ${file}; return a MotionSpec or nil to skip. Keep physics side effects on the server.`,
				`Register ${id} in shared Action request schemas and client actionPredictionPolicies; the server Action must apply the matching motion with its request association.`,
			];
		case "action":
			return [
				...(options.requestable
					? [`Put ${id} in an ability slot with Loadout.Equip("AbilitySlot1", "${id}") in ${LOADOUT_FILE}, or add a slot for it in ${KEYBINDS_FILE}.`]
					: []),
				...(requirements !== undefined
					? [
							`${id}'s Tag gates, Resource requirements and costs live in ${requirements.file}. Change them there: the server definition and the client's prediction policy both read that module.`,
						]
					: []),
				...(options.requestable && (options.startFields.length > 0 || ((options.recipe === "held" || options.recipe === "toggle") && options.stopFields.length > 0))
					? [`Return the parameters input sends from the producers in ${[ACTION_INPUT_POLICIES_FOLDER, ...request.namespace, `${request.name}.luau`].join("/")}.`]
					: []),
				...(options.clientStop ? [`A Stop request does not end ${id} by itself. Decide what Stop does in onStopRequested in ${file}; call context:End() there to end it.`] : []),
				...(options.autoGrant ? [] : [`${id} is not auto-granted. Grant it with ActionController:SetGrants, or set autoGrant = true in ${file}.`]),
			];
		case "property":
			return options.autoAssign
				? []
				: [
						`${id} is not auto-assigned. Give it to an Actor with ActorRuntime.RegisterActor(model, { properties = { ${luaKey(id)} = value } }), SetBaseProperty or a Resource that reads it, or set autoAssign = true in ${file}.`,
					];
		case "controller":
			return [`Get it on the server with actor:GetController("${id}").`];
		case "command":
			return [
				options.authorize === "deny"
					? `${id} rejects every request until you implement authorize and handle in ${file}.`
					: `${id} rejects every authorized request until you implement handle in ${file}.`,
			];
		case "hint":
			return options.direction === "ClientToServer"
				? [options.authorize === "deny" ? `${id} rejects every client send until you implement authorize and receive in ${file}.` : `Implement receive in ${file}.`]
				: [];
		case "presentation":
			return [
				`Implement create in ${file} and register cleanup with context:Own().`,
				...(predict
					? [
							`${id} is predicted, so create also runs on the caster's client before the server answers, with context.entry.source == "ActionPrediction". End it with context:Watch(KRF.PresentationStates.Action.Active, ...) and decide what a rejected request does.`,
						]
					: []),
			];
		case "domain":
			return [
				`Return the Actor's current state from snapshot in ${file}.`,
				...(options.observe ? [`Call onCommitted from observe when the state or its events change, and return a function that stops observing.`] : []),
			];
		default:
			return [];
	}
}

function findMapEntry(consumer, folder, key) {
	const escaped = key.replace(/\./g, "\\.");
	const pattern = new RegExp(`^\\t(?:${escaped}|\\["${escaped}"\\]) = `, "m");
	return consumer.luauFiles(folder).find((file) => pattern.test(consumer.read(file) ?? ""));
}

function requirementsOf(request) {
	const file = [ACTION_REQUIREMENTS_FOLDER, ...request.namespace, `${request.name}.luau`].join("/");
	const variable = `${request.name}Requirements`;
	const path = instancePath("ReplicatedStorage.Shared.ActionRequirements", ACTION_REQUIREMENTS_FOLDER, file);
	return { file, variable, path, require: `local ${variable} = require(${path})` };
}

function assertNewModule(consumer, file, id) {
	assertPathAvailable(consumer, file);
	if (consumer.stat(file) !== undefined) {
		throw new KrfToolError("NameConflict", `${file} already exists but does not declare ${id}.`, { hint: "Rename that module or choose another --name. Nothing was written." });
	}
}

const PREDICTION_STARTUP = Object.freeze({ field: "actionPredictionPolicies", folder: "ActionPredictionPolicies", startup: CLIENT_STARTUP });

const mapLoaderReady = (consumer, folder) => () => loaderState(consumer, folder, MAP_LOADER) === "recognized";

function predictionFolderReady(consumer, plan, alias) {
	const loader = loaderState(consumer, ACTION_PREDICTION_POLICIES_FOLDER, MAP_LOADER);
	if (loader === "custom" || (loader === "missing" && !consumer.stat(MERGE_DESCENDANTS_FILE)?.isFile())) return false;

	const source = consumer.read(CLIENT_STARTUP.file);
	const startup = source === undefined ? undefined : readStartup(source, CLIENT_STARTUP);
	const wired = wiringOf(startup, PREDICTION_STARTUP.field).state === "wired";
	const edited = wired ? undefined : addCatalog(startup, PREDICTION_STARTUP);
	if (!wired && edited === undefined) return false;

	if (loader === "missing") {
		plan.changes.push({ kind: "create", path: `${ACTION_PREDICTION_POLICIES_FOLDER}/init.luau`, contents: renderMapLoader("ActionPredictionPolicies", alias) });
	}
	if (edited !== undefined) plan.changes.push({ kind: "edit", path: CLIENT_STARTUP.file, before: startup.source, after: edited });
	return true;
}

function wireRequest(consumer, request, plan, alias, requirements) {
	const targets = [
		{ folder: ACTION_REQUESTS_FOLDER, type: "ActionRequestSchemas", value: actionRequestEntry(request.options), requires: [], ready: mapLoaderReady(consumer, ACTION_REQUESTS_FOLDER) },
		...(needsInputPolicy(request.options)
			? [
					{
						folder: ACTION_INPUT_POLICIES_FOLDER,
						type: "ActionInputPolicies",
						value: actionPolicyEntry(request.options),
						requires: [],
						ready: mapLoaderReady(consumer, ACTION_INPUT_POLICIES_FOLDER),
					},
				]
			: []),
		...(requirements === undefined
			? []
			: [
					{
						folder: ACTION_PREDICTION_POLICIES_FOLDER,
						type: "ActionPredictionPolicies",
						value: requirements.variable,
						requires: [requirements.require],
						ready: () => predictionFolderReady(consumer, plan, alias),
					},
				]),
	];

	for (const target of targets) {
		const file = [target.folder, ...request.namespace, `${request.name}.luau`].join("/");
		const entry = mapEntryLines(request.id, target.value);
		const lines = [...target.requires, ...entry];
		const declared = findMapEntry(consumer, target.folder, request.id);

		if (declared !== undefined) {
			plan.warnings.push(`${declared} already declares ${request.id}; it was left unchanged.`);
		} else if (plan.status !== "created") {
			plan.manual.push({ file, instruction: `Once ${request.id} loads, create this module returning its ${target.type} entry.`, lines });
		} else if (!target.ready()) {
			plan.manual.push({ file: target.folder, instruction: `Add this entry to the ${target.type} your project passes to KRF.`, lines });
		} else {
			assertNewModule(consumer, file, request.id);
			plan.changes.push({ kind: "create", path: file, contents: renderMapModule(request.name, target.type, entry, alias, target.requires) });
		}
	}
}

function instancePath(root, folder, file) {
	const segments = file.slice(folder.length + 1).replace(/\.luau$/, "").split("/");
	return `${root}${segments.map((segment) => (isIdentifier(segment) ? `.${segment}` : `[${luaString(segment)}]`)).join("")}`;
}

function loaderManual(consumer, request, own, alias, plan) {
	const catalog = CATALOGS[request.kind];
	const loader = `${own.folder}/init.luau`;
	const helper = catalog.map ? MERGE_DESCENDANTS_FILE : REQUIRE_DESCENDANTS_FILE;

	if (loaderState(consumer, own.folder, catalog.map ? MAP_LOADER : CATALOG_LOADER) === "custom") {
		plan.manual.push({
			file: loader,
			instruction: catalog.map
				? `This loader is customized, so the generator did not edit it. Merge the new module's entries into the map it returns; ${catalog.variable} is the starter's variable name, so use your own name if it differs.`
				: `This loader is customized, so the generator did not edit it. Add the new module to the list it returns; ${catalog.variable} is the starter's name for that list, so use your own name if it differs.`,
			lines: catalog.map
				? [`for actionId, definition in require(${instancePath("script", own.folder, plan.file)}) do`, `\t${catalog.variable}[actionId] = definition`, "end"]
				: [`table.insert(${catalog.variable}, require(${instancePath("script", own.folder, plan.file)}))`],
		});
		return;
	}

	plan.manual.push({
		file: loader,
		instruction: consumer.stat(helper)?.isFile()
			? `${own.folder} has no loader. Create ${loader} with these lines.`
			: `${own.folder} has no loader. Create ${loader} with these lines; it also needs ${helper}, which this project does not have, so add that helper or build the list another way.`,
		lines: renderLoader(request.kind, alias).trimEnd().split("\n"),
	});
}

function wireCatalog(consumer, request, own, alias, plan) {
	const catalog = CATALOGS[request.kind];
	const { startup } = own;
	const target = catalog.startup;
	const loader = loaderState(consumer, own.folder, catalog.map ? MAP_LOADER : CATALOG_LOADER);

	if (own.wiring.state === "wired") {
		if (loader !== "recognized") loaderManual(consumer, request, own, alias, plan);
		return;
	}

	if (own.wiring.state === "custom") {
		plan.manual.push({
			file: target.file,
			instruction: catalog.map
				? `${catalog.field} in KRF.${target.side}.Init is customized. Require the module, then merge its Action ID entries into the map you pass as ${catalog.field}.`
				: `${catalog.field} in KRF.${target.side}.Init is customized, so the generator cannot tell where that list is built. Require the module with the other requires, then add ${request.name} to the list you pass as ${catalog.field}.`,
			lines: [`local ${request.name} = require(${instancePath("script.Parent", target.source, plan.file)})`],
		});
		return;
	}

	if (loader === "missing" && consumer.stat(catalog.map ? MERGE_DESCENDANTS_FILE : REQUIRE_DESCENDANTS_FILE)?.isFile()) {
		plan.changes.push({ kind: "create", path: `${own.folder}/init.luau`, contents: renderLoader(request.kind, alias) });
	} else if (loader !== "recognized") {
		loaderManual(consumer, request, own, alias, plan);
	}

	const edited = addCatalog(startup, catalog);
	if (edited !== undefined) {
		plan.changes.push({ kind: "edit", path: target.file, before: startup.source, after: edited });
	} else {
		const lines = startupLines(catalog);
		plan.manual.push({
			file: target.file,
			instruction: `Require the ${catalog.folder} loader with the other requires and pass it to KRF.${target.side}.Init as ${catalog.field}.`,
			lines: [lines.require, lines.field],
		});
	}
}

export function planGeneration(consumer, request, alias, { prediction = false } = {}) {
	const catalog = CATALOGS[request.kind];
	const folders = catalogFolders(consumer);
	const own = folders.get(request.kind);
	const file = request.output ?? [own.folder, ...request.namespace, `${request.name}.luau`].join("/");
	const plan = { kind: request.kind, name: request.name, id: request.id, file, status: "created", changes: [], manual: [], next: [], warnings: [] };

	const parent = file.slice(0, file.lastIndexOf("/"));
	const base = file.slice(file.lastIndexOf("/") + 1);
	if (consumer.list(parent).some((entry) => entry.name === base && entry.isFile())) {
		return { ...plan, status: "already-exists" };
	}

	assertPathAvailable(consumer, file);
	for (const kind of KINDS) {
		if (kind !== request.kind && isInside(file, folders.get(kind).folder)) {
			throw new KrfToolError("OutputInOtherCatalog", `${file} is inside ${folders.get(kind).folder}, which holds ${CATALOGS[kind].field}.`, {
				hint: `Put ${catalog.field} under ${own.folder}.`,
				exitCode: ExitCode.usage,
			});
		}
	}

	const duplicate = [...new Set([own.folder, catalog.defaultFolder])].map((folder) => catalog.map
		? findMapEntry(consumer, folder, request.id)
		: findDefinition(consumer, [folder], request.id)).find(Boolean);
	if (duplicate) {
		throw new KrfToolError("DuplicateId", `${duplicate} already defines the ${catalog.label} '${request.id}'.`, {
			hint: "Choose another --name or --id. Nothing was written.",
		});
	}

	const requirements = prediction && request.kind === "action" && request.options.requestable ? requirementsOf(request) : undefined;
	const predict =
		prediction &&
		request.kind === "presentation" &&
		request.options.predict &&
		request.options.event === "Action.Started" &&
		findMapEntry(consumer, ACTION_PREDICTION_POLICIES_FOLDER, request.options.sourceId) !== undefined;

	plan.changes.push({ kind: "create", path: file, contents: renderDefinition(request, alias, { requirements, predict }) });
	if (requirements !== undefined) {
		assertNewModule(consumer, requirements.file, request.id);
		plan.changes.push({ kind: "create", path: requirements.file, contents: renderRequirements(requirements.variable, request.options, alias) });
	}
	plan.warnings.push(...referenceWarnings(consumer, request, folders));

	if (isInside(file, own.folder)) {
		wireCatalog(consumer, request, own, alias, plan);
		plan.status = plan.manual.length === 0 ? "created" : "manual-wiring-required";
	} else {
		plan.status = "created-not-loaded";
		plan.next.push(`Nothing loads ${file}. ${catalog.startup.file} loads ${catalog.field} from ${own.folder}; move the module under that folder.`);
	}

	if (request.kind === "action" && request.options.requestable) {
		wireRequest(consumer, request, plan, alias, requirements);
		if (plan.status === "created" && plan.manual.length > 0) plan.status = "manual-wiring-required";
	}

	plan.next.push(...nextSteps(request, file, { requirements, predict }));
	return plan;
}
