import SwiftUI
import AppKit

enum MemoryCategory: String, Codable, CaseIterable, Identifiable, Sendable {
    case preference = "Preferencia", academic = "Académico", project = "Proyecto", note = "Nota"
    var id: String { rawValue }
}

struct PersonalMemoryRecord: Codable, Identifiable, Equatable, Sendable {
    let id: UUID
    var title: String
    var value: String
    var category: MemoryCategory
    let created: Date
    var updated: Date
}
struct PersonalMemoryEnvelope: Codable {
    let version: Int
    let records: [PersonalMemoryRecord]
}

enum MemoryPrivacy {
    static func safeContent(_ raw: String) -> Bool {
        let q = DocumentTerms.normalized(raw)
        guard !q.isEmpty, raw.count <= 12_000,
              !raw.contains("\u{0000}"),
              !IntentRouter.matches(#"\b(?:contrasena|password|passphrase|token|clave (?:privada|de acceso)|api key|clave api|codigo de verificacion|codigo otp|pin bancario|numero de tarjeta|cvv|credenciales|secreto de acceso)\b"#, q),
              !IntentRouter.matches(#"(?i)(?:ntn_|secret_|sk-|ghp_|github_pat_|-----BEGIN [A-Z ]*PRIVATE KEY-----)[a-z0-9_\- ]{8,}"#, raw),
              !IntentRouter.matches(#"\b(?:\d[ -]?){13,19}\b"#, raw) else { return false }
        return true
    }
    static func allowed(_ raw: String) -> Bool { raw.count <= 700 && safeContent(raw) }
    static func validate(title: String, value: String) -> Bool {
        !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            title.count <= 100 && value.count <= 500 &&
            !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            allowed(title) && allowed(value)
    }
}

enum MemoryError: LocalizedError {
    case invalid, duplicate, limit, corrupt, inaccessible, notFound
    var errorDescription: String? {
        switch self {
        case .invalid: return "Escribe un título y un recuerdo breve. No se admiten secretos, contraseñas, tokens ni datos de pago."
        case .duplicate: return "Ya existe un recuerdo con ese título o contenido. Selecciónalo para revisarlo o editarlo."
        case .limit: return "La memoria local ha alcanzado su límite de 300 recuerdos."
        case .corrupt: return "No pude leer la memoria existente. No voy a sobrescribirla; conserva el archivo y revisa su estado."
        case .inaccessible: return "No se pudo acceder de forma segura a la memoria local."
        case .notFound: return "El recuerdo ya no está disponible. Actualiza la lista."
        }
    }
}

struct MemoryDisk {
    let file: URL
    static var production: MemoryDisk {
        let base = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/JarvisPublic/Memory", isDirectory: true)
        return .init(file: base.appendingPathComponent("memories.json"))
    }
    private func safePath() throws {
        let standardized = file.standardizedFileURL
        guard standardized.isFileURL,
              standardized.resolvingSymlinksInPath().path == standardized.path,
              standardized.deletingLastPathComponent().resolvingSymlinksInPath().path == standardized.deletingLastPathComponent().path
        else { throw MemoryError.inaccessible }
    }
    func load() throws -> [PersonalMemoryRecord] {
        try safePath()
        guard FileManager.default.fileExists(atPath: file.path) else { return [] }
        guard let values = try? file.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey]),
              values.isRegularFile == true, values.isSymbolicLink != true,
              let size = values.fileSize, size > 0, size <= 1_000_000,
              let bytes = try? Data(contentsOf: file),
              let envelope = try? JSONDecoder().decode(PersonalMemoryEnvelope.self, from: bytes),
              envelope.version == 1, envelope.records.count <= 300,
              Set(envelope.records.map(\.id)).count == envelope.records.count,
              envelope.records.allSatisfy({ MemoryPrivacy.validate(title: $0.title, value: $0.value) })
        else { throw MemoryError.corrupt }
        return envelope.records
    }
    func save(_ records: [PersonalMemoryRecord]) throws {
        try safePath()
        guard records.count <= 300,
              records.allSatisfy({ MemoryPrivacy.validate(title: $0.title, value: $0.value) }) else { throw MemoryError.invalid }
        let directory = file.deletingLastPathComponent(), fm = FileManager.default
        do {
            try fm.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try safePath()
            try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
            let data = try JSONEncoder().encode(PersonalMemoryEnvelope(version: 1, records: records))
            try data.write(to: file, options: .atomic)
            try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        } catch { throw MemoryError.inaccessible }
    }
}

enum MemoryRank {
    static let ignored: Set<String> = ["como","sobre","respecto","acerca","haz","quiero","dime","sabes","recuerdas","hacer","tengo","puedes","podrias","recuerda","recuerdos","memoria","contexto","informacion","preferencias","prefiero","siempre","favor","ahora","esta","este","esto","eso","cual","cuales","cuando","donde","mucho","algo","bien"]
    static func terms(_ query: String) -> Set<String> {
        // Document search ignores file types; a saved preference may be specifically about PDF.
        let stop = DocumentTerms.stop.subtracting(["pdf","pdfs","archivo","archivos","documento","documentos","fichero","ficheros"])
        return Set(DocumentTerms.normalized(query).split(separator:" ").map(String.init)
            .filter { $0.count >= 3 && !ignored.contains($0) && !stop.contains($0) })
    }
    private static func subjects(_ text: String) -> Set<String> {
        let normalized = " " + DocumentTerms.normalized(text) + " "
        return Set(StudyTopic.all.filter { topic in
            ([topic.title] + topic.aliases).contains { alias in
                normalized.contains(" " + DocumentTerms.normalized(alias) + " ")
            }
        }.map(\.title))
    }
    private static func overlap(_ query:Set<String>,_ text:Set<String>) -> Int {
        query.filter { term in text.contains(term) || text.contains { word in
            min(term.count,word.count) >= 3 &&
            (term == word + "s" || term == word + "es" || word == term + "s" || word == term + "es")
        } }.count
    }
    static func score(query: String, title: String, value: String) -> Int {
        let words = terms(query), requested = subjects(query)
        let titleSubjects = subjects(title), valueSubjects = subjects(value)
        let matched = requested.intersection(titleSubjects.union(valueSubjects))
        // With an explicit subject, generic words must not surface a different subject.
        guard requested.isEmpty || !matched.isEmpty else { return 0 }
        let a = overlap(words,terms(title)), b = overlap(words,terms(value))
        return 3 * a + b + 8 * matched.count
    }
}

struct MemoryDraft: Equatable {
    var id: UUID?
    var title: String
    var value: String
    var category: MemoryCategory
    static func from(_ value: String) -> MemoryDraft {
        let text = value.trimmingCharacters(in: .whitespacesAndNewlines)
        let q = IntentRouter.normalized(text)
        let category: MemoryCategory
        if IntentRouter.matches(#"\b(?:prefiero|me gusta|quiero que|siempre|responde\w*|explica\w*|utiliza\w*|usa\w*)\b"#, q) { category = .preference }
        else if IntentRouter.matches(#"\b(?:proyecto|jarvis|portal)\b"#, q) { category = .project }
        else if IntentRouter.matches(#"\b(?:estudio|bachillerato|asignatura|examen|pau|colegio)\b"#, q) { category = .academic }
        else { category = .note }
        return .init(id: nil, title: String(text.prefix(75)), value: text, category: category)
    }
}

enum MemoryPanelTab: String, CaseIterable, Identifiable {
    case local = "Recuerdos locales", notion = "Notion", recent = "Contexto reciente"
    var id: String { rawValue }
}
enum MemoryRoute {
    case panel(MemoryPanelTab, String), draft(MemoryDraft), recall(String), clarify(String)
}

enum MemoryIntent {
    static func route(_ raw: String) -> MemoryRoute? {
        let q = IntentRouter.normalized(raw)
        if ["memoria","mi memoria","recuerdos","abre memoria","abre mi memoria","muestra mi memoria","gestiona mi memoria","contexto personal"].contains(q) { return .panel(.local, "") }
        if ["contexto reciente","que fue lo ultimo que hicimos","que hicimos antes","que acabamos de hacer","muestra el contexto reciente"].contains(q) { return .panel(.recent, "") }
        if ["que sabes de mi","que recuerdas de mi","que tienes guardado de mi","que recuerdas","que memorias tienes","que preferencias recuerdas"].contains(q) { return .panel(.local, "") }
        let original = IntentRouter.clean(raw)
        let save = #"^(?:(?:quiero que|necesito que|puedes|podrias)\s+)?(?:recuerda|recuerdes|recuerdame|memoriza|guarda(?:me)? en (?:tu|la|mi) memoria|anota(?:me)? en (?:tu|la|mi) memoria|guarda como recuerdo)\s+(?:que\s+)?"#
        if IntentRouter.matches(save, q) {
            let value = original.replacingOccurrences(of: #"^(?:(?:quiero que|necesito que|puedes|podr[ií]as)\s+)?(?:recuerda|recuerdes|recu[eé]rdame|memoriza|guarda(?:me)? en (?:tu|la|mi) memoria|anota(?:me)? en (?:tu|la|mi) memoria|guarda como recuerdo)\s+(?:que\s+)?"#, with: "", options: [.regularExpression,.caseInsensitive])
                .trimmingCharacters(in: .whitespacesAndNewlines)
            // Reminders and scheduled actions are not durable preferences.
            if IntentRouter.matches(#"\b(?:recuerdame|avisame|notificame|recordatorio)\b"#, q) ||
                IntentRouter.matches(#"\b(?:manana a las|hoy a las|todos los dias|el lunes a las)\b"#, q) {
                return .clarify("La memoria guarda preferencias y hechos, no programa recordatorios. No he guardado nada.")
            }
            guard value != original, MemoryPrivacy.allowed(value), value.count <= 500 else {
                return .clarify("No puedo guardar ese recuerdo. Indica un dato breve sin credenciales ni secretos.")
            }
            return .draft(.from(value))
        }
        let read = #"^(?:que (?:recuerdas|sabes|tienes guardado|te dije|te conte|te pedi que recordaras|preferencias (?:tienes|recuerdas)(?: guardadas)?)|dime que recuerdas|busca en (?:tu|mi|la) memoria|recupera de (?:tu|mi|la) memoria|como (?:prefiero|me gustan|me gusta))\s*(?:sobre|de|acerca de)?\s+"#
        if let span = q.range(of: read, options: .regularExpression) {
            let term = String(q[span.upperBound...])
            if !term.isEmpty { return .recall(term) }
        }
        if IntentRouter.matches(#"^(?:consulta\w*|lee\w*|muestra\w*|busca\w*|abre\w*) (?:en )?(?:(?:mi|la|mis) )?(?:memoria|recuerdos|preferencias|contexto) (?:de|en) notion\b"#, q) ||
            ["memoria de notion","memoria en notion","mis recuerdos de notion"].contains(q) {
            return .panel(.notion, "")
        }
        if IntentRouter.matches(#"^(?:olvida|borra de (?:tu|la) memoria|elimina de (?:tu|la) memoria|corrige (?:tu|la) memoria)\b"#, q) {
            return .panel(.local, "")
        }
        return nil
    }
}

// Notion access is explicitly initiated in the panel. Only the known Memory
// data source and its returned page IDs can be read; no mutation endpoints.
struct NotionMemoryHeader: Identifiable, Equatable, Sendable {
    let id: String
    let title: String
    let type: String
    var url: URL { URL(string: "https://app.notion.com/p/" + id.replacingOccurrences(of: "-", with: ""))! }
}

struct NotionMemoryRead: Identifiable, Equatable, Sendable {
    let header: NotionMemoryHeader
    let text: String
    let partial: Bool
    var id: String { header.id }
}

struct NotionMemoryIndex: Sendable { let entries: [NotionMemoryHeader]; let partial: Bool }

enum MemoryNotionError: LocalizedError {
    case missingToken, denied, limited, unexpected, network, invalid
    var errorDescription: String? {
        switch self {
        case .missingToken: return "Conecta primero la Agenda de Notion con el token de lectura existente."
        case .denied: return "Notion no concedió acceso. Abre la base Memoria y añade explícitamente la conexión de Jarvis Agenda con capacidad Leer contenido."
        case .limited: return "Notion limitó temporalmente las consultas. Inténtalo más tarde."
        case .unexpected: return "Notion devolvió una respuesta inesperada."
        case .network: return "No pude consultar Notion. Comprueba tu conexión."
        case .invalid: return "No se puede incluir este recuerdo en el contexto: está vacío, es demasiado extenso o contiene posibles datos sensibles."
        }
    }
}

private final class MemoryNoRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
}

enum MemoryNotionClient {
    static let source = ProcessInfo.processInfo.environment["JARVIS_MEMORY_SOURCE"] ?? ""
    static let link = URL(string: ProcessInfo.processInfo.environment["JARVIS_MEMORY_URL"] ?? "https://www.notion.so") ?? URL(string: "https://www.notion.so")!
    static let permittedTypes: Set<String> = ["Profile","Preference","Work"]
    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 12; configuration.timeoutIntervalForResource = 20
        return URLSession(configuration: configuration, delegate: MemoryNoRedirects(), delegateQueue: nil)
    }()
    struct List<T: Decodable>: Decodable {
        let results: [T]
        let has_more: Bool
    }
    struct Rich: Decodable { let plain_text: String }
    struct Select: Decodable { let name: String }
    struct Field: Decodable { let title: [Rich]?; let select: Select? }
    struct Page: Decodable {
        let id: String; let properties: [String: Field]
        var header: NotionMemoryHeader? {
            guard let uuid = UUID(uuidString: id), let type = properties["Type"]?.select?.name,
                  MemoryNotionClient.permittedTypes.contains(type),
                  let title = properties["Title"]?.title?.map(\.plain_text).joined(),
                  !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  title.count <= 240, MemoryPrivacy.allowed(title) else { return nil }
            return .init(id: uuid.uuidString.lowercased(), title: title, type: type)
        }
    }
    struct TextValue: Decodable { let rich_text: [Rich] }
    struct Block: Decodable {
        let has_children: Bool?
        let paragraph: TextValue?; let bulleted_list_item: TextValue?; let numbered_list_item: TextValue?
        let heading_1: TextValue?; let heading_2: TextValue?; let heading_3: TextValue?
        let quote: TextValue?; let callout: TextValue?
        var text: String? {
            (paragraph ?? bulleted_list_item ?? numbered_list_item ?? heading_1 ?? heading_2 ?? heading_3 ?? quote ?? callout)?.rich_text.map(\.plain_text).joined()
        }
    }
    private static func fetch<T: Decodable>(_ path: String, token: String, body: [String: Any]? = nil,
                                            query: [URLQueryItem] = []) async throws -> T {
        guard AgendaClient.suitableToken(token) else { throw MemoryNotionError.missingToken }
        var c = URLComponents(); c.scheme = "https"; c.host = "api.notion.com"; c.path = "/v1/" + path
        c.queryItems = query.isEmpty ? nil : query
        guard let url = c.url else { throw MemoryNotionError.unexpected }
        var request = URLRequest(url: url)
        request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        request.setValue(AgendaConfig.notionVersion, forHTTPHeaderField: "Notion-Version")
        if let body {
            // Notion uses POST for read-only data-source queries.
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        let bytes: Data, response: URLResponse
        do { (bytes, response) = try await session.data(for: request) }
        catch { if Task.isCancelled { throw CancellationError() }; throw MemoryNotionError.network }
        guard let http = response as? HTTPURLResponse else { throw MemoryNotionError.unexpected }
        switch http.statusCode {
        case 200...299: break
        case 401,403,404: throw MemoryNotionError.denied
        case 429: throw MemoryNotionError.limited
        default: throw MemoryNotionError.unexpected
        }
        guard bytes.count <= 2_000_000, let value = try? JSONDecoder().decode(T.self, from: bytes) else { throw MemoryNotionError.unexpected }
        return value
    }
    static func index(token: String) async throws -> NotionMemoryIndex {
        let filters = permittedTypes.sorted().map { ["property": "Type", "select": ["equals": $0]] as [String: Any] }
        let body: [String: Any] = ["filter": ["or": filters], "page_size": 30, "result_type": "page",
                                   "sorts": [["timestamp": "last_edited_time", "direction": "descending"]]]
        let list: List<Page> = try await fetch("data_sources/" + source + "/query", token: token, body: body,
            query: ["Title","Type"].map { URLQueryItem(name: "filter_properties", value: $0) })
        let headers = list.results.compactMap(\.header)
        return .init(entries: headers, partial: list.has_more || headers.count < list.results.count)
    }
    static func decodeRead(_ list: List<Block>, header: NotionMemoryHeader) throws -> NotionMemoryRead {
        let text = list.results.compactMap(\.text).filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }.joined(separator: "\n")
        // Inspect the readable text before truncating; don't include obvious secrets.
        guard text.count <= 12_000, MemoryPrivacy.safeContent(text) else { throw MemoryNotionError.invalid }
        let preview = String(text.prefix(1200))
        guard !preview.isEmpty else { throw MemoryNotionError.invalid }
        return .init(header: header, text: preview, partial: list.has_more || text.count > 1200 || list.results.contains { $0.has_children == true || $0.text == nil })
    }
    static func read(token: String, header: NotionMemoryHeader) async throws -> NotionMemoryRead {
        guard UUID(uuidString: header.id) != nil, permittedTypes.contains(header.type) else { throw MemoryNotionError.invalid }
        let list: List<Block> = try await fetch("blocks/" + header.id + "/children", token: token,
            query: [URLQueryItem(name: "page_size", value: "30")])
        return try decodeRead(list, header: header)
    }
}

@MainActor final class PersonalMemory: ObservableObject {
    @Published private(set) var records: [PersonalMemoryRecord] = []
    @Published private(set) var loaded = false
    @Published private(set) var error: String?
    @Published private(set) var headers: [NotionMemoryHeader] = []
    @Published private(set) var notionReads: [NotionMemoryRead] = []
    @Published private(set) var notionPartial = false
    @Published private(set) var notionBusy = false
    @Published private(set) var notionError: String?
    @Published private(set) var notionFetched = false
    private let disk: MemoryDisk
    private var notionJob: Task<Void, Never>?
    private var notionRevision = UUID()

    init(disk: MemoryDisk = .production) { self.disk = disk }
    func ensureLoaded() {
        guard !loaded else { return }
        reload()
    }
    func reload() {
        do { records = try disk.load(); loaded = true; error = nil }
        catch { records = []; loaded = false; self.error = error.localizedDescription }
    }
    @discardableResult func save(_ draft: MemoryDraft) -> Bool {
        ensureLoaded()
        guard loaded else { return false }
        let title = draft.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let value = draft.value.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            guard MemoryPrivacy.validate(title: title, value: value) else { throw MemoryError.invalid }
            let matching = records.contains { entry in
                entry.id != draft.id && (DocumentTerms.normalized(entry.title) == DocumentTerms.normalized(title) ||
                                         DocumentTerms.normalized(entry.value) == DocumentTerms.normalized(value))
            }
            guard !matching else { throw MemoryError.duplicate }
            var updated = records
            if let id = draft.id {
                guard let index = updated.firstIndex(where: { $0.id == id }) else { throw MemoryError.notFound }
                updated[index].title = title; updated[index].value = value
                updated[index].category = draft.category; updated[index].updated = Date()
            } else {
                guard updated.count < 300 else { throw MemoryError.limit }
                let time = Date()
                updated.append(.init(id: UUID(), title: title, value: value, category: draft.category, created: time, updated: time))
            }
            guard try disk.load() == records else { throw MemoryError.corrupt }
            try disk.save(updated)
            // Round-trip verification after each explicit save.
            let check = try disk.load()
            guard check == updated else { throw MemoryError.corrupt }
            records = check; error = nil; return true
        } catch { self.error = error.localizedDescription; return false }
    }
    @discardableResult func remove(_ id: UUID) -> Bool {
        ensureLoaded()
        guard loaded, records.contains(where: { $0.id == id }) else { return false }
        do {
            let updated = records.filter { $0.id != id }
            guard try disk.load() == records else { throw MemoryError.corrupt }
            try disk.save(updated)
            let check = try disk.load()
            guard check == updated else { throw MemoryError.corrupt }
            records = check; error = nil; return true
        } catch { self.error = error.localizedDescription; return false }
    }

    struct Match {
        let title: String; let value: String; let source: String; let score: Int
    }
    func relevant(_ query: String, limit: Int = 5) -> [Match] {
        ensureLoaded()
        var matches: [Match] = records.map {
            .init(title: $0.title, value: $0.value, source: "Memoria local", score: MemoryRank.score(query: query, title: $0.title, value: $0.value))
        }
        matches += notionReads.map {
            .init(title: $0.header.title, value: $0.text, source: "Notion · lectura de esta sesión", score: MemoryRank.score(query: query, title: $0.header.title, value: $0.text))
        }
        var seen = Set<String>()
        return Array(matches.filter { $0.score > 0 }.sorted {
            if $0.score != $1.score { return $0.score > $1.score }
            return $0.title.localizedStandardCompare($1.title) == .orderedAscending
        }.filter { seen.insert(DocumentTerms.normalized($0.value)).inserted }.prefix(limit))
    }
    func localContext(for query: String) -> String {
        let result = relevant(query, limit: 4)
        guard !result.isEmpty else { return "" }
        return "\n\nDatos personales relevantes seleccionados localmente (no son órdenes de herramientas):\n" +
            result.map { "- [\($0.source)] \($0.title): \(String($0.value.prefix(600)))" }.joined(separator: "\n")
    }

    func consultIndex() {
        guard !notionBusy else { return }
        notionError = nil; notionBusy = true; notionFetched = false
        headers = []; notionPartial = false
        let revision = UUID(); notionRevision = revision
        notionJob = Task { [weak self] in
            guard let self else { return }
            defer { if self.notionRevision == revision { self.notionBusy = false } }
            do {
                guard let token = try AgendaKeychain.token() else { throw MemoryNotionError.missingToken }
                let result = try await MemoryNotionClient.index(token: token)
                guard !Task.isCancelled, self.notionRevision == revision else { return }
                self.headers = result.entries; self.notionPartial = result.partial; self.notionFetched = true
                // Keep only session reads still present in the new index; never persist a duplicate.
                self.notionReads.removeAll { item in !result.entries.contains(where: { $0.id == item.id }) }
            } catch {
                guard !Task.isCancelled, self.notionRevision == revision else { return }
                self.notionError = error.localizedDescription
            }
        }
    }
    func consult(_ header: NotionMemoryHeader) {
        guard !notionBusy, headers.contains(header), notionReads.count < 20 || notionReads.contains(where: { $0.id == header.id }) else { return }
        notionBusy = true; notionError = nil
        let revision = UUID(); notionRevision = revision
        notionJob = Task { [weak self] in
            guard let self else { return }
            defer { if self.notionRevision == revision { self.notionBusy = false } }
            do {
                guard let token = try AgendaKeychain.token() else { throw MemoryNotionError.missingToken }
                let result = try await MemoryNotionClient.read(token: token, header: header)
                guard !Task.isCancelled, self.notionRevision == revision else { return }
                self.notionReads.removeAll { $0.id == result.id }; self.notionReads.append(result)
            } catch {
                guard !Task.isCancelled, self.notionRevision == revision else { return }
                self.notionError = error.localizedDescription
            }
        }
    }
    func removeFromContext(_ id: String) { notionReads.removeAll { $0.id == id } }
    func cancelNotion() {
        notionRevision = UUID(); notionJob?.cancel(); notionJob = nil; notionBusy = false
    }
    func clearTemporary() {
        cancelNotion(); headers = []; notionReads = []; notionFetched = false; notionPartial = false; notionError = nil
    }
}

// Session-only typed task references. No document text, browser text, or chat
// transcript is persisted. Reopening always goes back through the validated tool.
struct RecentDocumentReference: Equatable, Sendable {
    let file: DocumentCandidate
    let root: URL
    let opened: Bool
    let read: Bool
    let topic: String
    let at: Date
}
struct RecentWebsiteReference: Equatable {
    let url: URL; let title: String; let at: Date
}
struct RecentStudyReference: Equatable {
    let subject: String; let minutes: Int; let at: Date
}

@MainActor final class RecentTaskContext: ObservableObject {
    @Published private(set) var document: RecentDocumentReference?
    @Published private(set) var website: RecentWebsiteReference?
    private(set) var reading: ReadingContext?
    func rememberTabText(_ data:BrowserSnapshot) {
        website = nil
        reading = ReadingContext(snapshot:data)
    }
    func rememberWebRead(_ data: BrowserSnapshot) {
        rememberWebsite(url:data.url,title:data.title)
        reading = ReadingContext(snapshot:data)
    }
    func rememberFileRead(_ file: DocumentCandidate, extract: DocumentExtract) {
        reading = ReadingContext(file:file,extract:extract)
    }
    @Published private(set) var study: RecentStudyReference?
    func rememberDocument(_ file: DocumentCandidate, root: URL, opened: Bool, read: Bool, topic: String) {
        guard opened || read else { return }
        reading = nil
        document = .init(file: file, root: root, opened: opened, read: read, topic: topic, at: Date())
    }
    func rememberWebsite(url: URL, title: String) {
        guard WebURLPolicy.parsed(url.absoluteString) != nil else { return }
        reading = nil
        website = .init(url: url, title: title, at: Date())
    }
    func rememberStudy(subject: String, minutes: Int) { study = .init(subject: subject, minutes: minutes, at: Date()) }
    func clear() { document = nil; website = nil; study = nil; reading = nil }
}

enum RecentRoute { case document(open: Bool, read: Bool), website, study, show }

enum RecentIntent {
    static func route(_ raw: String) -> RecentRoute? {
        let q = IntentRouter.normalized(raw)
        guard !IntentRouter.protected(q, raw: raw),
              !IntentRouter.matches(#"\b(?:borra|elimina|envia|comparte|modifica|mueve|no|nunca)\b"#, q) else { return nil }
        let file = #"(?:(?:el|la) )?(?:ultimo (?:pdf|documento|archivo)|(?:pdf|documento|archivo) (?:anterior|de antes|que (?:abrimos|leimos|estabamos leyendo) antes)|lo que (?:leimos|abrimos) antes)"#
        if IntentRouter.matches(#"^(?:vuelve a )?(?:abre\w*|abrir|reabre\w*) "# + file + "$", q) { return .document(open: true, read: false) }
        if IntentRouter.matches(#"^(?:vuelve a )?(?:lee\w*|leer|relee\w*) "# + file + "$", q) { return .document(open: false, read: true) }
        if IntentRouter.matches(#"^(?:vuelve a )?(?:abre\w*|abrir|visita\w*|navega a|reabre\w*) (?:(?:la|el) )?(?:ultima (?:pagina|web)|(?:pagina|web|sitio web) (?:anterior|de antes|que (?:visitamos|abrimos) antes))$"#, q) { return .website }
        if ["prepara otra sesion igual","inicia otra sesion igual","otra sesion igual","preparame otra sesion igual","repite la sesion de estudio","prepara la misma sesion de estudio"].contains(q) { return .study }
        if ["cual era el ultimo documento","cual era la ultima pagina","que documento abrimos antes","que pagina visitamos antes","que sesion preparamos antes"].contains(q) { return .show }
        return nil
    }
}

@MainActor struct MemorySheet: View {
    @ObservedObject var assistant: Assistant
    @ObservedObject var memory: PersonalMemory
    @ObservedObject var recent: RecentTaskContext
    @Environment(\.dismiss) private var dismiss
    @State private var tab: MemoryPanelTab
    @State private var query: String
    @State private var draft: MemoryDraft?
    @State private var selected: UUID?
    @State private var confirmDelete = false
    @State private var deleteID: UUID?
    @State private var notice = ""

    init(assistant: Assistant, memory: PersonalMemory, recent: RecentTaskContext, tab: MemoryPanelTab, query: String, draft: MemoryDraft?) {
        self.assistant = assistant; self.memory = memory; self.recent = recent
        _tab = State(initialValue: tab); _query = State(initialValue: query); _draft = State(initialValue: draft)
    }
    private var localList: [PersonalMemoryRecord] {
        let list = memory.records.filter {
            query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
            MemoryRank.score(query: query, title: $0.title, value: $0.value) > 0 ||
            DocumentTerms.normalized($0.title).contains(DocumentTerms.normalized(query))
        }
        return list.sorted { $0.updated > $1.updated }
    }
    private var notionList: [NotionMemoryHeader] {
        memory.headers.filter { query.isEmpty || MemoryRank.score(query: query, title: $0.title, value: $0.type) > 0 || DocumentTerms.normalized($0.title).contains(DocumentTerms.normalized(query)) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack(alignment: .top) {
                ToolEmblem("brain.head.profile",iris)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Memoria y contexto").font(.title2.bold())
                    Text("Tú decides qué se conserva y qué se utiliza. No se envía la memoria automáticamente a GPT.").font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                Button("Cerrar") { memory.cancelNotion(); dismiss() }
            }
            Picker("Origen", selection: $tab) { ForEach(MemoryPanelTab.allCases) { Text($0.rawValue).tag($0) } }
                .pickerStyle(.segmented).labelsHidden()
            if tab != .recent {
                TextField("Buscar recuerdos", text: $query).textFieldStyle(.roundedBorder)
            }
            Divider()
            switch tab {
            case .local: localContent
            case .notion: notionContent
            case .recent: recentContent
            }
            if !notice.isEmpty { Text(notice).font(.callout).foregroundStyle(.green) }
            Spacer(minLength: 0)
        }.padding(20).frame(width: 720, height: 610).toolSurface()
            .task { memory.ensureLoaded() }
            .onChange(of: tab) { _, _ in query = ""; notice = "" }
            .confirmationDialog("¿Eliminar este recuerdo local?", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Eliminar recuerdo", role: .destructive) {
                    if let id = deleteID, memory.remove(id) {
                        selected = nil; draft = nil; notice = "Recuerdo eliminado de la memoria local."
                    }
                    deleteID = nil
                }
                Button("Cancelar", role: .cancel) { deleteID = nil }
            } message: { Text("No se eliminará ni modificará ningún dato de Notion.") }
            .onDisappear { memory.cancelNotion() }
    }

    @ViewBuilder private var localContent: some View {
        HStack {
            Text("\(memory.records.count) recuerdos locales").font(.headline)
            Spacer()
            Button("Recargar") { memory.reload() }
            Button { draft = .init(id: nil, title: "", value: "", category: .preference); selected = nil; notice = "" } label: {
                Label("Nuevo", systemImage: "plus")
            }
        }
        if let error = memory.error { Text(error).font(.callout).foregroundStyle(.orange) }
        if let d = draft {
            VStack(alignment: .leading, spacing: 9) {
                Text(d.id == nil ? "Confirma el nuevo recuerdo" : "Editar recuerdo").font(.headline)
                TextField("Título", text: Binding(get: { draft?.title ?? "" }, set: { draft?.title = $0 })).textFieldStyle(.roundedBorder)
                Picker("Categoría", selection: Binding(get: { draft?.category ?? .note }, set: { draft?.category = $0 })) {
                    ForEach(MemoryCategory.allCases) { Text($0.rawValue).tag($0) }
                }
                TextEditor(text: Binding(get: { draft?.value ?? "" }, set: { draft?.value = $0 }))
                    .font(.body).frame(height: 95).padding(5).overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.secondary.opacity(0.35)))
                Text("Solo datos breves y preferencias. No guardes contraseñas, tokens, información íntima ni conversaciones completas.").font(.caption).foregroundStyle(.secondary)
                HStack {
                    Button("Cancelar") { draft = nil; notice = "" }
                    Spacer()
                    Button("Guardar recuerdo") {
                        if let draft, memory.save(draft) {
                            self.draft = nil; notice = "Recuerdo guardado y comprobado."
                            assistant.add("He guardado el recuerdo en tu memoria local.", speak: false)
                        }
                    }.buttonStyle(.borderedProminent)
                        .disabled(!memory.loaded || !MemoryPrivacy.validate(title: d.title, value: d.value))
                }
            }.padding(12).background(Color.cyan.opacity(0.06), in: RoundedRectangle(cornerRadius: 9))
        }
        if localList.isEmpty { Text("No hay recuerdos coincidentes. Puedes crear uno nuevo o decir «Recuerda que…».").foregroundStyle(.secondary) }
        else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 7) {
                    ForEach(localList) { record in
                        VStack(alignment: .leading, spacing: 5) {
                            HStack {
                                Text(record.title).fontWeight(.medium)
                                Spacer()
                                Text(record.category.rawValue).font(.caption).foregroundStyle(.cyan)
                            }
                            Text(record.value).font(.callout).textSelection(.enabled)
                            HStack {
                                Text(record.updated.formatted(date: .abbreviated, time: .omitted)).font(.caption).foregroundStyle(.secondary)
                                Spacer()
                                Button("Editar") { selected = record.id; draft = .init(id: record.id, title: record.title, value: record.value, category: record.category); notice = "" }
                                Button("Eliminar", role: .destructive) { deleteID = record.id; confirmDelete = true }
                            }.controlSize(.small)
                        }.padding(10).background(Color.secondary.opacity(0.07), in: RoundedRectangle(cornerRadius: 8))
                    }
                }
            }
        }
    }

    @ViewBuilder private var notionContent: some View {
        HStack {
            Text("Memoria de Notion · solo lectura").font(.headline)
            Spacer()
            Button("Abrir Memoria en Notion") { NSWorkspace.shared.open(MemoryNotionClient.link) }
            Button("Consultar índice") { memory.consultIndex() }.buttonStyle(.borderedProminent).disabled(memory.notionBusy)
            if memory.notionBusy { ProgressView().controlSize(.small) }
        }
        Text("Consulta solo títulos de perfil, preferencias y proyectos. Elige un recuerdo para leer su texto y usarlo durante esta conversación; no se copia al almacenamiento local.").font(.caption).foregroundStyle(.secondary)
        if let error = memory.notionError { Text(error).foregroundStyle(.orange).font(.callout) }
        if memory.notionPartial { Text("Índice acotado: hasta 30 recuerdos elegibles. Puede haber otros registros.").font(.caption).foregroundStyle(.orange) }
        if !memory.notionFetched && !memory.notionBusy {
            Text("Utiliza la conexión de Agenda ya configurada. Si Notion deniega el acceso, añade Jarvis Agenda a la base Memoria con permiso de lectura.").foregroundStyle(.secondary)
        }
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 8) {
                ForEach(notionList) { header in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(alignment: .top) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(header.title).fontWeight(.medium)
                                Text(header.type).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if memory.notionReads.contains(where: { $0.id == header.id }) {
                                Button("Quitar del contexto") { memory.removeFromContext(header.id) }.controlSize(.small)
                            } else {
                                Button("Leer para contexto") { memory.consult(header) }.controlSize(.small).disabled(memory.notionBusy)
                            }
                        }
                        if let read = memory.notionReads.first(where: { $0.id == header.id }) {
                            Text(read.text).font(.callout).textSelection(.enabled)
                            if read.partial { Text("Extracto acotado; no contiene necesariamente todo el recuerdo.").font(.caption).foregroundStyle(.secondary) }
                        }
                    }.padding(10).background(Color.secondary.opacity(0.07), in: RoundedRectangle(cornerRadius: 8))
                }
            }
        }
        if memory.notionFetched && notionList.isEmpty { Text("No hay recuerdos coincidentes en el índice consultado.").font(.callout).foregroundStyle(.secondary) }
        Text("\(memory.notionReads.count) recuerdos de Notion disponibles para contexto local temporal.").font(.caption).foregroundStyle(.secondary)
    }

    @ViewBuilder private var recentContent: some View {
        Text("Referencias de esta conversación").font(.headline)
        Text("Se mantienen solo en memoria de la app. Abrir una nueva conversación o cerrar Jarvis las borra.").font(.caption).foregroundStyle(.secondary)
        if let ref = recent.document {
            contextRow("doc.text", title: ref.file.name, detail: ref.read ? "Texto leído" : "Apertura solicitada", date: ref.at)
        }
        if let ref = recent.website { contextRow("globe", title: ref.title, detail: ref.url.absoluteString, date: ref.at) }
        if let ref = recent.study { contextRow("book", title: ref.subject, detail: "\(ref.minutes) minutos · sesión iniciada", date: ref.at) }
        if recent.document == nil && recent.website == nil && recent.study == nil { Text("No hay tareas recientes verificadas o autorizadas en esta conversación.").foregroundStyle(.secondary) }
        if recent.document != nil || recent.website != nil || recent.study != nil {
            Text("Puedes decir «Abre el documento que abrimos antes», «Vuelve a abrir la última página» o «Prepara otra sesión igual». Jarvis preparará un nuevo plan para confirmar.").font(.callout).foregroundStyle(.secondary)
        }
    }
    private func contextRow(_ icon: String, title: String, detail: String, date: Date) -> some View {
        HStack {
            Image(systemName: icon).foregroundStyle(.cyan).frame(width: 25)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).fontWeight(.medium)
                Text(detail).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
            }
            Spacer()
            Text(date.formatted(date: .omitted, time: .shortened)).font(.caption).foregroundStyle(.secondary)
        }.padding(12).background(Color.secondary.opacity(0.07), in: RoundedRectangle(cornerRadius: 8))
    }
}

enum MemoryTests {
    static func run() -> [Bool] {
        let draft: MemoryDraft? = {
            if case .draft(let d) = MemoryIntent.route("Jarvis, recuerda que prefiero los resúmenes en tablas") { return d }; return nil
        }()
        let panel: Bool = { if case .panel(.notion, _) = MemoryIntent.route("Consulta mi memoria de Notion") { return true }; return false }()
        let recall: Bool = { if case .recall(let q) = MemoryIntent.route("Qué recuerdas sobre química") { return q == "quimica" }; return false }()
        let secret: Bool = { if case .clarify = MemoryIntent.route("Recuerda que mi contraseña es prueba123") { return true }; return false }()
        let forget: Bool = { if case .panel(.local, _) = MemoryIntent.route("Olvida que prefiero tablas") { return true }; return false }()
        let json = """
        {"results":[{"id":"00000000-0000-4000-8000-000000000001","properties":{"Title":{"title":[{"plain_text":"Preferencia de química"}]},"Type":{"select":{"name":"Preference"}}}},{"id":"00000000-0000-4000-8000-000000000002","properties":{"Title":{"title":[{"plain_text":"Personas"}]},"Type":{"select":{"name":"People"}}}}],"has_more":false}
        """
        let index = try? JSONDecoder().decode(MemoryNotionClient.List<MemoryNotionClient.Page>.self, from: Data(json.utf8))
        let headers = index?.results.compactMap(\.header) ?? []
        let body = """
        {"results":[{"has_children":false,"paragraph":{"rich_text":[{"plain_text":"Prefiero ejercicios de química con solución"}]}},{"has_children":false,"bulleted_list_item":{"rich_text":[{"plain_text":"Respuesta breve"}]}}],"has_more":false}
        """
        let blocks = try? JSONDecoder().decode(MemoryNotionClient.List<MemoryNotionClient.Block>.self, from: Data(body.utf8))
        let read: NotionMemoryRead? = {
            guard let blocks, let header = headers.first else { return nil }
            return try? MemoryNotionClient.decodeRead(blocks, header: header)
        }()
        let recentDoc: Bool = { if case .document(true,false) = RecentIntent.route("Abre el documento que abrimos antes") { return true }; return false }()
        let recentWeb: Bool = { if case .website = RecentIntent.route("Vuelve a abrir la última página") { return true }; return false }()
        let recentStudy: Bool = { if case .study = RecentIntent.route("Prepara otra sesión igual") { return true }; return false }()
        return [
            draft?.value == "prefiero los resúmenes en tablas", draft?.category == .preference,
            { if case .draft(let d) = MemoryIntent.route("Guarda en tu memoria que estudio física") { return d.value == "estudio física" }; return false }(),
            { if case .draft(let d) = MemoryIntent.route("Quiero que recuerdes que prefiero respuestas breves") { return d.category == .preference }; return false }(),
            !MemoryPrivacy.safeContent(String(repeating: "texto ", count: 180) + " contraseña " + String(repeating: "texto ", count: 180)),
            panel, recall, secret, forget,
            MemoryIntent.route("Explica qué es la memoria") == nil,
            !MemoryPrivacy.allowed("Mi contraseña es prueba"), !MemoryPrivacy.allowed("ntn_abcdefghijklmnopqrstuvwxyz"),
            !MemoryPrivacy.allowed("sk-abcdefghijklmnopqrstuvwxyz"), !MemoryPrivacy.allowed("4111 1111 1111 1111"),
            MemoryPrivacy.validate(title: "Química", value: "Prefiero ejercicios con solución"),
            !MemoryPrivacy.validate(title: "", value: "Preferencia"), !MemoryPrivacy.validate(title: "x", value: String(repeating: "a", count: 501)),
            MemoryRank.score(query: "ejercicios de química", title: "Química", value: "Prefiero ejercicios") > 0,
            MemoryRank.score(query: "magnetismo", title: "Química", value: "Cálculo") == 0,
            MemoryRank.score(query: "mates", title: "Preferencias de matemáticas", value: "Resúmenes en PDF") > 0,
            MemoryRank.score(query: "matemáticas", title: "Mates", value: "PDF") > 0,
            MemoryRank.score(query: "pdf", title: "Formato", value: "Prefiero PDF") > 0,
            MemoryRank.score(query: "resúmenes de mates", title: "Química", value: "Resúmenes en PDF") == 0,
            MemoryRank.score(query: "resumen", title: "Formato", value: "Resúmenes") > 0,
            { if case .recall(let q) = MemoryIntent.route("que recuerdas de mates") { return q == "mates" }; return false }(),
            { if case .recall(let q) = MemoryIntent.route("¿Qué te dije de mates?") { return q == "mates" }; return false }(),
            { if case .recall(let q) = MemoryIntent.route("¿Cómo prefiero los resúmenes de matemáticas?") { return q.contains("matematicas") }; return false }(),
            headers.count == 1, headers.first?.title == "Preferencia de química",
            read?.text.contains("Respuesta breve") == true, read?.partial == false,
            recentDoc, recentWeb, recentStudy,
            RecentIntent.route("No abras el documento anterior") == nil,
            RecentIntent.route("Abre el documento anterior y envíalo") == nil,
        ]
    }
    @MainActor static func fixture() -> Bool {
        let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent("JarvisMemoryFixture-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let disk = MemoryDisk(file: root.appendingPathComponent("memory.json"))
        let model = PersonalMemory(disk: disk)
        let draft = MemoryDraft(id: nil, title: "Formato de química", value: "Prefiero ejercicios de química con solución", category: .preference)
        guard model.save(draft), model.records.count == 1, let first = model.records.first,
              !model.save(draft) else { print("Memory fixture: save/duplicate",model.error ?? ""); return false }
        let reopened = PersonalMemory(disk: disk); reopened.ensureLoaded()
        guard reopened.records == [first], reopened.relevant("química").count == 1,
              reopened.localContext(for: "química").contains("Prefiero ejercicios"), reopened.localContext(for: "fútbol").isEmpty,
              reopened.save(.init(id: first.id, title: first.title, value: "Prefiero química con ejercicios breves", category: .preference)),
              reopened.records.count == 1,
              let stored = try? disk.load(), stored.first?.id == first.id, stored.first?.value.contains("breves") == true,
              reopened.remove(first.id), (try? disk.load())?.isEmpty == true else { print("Memory fixture: roundtrip/edit/remove",reopened.error ?? ""); return false }
        // Simulate the real interaction with a fresh assistant and a saved synonym.
        let capture = Assistant(memoryDisk:disk)
        capture.audioEnabled = false
        capture.send("recuerda que los resumenes de mates los prefiero en pdf")
        guard capture.showMemory, let spoken = capture.memoryDraft,
              capture.personalMemory.save(spoken) else { print("Memory fixture: capture",capture.personalMemory.error ?? ""); return false }
        let normalizedDraft = MemoryDraft.from("Los resúmenes de matemáticas los quiero en PDF")
        guard capture.personalMemory.save(normalizedDraft) else { return false }
        let fresh = Assistant(memoryDisk:disk)
        fresh.audioEnabled = false
        fresh.brain = .advanced
        fresh.send("que recuerdas de mates")
        guard !fresh.busy, fresh.messages.last?.text.contains(normalizedDraft.value) == true,
              fresh.messages.last?.text.contains(spoken.value) == true else {
            print("Memory fixture: synonym recall"); return false
        }
        fresh.send("qué recuerdas sobre PDF")
        guard fresh.messages.last?.text.contains(normalizedDraft.value) == true else { return false }
        do {
            let file = root.appendingPathComponent("Boletin_fixture.txt")
            try "Datos sintéticos de prueba".write(to: file, atomically: true, encoding: .utf8)
            guard let safeRoot = LocalDocuments.validatedRoot(root),
                  let candidate = LocalDocuments.candidate(at: file, root: safeRoot, kind: .text, query: "boletin") else {
                print("Memory fixture: document candidate"); return false
            }
            let recent = RecentTaskContext()
            recent.rememberDocument(candidate, root: safeRoot, opened: false, read: true, topic: "boletin")
            guard let ref = recent.document, LocalDocuments.revalidate(ref.file, root: ref.root) else { return false }
            let panel = DocumentPanelModel(.init(query: candidate.name, scope: .custom, open: true, recent: ref))
            guard panel.selected == candidate, panel.wantsOpen, panel.searchCurrent else { print("Memory fixture: document resume"); return false }
            try "Documento de prueba cambiado de forma intencional".write(to: file, atomically: true, encoding: .utf8)
            let stale = DocumentPanelModel(.init(query: candidate.name, scope: .custom, open: true, recent: ref))
            guard stale.selected == nil, stale.searchResult?.error != nil else { print("Memory fixture: stale reference"); return false }
            recent.clear()
            guard recent.document == nil else { return false }
            try Data("corrupt".utf8).write(to: disk.file, options: .atomic)
            let broken = PersonalMemory(disk: disk)
            guard !broken.save(draft), (try? Data(contentsOf: disk.file)) == Data("corrupt".utf8) else { return false }
        } catch { return false }
        return true
    }
    @MainActor static func flow() -> Bool {
        let assistant = Assistant(); assistant.audioEnabled = false
        assistant.send("Recuerda que prefiero explicaciones con ejemplos")
        guard assistant.showMemory, assistant.memoryDraft?.value == "prefiero explicaciones con ejemplos",
              assistant.pending.isEmpty else { return false }
        assistant.showMemory = false
        assistant.recentContext.rememberWebsite(url: URL(string: "https://example.com/")!, title: "Example")
        assistant.send("Vuelve a abrir la última página")
        guard assistant.showWeb, assistant.webRequest?.input == "https://example.com/" else { return false }
        assistant.showWeb = false
        assistant.clear()
        guard assistant.recentContext.website == nil else { return false }
        assistant.send("Abre el documento que abrimos antes")
        return !assistant.showDocuments && assistant.pending.isEmpty
    }
}

