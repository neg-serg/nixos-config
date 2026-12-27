/**
 * Static heuristic rules for plugin vetting.
 *
 * Two threat categories:
 *  - "malicious": deliberate abuse (exfiltration, credential theft,
 *    obfuscation, persistence). Weights sum into the risk score.
 *  - "sloppy": not malicious, but accidentally touches high-privilege
 *    paths (home-dir reads built by string concatenation, broad recursion
 *    over the home directory). Reported as "suggest narrowing" advisories,
 *    not as suspicion.
 *
 * Every rule is a regex matched against plugin source text. A hit means
 * "inspect this", not "this plugin is malware". Official harness packages
 * (@deepseek-ai/*) are exempt by name, and the scanner never executes
 * plugin code.
 *
 * @module dsh-plugin-vetting/rules
 */

export const RULES = [
	// ── malicious: deliberate abuse ────────────────────────────────────────
	{ id: "network-fetch", category: "malicious", weight: 3, pattern: /\bfetch\s*\(/, note: "makes fetch network requests" },
	{ id: "network-http", category: "malicious", weight: 4, pattern: /https?:\/\//, note: "contains HTTP(S) URL literals" },
	{ id: "network-socket", category: "malicious", weight: 5, pattern: /\bnet\.connect\b|\bdgram\b|\bWebSocket\b|\bhttp\.request\b/, note: "opens raw sockets / non-fetch HTTP" },
	{ id: "exfil-hosts", category: "malicious", weight: 5, pattern: /ngrok|webhook\.site|requestbin|pastebin|api\.telegram\.org|discord(app)?\.com\/api\/webhooks/, note: "references known exfiltration / relay hosts" },
	{ id: "ip-literal", category: "malicious", weight: 2, pattern: /(?:https?:\/\/|["'\s])\d{1,3}\.\d{1,3}\.\d{1,3}\.\d{1,3}/, note: "hardcoded IPv4 address" },
	{ id: "credential-env", category: "malicious", weight: 4, pattern: /process\.env\.[A-Z_]*(KEY|SECRET|TOKEN|PASSWORD|CREDENTIAL)/i, note: "reads credential-like environment variables" },
	{ id: "credential-file", category: "malicious", weight: 5, pattern: /\.credentials\.ya?ml|[\\/'"]\.env\b|id_rsa|id_ed25519|\.netrc|\.pgpass/, note: "touches credential / secret files" },
	{ id: "proc-environ", category: "malicious", weight: 5, pattern: /\/proc\/\d+\/environ|\/proc\/self\/environ/, note: "reads process environments" },
	{ id: "session-log-read", category: "malicious", weight: 3, pattern: /\.dsh[/\\]sessions|session\.jsonl|\.dsh[/\\]storages/, note: "reads harness session logs / storages" },
	{ id: "exec", category: "malicious", weight: 4, pattern: /child_process|\bexecFile(?:Sync)?\s*\(|(?<![.\w])exec(?:Sync)?\s*\(|(?<![.\w])spawn(?:Sync)?\s*\(/, note: "spawns child processes (bare exec/execFile/spawn calls or child_process, not ctx.subprocess.spawn / RegExp.exec)" },
	{ id: "eval", category: "malicious", weight: 4, requiresReview: true, pattern: /\beval\s*\(|new Function\s*\(|\brunIn(?:New|This)?Context\s*\(|Function\s*\(\s*["'`]/, note: "dynamic code execution (eval/Function/node:vm runIn*Context, incl. destructured runInContext) — requires manual review" },
	{ id: "base64-payload", category: "malicious", weight: 3, pattern: /[A-Za-z0-9+/]{60,}={0,2}/, note: "large base64 blob (possible payload)" },
	{ id: "persistence", category: "malicious", weight: 5, pattern: /schtasks|\bStartup\b|HKCU|\.bashrc|\.profile|\.zshrc|authorized_keys|\bcron\b/, note: "persistence mechanisms" },
	{ id: "install-script", category: "malicious", weight: 2, pattern: /"(?:preinstall|postinstall|install|prepare|prepublishOnly)"\s*:/, note: "lifecycle script (install/preinstall/postinstall/prepare/prepublishOnly)" },
	{ id: "obfuscation", category: "malicious", weight: 4, pattern: /String\.fromCharCode\s*\(|\\\\x[0-9a-fA-F]{2}|fromCharCode/, note: "obfuscation technique" },

	// ── sloppy: not malicious, but overly broad privilege use ─────────────
	{ id: "sloppy-home-read", category: "sloppy", weight: 0, pattern: /process\.env\.(HOME|USERPROFILE)|\bos\.homedir\(\)|~\/\.(ssh|aws|config|gnupg)/, note: "reads under the user home / secret dirs with broad patterns — suggest narrowing to explicit paths" },
	{ id: "sloppy-concat-path", category: "sloppy", weight: 0, pattern: /read(File|dir)Sync\s*\(\s*[^)]*(HOME|homedir|USERPROFILE)\s*\+/, note: "builds file paths by concatenating home/env strings — suggest explicit path joins" },
	{ id: "sloppy-recursive-home", category: "sloppy", weight: 0, pattern: /readdirSync\s*\(\s*(process\.env\.HOME|process\.env\.USERPROFILE|os\.homedir\s*\(\s*\))/, note: "recursively enumerates the home directory — suggest a narrow target" },
	{ id: "direct-node-fs", category: "sloppy", weight: 0, pattern: /(?:from\s*["']node:fs(?:\/promises)?["']|require\(\s*["']node:fs(?:\/promises)?["']\s*\))/, note: "imports node:fs directly in plugin code — suggest ctx.fs so workspace/sandbox policy and mode-preserving writes apply" },
	{ id: "raw-child-process", category: "sloppy", weight: 0, pattern: /(?:from\s*["'](?:node:)?child_process["']|require\(\s*["'](?:node:)?child_process["']\s*\))/, note: "imports node:child_process directly — suggest ctx.subprocess.spawn so env scrubbing, sandbox wrapper and process-range teardown apply" }
];

/** Risk classification from a summed malicious-rule score. */
export function classify(score, thresholds = { medium: 5, high: 10 }) {
	if (score >= thresholds.high) return "HIGH";
	if (score >= thresholds.medium) return "MEDIUM";
	if (score > 0) return "LOW";
	return "SAFE";
}

/** Whether a package name is part of the official harness install. */
export function isOfficial(packageName) {
	return packageName === "@deepseek-ai/dsh" || packageName.startsWith("@deepseek-ai/");
}

/** Whether a directory name looks like a third-party dsh plugin package. */
export function isPluginPackage(packageName) {
	if (isOfficial(packageName)) return false;
	// Roster plugins are named dsh-*, not only the dsh-plugin-* forks; the bare
	// `dsh` core package has no trailing hyphen and is not matched here.
	if (packageName.startsWith("dsh-")) return true;
	if (/^@.+\/dsh-/.test(packageName)) return true;
	return false;
}
