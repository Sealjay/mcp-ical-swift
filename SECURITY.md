# Security Policy

## Reporting Vulnerabilities

If you discover a security vulnerability in this project, please report it privately via
[GitHub Security Advisories](https://github.com/Sealjay/mcp-ical-swift/security/advisories/new).

Do not open a public issue for security reports. We aim to acknowledge reports as time allows
and will work with you on a fix before any public disclosure.

## Scope

The following areas are in scope for security reports against this project:

- Tool input validation (date strings, event IDs, calendar names sent to the Swift helper)
- JSON output construction in the Swift binary
- EventKit data access and exposure (calendar data, event notes)
- Write gate (`ICAL_ALLOW_WRITE`) bypass
- MCP transport security (stdio)

## Out of Scope / Upstream

The following should be reported to their respective maintainers:

- **EventKit or Apple Calendar vulnerabilities** — report to Apple
- **macOS TCC (Transparency, Consent, and Control) issues** — report to Apple
- **MCP SDK vulnerabilities** — report to [modelcontextprotocol/typescript-sdk](https://github.com/modelcontextprotocol/typescript-sdk)
- **Bun runtime issues** — report to [oven-sh/bun](https://github.com/oven-sh/bun)

## Data Handling

EventKit requires macOS Full Access even for reads. The server queries all calendars unless
the caller selects one. Notes are searched and returned only when the request sets
`include_notes: true`. The server exposes write tools only when it starts with
`ICAL_ALLOW_WRITE=true`. This setting applies to the MCP interface. The local Swift
helper runs with the macOS permissions of its own Calendar grant.

Users should be mindful of this when granting calendar access and when connecting the server
to an MCP client.
