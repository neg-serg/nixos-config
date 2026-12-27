import test from "node:test";
import assert from "node:assert/strict";
import { mkdtempSync, mkdirSync, writeFileSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { apply } from "../lib/index.js";
import { isPluginPackage } from "../lib/rules.js";
import { scanPackage } from "../lib/scan.js";

function withTempDir(fn) {
	const dir = mkdtempSync(join(tmpdir(), "vetting-test-"));
	try {
		return fn(dir);
	} finally {
		rmSync(dir, { recursive: true, force: true });
	}
}

function makePkg(nm, name, source = "console.log('hi');\n") {
	const dir = join(nm, name);
	mkdirSync(dir, { recursive: true });
	writeFileSync(join(dir, "package.json"), JSON.stringify({ name, version: "0.1.0", main: "index.js" }));
	writeFileSync(join(dir, "index.js"), source);
	return dir;
}

/** Collect paths of values DSH's lossless JSON serializer rejects. */
function nonLosslessPaths(value, path = "root", out = []) {
	if (value === undefined) {
		out.push(`${path}=undefined`);
	} else if (typeof value === "number" && !Number.isFinite(value)) {
		out.push(`${path}=nonfinite`);
	} else if (typeof value === "function" || typeof value === "bigint" || typeof value === "symbol") {
		out.push(`${path}=${typeof value}`);
	} else if (value !== null && typeof value === "object") {
		if (Array.isArray(value)) {
			value.forEach((item, i) => nonLosslessPaths(item, `${path}[${i}]`, out));
		} else {
			const proto = Object.getPrototypeOf(value);
			if (proto !== Object.prototype && proto !== null) {
				out.push(`${path}=proto:${value.constructor?.name}`);
			}
			for (const [k, v] of Object.entries(value)) nonLosslessPaths(v, `${path}.${k}`, out);
		}
	}
	return out;
}

/** Minimal validator for this plugin's output.schema subset. */
function schemaErrors(schema, value, path = "root", out = []) {
	const t = schema.type;
	if (t === "object") {
		if (value === null || typeof value !== "object" || Array.isArray(value)) {
			out.push(`${path}: expected object`);
			return out;
		}
		const props = schema.properties ?? {};
		for (const k of Object.keys(value)) {
			if (!(k in props)) {
				if (schema.additionalProperties === false) out.push(`${path}.${k}: additional property`);
				continue;
			}
			schemaErrors(props[k], value[k], `${path}.${k}`, out);
		}
	} else if (t === "array") {
		if (!Array.isArray(value)) {
			out.push(`${path}: expected array`);
			return out;
		}
		value.forEach((item, i) => schemaErrors(schema.items, item, `${path}[${i}]`, out));
	} else if (t === "number") {
		if (typeof value !== "number" || !Number.isFinite(value)) out.push(`${path}: expected number`);
	} else if (t === "boolean") {
		if (typeof value !== "boolean") out.push(`${path}: expected boolean`);
	} else if (t === "string") {
		if (typeof value !== "string") out.push(`${path}: expected string`);
	}
	return out;
}

test("isPluginPackage covers dsh-* plugins and excludes core and official packages", () => {
	assert.equal(isPluginPackage("dsh-keyword-detector"), true);
	assert.equal(isPluginPackage("dsh-herdr"), true);
	assert.equal(isPluginPackage("dsh-plugin-recall"), true);
	assert.equal(isPluginPackage("dsh-plugin-vetting"), true);
	assert.equal(isPluginPackage("@scope/dsh-custom"), true);
	assert.equal(isPluginPackage("dsh"), false);
	assert.equal(isPluginPackage("@deepseek-ai/dsh"), false);
	assert.equal(isPluginPackage("@deepseek-ai/dsh-llm"), false);
	assert.equal(isPluginPackage("lodash"), false);
});

test("scanPackage emits only plain JSON findings without noteZh or undefined", () => {
	withTempDir((dir) => {
		const pkg = makePkg(dir, "dsh-demo", "import { execSync } from 'node:child_process';\nexecSync('id');\n");
		const row = scanPackage(pkg, "dsh-demo");
		assert.ok(row.findings.length > 0, "fixture source must produce findings");
		assert.deepEqual(nonLosslessPaths(row), []);
		for (const f of [...row.findings, ...row.sloppyFindings]) {
			assert.equal("noteZh" in f, false);
			assert.equal("category" in f, false);
		}
	});
});

test("plugin_vet execute() returns schema-valid lossless JSON and scans all dsh-* plugins with gate off", async () => {
	await withTempDir(async (dir) => {
		const nm = join(dir, "node_modules");
		makePkg(nm, "dsh-keyword-detector", "export const name = 'k';\n");
		makePkg(nm, "dsh-herdr", "export const name = 'h';\n");
		makePkg(nm, "dsh-plugin-recall", "export const name = 'r';\n");
		makePkg(nm, "dsh", "export const core = 1;\n");
		makePkg(nm, "lodash", "module.exports = {};\n");
		mkdirSync(join(nm, "@deepseek-ai", "dsh-llm"), { recursive: true });
		writeFileSync(
			join(nm, "@deepseek-ai", "dsh-llm", "package.json"),
			JSON.stringify({ name: "@deepseek-ai/dsh-llm", version: "1.0.0" })
		);

		let registered = null;
		let guardCalled = false;
		const ctx = {
			tools: {
				register: (def) => { registered = def; },
				guard: () => { guardCalled = true; },
				schemas: () => [],
			},
			effect: (fn) => fn(),
			get: () => undefined,
		};
		apply(ctx, { roots: [nm], gate: "off", monitor: false, hashOfficial: false });

		assert.ok(registered !== null, "plugin_vet tool registered");
		assert.equal(guardCalled, false, "gate=off must not install a tools.guard");
		const report = await registered.execute({});
		assert.deepEqual(nonLosslessPaths(report), []);
		assert.deepEqual(schemaErrors(registered.output.schema, report), []);

		const names = report.packages.map((p) => p.name).sort();
		assert.deepEqual(names, ["dsh-herdr", "dsh-keyword-detector", "dsh-plugin-recall"]);
		assert.equal(report.scanned, 3);
	});
});
