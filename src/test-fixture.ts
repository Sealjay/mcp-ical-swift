import { copyFileSync, mkdirSync, mkdtempSync, rmSync, symlinkSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join, resolve } from "node:path";

export const META = {
	"io.modelcontextprotocol/protocolVersion": "2026-07-28",
	"io.modelcontextprotocol/clientCapabilities": {},
	"io.modelcontextprotocol/clientInfo": { name: "test", version: "0" },
};

export const INIT = {
	jsonrpc: "2.0",
	id: 1,
	method: "initialize",
	params: {
		protocolVersion: "2025-06-18",
		capabilities: {},
		clientInfo: { name: "test", version: "0" },
	},
};

export const INITIALIZED = { jsonrpc: "2.0", method: "notifications/initialized" };

const fixture = `#!${process.execPath}
import { rename } from "node:fs/promises";
const input = await Bun.stdin.text();
if (process.argv.slice(2).join(" ") !== "--request") {
	console.error("fixture expects calendar input on stdin");
	process.exit(1);
}
const request = JSON.parse(input);
switch (request.command) {
	case "list-calendars":
		console.log("[]");
		break;
	case "get-event":
		console.error("private native error /path/to/private/calendar");
		console.log(JSON.stringify({ error: "Event not found. List events again to get its current UID." }));
		process.exit(1);
	case "search":
		if (request.args[0] === "large fixture") {
			console.log("x".repeat(1024 * 1024 + 1));
			break;
		}
		if (request.args[0] === "broken fixture") {
			console.error("private native error /path/to/private/calendar");
			process.exit(1);
		}
		if (request.args[0] === "slow fixture") await Bun.sleep(100);
		if (request.args[0] === "timeout fixture") {
			await Bun.write("worker.pid.tmp", String(process.pid));
			await rename("worker.pid.tmp", "worker.pid");
			await Bun.sleep(60000);
		}
		console.log(input);
		break;
	default:
		console.log(input);
}
`;

export function call(id: number, name: string, args: object, modern = false) {
	return {
		jsonrpc: "2.0",
		id,
		method: "tools/call",
		params: { name, arguments: args, ...(modern ? { _meta: META } : {}) },
	};
}

export async function exchange(
	messages: (object | ((cwd: string) => Promise<void>))[],
	replies: number,
	{
		write = false, omitHelper = false, timeout = 5000,
	}: { write?: boolean; omitHelper?: boolean; timeout?: number } = {},
) {
	const cwd = mkdtempSync(join(tmpdir(), "ical-protocol-"));
	try {
		mkdirSync(join(cwd, "src"));
		mkdirSync(join(cwd, "bin"));
		copyFileSync(resolve(import.meta.dir, "index.ts"), join(cwd, "src/index.ts"));
		copyFileSync(resolve(import.meta.dir, "../package.json"), join(cwd, "package.json"));
		symlinkSync(resolve(import.meta.dir, "../node_modules"), join(cwd, "node_modules"));
		writeFileSync(join(cwd, ".env"), "ICAL_ALLOW_WRITE=true\n");
		if (!omitHelper) writeFileSync(join(cwd, "bin/calendar-reader"), fixture, { mode: 0o755 });

		const proc = Bun.spawn([process.execPath, "run", "--no-env-file", "src/index.ts"], {
			cwd,
			env: { ...process.env, ICAL_ALLOW_WRITE: write ? "true" : undefined, TZ: "America/Los_Angeles" },
			stdin: "pipe",
			stdout: "pipe",
			stderr: "inherit",
			timeout,
			killSignal: "SIGKILL",
		});
		try {
			const out = [];
			const reader = proc.stdout.getReader();
			const decoder = new TextDecoder();
			let pending = "";
			for (const message of messages) {
				if (typeof message === "function") {
					await message(cwd);
				} else {
					proc.stdin.write(`${JSON.stringify(message)}\n`);
					proc.stdin.flush();
				}
			}
			while (out.length < replies) {
				const { value, done } = await reader.read();
				if (done) throw new Error(`Server quit after ${out.length} of ${replies} replies.`);
				pending += decoder.decode(value, { stream: true });
				let newline = pending.indexOf("\n");
				while (newline !== -1) {
					const line = pending.slice(0, newline).trim();
					pending = pending.slice(newline + 1);
					if (line) out.push(JSON.parse(line));
					newline = pending.indexOf("\n");
				}
			}
			return out.sort((a, b) => a.id - b.id);
		} finally {
			proc.stdin.end();
			await proc.exited;
		}
	} finally {
		rmSync(cwd, { recursive: true, force: true });
	}
}
