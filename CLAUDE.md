# Development

- `src/index.ts` registers MCP tools with the Bun TypeScript SDK and Zod. The stdio server supports the 2026-07-28 and 2025-era handshakes.
- `src/calendar-reader.swift` reads JSON requests from stdin when invoked as `bin/calendar-reader --request`. It runs EventKit and prints JSON to stdout.
- `bun run build` compiles and signs the helper. `bun run grant` requests Calendar access from a terminal. `bun run start` starts the MCP server.
- `bun test` exercises the real server over stdio with an isolated fixture helper. For a local access check, run `bin/calendar-reader list-calendars` after granting access.
- Use Bun, conventional commits and British English in prose. See `.claude/rules/mcp-tool-descriptions.md` for tool descriptions.
