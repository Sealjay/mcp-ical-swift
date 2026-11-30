import { expect, test } from "bun:test";
import pkg from "../package.json";
import { call, exchange, INIT, INITIALIZED, META } from "./test-fixture";

const READ_TOOLS = [
	"ical__get_event",
	"ical__list_calendars",
	"ical__list_events",
	"ical__search_events",
];
const WRITE_TOOLS = ["ical__create_event", "ical__delete_event", "ical__update_event"];

const DISCOVER = {
	jsonrpc: "2.0", id: 1, method: "server/discover", params: { _meta: META },
};

test("2025 read-only discovery and calls, even in a directory with a dotenv write setting", async () => {
	const [init, list, calendars, denied] = await exchange(
		[
			INIT, INITIALIZED,
			{ jsonrpc: "2.0", id: 2, method: "tools/list" },
			call(3, "ical__list_calendars", {}),
			call(4, "ical__delete_event", { event_id: "fixture" }),
		], 4,
	);
	expect(init.result.protocolVersion).toBe("2025-06-18");
	expect(init.result.serverInfo.version).toBe(pkg.version);
	expect(list.result.tools.map(({ name }: { name: string }) => name).sort()).toEqual(READ_TOOLS);
	expect(calendars.result.content[0].text).toBe("[]");
	expect(denied.error.code).toBe(-32602);
});

test("2026 discovery, write opt-in and occurrence selection over stdio", async () => {
	const [discover, list, deleted] = await exchange(
		[
			DISCOVER,
			{ jsonrpc: "2.0", id: 2, method: "tools/list", params: { _meta: META } },
			call(3, "ical__delete_event", {
				event_id: "fixture",
				occurrence: {
					calendar_uid: "selected-calendar",
					start: "2026-05-08T18:00:00Z",
					original_start: "2026-05-08T17:00:00Z",
				},
			}, true),
		], 3, { write: true },
	);
	expect(discover.result.supportedVersions).toContain("2026-07-28");
	expect(list.result.resultType).toBe("complete");
	expect(list.result.tools.map(({ name }: { name: string }) => name).sort())
		.toEqual([...READ_TOOLS, ...WRITE_TOOLS].sort());
	expect(JSON.parse(deleted.result.content[0].text)).toEqual({
		command: "delete-event",
		args: ["fixture", "selected-calendar", "2026-05-08T18:00:00Z", "2026-05-08T17:00:00Z"],
	});
});

test("discovery probe can fall back to legacy initialize", async () => {
	const [, init] = await exchange([{ ...DISCOVER, id: 0 }, INIT], 2);
	expect(init.result.protocolVersion).toBe("2025-06-18");
});
