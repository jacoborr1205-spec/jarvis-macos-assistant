import SwiftUI
import AppKit
import PDFKit
import CoreText

enum DocumentSearchMode: String, CaseIterable, Identifiable, Sendable {
    case name = "Nombre", content = "Contenido"
    var id: String { rawValue }
}

enum DocumentKind: String, CaseIterable, Identifiable, Sendable {
    case all = "Documentos", pdf = "PDF", text = "Texto", office = "Office / iWork"
    var id: String { rawValue }
    static let readable: Set<String> = ["pdf", "txt", "md"]
    static let officeTypes: Set<String> = ["docx", "xlsx", "pptx", "pages", "numbers", "key", "rtf"]
    func accepts(_ ext: String) -> Bool {
        switch self {
        case .all: return Self.readable.contains(ext) || Self.officeTypes.contains(ext)
        case .pdf: return ext == "pdf"
        case .text: return ["txt", "md"].contains(ext)
        case .office: return Self.officeTypes.contains(ext)
        }
    }
}

enum DocumentScope: String, CaseIterable, Identifiable, Sendable {
    case downloads = "Descargas", documents = "Documentos", desktop = "Escritorio", custom = "Otra carpeta"
    var id: String { rawValue }
    var url: URL? {
        let directory: FileManager.SearchPathDirectory
        switch self {
        case .downloads: directory = .downloadsDirectory
        case .documents: directory = .documentDirectory
        case .desktop: directory = .desktopDirectory
        case .custom: return nil
        }
        return FileManager.default.urls(for: directory, in: .userDomainMask).first
    }
}

struct DocumentRequest: Equatable, Sendable {
    var query = ""
    var kind: DocumentKind = .all
    var scope: DocumentScope = .downloads
    var mode: DocumentSearchMode = .name
    var open = false
    var read = false
    var topic = ""
    var exercises = false
    var recent: RecentDocumentReference? = nil
    var summarize = false
}

enum DocumentRoute {
    case plan(DocumentRequest), clarify(String)
}

enum DocumentTerms {
    static func normalized(_ raw: String) -> String {
        raw.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "es_ES"))
            .replacingOccurrences(of: #"[^a-z0-9]+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
    }
    static let stop: Set<String> = ["el","la","los","las","un","una","unos","unas","de","del","por","para","en","mi","mis","tu","tus","que","y","e","a","al","con","sobre","pdf","pdfs","archivo","archivos","documento","documentos","fichero","ficheros"]
    static func tokens(_ text: String) -> [String] {
        normalized(text).split(separator: " ").map(String.init).filter { !stop.contains($0) }
    }
    static func matches(_ query: String, text: String) -> Bool {
        let words = tokens(query)
        let candidate = Set(normalized(text).split(separator: " ").map(String.init))
        return words.allSatisfy { term in
            candidate.contains(term) || candidate.contains { word in
                // Allow simple Spanish singular/plural variation, but not arbitrary substrings.
                term.count >= 4 && (word == term + "s" || word == term + "es" || term == word + "s" || term == word + "es")
            }
        }
    }
    static func relatedQueries(_ topic: String, exercises: Bool) -> [String] {
        guard exercises else { return [topic] }
        // A small explicit academic vocabulary expands retrieval, not inferred answers.
        switch normalized(topic) {
        case "cinetica", "cinetica quimica": return [topic, "velocidad de reaccion", "ley de velocidad", "orden de reaccion", "velocidad inicial", "constante de velocidad"]
        case "magnetismo", "campo magnetico": return [topic, "campo magnetico", "fuerza magnetica"]
        case "termoquimica": return [topic, "entalpia", "ley de hess", "energia de enlace"]
        default: return [topic]
        }
    }
    static func score(_ query: String, name: String) -> Int {
        let q = tokens(query).joined(separator: " "), n = normalized(name)
        guard !q.isEmpty else { return 0 }
        if n == q { return 100 }
        if n.contains(q) { return 50 }
        return 20
    }
}

enum DocumentIntent {
    static func route(_ raw: String) -> DocumentRoute? {
        let q = IntentRouter.normalized(raw)
        guard !q.isEmpty, !IntentRouter.protected(q, raw: raw) else { return nil }
        if ["archivos", "buscar archivos", "busca archivos", "documentos locales", "buscador de archivos"].contains(q) {
            return .plan(DocumentRequest())
        }
        // Keep explicit web searches and direct application commands in their existing router.
        if IntentRouter.matches(#"\b(?:en google|en internet|en la web|en classroom|en notion|en drive|en google drive)\b"#, q) { return nil }
        let prefix = #"^(?:(?:puedes|podrias|me puedes|me podrias|quiero que|necesito que|me gustaria que)\s+)?(?:busca\w*|buscar|encuentra\w*|encontrar|localiza\w*|localizar|abre\w*|abrir|lee\w*|leer|muestra\w*|ensena\w*|(?:quiero|necesito) (?:buscar|encontrar|localizar|abrir|leer))\s+"#
        guard IntentRouter.matches(prefix, q) else { return nil }
        let signal = #"\b(?:pdfs?|archivos?|ficheros?|documentos?|boletines?|boletin|apuntes|presentacion(?:es)?|descargas|escritorio|carpeta|local(?:es)?)\b"#
        // "Abre Descargas"/"Abre Documentos" retain their existing folder-opening behavior.
        let firstClause = WorkflowIntent.clauses(q).first ?? q
        if let direct = Toolset.direct(firstClause), !direct.isEmpty, direct.allSatisfy({ $0.key != "search" }) { return nil }
        guard IntentRouter.matches(signal, firstClause) || IntentRouter.matches(#"\.(?:pdf|txt|md|docx|pptx|xlsx)\b"#, firstClause) else { return nil }
        let denied: DocumentRoute = .clarify("Puedo buscar, abrir y leer documentos locales. No ejecutaré una orden compuesta con pasos que no puedo validar. No he abierto ni modificado ningún archivo.")
        if IntentRouter.matches(#"\b(?:no|nunca|borra\w*|elimina\w*|envia\w*|manda\w*|comparte\w*|sube\w*|publica\w*|mueve\w*|renombra\w*|edita\w*|modifica\w*|reemplaza\w*|ejecuta\w*|instala\w*|descarga)\b"#, q) { return denied }
        // In normalized text all imperative accents have been folded.
        let parts = WorkflowIntent.clauses(q).map(IntentRouter.normalized)
        guard !parts.isEmpty, parts.count <= 4 else { return denied }
        let first = parts[0]
        let explicitOpen = IntentRouter.matches(#"^(?:(?:puedes|podrias|me puedes|me podrias|quiero que|necesito que|me gustaria que)\s+)?(?:abre\w*|abrir|(?:quiero|necesito) abrir)\b"#, first)
        let explicitRead = IntentRouter.matches(#"^(?:(?:puedes|podrias|me puedes|me podrias|quiero que|necesito que|me gustaria que)\s+)?(?:lee\w*|leer|(?:quiero|necesito) leer)\b"#, first)
        var r = DocumentRequest(open: explicitOpen, read: explicitRead)
        var target = first.replacingOccurrences(of: prefix, with: "", options: .regularExpression)
        var scopes: [DocumentScope] = []
        for (scope, pattern) in [(DocumentScope.downloads, #"\b(?:en|de|dentro de) (?:la carpeta (?:de )?|mis |mi |las )?descargas\b"#),
                                 (.documents, #"\b(?:en|de|dentro de) (?:la carpeta (?:de )?|mis |mi |los )?documentos\b"#),
                                 (.desktop, #"\b(?:en|de|dentro de) (?:el |mi )?escritorio\b"#)] {
            if IntentRouter.matches(pattern, target) {
                scopes.append(scope); target = target.replacingOccurrences(of: pattern, with: " ", options: .regularExpression)
            }
        }
        guard scopes.count <= 1 else { return .clarify("Selecciona una sola carpeta de búsqueda en el panel Archivos.") }
        if let scope = scopes.first { r.scope = scope }
        // Search by content only when the user explicitly asks for it.
        let contentPattern = #"\b(?:que (?:contenga\w*|incluya\w*|mencione\w*|hable\w* de)|con (?:el texto|la palabra|la frase)|por contenido(?: de| sobre)?|cuyo contenido (?:incluya|contenga))\s+"#
        if let match = target.range(of: contentPattern, options: .regularExpression) {
            let before = String(target[..<match.lowerBound])
            let after = String(target[match.upperBound...]).trimmingCharacters(in: .whitespaces)
            guard !DocumentTerms.tokens(after).isEmpty else { return .clarify("¿Qué palabra o tema quieres buscar dentro de los documentos?") }
            r.mode = .content
            r.query = after
            target = before
        }
        if IntentRouter.matches(#"\bpdfs?\b|\.pdf\b"#, target) { r.kind = .pdf }
        else if IntentRouter.matches(#"\b(?:txt|md|texto)\b"#, target) { r.kind = .text }
        else if IntentRouter.matches(#"\b(?:docx|pptx|xlsx|presentacion(?:es)?|word|powerpoint)\b"#, target) { r.kind = .office }
        if r.mode == .name {
            // "un PDF sobre X" expresses a topic; use filename first and let the user
            // explicitly switch to content if necessary.
            target = target.replacingOccurrences(of: #"^(?:en mi mac |en el mac |en mis archivos )?"#, with: "", options: .regularExpression)
            target = target.replacingOccurrences(of: #"\b(?:en mi mac|en el mac|en mis archivos|en local|por nombre)\b"#, with: "", options: .regularExpression)
            target = target.replacingOccurrences(of: #"\.(?:pdf|txt|md|docx|pptx|xlsx)\b"#, with: "", options: .regularExpression)
            target = target.replacingOccurrences(of: #"^\s*(?:(?:el|la|los|las|un|una|mis|mi|unos|unas)\s+)*(?:(?:archivo|fichero|documento|pdf|pdfs|documentos|archivos|ficheros)\s*)?(?:(?:de|del|sobre|llamado|titulado|con nombre)\s+)*"#, with: "", options: .regularExpression)
            r.query = target.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ",?¿!¡;")))
        }
        for clause in parts.dropFirst() {
            if IntentRouter.matches(#"^(?:abrelo|abrela|abre el (?:archivo|documento|pdf)|abre ese (?:archivo|documento|pdf)|abremelo|abrelo en vista previa)$"#, clause) {
                r.open = true
            } else if IntentRouter.matches(#"^(?:leelo|leela|lee el (?:archivo|documento|pdf)|lee su contenido|muestra su contenido|revisa su contenido)$"#, clause) {
                r.read = true
            } else if let span = clause.range(of: #"^(?:(?:dime|muestra\w*|indica\w*|busca\w*|encuentra\w*) (?:que |los |las |todos los )?(?:(?:ejercicios|problemas|preguntas)(?: hay| tiene| contiene)? (?:sobre|de)|(?:fragmentos|paginas|apartados)(?: hay| tiene| contiene)? (?:sobre|de)|(?:en que paginas(?: habla| aparece)?|donde (?:habla|aparece)) (?:de|sobre)|(?:dentro del (?:pdf|archivo|documento)))|(?:busca\w*|localiza\w*) (?:en (?:el|ese) (?:pdf|archivo|documento)|dentro))\s+"#, options: .regularExpression) {
                let topic = String(clause[span.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
                guard !DocumentTerms.tokens(topic).isEmpty, topic.count <= 180, r.topic.isEmpty else { return denied }
                r.topic = topic; r.read = true
                r.exercises = IntentRouter.matches(#"\b(?:ejercicios|problemas|preguntas)\b"#, clause)
            } else { return denied }
        }
        guard r.query.count <= 180 else { return .clarify("Indica un nombre o tema de búsqueda más breve.") }
        if r.read && r.kind == .office {
            return .clarify("Puedo localizar y abrir ese tipo de archivo, pero todavía solo puedo extraer texto de PDF, TXT y Markdown.")
        }
        return .plan(r)
    }
}

struct DocumentCandidate: Identifiable, Equatable, Sendable {
    let url: URL
    let relativePath: String
    let size: Int
    let modified: Date?
    let score: Int
    var id: String { url.path }
    var name: String { url.lastPathComponent }
    var ext: String { url.pathExtension.lowercased() }
    var readable: Bool { DocumentKind.readable.contains(ext) }
    var sizeLabel: String { ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file) }
}

struct DocumentFragment: Identifiable, Sendable {
    let id: Int
    let page: Int?
    let text: String
    let exercise: String?
    var location: String {
        let whereText = page.map { "Página \($0) del PDF" } ?? "Texto local"
        return whereText + (exercise.map { " · \($0)" } ?? "")
    }
}

struct DocumentExtract: Sendable {
    var fragments: [DocumentFragment] = []
    var pagesRead = 0
    var totalPages = 0
    var textPages = 0
    var matches = 0
    var partial = false
    var error: String?
    var completeTextRead: Bool { error == nil && !partial && textPages == totalPages }
}

struct DocumentSearchResult: Sendable {
    var files: [DocumentCandidate] = []
    var inspected = 0
    var contentChecked = 0
    var partial = false
    var inaccessible = 0
    var error: String?
}

enum LocalDocuments {
    static let skipFolders: Set<String> = ["node_modules", "dependencies", "build", "deriveddata", "library", "applications", "caches", "private", "system"]
    static let keys: Set<URLResourceKey> = [
        .isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey, .isAliasFileKey,
        .isPackageKey, .isHiddenKey, .fileSizeKey, .contentModificationDateKey,
        .isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey
    ]

    static func contains(_ root: URL, _ file: URL) -> Bool {
        let base = root.standardizedFileURL.pathComponents, path = file.standardizedFileURL.pathComponents
        return path.count > base.count && Array(path.prefix(base.count)) == base
    }
    static func validatedRoot(_ url: URL) -> URL? {
        guard url.isFileURL else { return nil }
        let root = url.standardizedFileURL.resolvingSymlinksInPath()
        let home = FileManager.default.homeDirectoryForCurrentUser.resolvingSymlinksInPath()
        guard root.path != "/", root.path != home.path,
              !root.pathComponents.contains(where: { $0.hasPrefix(".") && $0 != "." }),
              !contains(home.appendingPathComponent("Library"), root),
              root.path != home.appendingPathComponent("Library").path,
              !["/System","/Library","/usr","/bin","/sbin","/etc"].contains(where: { root.path == $0 || root.path.hasPrefix($0 + "/") }),
              let values = try? root.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey]),
              values.isDirectory == true, values.isPackage != true
        else { return nil }
        return root
    }
    static func available(_ values: URLResourceValues) -> Bool {
        values.isUbiquitousItem != true || values.ubiquitousItemDownloadingStatus == .current || values.ubiquitousItemDownloadingStatus == .downloaded
    }
    static func candidate(at raw: URL, root: URL, kind: DocumentKind, query: String) -> DocumentCandidate? {
        let url = raw.standardizedFileURL
        guard contains(root, url), url.resolvingSymlinksInPath() == url,
              kind.accepts(url.pathExtension.lowercased()),
              let values = try? url.resourceValues(forKeys: keys),
              values.isRegularFile == true, values.isSymbolicLink != true, values.isAliasFile != true,
              values.isHidden != true, values.isPackage != true, available(values),
              let size = values.fileSize, size > 0 else { return nil }
        let relative = url.pathComponents.dropFirst(root.pathComponents.count).joined(separator: "/")
        return .init(url: url, relativePath: relative, size: size, modified: values.contentModificationDate, score: DocumentTerms.score(query, name: url.deletingPathExtension().lastPathComponent))
    }
    static func revalidate(_ file: DocumentCandidate, root: URL) -> Bool {
        guard let safeRoot = validatedRoot(root), let fresh = candidate(at: file.url, root: safeRoot, kind: .all, query: "") else { return false }
        return fresh.size == file.size && fresh.modified == file.modified && fresh.url == file.url
    }

    static func search(root raw: URL, query: String, kind: DocumentKind, mode: DocumentSearchMode,
                       entryLimit: Int = 5000, contentLimit: Int = 40, timeLimit: TimeInterval = 18) -> DocumentSearchResult {
        var result = DocumentSearchResult()
        guard let root = validatedRoot(raw) else { result.error = "Elige una carpeta local concreta y accesible, no el disco entero ni tu carpeta personal."; return result }
        guard mode != .content || kind != .office else { result.error = "La búsqueda por contenido solo admite PDF, TXT y Markdown."; return result }
        guard mode == .name || !DocumentTerms.tokens(query).isEmpty else { result.error = "Indica qué texto quieres buscar."; return result }
        var denied = 0
        guard let enumeration = FileManager.default.enumerator(at: root, includingPropertiesForKeys: Array(keys),
            options: [.skipsHiddenFiles, .skipsPackageDescendants], errorHandler: { _, _ in denied += 1; return true }) else {
            result.error = "No se pudo acceder a esta carpeta."; return result
        }
        let deadline = Date().addingTimeInterval(timeLimit)
        var candidates: [DocumentCandidate] = []
        for case let url as URL in enumeration {
            if Task.isCancelled || Date() >= deadline || result.inspected >= entryLimit { result.partial = true; break }
            result.inspected += 1
            if let values = try? url.resourceValues(forKeys: keys) {
                if values.isDirectory == true || values.isSymbolicLink == true || values.isAliasFile == true {
                    if values.isSymbolicLink == true || values.isAliasFile == true || skipFolders.contains(url.lastPathComponent.lowercased()) || !available(values) { enumeration.skipDescendants() }
                    continue
                }
            } else { denied += 1; continue }
            guard let file = candidate(at: url, root: root, kind: kind, query: query) else { continue }
            if mode == .name {
                if DocumentTerms.tokens(query).isEmpty || DocumentTerms.matches(query, text: file.url.deletingPathExtension().lastPathComponent) {
                    candidates.append(file)
                }
            } else if file.readable { candidates.append(file) }
        }
        let ordered = candidates.sorted {
            if $0.score != $1.score { return $0.score > $1.score }
            if $0.modified != $1.modified { return ($0.modified ?? .distantPast) > ($1.modified ?? .distantPast) }
            return $0.relativePath.localizedStandardCompare($1.relativePath) == .orderedAscending
        }
        if mode == .name {
            result.files = Array(ordered.prefix(80))
            if ordered.count > 80 { result.partial = true }
        } else {
            if ordered.count > contentLimit { result.partial = true }
            for file in ordered.prefix(contentLimit) {
                if Task.isCancelled || Date() >= deadline { result.partial = true; break }
                result.contentChecked += 1
                let extracted = read(file, root: root, topic: query, exercises: false, pageLimit: 30,
                                     deadline: deadline, fragmentLimit: 1)
                if extracted.error != nil { denied += 1 }
                if extracted.partial || extracted.textPages < extracted.totalPages { result.partial = true }
                if extracted.matches > 0 { result.files.append(file) }
            }
        }
        result.inaccessible = denied
        if denied > 0 { result.partial = true }
        return result
    }

    // Extract based on actual text, never infer exercises or page numbers that were not read.
    static func exerciseHeading(_ line: String) -> String? {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        let pattern = #"^(?:(?:ejercicio|problema|cuesti[oó]n|pregunta)\s+(?:n[ºo.]?\s*)?\d{1,3}\b|\d{1,3}\s*[.)\-:]\s+)"#
        guard let span = trimmed.range(of: pattern, options: [.regularExpression, .caseInsensitive]) else { return nil }
        let found = String(trimmed[span]).trimmingCharacters(in: .whitespaces)
        if found.first?.isNumber == true { return "Posible ejercicio " + found }
        return found
    }

    static func passages(_ raw: String, page: Int?, topic: String, exercises: Bool, max: Int, starting: Int) -> (Int, [DocumentFragment]) {
        let cleaned = raw.replacingOccurrences(of: "\r", with: "\n")
        let lines = cleaned.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard !lines.isEmpty else { return (0, []) }
        if DocumentTerms.tokens(topic).isEmpty {
            guard max > 0 else { return (0, []) }
            return (0, [.init(id: starting, page: page, text: String(lines.joined(separator: "\n").prefix(1800)), exercise: nil)])
        }
        let queries = DocumentTerms.relatedQueries(topic, exercises: exercises)
        func matches(_ text: String) -> Bool { queries.contains { DocumentTerms.matches($0, text: text) } }
        var fragments: [DocumentFragment] = [], matchCount = 0, lastEnd = -1
        for index in lines.indices {
            // Prefer a line that matches on its own. Combine adjacent lines only
            // if needed for a phrase broken by PDF layout, not across exercises.
            let neighbor = index + 1 < lines.count ? lines[index + 1] : ""
            if !matches(lines[index]) {
                guard !neighbor.isEmpty, !matches(neighbor), exerciseHeading(neighbor) == nil,
                      matches(lines[index] + " " + neighbor) else { continue }
            }
            if index <= lastEnd { continue }
            matchCount += 1
            var start = maxInt(0, index - 1), end = min(lines.count - 1, index + 2)
            var heading: String?
            if exercises {
                // Only report labels genuinely present near the match on this page.
                for i in stride(from: index, through: maxInt(0, index - 12), by: -1) {
                    if let h = exerciseHeading(lines[i]) { heading = h; start = i; break }
                }
                if heading != nil {
                    end = min(lines.count - 1, start + 11)
                    if end < index { end = min(lines.count - 1, index + 1) }
                    if start < end, let next = ((start+1)...end).first(where: { exerciseHeading(lines[$0]) != nil }) {
                        if next > index { end = next - 1 }
                    }
                }
            }
            lastEnd = end
            if fragments.count < max {
                let excerpt = String(lines[start...end].joined(separator: "\n").prefix(1400))
                fragments.append(.init(id: starting + fragments.count, page: page, text: excerpt, exercise: heading))
            }
        }
        return (matchCount, fragments)
    }
    private static func maxInt(_ a: Int, _ b: Int) -> Int { Swift.max(a,b) }

    static func read(_ file: DocumentCandidate, root: URL, topic: String, exercises: Bool,
                     pageLimit: Int = 300, deadline: Date = Date().addingTimeInterval(18), fragmentLimit: Int = 24) -> DocumentExtract {
        var result = DocumentExtract()
        guard revalidate(file, root: root) else { result.error = "El archivo ha cambiado, ya no está disponible o ha perdido el acceso. Vuelve a buscarlo."; return result }
        guard file.readable else { result.error = "Solo se puede extraer texto de PDF, TXT y Markdown."; return result }
        if file.ext == "pdf" {
            guard file.size <= 60 * 1024 * 1024 else { result.error = "El PDF supera el límite local de 60 MB."; return result }
            guard let pdf = PDFDocument(url: file.url), !pdf.isLocked else { result.error = "No pude leer el PDF o está protegido por contraseña."; return result }
            result.totalPages = pdf.pageCount
            let limit = min(pdf.pageCount, pageLimit)
            if limit < pdf.pageCount { result.partial = true }
            for index in 0..<limit {
                if Task.isCancelled || Date() >= deadline { result.partial = true; break }
                autoreleasepool {
                    result.pagesRead += 1
                    guard let text = pdf.page(at: index)?.string, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
                    result.textPages += 1
                    let clipped = String(text.prefix(100_000))
                    if clipped.count < text.count { result.partial = true }
                    let (count, pieces) = passages(clipped, page: index+1, topic: topic, exercises: exercises,
                        max: maxInt(0, fragmentLimit - result.fragments.count), starting: result.fragments.count)
                    result.matches += count
                    result.fragments.append(contentsOf: pieces)
                }
            }
        } else {
            guard file.size <= 2 * 1024 * 1024 else { result.error = "El archivo de texto supera el límite local de 2 MB."; return result }
            guard !Task.isCancelled, let data = try? Data(contentsOf: file.url), data.count <= 2 * 1024 * 1024,
                  let string = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .utf16)
            else { result.error = "No pude leer el archivo de texto."; return result }
            result.totalPages = 1; result.pagesRead = 1
            if !string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { result.textPages = 1 }
            let clipped = String(string.prefix(300_000))
            if clipped.count < string.count { result.partial = true }
            let (count, pieces) = passages(clipped, page: nil, topic: topic, exercises: exercises, max: fragmentLimit, starting: 0)
            result.matches = count; result.fragments = pieces
        }
        if Task.isCancelled { result.partial = true; result.error = "Lectura cancelada."; return result }
        if result.textPages == 0 { result.error = "No se encontró texto extraíble. Si es un PDF escaneado, necesitará OCR."; return result }
        if result.textPages < result.totalPages { result.partial = true }
        return result
    }
}

@MainActor final class DocumentPanelModel: ObservableObject {
    @Published var query: String
    @Published var mode: DocumentSearchMode
    @Published var kind: DocumentKind
    @Published var scope: DocumentScope
    @Published var customRoot: URL?
    @Published var selectedID: String?
    @Published var wantsOpen: Bool
    @Published var wantsRead: Bool
    @Published var summarize: Bool
    @Published var topic: String
    @Published var exercises: Bool
    @Published private(set) var searchResult: DocumentSearchResult?
    @Published private(set) var extract: DocumentExtract?
    @Published private(set) var searching = false
    @Published private(set) var executing = false
    @Published private(set) var opening: WorkflowStatus = .pending
    @Published private(set) var reading: WorkflowStatus = .pending
    @Published private(set) var outcome = ""
    private var revision = UUID()
    private var searchWorker: Task<DocumentSearchResult, Never>?
    private var readWorker: Task<DocumentExtract, Never>?
    private var searchedRoot: URL?
    private var searchedQuery = ""
    private var searchedScope: DocumentScope?
    private var searchedMode: DocumentSearchMode?
    private var searchedKind: DocumentKind?

    init(_ request: DocumentRequest) {
        query = request.query; mode = request.mode; kind = request.kind; scope = request.scope
        summarize = request.summarize
        wantsOpen = request.open; wantsRead = request.read; topic = request.topic; exercises = request.exercises
        if let ref = request.recent {
            query = ref.file.name; mode = .name; kind = .all; scope = .custom; customRoot = ref.root
            searchedRoot = ref.root; searchedQuery = query; searchedScope = .custom; searchedMode = .name; searchedKind = .all
            if LocalDocuments.revalidate(ref.file, root: ref.root) {
                var result = DocumentSearchResult()
                result.files = [ref.file]; result.inspected = 1
                searchResult = result; selectedID = ref.file.id
                outcome = "Referencia del documento reciente. Confirma los pasos antes de volver a abrirlo o leerlo."
            } else {
                var result = DocumentSearchResult()
                result.error = "El documento anterior cambió o ya no está disponible. Debes volver a buscarlo."
                searchResult = result
            }
        }
    }
    var root: URL? { scope == .custom ? customRoot : scope.url }
    var searchCurrent: Bool {
        searchedRoot == root && searchedQuery == query && searchedScope == scope && searchedMode == mode && searchedKind == kind
    }
    var selected: DocumentCandidate? { searchCurrent ? searchResult?.files.first { $0.id == selectedID } : nil }

    func clearResult() {
        guard !executing, !searching else { return }
        extract = nil; outcome = ""; opening = .pending; reading = .pending
    }
    func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true; panel.canChooseFiles = false; panel.allowsMultipleSelection = false
        panel.prompt = "Elegir carpeta"; panel.message = "Jarvis solo buscará dentro de la carpeta que elijas."
        if panel.runModal() == .OK, let url = panel.url { scope = .custom; customRoot = url; selectedID = nil }
    }
    func search() {
        guard !searching, !executing, let root else { return }
        let run = UUID(), q = query, k = kind, m = mode
        revision = run; searching = true; searchResult = nil; extract = nil; selectedID = nil
        outcome = ""; opening = .pending; reading = .pending
        searchedRoot = root; searchedQuery = q; searchedScope = scope; searchedKind = k; searchedMode = m
        let worker = Task.detached(priority: .userInitiated) { LocalDocuments.search(root: root, query: q, kind: k, mode: m) }
        searchWorker = worker
        Task { [weak self] in
            let result = await worker.value
            guard let self, self.revision == run else { return }
            self.searching = false; self.searchResult = result
            if result.files.count == 1 { self.selectedID = result.files[0].id }
        }
    }

    func execute(assistant: Assistant) {
        guard !searching, !executing, let file = selected, let root, wantsOpen || wantsRead else { return }
        let run = UUID(), open = wantsOpen, read = wantsRead, term = topic, findExercises = exercises
        revision = run; executing = true; outcome = ""; extract = nil
        opening = open ? .pending : .skipped; reading = read ? .pending : .skipped
        guard LocalDocuments.revalidate(file, root: root) else {
            opening = open ? .failed : .skipped; reading = .skipped
            outcome = "El documento ha cambiado o ya no está accesible. Vuelve a buscarlo."
            executing = false; return
        }
        if open {
            opening = .running
            if NSWorkspace.shared.open(file.url) {
                opening = .accepted
                assistant.recentContext.rememberDocument(file, root: root, opened: true, read: false, topic: term)
            }
            else {
                opening = .failed; reading = .skipped; executing = false
                outcome = "macOS no aceptó abrir el archivo. No he realizado los pasos posteriores."; return
            }
        }
        if !read {
            executing = false; outcome = "Solicitud de apertura enviada a macOS. No se ha comprobado el contenido de la ventana."
            assistant.add(outcome, speak: false); return
        }
        reading = .running
        let worker = Task.detached(priority: .userInitiated) {
            LocalDocuments.read(file, root: root, topic: term, exercises: findExercises)
        }
        readWorker = worker
        Task { [weak self, weak assistant] in
            let result = await worker.value
            guard let self, self.revision == run else { return }
            self.extract = result; self.executing = false
            self.reading = result.error == nil ? .verified : .failed
            if let error = result.error { self.outcome = error }
            else if DocumentTerms.tokens(term).isEmpty {
                self.outcome = "Texto extraído localmente. Vista previa de \(result.fragments.count) fragmentos."
            } else {
                self.outcome = "\(result.matches) fragmentos coincidentes encontrados en el texto leído. Consulta las referencias de página."
            }
            if result.partial { self.outcome += " Lectura parcial; no representa todo el documento." }
            if result.error == nil {
                assistant?.recentContext.rememberDocument(file, root: root, opened: open, read: true, topic: term)
                assistant?.recentContext.rememberFileRead(file, extract: result)
                if assistant?.recentContext.reading != nil { self.outcome += " Al cerrar, puedes pedirme un resumen local de los fragmentos." }
            }
            assistant?.add(self.outcome, speak: false)
            if result.error == nil,self.summarize,assistant?.recentContext.reading != nil { assistant?.summarizeReading() }
        }
    }
    func cancel() {
        revision = UUID()
        searchWorker?.cancel(); readWorker?.cancel()
        if searching { searchResult = nil }
        if executing {
            if opening == .running || opening == .pending { opening = .skipped }
            if reading == .running || reading == .pending { reading = .skipped }
        }
        searching = false; executing = false
        outcome = "Operación detenida. Las aperturas ya solicitadas no se deshacen."
    }
}

@MainActor struct DocumentSheet: View {
    @ObservedObject var assistant: Assistant
    @StateObject private var model: DocumentPanelModel
    @Environment(\.dismiss) private var dismiss
    init(assistant: Assistant, request: DocumentRequest) {
        self.assistant = assistant
        _model = StateObject(wrappedValue: DocumentPanelModel(request))
    }
    var busy: Bool { model.searching || model.executing }

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack(alignment: .top) {
                ToolEmblem("folder",skyBlue)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Archivos locales").font(.title2.bold())
                    Text("Busca, selecciona y autoriza el documento. Todo se procesa en tu Mac.").foregroundStyle(.secondary).font(.callout)
                }
                Spacer()
                if model.wantsRead {
                    Toggle("Resumir en el Mac",isOn:$model.summarize).toggleStyle(.switch).controlSize(.small).disabled(busy)
                }
                Button(busy ? "Detener" : "Cerrar") { if busy { model.cancel() } else { dismiss() } }
            }
            Divider()
            HStack {
                TextField("Nombre o palabras de búsqueda", text: $model.query).textFieldStyle(.roundedBorder)
                    .onSubmit { if !busy { model.search() } }
                Picker("Buscar por", selection: $model.mode) {
                    ForEach(DocumentSearchMode.allCases) { Text($0.rawValue).tag($0) }
                }.frame(width: 188)
                Picker("Tipo", selection: $model.kind) {
                    ForEach(DocumentKind.allCases) { Text($0.rawValue).tag($0) }
                }.frame(width: 175)
            }.disabled(busy)
            HStack {
                Picker("Carpeta", selection: $model.scope) {
                    ForEach(DocumentScope.allCases) { Text($0.rawValue).tag($0) }
                }.frame(width: 225)
                Button("Elegir…") { model.chooseFolder() }
                if let root = model.root { Text(root.path).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle) }
                Spacer()
                Button { model.search() } label: { Label("Buscar", systemImage: "magnifyingglass") }
                    .buttonStyle(.borderedProminent).disabled(model.root == nil || busy)
                if model.searching { ProgressView().controlSize(.small) }
            }.disabled(busy)
            if model.mode == .content {
                Text("Contenido: lee localmente hasta 40 PDF/TXT/MD, hasta 30 páginas por PDF. Si el resultado es parcial, selecciona una carpeta más concreta.").font(.caption).foregroundStyle(.orange)
            } else {
                Text("Nombre: busca documentos por palabras del nombre, incluidos los de las subcarpetas permitidas.").font(.caption).foregroundStyle(.secondary)
            }
            Divider()
            if let result = model.searchResult, model.searchCurrent {
                HStack {
                    Label("\(result.files.count) resultados", systemImage: "checkmark.magnifyingglass").font(.headline)
                    Spacer()
                    Text("\(result.inspected) elementos revisados" + (model.mode == .content ? " · \(result.contentChecked) lecturas" : "")).font(.caption).foregroundStyle(.secondary)
                }
                if let error = result.error { Text(error).foregroundStyle(.orange) }
                if result.partial { Text("Búsqueda parcial: límites, documentos sin texto o accesos no disponibles. \(result.inaccessible) incidencias de lectura/acceso.").font(.caption).foregroundStyle(.orange) }
                if result.files.isEmpty && result.error == nil {
                    Text("No encontré coincidencias en lo revisado. Prueba menos palabras, otra carpeta o el modo Contenido.").foregroundStyle(.secondary)
                }
                if !result.files.isEmpty {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 6) {
                            ForEach(result.files) { file in
                                Button {
                                    model.selectedID = file.id
                                } label: {
                                    HStack(spacing: 10) {
                                        Image(systemName: model.selectedID == file.id ? "largecircle.fill.circle" : "circle")
                                            .foregroundStyle(model.selectedID == file.id ? Color.cyan : .secondary)
                                        Image(systemName: file.ext == "pdf" ? "doc.richtext" : "doc.text").foregroundStyle(.secondary)
                                        VStack(alignment: .leading, spacing: 3) {
                                            Text(file.name).fontWeight(.medium).lineLimit(2)
                                            Text(file.relativePath).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                                        }
                                        Spacer()
                                        Text(file.sizeLabel).font(.caption).foregroundStyle(.secondary)
                                        if let date = file.modified { Text(date.formatted(date: .abbreviated, time: .omitted)).font(.caption).foregroundStyle(.secondary) }
                                    }.padding(9).background(model.selectedID == file.id ? Color.cyan.opacity(0.13) : Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
                                }.buttonStyle(.plain).disabled(busy)
                            }
                        }
                    }.frame(minHeight: 75, maxHeight: model.extract == nil ? 250 : 120)
                }
            } else if !model.searching {
                Text("Elige la carpeta y pulsa Buscar. Jarvis no abrirá ni leerá un documento seleccionado hasta que confirmes el plan.").foregroundStyle(.secondary)
            }
            if let file = model.selected {
                VStack(alignment: .leading, spacing: 7) {
                    Text("Plan para \(file.name)").font(.headline).lineLimit(2)
                    HStack {
                        Toggle("Abrir documento", isOn: $model.wantsOpen)
                        if model.opening != .pending { Text(model.opening.label).font(.caption).foregroundStyle(model.opening.color) }
                        Spacer()
                        Toggle("Extraer texto", isOn: $model.wantsRead).disabled(!file.readable)
                        if model.reading != .pending { Text(model.reading.label).font(.caption).foregroundStyle(model.reading.color) }
                    }
                    if model.wantsRead {
                        TextField("Tema dentro del documento (vacío = vista previa)", text: $model.topic).textFieldStyle(.roundedBorder)
                        Toggle("Identificar posibles ejercicios junto a las coincidencias", isOn: $model.exercises).font(.caption)
                        if !file.readable { Text("Este formato se puede abrir, pero no leer aquí.").font(.caption).foregroundStyle(.orange) }
                    }
                    HStack {
                        Spacer()
                        Button("Ejecutar plan") { model.execute(assistant: assistant) }
                            .buttonStyle(.borderedProminent)
                            .disabled(busy || (!model.wantsOpen && !model.wantsRead) || (model.wantsRead && !file.readable))
                    }
                }.padding(11).background(.quaternary.opacity(0.3), in: RoundedRectangle(cornerRadius: 10)).disabled(busy)
            }
            if !model.outcome.isEmpty { Text(model.outcome).font(.callout).foregroundStyle(model.reading == .failed || model.opening == .failed ? .orange : .primary) }
            if let extract = model.extract {
                HStack {
                    Text("Texto localizado").font(.headline)
                    Spacer()
                    Text("\(extract.pagesRead)/\(extract.totalPages) páginas revisadas · \(extract.textPages) con texto").font(.caption).foregroundStyle(.secondary)
                }
                if extract.matches > extract.fragments.count { Text("Se muestran los primeros \(extract.fragments.count) fragmentos coincidentes.").font(.caption).foregroundStyle(.secondary) }
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 10) {
                        ForEach(extract.fragments) { piece in
                            VStack(alignment: .leading, spacing: 4) {
                                Text(piece.location).font(.caption.bold()).foregroundStyle(.cyan)
                                Text(piece.text).font(.callout).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                            }.padding(10).background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
                        }
                    }
                }.frame(minHeight: 100, maxHeight: 240)
                if extract.fragments.isEmpty && extract.error == nil { Text("No se encontraron esas palabras en el texto disponible. No significa que el tema esté ausente de otras páginas o imágenes.").font(.caption).foregroundStyle(.secondary) }
                if model.exercises { Text("Los números son encabezados encontrados en el texto. Para algunos temas académicos también se buscan términos relacionados. No es una clasificación completa de los ejercicios.").font(.caption).foregroundStyle(.secondary) }
            }
            Spacer(minLength: 0)
        }.padding(22).frame(width: 780, height: 720).toolSurface()
            .interactiveDismissDisabled(busy)
            .onChange(of: model.selectedID) { _, _ in model.clearResult() }
            .onChange(of: model.topic) { _, _ in model.clearResult() }
            .onChange(of: model.exercises) { _, _ in model.clearResult() }
            .onChange(of:model.reading) { _,state in
                if state == .verified,model.summarize,assistant.recentContext.reading != nil { dismiss() }
            }
            .onDisappear { if busy { model.cancel() } }
    }
}

enum DocumentTests {
    static func request(_ phrase: String) -> DocumentRequest? {
        if case .plan(let r) = DocumentIntent.route(phrase) { return r }; return nil
    }
    static func reject(_ phrase: String) -> Bool {
        if case .clarify = DocumentIntent.route(phrase) { return true }; return false
    }
    static func run() -> [Bool] {
        let compound = request("Jarvis, busca mi boletín de Química, ábrelo y dime qué ejercicios hay sobre cinética")
        let byContent = request("Encuentra un PDF en Descargas que contenga electromagnetismo")
        let preview = request("Lee el PDF de Kant en Documentos")
        let passages = LocalDocuments.passages("Ejercicio 7\nCalcula la velocidad de reacción.\nTema: cinética química.\nEjercicio 8\nTermodinámica", page: 3, topic: "cinética", exercises: true, max: 8, starting: 0)
        return [
            compound?.query == "boletin de quimica", compound?.open == true, compound?.read == true, compound?.topic == "cinetica", compound?.exercises == true,
            byContent?.mode == .content, byContent?.kind == .pdf, byContent?.query == "electromagnetismo", byContent?.scope == .downloads,
            preview?.read == true, preview?.kind == .pdf, preview?.scope == .documents,
            request("Localiza el boletín de distancias")?.query == "boletin de distancias",
            request("Abre el PDF de magnetismo")?.open == true,
            request("Encuéntrame el boletín de Química en Descargas y léelo")?.read == true,
            request("Busca el documento de Kant y ábrelo")?.open == true,
            request("Busca en Descargas el PDF de magnetismo")?.query == "magnetismo",
            request("Abre Descargas y abre Finder") == nil,
            request("Abre Safari y busca archivos") == nil,
            LocalDocuments.passages("Ejercicio 9\nDetermina la velocidad de reacción.", page: 2, topic: "cinética", exercises: true, max: 2, starting: 0).1.first?.exercise?.contains("9") == true,
            request("Busca en Google un PDF de Kant") == nil,
            request("Abre Descargas") == nil, request("Abre Documentos") == nil,
            request("No abras el PDF") == nil,
            reject("Busca el documento de Química y borra el archivo"),
            reject("Busca el PDF de Kant y envíalo"),
            reject("Abre el PDF de Química y luego pulsa el botón"),
            DocumentTerms.matches("boletín de química", text: "Boletin_Quimica_Termoquimica_Cinetica_Tipo_PAU"),
            !DocumentTerms.matches("Kant", text: "Boletin_Cinetica"),
            DocumentKind.pdf.accepts("pdf") && !DocumentKind.pdf.accepts("docx"),
            !DocumentKind.all.accepts("app") && !DocumentKind.all.accepts("sh") && !DocumentKind.all.accepts("docm"),
            passages.0 > 0 && passages.1.first?.page == 3 && passages.1.first?.exercise?.contains("7") == true,
            !LocalDocuments.contains(URL(fileURLWithPath: "/tmp/folder"), URL(fileURLWithPath: "/tmp/folder2/f.pdf")),
            LocalDocuments.contains(URL(fileURLWithPath: "/tmp/folder"), URL(fileURLWithPath: "/tmp/folder/sub/f.pdf")),
            fixture()
        ]
    }
    // Real local filesystem/PDFKit integration: only a temporary synthetic directory.
    static func fixture() -> Bool {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("JarvisDocumentFixture-\(UUID().uuidString)", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
            defer { try? FileManager.default.removeItem(at: directory) }
            let root = direction(directory)
            let one = root.appendingPathComponent("Boletin_Quimica.txt")
            let two = root.appendingPathComponent("Boletin_Quimica_2.txt")
            let hidden = root.appendingPathComponent(".oculto.txt")
            try "Ejercicio 1\nCinética química y velocidad de reacción.".write(to: one, atomically: true, encoding: .utf8)
            try "Termoquímica y entalpía.".write(to: two, atomically: true, encoding: .utf8)
            try "Cinética".write(to: hidden, atomically: true, encoding: .utf8)
            try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("Enlace.txt"), withDestinationURL: one)
            let pdf = root.appendingPathComponent("Ejercicios_Fisica.pdf")
            guard makePDF(pdf) else { return false }
            let named = LocalDocuments.search(root: root, query: "boletin quimica", kind: .text, mode: .name)
            let byContent = LocalDocuments.search(root: root, query: "cinetica", kind: .text, mode: .content)
            let pdfSearch = LocalDocuments.search(root: root, query: "magnetismo", kind: .pdf, mode: .content)
            guard named.files.count == 2, byContent.files.count == 1,
                  byContent.files.first?.url == one, let f = pdfSearch.files.first,
                  pdfSearch.files.count == 1, f.url == pdf else { return false }
            let read = LocalDocuments.read(f, root: root, topic: "magnetismo", exercises: true)
            guard read.error == nil, read.pagesRead == 1, read.textPages == 1, read.matches > 0, read.fragments.first?.page == 1,
                  read.fragments.first?.text.contains("magnetismo") == true else { return false }
            try "changed content with another length".write(to: one, atomically: true, encoding: .utf8)
            guard let stale = byContent.files.first, !LocalDocuments.revalidate(stale, root: root) else { return false }
            return true
        } catch { return false }
    }
    private static func direction(_ url: URL) -> URL { url.standardizedFileURL.resolvingSymlinksInPath() }
    private static func makePDF(_ url: URL) -> Bool {
        // PDF drawing through CoreGraphics/CoreText preserves a real text layer.
        var box = CGRect(x: 0, y: 0, width: 612, height: 792)
        guard let context = CGContext(url as CFURL, mediaBox: &box, nil) else { return false }
        context.beginPDFPage(nil)
        let font = CTFontCreateWithName("Helvetica" as CFString, 16, nil)
        let string = NSAttributedString(string: "Ejercicio 4: magnetismo y campo magnetico", attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font])
        let line = CTLineCreateWithAttributedString(string as CFAttributedString)
        context.textPosition = CGPoint(x: 40, y: 730)
        CTLineDraw(line, context)
        context.endPDFPage(); context.closePDF()
        return FileManager.default.fileExists(atPath: url.path)
    }
    @MainActor static func flow() -> Bool {
        let assistant = Assistant(); assistant.audioEnabled = false
        assistant.send("Busca mi boletín de Química, ábrelo y dime qué ejercicios hay sobre cinética")
        guard assistant.showDocuments, let request = assistant.documentRequest,
              request.open, request.read, request.topic == "cinetica", assistant.pending.isEmpty,
              !assistant.showWorkflow else { return false }
        assistant.showDocuments = false
        assistant.send("Busca el PDF de Kant y borra el archivo")
        return !assistant.showDocuments && assistant.pending.isEmpty && !assistant.showWorkflow
    }
}

