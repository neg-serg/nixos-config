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
	let out;
	try {
		out = fn(dir);
	} catch (e) {
		rmSync(dir, { recursive: true, force: true });
		throw e;
	}
	if (out && typeof out.then === "function") {
		return out.finally(() => rmSync(dir, { recursive: true, force: true }));
	}
	rmSync(dir, { recursive: true, force: true });
	return out;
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

test("install-script rule matches only real lifecycle keys, not install substrings", () => {
	withTempDir((dir) => {
		const pkg = join(dir, "pkg");
		mkdirSync(pkg, { recursive: true });
		writeFileSync(join(pkg, "package.json"), JSON.stringify({
			name: "pkg",
			version: "1.0.0",
			scripts: {
				"test:alpha2": "pnpm --dir ../x install --frozen-lockfile",
				"install-not-found": "echo missing",
			},
		}));
		const cleanRow = scanPackage(pkg, "pkg");
		assert.equal(cleanRow.findings.some((f) => f.id === "install-script"), false);

		writeFileSync(join(pkg, "package.json"), JSON.stringify({
			name: "pkg",
			version: "1.0.0",
			scripts: { postinstall: "node setup.js" },
		}));
		const badRow = scanPackage(pkg, "pkg");
		assert.equal(badRow.findings.some((f) => f.id === "install-script"), true);
	});
});

test("exec rule ignores RegExp.exec and db.exec but catches bare exec and child_process", () => {
	withTempDir((dir) => {
		const a = makePkg(dir, "dsh-re", "const re = /abc/;\nre.exec('abc');\ndb.exec('SELECT 1');\n");
		assert.equal(scanPackage(a, "dsh-re").findings.some((f) => f.id === "exec"), false);
		const b = makePkg(dir, "dsh-cp", "import { exec as runCmd } from 'node:child_process';\nrunCmd('id');\n");
		assert.equal(scanPackage(b, "dsh-cp").findings.some((f) => f.id === "exec"), true);
		const c = makePkg(dir, "dsh-sync", "execSync('ls');\n");
		assert.equal(scanPackage(c, "dsh-sync").findings.some((f) => f.id === "exec"), true);
	});
});

test("eval rule catches vm.runIn*Context and destructured runInContext", () => {
	withTempDir((dir) => {
		const a = makePkg(dir, "dsh-vm1", "import { runInContext } from 'node:vm';\nrunInContext(code, ctx);\n");
		const ra = scanPackage(a, "dsh-vm1");
		assert.equal(ra.findings.some((f) => f.id === "eval"), true);
		assert.equal(ra.needsReview, true);
		const b = makePkg(dir, "dsh-vm2", "vm.runInNewContext(code, ctx);\n");
		assert.equal(scanPackage(b, "dsh-vm2").findings.some((f) => f.id === "eval"), true);
	});
});

test("direct node:fs and node:child_process imports are sloppy advisories, not malicious score", () => {
	withTempDir((dir) => {
		const pkg = makePkg(
			dir,
			"dsh-raw",
			"import { spawn } from 'node:child_process';\nimport { readFile } from 'node:fs/promises';\n",
		);
		const row = scanPackage(pkg, "dsh-raw");
		const sloppyIds = row.sloppyFindings.map((f) => f.id);
		assert.ok(sloppyIds.includes("direct-node-fs"), "direct-node-fs advisory present");
		assert.ok(sloppyIds.includes("raw-child-process"), "raw-child-process advisory present");
		const malIds = row.findings.map((f) => f.id);
		assert.equal(malIds.includes("direct-node-fs"), false);
		assert.equal(malIds.includes("raw-child-process"), false);
	});
});

test("per-package file scan limit covers bundles beyond the old 200-file cap", () => {
	withTempDir((dir) => {
		const pkg = join(dir, "dsh-bundle");
		mkdirSync(pkg, { recursive: true });
		writeFileSync(join(pkg, "package.json"), JSON.stringify({ name: "dsh-bundle", version: "1.0.0", main: "f0.js" }));
		for (let i = 0; i < 210; i += 1) {
			writeFileSync(join(pkg, `f${i}.js`), `export const v = ${i};\n`);
		}
		const row = scanPackage(pkg, "dsh-bundle");
		assert.equal(row.filesScanned, 210);
	});
});

test("collectSourceFiles skips test files and test directories, keeps runtime lib files", () => {
	withTempDir((dir) => {
		const pkg = join(dir, "dsh-clean");
		mkdirSync(join(pkg, "lib"), { recursive: true });
		mkdirSync(join(pkg, "test"), { recursive: true });
		writeFileSync(join(pkg, "package.json"), JSON.stringify({ name: "dsh-clean", version: "1.0.0", main: "lib/index.js" }));
		writeFileSync(join(pkg, "lib", "index.js"), "export const ok = 1;\n");
		writeFileSync(join(pkg, "test.mjs"), "import { spawn } from 'node:child_process';\nspawn('id');\n");
		writeFileSync(join(pkg, "foo.test.js"), "import { readFile } from 'node:fs';\n");
		writeFileSync(join(pkg, "test", "helper.js"), "import { spawn } from 'node:child_process';\n");
		const row = scanPackage(pkg, "dsh-clean");
		assert.equal(row.filesScanned, 1);
		assert.equal(row.findings.length, 0);
		assert.equal(row.sloppyFindings.length, 0);
	});
});

test("exec rule does not flag ctx.subprocess.spawn or method spawn, still flags bare spawn", () => {
	withTempDir((dir) => {
		const a = makePkg(dir, "dsh-cs", "await ctx.subprocess.spawn({ argv: ['ls'] });\nproc.spawn('x');\n");
		assert.equal(scanPackage(a, "dsh-cs").findings.some((f) => f.id === "exec"), false);
		const b = makePkg(dir, "dsh-bare", "spawn('id');\n");
		assert.equal(scanPackage(b, "dsh-bare").findings.some((f) => f.id === "exec"), true);
	});
});

test("model plugin_vet never refreshes a mismatching baseline; human baseline-refresh command does with 0600", async () => {
	const { statSync, readFileSync, chmodSync } = await import("node:fs");
	const oldDshHome = process.env.DSH_HOME;
	await withTempDir(async (dir) => {
		try {
			process.env.DSH_HOME = join(dir, "dsh-home");
			const offRoot = join(dir, "nm", "@deepseek-ai", "dsh");
			mkdirSync(offRoot, { recursive: true });
			writeFileSync(join(offRoot, "package.json"), JSON.stringify({ name: "@deepseek-ai/dsh", version: "1.0.0" }));
			writeFileSync(join(offRoot, "index.js"), "export const official = true;\n");

			const bdir = join(process.env.DSH_HOME, ".dsh-plugin-vetting");
			mkdirSync(bdir, { recursive: true });
			const bfile = join(bdir, "baseline.json");
			writeFileSync(bfile, JSON.stringify({ "@deepseek-ai/dsh": "stale-wrong-hash" }));
			chmodSync(bfile, 0o644);

			let toolDef = null;
			let cmdDef = null;
			const fakeCmds = { register: (def) => { cmdDef = def; } };
			const ctx = {
				tools: { register: (def) => { toolDef = def; }, schemas: () => [] },
				commands: fakeCmds,
				effect: (fn) => fn(),
				get: (name) => (name === "commands" ? fakeCmds : undefined),
			};
			apply(ctx, { roots: [join(dir, "nm")], hashOfficial: true, gate: "off", monitor: false });

			const r1 = await toolDef.execute({});
			assert.ok(r1.warnings.some((w) => w.includes("OFFICIAL-PACKAGE MISMATCH")), "model tool warns on mismatch");
			assert.equal(JSON.parse(readFileSync(bfile, "utf8"))["@deepseek-ai/dsh"], "stale-wrong-hash", "model tool did not rewrite baseline");
			assert.equal(statSync(bfile).mode & 0o777, 0o600, "loadBaseline tightened file mode to 0600");

			const c1 = await cmdDef.handler({ rawInput: "" });
			assert.equal(c1.kind, "success");
			assert.ok(JSON.parse(readFileSync(bfile, "utf8"))["@deepseek-ai/dsh"] === "stale-wrong-hash");

			const c2 = await cmdDef.handler({ rawInput: "baseline-refresh" });
			assert.equal(c2.kind, "success");
			assert.equal(statSync(bfile).mode & 0o777, 0o600, "refreshed baseline saved with 0600");
			const r2 = await toolDef.execute({});
			assert.equal(r2.warnings.some((w) => w.includes("OFFICIAL-PACKAGE MISMATCH")), false, "no mismatch after explicit human refresh");
			assert.ok(r2.warnings.some((w) => w.includes("hash-verified against the recorded baseline")), "baseline verified after refresh");
		} finally {
			if (oldDshHome === undefined) delete process.env.DSH_HOME;
			else process.env.DSH_HOME = oldDshHome;
		}
	});
});
