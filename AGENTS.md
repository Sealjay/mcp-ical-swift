# mcp-ical-swift

## Development

- `src/index.ts` registers MCP tools with the TypeScript SDK and Zod. The Bun stdio server supports the 2026-07-28 and 2025-era handshakes.
- `src/calendar-reader.swift` handles EventKit requests. The server calls `bin/calendar-reader --request` with JSON on stdin and reads JSON from stdout.
- `bun run build` compiles and signs the helper on macOS. Run `bun run grant` in a terminal to request Calendar access. Start the MCP server with `bun run start`.
- `bun test` exercises the real server over stdio with an isolated helper fixture. After granting access, use `bin/calendar-reader list-calendars` for a local EventKit check.
- Use Bun, conventional commits and British English in prose. Follow [.claude/rules/mcp-tool-descriptions.md](.claude/rules/mcp-tool-descriptions.md) when changing MCP tool descriptions.

## Git and pull requests

Open PRs against `main` and squash-merge once the required checks pass. Use `github-account-route gh` for GitHub operations.

## Versioning and releases

Finish shipped MCP updates with a GitHub Release. Group related PRs into one release when they ship together. Skip the release for instruction-only changes, test-only changes and typo fixes.

Use the changes since the latest release tag to choose the bump. For the first release, use the version already in `package.json` if it covers the changes being shipped. Follow an explicit version or bump requested by the user.

- **Patch** for bug and security fixes, dependency updates, packaging fixes and user-facing documentation.
- **Minor** for new tools and other compatible features. While pre-1.0, use a minor bump for breaking changes too.
- **Major** for breaking changes at 1.0 or later.

`package.json` is the source of the version reported in MCP `serverInfo`. Include the bump in the release PR. Describe changes to tool inputs, results, defaults or setup in the release notes and give migration steps where needed.

1. After merging, use a clean, up-to-date `main` checkout. Confirm the intended release commit and version before building.
2. On macOS, run `bun install --frozen-lockfile`, `bun test` and `bun run build`. Then build the installable macOS archive and its SHA-256 checksum from that commit. Check the helper signature and supported architectures in the archive. Smoke-test the package from a clean directory and confirm MCP reports the intended version.
3. Create the matching annotated `vX.Y.Z` tag on the tested commit and push that tag to `origin`. If it already exists, confirm it points to the tested commit before continuing. Keep published tags and assets intact.
4. Publish the GitHub Release with `github-account-route gh release create vX.Y.Z --verify-tag --generate-notes`, passing the archive and checksum as assets. Supply migration notes with `--notes-file` when needed. Verify that the remote tag, release and downloadable package all match the tested version. Report the version, release URL and a short summary.
