import packageJson from "../package.json" with { type: "json" };
import runtime from "./runtime.json" with { type: "json" };

export const TOOLS_PACKAGE = packageJson.name;

export const TOOLS_COMMAND = Object.keys(packageJson.bin)[0];

export const TOOLS_VERSION = packageJson.version;

export const KRF_RUNTIME = Object.freeze({ package: runtime.package, version: runtime.version });

export const SUPPORTED_KRF_VERSIONS = Object.freeze([...runtime.previousVersions, runtime.version]);

export const KRF_VERSIONS_BEFORE_PRESENTATION = Object.freeze(["0.2.0", "0.2.1"]);

export const KRF_VERSIONS_BEFORE_ACTION_PREDICTION = Object.freeze(["0.2.0", "0.2.1"]);

export const KRF_VERSIONS_BEFORE_MOVEMENT_PREDICTION = Object.freeze(["0.2.0", "0.2.1", "0.3.0"]);

export const TEST_PACKAGES = Object.freeze({
	Jest: "jsdotlua/jest@3.10.0",
	JestGlobals: "jsdotlua/jest-globals@3.10.0",
});
