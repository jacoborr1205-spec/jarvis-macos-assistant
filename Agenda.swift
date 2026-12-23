import SwiftUI
import AppKit
import Security

enum AgendaPeriod: String, CaseIterable, Identifiable {
    case today = "Hoy"
    case tomorrow = "Mañana"
    case week = "Esta semana"
    case nextWeek = "Próxima semana"
    case nextSeven = "Próximos 7 días"

    var id: String { rawValue }

    static func parse(_ input: String) -> AgendaPeriod? {
        var query = ControlIntent.normalize(input)
            .trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "¿?¡!.")))
        for prefix in ["oye, jarvis, ", "oye jarvis, ", "oye jarvis ", "jarvis, ", "jarvis "] where query.hasPrefix(prefix) {
            query = String(query.dropFirst(prefix.count))
            break
        }
        query = query.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "¿?¡!.")))
        for suffix in [", por favor", " por favor"] where query.hasSuffix(suffix) {
            query = String(query.dropLast(suffix.count))
            break
        }
        if ["agenda", "mi agenda", "agenda de estudio", "agenda semanal", "que tengo pendiente", "que tengo que hacer"].contains(query) {
            return .week
        }
        let prefixes = ["que tengo pendiente ", "que tengo que hacer ", "que tengo ", "agenda ", "mi agenda "]
        guard let prefix = prefixes.first(where: { query.hasPrefix($0) }) else { return nil }
        switch String(query.dropFirst(prefix.count)) {
        case "hoy", "para hoy": return .today
        case "manana", "para manana": return .tomorrow
        case "esta semana", "para esta semana", "en esta semana": return .week
        case "la semana que viene", "la proxima semana", "la semana proxima", "proxima semana": return .nextWeek
        case "los proximos 7 dias", "en los proximos 7 dias", "los proximos siete dias", "en los proximos siete dias",
             "proximos 7 dias", "proximos siete dias": return .nextSeven
        default: return nil
        }
    }

    func window(now: Date) -> AgendaWindow {
        let calendar = AgendaDates.calendar
        let today = calendar.startOfDay(for: now)
        let weekdayOffset = (calendar.component(.weekday, from: today) + 5) % 7
        let monday = AgendaDates.addDays(-weekdayOffset, to: today)
        switch self {
        case .today: return .init(start: today, end: AgendaDates.addDays(1, to: today))
        case .tomorrow: return .init(start: AgendaDates.addDays(1, to: today), end: AgendaDates.addDays(2, to: today))
        case .week: return .init(start: monday, end: AgendaDates.addDays(7, to: monday))
        case .nextWeek: return .init(start: AgendaDates.addDays(7, to: monday), end: AgendaDates.addDays(14, to: monday))
        case .nextSeven: return .init(start: today, end: AgendaDates.addDays(7, to: today))
        }
    }
}

enum AgendaDates {
    static let zone = TimeZone(identifier: "Europe/Madrid")!
    static var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        calendar.firstWeekday = 2
        return calendar
    }

    static func addDays(_ days: Int, to date: Date) -> Date {
        calendar.date(byAdding: .day, value: days, to: date) ?? date
    }

    static func day(_ date: Date) -> String {
        dayFormatter.string(from: date)
    }

    private static var dayFormatter: DateFormatter {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.timeZone = zone
        format.dateFormat = "yyyy-MM-dd"
        format.isLenient = false
        return format
    }

    static func parse(_ value: String) -> Date? {
        if value.count == 10 {
            guard let date = dayFormatter.date(from: value), day(date) == value else { return nil }
            return date
        }
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let normalized = value.replacingOccurrences(of: " ", with: "T")
        if let date = iso.date(from: normalized) { return date }
        iso.formatOptions = [.withInternetDateTime]
        return iso.date(from: normalized)
    }

    static func display(_ date: Date, template: String) -> String {
        let format = DateFormatter()
        format.locale = Locale(identifier: "es_ES")
        format.timeZone = zone
        format.setLocalizedDateFormatFromTemplate(template)
        return format.string(from: date)
    }
}

struct AgendaWindow {
    let start: Date
    let end: Date

    func contains(_ date: Date) -> Bool { date >= start && date < end }

    var label: String {
        let last = AgendaDates.addDays(-1, to: end)
        let beginning = AgendaDates.display(start, template: "d MMM")
        let ending = AgendaDates.display(last, template: "d MMM")
        return beginning == ending ? beginning : beginning + " – " + ending
    }

    static func coverage(now: Date) -> AgendaWindow {
        let start = AgendaPeriod.week.window(now: now).start
        return AgendaWindow(start: start, end: AgendaDates.addDays(21, to: start))
    }
}

struct AgendaItem: Codable, Identifiable {
    let id: String
    let title: String
    let kind: String
    let due: String?
    let timed: Bool
    let subject: String?
    let state: String?
    let source: String?

    var date: Date? { due.flatMap(AgendaDates.parse) }
    var finished: Bool { state == "Hecho" }
    var notionURL: URL {
        guard let uuid = UUID(uuidString: id) else { return AgendaConfig.agendaLink }
        let slug = uuid.uuidString.lowercased().replacingOccurrences(of: "-", with: "")
        return URL(string: "https://app.notion.com/p/" + slug) ?? AgendaConfig.agendaLink
    }
    var classroomURL: URL? {
        guard let source, let url = URL(string: source), url.scheme == "https",
              url.host == "classroom.google.com", url.user == nil, url.password == nil, url.port == nil else { return nil }
        return url
    }
    var statusLabel: String { state ?? "Estado por revisar" }
}

struct AgendaSync: Codable {
    let mode: String?
    let state: String?
    let lastSuccess: String?

    static func parse(_ line: String) -> AgendaSync? {
        let fields = line.replacingOccurrences(of: "\\", with: "").split(separator: "|").map {
            $0.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard fields.first == "CLASSROOM_ESTADO" else { return nil }
        var values: [String: String] = [:]
        for field in fields.dropFirst() {
            let pair = field.split(separator: "=", maxSplits: 1)
            if pair.count == 2 { values[String(pair[0])] = String(pair[1]) }
        }
        return AgendaSync(mode: values["modo"], state: values["estado"], lastSuccess: values["ultimo_exito"])
    }

    func notice(now: Date) -> (String, Bool) {
        let last = lastSuccess.flatMap(AgendaDates.parse)
        let label = last.map { AgendaDates.display($0, template: "d MMM HH:mm") }
        let suffix = label.map { " Último éxito: \($0)." } ?? ""
        guard mode == "ACTIVO", state == "OK", let last, last <= now.addingTimeInterval(300) else {
            return ("Classroom: sincronización sin confirmar." + suffix, true)
        }
        guard now.timeIntervalSince(last) <= 3600 else {
            return ("Classroom: más de una hora sin sincronización correcta." + suffix, true)
        }
        return ("Classroom · última sincronización correcta: " + (label ?? "") + ".", false)
    }
}

struct AgendaSnapshot: Codable {
    let fetchedAt: String
    let start: String
    let end: String
    let entries: [AgendaItem]
    let sync: AgendaSync?

    func covers(_ window: AgendaWindow) -> Bool {
        guard let first = AgendaDates.parse(start), let last = AgendaDates.parse(end) else { return false }
        return first <= window.start && window.end <= last
    }

    func items(in window: AgendaWindow) -> [AgendaItem] {
        entries.filter { !$0.finished && ($0.date.map(window.contains) ?? false) }
            .sorted { ($0.date ?? .distantFuture, $0.title) < ($1.date ?? .distantFuture, $1.title) }
    }

    var undated: [AgendaItem] {
        entries.filter { !$0.finished && $0.due == nil }
            .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }
}

enum AgendaConfig {
    static let dataSource = ProcessInfo.processInfo.environment["JARVIS_AGENDA_SOURCE"] ?? ""
    static let syncPage = ProcessInfo.processInfo.environment["JARVIS_SYNC_PAGE"] ?? ""
    static let notionVersion = "2026-12-01"
    static let agendaLink = URL(string: ProcessInfo.processInfo.environment["JARVIS_AGENDA_URL"] ?? "https://www.notion.so") ?? URL(string: "https://www.notion.so")!
    static let subjectLink = URL(string: ProcessInfo.processInfo.environment["JARVIS_SUBJECT_URL"] ?? "https://www.notion.so") ?? URL(string: "https://www.notion.so")!
    static let syncLink = URL(string: ProcessInfo.processInfo.environment["JARVIS_SYNC_URL"] ?? "https://www.notion.so") ?? URL(string: "https://www.notion.so")!
    static let integrationLink = URL(string: ProcessInfo.processInfo.environment["JARVIS_INTEGRATION_URL"] ?? "https://www.notion.so") ?? URL(string: "https://www.notion.so")!
    static let subjects: [String: String] = (try? JSONDecoder().decode([String: String].self, from: Data((ProcessInfo.processInfo.environment["JARVIS_SUBJECTS_JSON"] ?? "{}").utf8))) ?? [:]
}

enum AgendaFailure: LocalizedError {
    case token, permission, limited, response, incomplete, keychain, unavailable

    var errorDescription: String? {
        switch self {
        case .token: return "Notion no aceptó el token de la conexión interna."
        case .permission: return "Añade la conexión a la base Agenda de Notion y activa «Leer contenido»."
        case .limited: return "Notion limitó temporalmente las consultas. Puedes actualizar en un momento."
        case .response: return "Notion devolvió una respuesta inesperada."
        case .incomplete: return "No pude leer todas las páginas de la Agenda. La consulta en directo quedó incompleta."
        case .keychain: return "No se pudo acceder al Llavero de macOS. Puedes volver a conectar Notion."
        case .unavailable: return "No pude conectar con Notion. Comprueba tu conexión e inténtalo de nuevo."
        }
    }
}

enum AgendaKeychain {
    private static var item: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "org.jarvisassistant.desktop.notion-agenda",
         kSecAttrAccount as String: "internal-read"]
    }

    static func token() throws -> String? {
        var query = item
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data,
              let value = String(data: data, encoding: .utf8) else { throw AgendaFailure.keychain }
        return value
    }

    static func save(_ token: String) throws {
        let data = Data(token.utf8)
        let values = [kSecValueData as String: data]
        let status = SecItemUpdate(item as CFDictionary, values as CFDictionary)
        if status == errSecSuccess { return }
        guard status == errSecItemNotFound else { throw AgendaFailure.keychain }
        var entry = item
        entry[kSecValueData as String] = data
        guard SecItemAdd(entry as CFDictionary, nil) == errSecSuccess else { throw AgendaFailure.keychain }
    }
}

enum AgendaCache {
    static let file = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/JarvisPublic/Agenda", isDirectory: true)
        .appendingPathComponent("snapshot.json")

    static func load() -> AgendaSnapshot? {
        guard let data = try? Data(contentsOf: file) else { return nil }
        return try? JSONDecoder().decode(AgendaSnapshot.self, from: data)
    }

    static func save(_ snapshot: AgendaSnapshot) throws {
        let fm = FileManager.default
        let directory = file.deletingLastPathComponent()
        try fm.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try JSONEncoder().encode(snapshot).write(to: file, options: .atomic)
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    }
}

private struct NotionList<Item: Decodable>: Decodable {
    let results: [Item]
    let has_more: Bool
    let next_cursor: String?
}

private struct NotionText: Decodable { let plain_text: String }
private struct NotionNamed: Decodable { let name: String }
private struct NotionRelation: Decodable { let id: String }
private struct NotionDate: Decodable { let start: String }
private struct NotionField: Decodable {
    let title: [NotionText]?
    let select: NotionNamed?
    let date: NotionDate?
    let relation: [NotionRelation]?
    let url: String?
}

private struct NotionAgendaPage: Decodable {
    let id: String
    let properties: [String: NotionField]

    var entry: AgendaItem? {
        guard let identifier = UUID(uuidString: id),
              let kind = properties["Tipo"]?.select?.name,
              ["Examen", "Entrega", "Tarea"].contains(kind),
              let raw = properties["Actividad"]?.title?.map(\.plain_text).joined() else { return nil }
        let clean = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let links = properties["Asignatura"]?.relation ?? []
        let names = links.compactMap { AgendaConfig.subjects[$0.id.lowercased().replacingOccurrences(of: "-", with: "")] }
        let due = properties["Fecha"]?.date?.start
        return AgendaItem(id: identifier.uuidString.lowercased(), title: clean.isEmpty ? "Sin título" : clean,
                          kind: kind, due: due, timed: (due?.count ?? 0) > 10,
                          subject: names.isEmpty ? nil : names.joined(separator: ", "),
                          state: properties["Estado"]?.select?.name, source: properties["Fuente"]?.url)
    }
}

private struct NotionBlock: Decodable {
    struct TextValue: Decodable { let rich_text: [NotionText] }
    let paragraph: TextValue?
    let code: TextValue?
    let callout: TextValue?

    var line: String? { (paragraph ?? code ?? callout)?.rich_text.map(\.plain_text).joined() }
}

private final class NoAgendaRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

enum AgendaClient {
    static func suitableToken(_ value: String) -> Bool {
        guard value.count >= 20, value.count <= 256, value.hasPrefix("ntn_") || value.hasPrefix("secret_") else { return false }
        return value.utf8.allSatisfy { b in (48...57).contains(b) || (65...90).contains(b) || (97...122).contains(b) || b == 45 || b == 95 }
    }

    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 12
        configuration.timeoutIntervalForResource = 20
        return URLSession(configuration: configuration, delegate: NoAgendaRedirects(), delegateQueue: nil)
    }()

    private static func request<Result: Decodable>(_ path: String, token: String,
                                                     query: [URLQueryItem] = [], body: [String: Any]? = nil) async throws -> Result {
        var components = URLComponents()
        components.scheme = "https"
        components.host = "api.notion.com"
        components.path = "/v1/" + path
        if !query.isEmpty { components.queryItems = query }
        guard let url = components.url else { throw AgendaFailure.response }
        var request = URLRequest(url: url)
        request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        request.setValue(AgendaConfig.notionVersion, forHTTPHeaderField: "Notion-Version")
        if let body {
            // Notion uses POST for this read-only query.
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            if Task.isCancelled { throw CancellationError() }
            throw AgendaFailure.unavailable
        }
        guard let http = response as? HTTPURLResponse else { throw AgendaFailure.response }
        switch http.statusCode {
        case 200...299: break
        case 401: throw AgendaFailure.token
        case 403, 404: throw AgendaFailure.permission
        case 429: throw AgendaFailure.limited
        case 500...599: throw AgendaFailure.unavailable
        default: throw AgendaFailure.response
        }
        guard let decoded = try? JSONDecoder().decode(Result.self, from: data) else { throw AgendaFailure.response }
        return decoded
    }

    static func entries(token: String, covering range: AgendaWindow) async throws -> [AgendaItem] {
        let path = "data_sources/" + AgendaConfig.dataSource + "/query"
        let query = ["Actividad", "Tipo", "Fecha", "Asignatura", "Estado", "Fuente"].map {
            URLQueryItem(name: "filter_properties", value: $0)
        }
        let withDate: [String: Any] = ["and": [
            ["property": "Fecha", "date": ["on_or_after": AgendaDates.day(AgendaDates.addDays(-1, to: range.start))]],
            ["property": "Fecha", "date": ["before": AgendaDates.day(AgendaDates.addDays(1, to: range.end))]]
        ]]
        let filter: [String: Any] = ["or": [withDate, ["property": "Fecha", "date": ["is_empty": true]]]]
        var cursor: String?
        var items: [String: AgendaItem] = [:]
        for _ in 0..<12 {
            var body: [String: Any] = ["filter": filter, "page_size": 100, "result_type": "page",
                                       "sorts": [["property": "Fecha", "direction": "ascending"]]]
            if let cursor { body["start_cursor"] = cursor }
            let page: NotionList<NotionAgendaPage> = try await request(path, token: token, query: query, body: body)
            for record in page.results {
                guard let entry = record.entry else { continue }
                if entry.due == nil || (entry.date.map(range.contains) ?? false) {
                    items[entry.id] = entry
                }
            }
            if !page.has_more { return Array(items.values) }
            guard let next = page.next_cursor, next != cursor else { throw AgendaFailure.incomplete }
            cursor = next
        }
        throw AgendaFailure.incomplete
    }

    static func sync(token: String) async throws -> AgendaSync? {
        let path = "blocks/" + AgendaConfig.syncPage + "/children"
        var cursor: String?
        for _ in 0..<4 {
            let query = cursor.map { [URLQueryItem(name: "start_cursor", value: $0)] } ?? []
            let page: NotionList<NotionBlock> = try await request(path, token: token, query: query)
            for block in page.results {
                if let line = block.line, let status = AgendaSync.parse(line) { return status }
            }
            guard page.has_more, let next = page.next_cursor, next != cursor else { break }
            cursor = next
        }
        return nil
    }

    static func snapshot(token: String, now: Date) async throws -> AgendaSnapshot {
        guard suitableToken(token) else { throw AgendaFailure.token }
        let range = AgendaWindow.coverage(now: now)
        async let syncStatus = try? sync(token: token)
        let events = try await entries(token: token, covering: range)
        return await AgendaSnapshot(fetchedAt: ISO8601DateFormatter().string(from: Date()),
                                    start: AgendaDates.day(range.start), end: AgendaDates.day(range.end),
                                    entries: events, sync: syncStatus ?? nil)
    }
}

@MainActor final class AgendaModel: ObservableObject {
    @Published private(set) var snapshot: AgendaSnapshot?
    @Published private(set) var live = false
    @Published private(set) var configured = false
    @Published private(set) var loading = false
    @Published private(set) var error: String?
    private var revision = UUID()

    func refresh(newToken: String? = nil) async -> Bool {
        let attempt = UUID()
        revision = attempt
        error = nil
        loading = true
        defer { if revision == attempt { loading = false } }
        if snapshot == nil { snapshot = AgendaCache.load() }
        live = false
        do {
            let token: String?
            if let newToken {
                token = newToken.trimmingCharacters(in: .whitespacesAndNewlines)
            } else {
                token = try AgendaKeychain.token()
                configured = token != nil
            }
            guard let token else { return false }
            let result = try await AgendaClient.snapshot(token: token, now: Date())
            guard revision == attempt, !Task.isCancelled else { return false }
            if newToken != nil { try AgendaKeychain.save(token) }
            configured = true
            snapshot = result
            live = true
            do { try AgendaCache.save(result) }
            catch { self.error = "La consulta en directo funcionó. No pude guardar la copia local." }
            return true
        } catch {
            guard revision == attempt, !Task.isCancelled else { return false }
            self.error = (error as? AgendaFailure)?.errorDescription ?? AgendaFailure.unavailable.errorDescription
            return false
        }
    }
}

struct AgendaSheet: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var model = AgendaModel()
    @State var period: AgendaPeriod
    var filter = AgendaFilter(period:.week)
    @State private var showAll = false
    @State private var showConnection = false
    @State private var secret = ""
    @State private var refreshID = UUID()
    @State private var showUndated = false
    @State private var classroomFeedback = ""
    @State private var connectionTask: Task<Void, Never>?

    private var window: AgendaWindow { period.window(now: Date()) }

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            header
            Picker("Periodo", selection: $period) {
                ForEach(AgendaPeriod.allCases) { Text($0.rawValue).tag($0) }
            }.pickerStyle(.segmented).labelsHidden().disabled(model.loading)

            if filter.filtered {
                HStack {
                    Text([filter.subject,filter.kindLabel].compactMap { $0 }.joined(separator:" · ")).font(.callout)
                    Spacer()
                    Toggle("Ver todas las actividades",isOn:$showAll).toggleStyle(.switch).controlSize(.small)
                }
            }
            if let error = model.error {
                Label(error, systemImage: "exclamationmark.circle").font(.caption).foregroundStyle(.orange)
            }
            if !classroomFeedback.isEmpty {
                Text(classroomFeedback).font(.caption).foregroundStyle(.secondary)
            }
            if showConnection {
                connection
            } else {
                results
            }
        }
        .padding(22).frame(width: 720, height: 560).toolSurface()
        .task(id: refreshID) { _ = await model.refresh() }
        .onDisappear { secret = ""; connectionTask?.cancel() }
    }

    private var header: some View {
        HStack(spacing: 12) {
            ToolEmblem("calendar")
            VStack(alignment: .leading, spacing: 3) {
                Text("Agenda de estudio").font(.title2.weight(.semibold))
                Text(window.label + " · hora peninsular").font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if model.loading { ProgressView().controlSize(.small) }
            Button { refreshID = UUID() } label: { Image(systemName: "arrow.clockwise") }
                .disabled(model.loading).help("Volver a consultar Notion")
            Button(showConnection ? "Volver a la agenda" : "Conectar Notion…") {
                showConnection.toggle()
                secret = ""
            }.disabled(model.loading)
            Button("Cerrar") { dismiss() }.keyboardShortcut(.cancelAction)
        }
    }

    private var connection: some View {
        VStack(alignment: .leading, spacing: 13) {
            Text("Conexión de solo lectura").font(.headline)
            Text("Crea «Jarvis Agenda» como conexión interna en Notion. Activa solo Leer contenido y añade la conexión a estas tres páginas desde el menú ⋯ de cada una.")
                .font(.callout).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 14) {
                Link("Crear conexión", destination: AgendaConfig.integrationLink)
                Link("Agenda", destination: AgendaConfig.agendaLink)
                Link("Asignaturas", destination: AgendaConfig.subjectLink)
                Link("Estado de Classroom", destination: AgendaConfig.syncLink)
            }
            SecureField("Token de la conexión interna", text: $secret).textFieldStyle(.roundedBorder)
            Text("Pega el token aquí. Jarvis lo guarda en el Llavero de tu Mac tras verificar la conexión.").font(.caption).foregroundStyle(.secondary)
            Button("Conectar y consultar") {
                let submitted = secret
                secret = ""
                connectionTask = Task {
                    if await model.refresh(newToken: submitted), !Task.isCancelled {
                        showConnection = false
                    }
                }
            }.buttonStyle(.borderedProminent).tint(cyan).foregroundStyle(.black)
                .disabled(secret.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || model.loading)
            Spacer()
        }.padding(16).frame(maxWidth: .infinity, alignment: .leading)
            .background(panel, in: RoundedRectangle(cornerRadius: 12))
    }

    private var results: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 13) {
                if let snapshot = model.snapshot {
                    let fetchedAt = AgendaDates.parse(snapshot.fetchedAt).map { AgendaDates.display($0, template: "d MMM HH:mm") }
                    Text((model.live ? "Notion en directo" : "Copia local de Notion") + (fetchedAt.map { " · consultada " + $0 } ?? ""))
                        .font(.caption).foregroundStyle(.secondary)
                    if !model.configured {
                        Text("Conecta Notion para consultar cambios desde Jarvis.").font(.caption).foregroundStyle(.secondary)
                    }
                    if let sync = snapshot.sync {
                        let notice = sync.notice(now: Date())
                        Label(notice.0, systemImage: notice.1 ? "exclamationmark.triangle" : "checkmark.circle")
                            .font(.caption).foregroundStyle(notice.1 ? .orange : .secondary)
                    } else {
                        Label("Estado de sincronización de Classroom no disponible.", systemImage: "exclamationmark.circle")
                            .font(.caption).foregroundStyle(.orange)
                    }
                    if snapshot.covers(window) {
                        let items = snapshot.items(in: window).filter { showAll || filter.includes($0) }
                        if items.isEmpty {
                            Text("No hay coincidencias con fecha para esta consulta en la Agenda seleccionada.")
                                .font(.callout).foregroundStyle(.secondary)
                        }
                        ForEach(items) { item in row(item) }
                    } else {
                        Text("La copia local no cubre este periodo. Actualiza con Notion conectado.")
                            .font(.callout).foregroundStyle(.orange)
                    }
                    let undated = snapshot.undated.filter { showAll || filter.includes($0) }
                    if !undated.isEmpty {
                        DisclosureGroup("Sin fecha · \(undated.count) para revisar", isExpanded: $showUndated) {
                            VStack(alignment: .leading, spacing: 7) {
                                Text("Estas actividades no se pueden asignar a una semana. Un estado por revisar no indica que falte entregar la tarea.")
                                    .font(.caption).foregroundStyle(.secondary)
                                ForEach(undated) { item in row(item) }
                            }.padding(.top, 8)
                        }
                    }
                } else if model.loading {
                    Text("Consultando la agenda…").foregroundStyle(.secondary)
                } else {
                    Text("Conecta Notion para consultar la agenda.").foregroundStyle(.secondary)
                }
                Link("Abrir Agenda en Notion", destination: AgendaConfig.agendaLink).font(.caption)
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func row(_ item: AgendaItem) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top) {
                Text(verbatim: item.title).font(.callout.weight(.semibold))
                Spacer()
                Link("Notion", destination: item.notionURL).font(.caption)
                if let url = item.classroomURL {
                    Button("Classroom") {
                        classroomFeedback = SchoolClassroom.open(url)
                    }.buttonStyle(.link).font(.caption)
                }
            }
            let when = item.date.map { AgendaDates.display($0, template: item.timed ? "EEE d MMM HH:mm" : "EEE d MMM") }
            let details = [Optional(item.kind), item.subject ?? "Asignatura sin identificar", when, Optional(item.statusLabel)]
                .compactMap { $0 }.joined(separator: " · ")
            Text(verbatim: details).font(.caption).foregroundStyle(.secondary)
        }.padding(10).background(panel, in: RoundedRectangle(cornerRadius: 8))
    }
}

