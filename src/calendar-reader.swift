import EventKit
import Foundation
import MachO

// Give the helper its own macOS Calendar identity. Re-exec in place so the
// MCP server's timeout covers the process that actually handles EventKit.
// If the private symbol is unavailable, EventKit uses the launcher's identity.
func executablePath() -> String {
    var size: UInt32 = 0
    _ = _NSGetExecutablePath(nil, &size)
    var buf = [CChar](repeating: 0, count: Int(size))
    guard _NSGetExecutablePath(&buf, &size) == 0 else { return CommandLine.arguments[0] }
    return String(cString: buf)
}

func disclaimAndReexecIfNeeded() {
    // The replacement process carries this marker.
    if ProcessInfo.processInfo.environment["ICAL_DISCLAIMED"] == "1" { return }

    let handle = dlopen(nil, RTLD_LAZY)
    guard let sym = dlsym(handle, "responsibility_spawnattrs_setdisclaim") else { return }
    // C signature is `int (posix_spawnattr_t *attr, int disclaim)`, and posix_spawnattr_t is
    // itself a pointer typedef — so this takes a pointer *to* the attr, not the attr. Passing
    // the attr by value returns EINVAL and silently drops us onto the legacy path.
    typealias DisclaimFn = @convention(c) (UnsafeMutablePointer<posix_spawnattr_t?>, Int32)
        -> Int32
    let setDisclaim = unsafeBitCast(sym, to: DisclaimFn.self)

    var attr: posix_spawnattr_t?
    guard posix_spawnattr_init(&attr) == 0 else { return }
    defer { posix_spawnattr_destroy(&attr) }
    guard posix_spawnattr_setflags(&attr, Int16(POSIX_SPAWN_SETEXEC)) == 0,
          setDisclaim(&attr, 1) == 0 else { return }

    var argv: [UnsafeMutablePointer<CChar>?] = CommandLine.arguments.map { strdup($0) }
    argv.append(nil)
    var env = ProcessInfo.processInfo.environment
    env["ICAL_DISCLAIMED"] = "1"
    var envp: [UnsafeMutablePointer<CChar>?] = env.map { strdup("\($0.key)=\($0.value)") }
    envp.append(nil)

    // On success SETEXEC replaces this process and preserves stdin and stdout.
    _ = posix_spawn(nil, executablePath(), nil, &attr, argv, envp)
    for p in argv where p != nil { free(p) }
    for p in envp where p != nil { free(p) }
}

func printJSON(_ value: Any) {
    guard let data = try? JSONSerialization.data(withJSONObject: value),
          let text = String(data: data, encoding: .utf8) else {
        print(#"{"error":"Could not encode the Calendar response."}"#)
        exit(1)
    }
    print(text)
}

func fail(_ message: String) -> Never {
    printJSON(["error": message])
    exit(1)
}

func dateFormatter(in timeZone: TimeZone) -> DateFormatter {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.calendar = Calendar(identifier: .gregorian)
    formatter.timeZone = timeZone
    formatter.dateFormat = "yyyy-MM-dd"
    return formatter
}

func parseDay(_ text: String, using formatter: DateFormatter) -> Date? {
    guard let date = formatter.date(from: text), formatter.string(from: date) == text else {
        return nil
    }
    return date
}

let store = EKEventStore()
var calendar = Calendar(identifier: .gregorian)
calendar.timeZone = .current
let localDay = dateFormatter(in: calendar.timeZone)
let utcDay = dateFormatter(in: TimeZone(secondsFromGMT: 0)!)
let iso = ISO8601DateFormatter()
let isoFractional = ISO8601DateFormatter()
isoFractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
let isoLocal = ISO8601DateFormatter()
isoLocal.formatOptions = [.withFullDate, .withTime, .withColonSeparatorInTime]
isoLocal.timeZone = calendar.timeZone

func parseTimestamp(_ text: String) -> Date? {
    isoFractional.date(from: text) ?? iso.date(from: text) ?? isoLocal.date(from: text)
}

func listRange(from start: String, through end: String) -> (Date, Date) {
    guard let startDate = parseDay(start, using: localDay),
          let endDate = parseDay(end, using: localDay),
          let endBoundary = calendar.dateInterval(of: .day, for: endDate)?.end,
          let utcStart = parseDay(start, using: utcDay),
          let utcEnd = parseDay(end, using: utcDay) else {
        fail("Use valid dates in YYYY-MM-DD format.")
    }
    guard endDate >= startDate else { fail("End date must be on or after start date.") }
    guard utcEnd.timeIntervalSince(utcStart) / 86400 < 90 else {
        fail("Date range exceeds 90 days. Use a shorter date range.")
    }
    return (calendar.startOfDay(for: startDate), endBoundary)
}

func calendarFor(name: String?, uid: String?) -> EKCalendar? {
    if let uid {
        guard name == nil else { fail("Provide either calendar_uid or calendar.") }
        guard let selected = store.calendar(withIdentifier: uid),
              selected.allowedEntityTypes.contains(.event) else {
            fail("Calendar UID not found. List calendars and choose a current UID.")
        }
        return selected
    }
    guard let name else { return nil }
    let matches = store.calendars(for: .event).filter { $0.title == name }
    guard matches.count < 2 else {
        fail("More than one calendar has that name. List calendars and select one by calendar_uid.")
    }
    guard let selected = matches.first else { fail("Calendar not found. Run ical__list_calendars.") }
    return selected
}

func matchingEvents(from start: Date, until end: Date, calendars: [EKCalendar]?) -> [EKEvent] {
    let predicate = store.predicateForEvents(withStart: start, end: end, calendars: calendars)
    return store.events(matching: predicate)
}

func findEvent(uid: String, occurrenceAt index: Int) -> EKEvent {
    let reference = (arg(index), arg(index + 1), arg(index + 2))
    if case (nil, nil, nil) = reference {
        guard let event = store.event(withIdentifier: uid) else {
            fail("Event not found. List events again to get its current UID.")
        }
        guard !isRecurring(event) else {
            fail("This is a recurring event. Provide its occurrence object from list or search.")
        }
        return event
    }

    guard case let (calendarUID?, startText?, originalStart?) = reference,
          let start = iso.date(from: startText),
          let selected = calendarFor(name: nil, uid: calendarUID) else {
        fail("Use the complete occurrence object returned by list or search.")
    }
    // Match both times. A moved occurrence can occupy the former start of
    // another occurrence with the same series UID.
    let matches = matchingEvents(
        from: start.addingTimeInterval(-1), until: start.addingTimeInterval(1),
        calendars: [selected]
    ).filter { event in
        guard event.eventIdentifier == uid, iso.string(from: event.startDate) == startText,
              isRecurring(event), let original = event.occurrenceDate else { return false }
        return iso.string(from: original) == originalStart
    }
    guard matches.count == 1 else {
        fail("Event occurrence could not be identified. List events again to get its current UID and occurrence.")
    }
    return matches[0]
}

func isRecurring(_ event: EKEvent) -> Bool {
    event.hasRecurrenceRules || event.isDetached
}

func eventFields(_ event: EKEvent, includeNotes: Bool) -> [String: Any] {
    var fields: [String: Any] = [
        "title": event.title ?? "",
        "start": iso.string(from: event.startDate),
        "end": iso.string(from: event.endDate),
        "allDay": event.isAllDay,
        "calendar": event.calendar?.title ?? "Unknown"
    ]
    if let uid = event.eventIdentifier { fields["uid"] = uid }
    if let location = event.location { fields["location"] = location }
    if includeNotes, let notes = event.notes { fields["notes"] = notes }
    if isRecurring(event) {
        fields["hasRecurrence"] = true
        if let original = event.occurrenceDate, let uid = event.calendar?.calendarIdentifier {
            fields["occurrence"] = [
                "calendar_uid": uid,
                "start": iso.string(from: event.startDate),
                "original_start": iso.string(from: original)
            ]
        }
    }
    return fields
}

func requestCalendarAccess() {
    let semaphore = DispatchSemaphore(value: 0)
    var granted = false
    store.requestFullAccessToEvents { ok, _ in
        granted = ok
        semaphore.signal()
    }
    semaphore.wait()
    guard granted else {
        fail("Calendar access not granted. Allow Full Access for calendar-reader in System Settings > Privacy & Security > Calendars.")
    }
    printJSON(["status": "granted"])
}

func save(_ event: EKEvent, status: String) {
    guard event.endDate >= event.startDate else { fail("Event end must be on or after its start.") }
    guard event.calendar?.allowsContentModifications == true else { fail("The selected calendar is read-only.") }
    do {
        try store.save(event, span: .thisEvent)
        printJSON(["uid": event.eventIdentifier ?? "", "title": event.title ?? "", "status": status])
    } catch {
        fail("Calendar could not save the event. Check the calendar and dates in Apple Calendar.")
    }
}

struct Request: Decodable {
    let command: String
    let args: [String?]
}

disclaimAndReexecIfNeeded()

let cli = Array(CommandLine.arguments.dropFirst())
guard let first = cli.first else {
    fail("Usage: calendar-reader <grant|list-calendars|list-events|search|create-event|update-event|get-event|delete-event> [args...]")
}
let request: Request
if first == "--request" {
    let input = FileHandle.standardInput.readDataToEndOfFile()
    guard let decoded = try? JSONDecoder().decode(Request.self, from: input) else {
        fail("Invalid Calendar helper request. Rebuild the helper from this checkout.")
    }
    request = decoded
} else {
    // Keep the terminal commands working, including empty positional placeholders.
    request = Request(command: first, args: cli.dropFirst().map { $0.isEmpty ? nil : $0 })
}

func arg(_ index: Int) -> String? {
    index < request.args.count ? request.args[index] : nil
}

if first == "grant" {
    requestCalendarAccess()
    exit(0)
}
guard EKEventStore.authorizationStatus(for: .event) == .fullAccess else {
    fail("Calendar access not granted. Run 'bun run grant' in a terminal and allow Full Access.")
}

switch request.command {
case "list-calendars":
    printJSON(store.calendars(for: .event).map { cal in
        [
            "name": cal.title,
            "uid": cal.calendarIdentifier,
            "type": String(cal.type.rawValue),
            "source": cal.source?.title ?? "",
            "writable": cal.allowsContentModifications
        ]
    })

case "list-events", "search":
    let selected = calendarFor(name: arg(2), uid: arg(4)).map { [$0] }
    let includeNotes = arg(3) == "true"
    let start: Date
    let end: Date
    let query: String?
    if request.command == "list-events" {
        guard let startDay = arg(0) else { fail("A start date in YYYY-MM-DD format is required.") }
        (start, end) = listRange(from: startDay, through: arg(1) ?? startDay)
        query = nil
    } else {
        guard let term = arg(0), !term.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            fail("Provide a search term. To browse a date range, use ical__list_events.")
        }
        guard let days = Int(arg(1) ?? "30"), (1...365).contains(days) else {
            fail("days_ahead must be between 1 and 365.")
        }
        start = calendar.startOfDay(for: Date())
        guard let lastDay = calendar.date(byAdding: .day, value: days - 1, to: start),
              let endBoundary = calendar.dateInterval(of: .day, for: lastDay)?.end else {
            fail("Calendar could not calculate the end of the search range.")
        }
        end = endBoundary
        query = term
    }
    let events = matchingEvents(from: start, until: end, calendars: selected)
        .filter { event in
            guard let query else { return true }
            return event.title?.localizedCaseInsensitiveContains(query) == true
                || event.location?.localizedCaseInsensitiveContains(query) == true
                || (includeNotes && event.notes?.localizedCaseInsensitiveContains(query) == true)
        }
        .sorted { $0.startDate < $1.startDate }
    printJSON(events.map { eventFields($0, includeNotes: includeNotes) })

case "create-event":
    guard let title = arg(0), !title.isEmpty, let start = arg(1), let end = arg(2) else {
        fail("Title, start and end are required to create an event.")
    }
    let allDay = arg(6) == "true"
    let event = EKEvent(eventStore: store)
    if allDay {
        // The MCP server passes civil dates. The terminal command also accepts datetimes.
        guard let firstDay = parseDay(String(start.prefix(10)), using: localDay),
              let lastDay = parseDay(String(end.prefix(10)), using: localDay),
              firstDay < lastDay else {
            fail("For an all-day event, the exclusive end date must follow the start date.")
        }
        event.isAllDay = true
        event.startDate = calendar.startOfDay(for: firstDay)
        event.endDate = calendar.startOfDay(for: lastDay)
    } else {
        guard let firstTime = parseTimestamp(start), let lastTime = parseTimestamp(end) else {
            fail("Use ISO 8601 datetimes for the event start and end.")
        }
        event.startDate = firstTime
        event.endDate = lastTime
    }
    guard let selected = calendarFor(name: arg(3), uid: arg(7)) ?? store.defaultCalendarForNewEvents else {
        fail("No default calendar is configured. List calendars and select one by calendar_uid.")
    }
    event.calendar = selected
    event.title = title
    event.location = arg(4)
    event.notes = arg(5)
    save(event, status: "created")

case "update-event", "get-event", "delete-event":
    guard let uid = arg(0), !uid.isEmpty else { fail("An event UID from list or search is required.") }
    switch request.command {
    case "update-event":
        let event = findEvent(uid: uid, occurrenceAt: 6)
        guard (1...5).contains(where: { arg($0) != nil }) else { fail("Provide at least one field to update.") }
        if let title = arg(1) { event.title = title }
        if let start = arg(2) {
            guard let date = parseTimestamp(start) else { fail("Use an ISO 8601 datetime for the event start.") }
            event.startDate = date
        }
        if let end = arg(3) {
            guard let date = parseTimestamp(end) else { fail("Use an ISO 8601 datetime for the event end.") }
            event.endDate = date
        }
        if let location = arg(4) { event.location = location.isEmpty ? nil : location }
        if let notes = arg(5) { event.notes = notes.isEmpty ? nil : notes }
        save(event, status: "updated")
    case "get-event":
        let event = findEvent(uid: uid, occurrenceAt: 2)
        var fields = eventFields(event, includeNotes: arg(1) == "true")
        if let url = event.url { fields["url"] = url.absoluteString }
        printJSON(fields)
    default:
        let event = findEvent(uid: uid, occurrenceAt: 1)
        guard event.calendar?.allowsContentModifications == true else { fail("The selected calendar is read-only.") }
        do {
            try store.remove(event, span: .thisEvent)
            printJSON(["status": "deleted", "uid": uid])
        } catch {
            fail("Calendar could not delete the event. Check whether it still exists in Apple Calendar.")
        }
    }

default:
    fail("Unknown Calendar helper command. Rebuild the helper from this checkout.")
}
