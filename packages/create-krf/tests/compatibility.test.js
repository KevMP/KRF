import assert from "node:assert/strict";
import fs from "node:fs";
import test from "node:test";

import { KRF_RUNTIME, SUPPORTED_KRF_VERSIONS } from "@kevmp/krf-tools";

import { CREATOR_VERSION } from "../src/compatibility.js";

const SEMVER = /^(0|[1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)$/;
const toolingPackage = JSON.parse(fs.readFileSync(new URL("../../krf-tools/package.json", import.meta.url), "utf8"));
const creatorPackage = JSON.parse(fs.readFileSync(new URL("../package.json", import.meta.url), "utf8"));

test("pins exact creator and runtime versions", () => {
	assert.match(CREATOR_VERSION, SEMVER);
	assert.match(KRF_RUNTIME.version, SEMVER);
	assert.equal(KRF_RUNTIME.package, "kevmp/krf");
});

test("keeps the bundled runtime pin and supported versions aligned with the Wally release", () => {
	const manifest = fs.readFileSync(new URL("../../../wally.toml", import.meta.url), "utf8");
	const packageSection = manifest.split(/\r?\n\[/)[0];
	assert.match(packageSection, new RegExp(`^version = "${KRF_RUNTIME.version.replaceAll(".", "\\.")}"$`, "m"));
	assert.ok(SUPPORTED_KRF_VERSIONS.includes(KRF_RUNTIME.version));
	assert.equal(new Set(SUPPORTED_KRF_VERSIONS).size, SUPPORTED_KRF_VERSIONS.length);
});

test("depends on the krf-tools version in this repository", () => {
	assert.equal(creatorPackage.dependencies[toolingPackage.name], toolingPackage.version);
});

test("publishes the executable, source and bundled templates", () => {
	assert.deepEqual(creatorPackage.bin, { "create-krf": "bin/create-krf.js" });
	for (const entry of ["bin", "src", "templates"]) assert.ok(creatorPackage.files.includes(entry), entry);
	for (const dependency of Object.values(creatorPackage.dependencies)) assert.match(dependency, SEMVER);
});
