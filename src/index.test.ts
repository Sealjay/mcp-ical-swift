import { expect, test } from "bun:test";
import { existsSync, readFileSync } from "node:fs";
import { join } from "node:path";
import { call, exchange, INIT, INITIALIZED } from "./test-fixture";

async function invoke(name: string, args: object, options?: Parameters<typeof exchange>[2]) {
	const [, reply] = await exchange([INIT, INITIALIZED, call(2, `ical__${name}`, args)], 2, options);
	return reply.result;
}

test("search defaults to title and location, while calendar UID and note opt-in reach the helper", async () => {
	const defaults = await invoke("search_events", { query: "München" });
	expect(JSON.parse(defaults.content[0].text)).toEqual({
		command: "search", args: ["München", "30", null, "false", null],
	});
	const selected = await invoke("search_events", {
		query: "München", days_ahead: 7, include_notes: true, calendar_uid: "selected",
	});
	expect(JSON.parse(selected.content[0].text).args).toEqual([
		"München", "7", null, "true", "selected",
	]);
});

test("Zod checks the registered schemas before invoking the helper", async () => {
	const invalidDate = await invoke("list_events", { start_date: "2026-02-30" });
	const invalidSearch = await invoke("search_events", { query: " " });
	const oversizedNotes = await invoke("create_event", {
		title: "Fixture",
		start: "2026-05-01T10:00:00Z",
		end: "2026-05-01T12:00:00Z",
		notes: "a".repeat(5001),
	}, { write: true });
	expect(invalidDate.isError).toBe(true);
	expect(invalidSearch.isError).toBe(true);
	expect(oversizedNotes.isError).toBe(true);
});

test("create interprets timed input locally and preserves all-day civil dates", async () => {
	const args = { title: "Fixture", start: "2026-05-01T10:00:00", end: "2026-05-02T10:00:00+14:00" };
	const timed = await invoke("create_event", args, { write: true });
	const allDay = await invoke("create_event", { ...args, all_day: true }, { write: true });
	expect(JSON.parse(timed.content[0].text).args.slice(1, 3)).toEqual([
		"2026-05-01T17:00:00.000Z", "2026-05-01T20:00:00.000Z",
	]);
	expect(JSON.parse(allDay.content[0].text).args.slice(1, 3)).toEqual(["2026-05-01", "2026-05-02"]);
});

test("update passes an explicit clear separately from omitted fields", async () => {
	const result = await invoke("update_event", { event_id: "fixture", notes: "" }, { write: true });
	expect(JSON.parse(result.content[0].text).args).toEqual(["fixture", null, null, null, null, "", null, null, null]);
});

test("missing helpers and native failures return actionable tool errors without stderr", async () => {
	const missing = await invoke("list_calendars", {}, { omitHelper: true });
	const domainError = await invoke("get_event", { event_id: "fixture" });
	const nativeError = await invoke("search_events", { query: "broken fixture" });
	const large = await invoke("search_events", { query: "large fixture" });
	for (const result of [missing, domainError, nativeError, large]) {
		expect(result.isError).toBe(true);
		expect(result.content[0].text).not.toContain("private");
	}
	expect(missing.content[0].text).toContain("bun run build");
	expect(domainError.content[0].text).toContain("List events again");
	expect(nativeError.content[0].text).toContain("bun run grant");
	expect(large.content[0].text).toContain("shorter date range");
});

test("overlapping calls do not start another Calendar worker", async () => {
	const [, ...results] = await exchange([
		INIT, INITIALIZED,
		call(2, "ical__search_events", { query: "slow fixture" }),
		call(3, "ical__search_events", { query: "slow fixture" }),
	], 3);
	const [slow, rejected] = results.sort((a, b) => Number(Boolean(a.result.isError)) - Number(Boolean(b.result.isError)));
	expect(slow.result.isError).not.toBe(true);
	expect(rejected.result.isError).toBe(true);
	expect(rejected.result.content[0].text).toContain("another request");
});

test("the helper deadline reports an unknown outcome without native diagnostics", async () => {
	const result = await invoke("search_events", { query: "timeout fixture" }, { timeout: 18000 });
	expect(result.isError).toBe(true);
	expect(result.content[0].text).toContain("Check Calendar before retrying a write");
}, 19000);

test("cancelling a stdio request kills its worker and lets the next call run", async () => {
	let pid: number | undefined;
	const [, result] = await exchange([
		INIT, INITIALIZED,
		call(2, "ical__search_events", { query: "timeout fixture" }),
		async (cwd: string) => {
			const pidFile = join(cwd, "worker.pid");
			for (let tries = 0; tries < 100 && !existsSync(pidFile); tries++) await Bun.sleep(10);
			pid = Number(readFileSync(pidFile, "utf8"));
			expect(pid).toBeGreaterThan(0);
		},
		{ jsonrpc: "2.0", method: "notifications/cancelled", params: { requestId: 2 } },
		async () => {
			for (let tries = 0; tries < 100; tries++) {
				try {
					process.kill(pid!, 0);
				} catch {
					return;
				}
				await Bun.sleep(10);
			}
			throw new Error("Cancelled helper is still running.");
		},
		call(3, "ical__list_calendars", {}),
	], 2);
	expect(result.id).toBe(3);
	expect(result.result.content[0].text).toBe("[]");
});
