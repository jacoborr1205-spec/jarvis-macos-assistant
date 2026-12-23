import AppKit
import UniformTypeIdentifiers

enum SchoolClassroom {
    static let home = URL(string: "https://classroom.google.com/")!
    private static let domain = ProcessInfo.processInfo.environment["JARVIS_SCHOOL_DOMAIN"]?.lowercased() ?? "example.edu"

    private struct ChromeProfile: Decodable { let user_name: String? }
    private struct ChromeProfiles: Decodable { let info_cache: [String: ChromeProfile] }
    private struct ChromeState: Decodable { let profile: ChromeProfiles }

    static func schoolAccount(from data: Data) -> String? {
        guard let state = try? JSONDecoder().decode(ChromeState.self, from: data) else { return nil }
        let accounts = Set(state.profile.info_cache.values.compactMap { profile -> String? in
            guard let email = profile.user_name?.lowercased() else { return nil }
            let parts = email.split(separator: "@", omittingEmptySubsequences: false)
            return parts.count == 2 && !parts[0].isEmpty && parts[1] == domain ? email : nil
        })
        return accounts.count == 1 ? accounts.first : nil
    }

    static func destination(_ url: URL, account: String) -> URL? {
        guard var parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              parts.scheme == "https", parts.host == home.host, parts.user == nil,
              parts.password == nil, parts.port == nil else { return nil }
        let path = parts.percentEncodedPath.replacingOccurrences(of: #"^/u/[0-9]+(?=/|$)"#,
                                                                  with: "", options: .regularExpression)
        parts.percentEncodedPath = path.isEmpty ? "/" : path
        var query = (parts.queryItems ?? []).filter { $0.name.lowercased() != "authuser" }
        query.append(URLQueryItem(name: "authuser", value: account))
        parts.queryItems = query
        return parts.url
    }

    @MainActor static func open(_ url: URL = home) -> String { submit(url).message }

    @MainActor static func submit(_ url: URL = home, checkOnly:Bool = false) -> WorkflowResult {
        let state = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Google/Chrome/Local State")
        guard let data = try? Data(contentsOf: state), let account = schoolAccount(from: data) else {
            return .failed("No pude identificar una única cuenta de Google del colegio.")
        }
        guard let destination = destination(url, account: account) else { return .failed("El enlace de Classroom no es válido.") }
        guard let chrome = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.google.Chrome"),
              let executable = Bundle(url: chrome)?.executableURL else { return .failed("No encontré Google Chrome.") }
        if checkOnly { return .verified("Chrome y cuenta disponibles.") }
        let launch = Process()
        launch.executableURL = executable
        launch.arguments = ["--profile-directory=Default", destination.absoluteString]
        launch.standardOutput = FileHandle.nullDevice
        launch.standardError = FileHandle.nullDevice
        do {
            try launch.run()
            return .accepted("Solicitud enviada: abrir Classroom con tu cuenta del colegio.")
        } catch {
            return .failed("No pude abrir Classroom con tu cuenta del colegio.")
        }
    }
}

struct StudyTopic {
    let title: String
    let aliases: [String]
    let notionID: String
    let suggestedFile: String?

    private static let philosophy = ProcessInfo.processInfo.environment["JARVIS_STUDY_PHILOSOPHY"] ?? ""
    private static let physics = ProcessInfo.processInfo.environment["JARVIS_STUDY_PHYSICS"] ?? ""
    private static let mathematics = ProcessInfo.processInfo.environment["JARVIS_STUDY_MATHEMATICS"] ?? ""
    private static let chemistry = ProcessInfo.processInfo.environment["JARVIS_STUDY_CHEMISTRY"] ?? ""
    private static let methods = ProcessInfo.processInfo.environment["JARVIS_STUDY_METHODS"] ?? ""

    static let all: [StudyTopic] = [
        .init(title: "Kant", aliases: ["kant", "epistemologia de kant", "filosofia de kant"],
              notionID: philosophy, suggestedFile: nil),
        .init(title: "Antinomias de Kant", aliases: ["antinomias", "antinomias de kant", "las antinomias"],
              notionID: philosophy, suggestedFile: nil),
        .init(title: "Filosofía", aliases: ["filosofia", "historia de la filosofia"],
              notionID: philosophy, suggestedFile: nil),
        .init(title: "Física", aliases: ["fisica", "magnetismo", "campo magnetico"],
              notionID: physics, suggestedFile: nil),
        .init(title: "Matemáticas II", aliases: ["matematicas", "matematicas ii", "matematicas 2", "mates",
                                                "geometria", "distancias"],
              notionID: mathematics, suggestedFile: nil),
        .init(title: "Química", aliases: ["quimica", "termoquimica", "cinetica", "cinetica quimica"],
              notionID: chemistry, suggestedFile: nil),
        .init(title: "Métodos", aliases: ["metodos", "probabilidad", "metodos estadisticos"],
              notionID: methods, suggestedFile: nil),
        .init(title: "Gallego", aliases: ["gallego", "galego", "lingua galega", "grupo nos"],
              notionID: ProcessInfo.processInfo.environment["JARVIS_STUDY_EXTRA_1"] ?? "",
              suggestedFile: nil),
        .init(title: "Lengua Castellana", aliases: ["lengua", "lengua castellana", "castellano", "subordinadas"],
              notionID: ProcessInfo.processInfo.environment["JARVIS_STUDY_EXTRA_2"] ?? "", suggestedFile: nil),
        .init(title: "Historia de España", aliases: ["historia", "historia de espana"],
              notionID: ProcessInfo.processInfo.environment["JARVIS_STUDY_EXTRA_3"] ?? "", suggestedFile: nil),
        .init(title: "Inglés", aliases: ["ingles"],
              notionID: ProcessInfo.processInfo.environment["JARVIS_STUDY_EXTRA_4"] ?? "", suggestedFile: nil)
    ]
}

struct StudyResource: Equatable {
    let title: String
    let url: URL

    var description: String { "Abrir " + title }

    // An opening requested via the school-account action covers Classroom for this
    // study session. Opening a generic URL is not evidence that the school account was used.
    func alreadyRequested(after actions:[Action]) -> Bool {
        if url.host == SchoolClassroom.home.host {
            return actions.contains { $0.key == "classroom" }
        }
        return actions.contains { action in
            if Toolset.webKeys.contains(action.key) { return URL(string:action.argument) == url }
            return Toolset.links[action.key].flatMap { URL(string:$0) } == url
        }
    }

    @MainActor func submit() -> WorkflowResult {
        if let problem = readiness() { return .failed(problem) }
        if url.host == SchoolClassroom.home.host { return SchoolClassroom.submit(url) }
        return NSWorkspace.shared.open(url) ? .accepted("Solicitud enviada: " + description + ".") : .failed("No pude abrir " + title + ".")
    }

    @MainActor func readiness() -> String? {
        if url.isFileURL {
            guard StudyRequest.notesURL(url) == url, FileManager.default.isReadableFile(atPath:url.path) else {
                return "Los apuntes ya no están disponibles. Recupera el archivo en la misma ubicación o vuelve a elegirlo."
            }
        } else if url.host == SchoolClassroom.home.host {
            if case .failed(let reason) = SchoolClassroom.submit(url,checkOnly:true) { return reason }
        } else if url.host != "app.notion.com" || WebURLPolicy.parsed(url.absoluteString) == nil {
            return "El destino del recurso no está permitido."
        }
        return nil
    }

}

struct StudyRequest {
    let topic: StudyTopic?
    let query: String

    private static let academicPage = ProcessInfo.processInfo.environment["JARVIS_STUDY_ACADEMICPAGE"] ?? ""
    private static let notesTypes = ["pdf", "txt", "md", "rtf", "doc", "docx", "pages", "ppt", "pptx", "key", "png", "jpg", "jpeg"]
    static var contentTypes: [UTType] { notesTypes.compactMap { UTType(filenameExtension: $0) } }

    var name: String {
        topic?.title ?? (query.isEmpty ? "Estudio" : query.prefix(1).uppercased() + query.dropFirst())
    }
    private var preferencesKey: String {
        "study.notes." + (topic?.aliases.first ?? (query.isEmpty ? "general" : query))
    }

    static func parse(_ input: String) -> StudyRequest? {
        var text = ControlIntent.normalize(input)
            .trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "¿?¡!.")))
        for prefix in ["oye, jarvis, ", "oye jarvis, ", "oye jarvis ", "jarvis, ", "jarvis "] where text.hasPrefix(prefix) {
            text = String(text.dropFirst(prefix.count))
            break
        }
        for suffix in [", por favor", " por favor"] where text.hasSuffix(suffix) {
            text = String(text.dropLast(suffix.count))
            break
        }
        let commands = ["prepara una sesion de estudio", "prepara mi sesion de estudio",
                        "prepara la sesion de estudio", "preparame una sesion de estudio",
                        "activa el modo estudio", "abre el modo estudio", "modo estudio",
                        "quiero estudiar", "vamos a estudiar", "prepara el estudio"]
        guard let command = commands.first(where: { text == $0 || text.hasPrefix($0 + " ") }) else { return nil }

        var query = text.dropFirst(command.count).trimmingCharacters(in: .whitespacesAndNewlines)
        for prefix in ["para estudiar ", "de ", "para ", "sobre "] where query.hasPrefix(prefix) {
            query = String(query.dropFirst(prefix.count))
            break
        }
        guard query.count <= 80 else { return nil }
        return StudyRequest(topic: StudyTopic.all.first { $0.aliases.contains(query) }, query: query)
    }

    static func notesURL(_ url: URL) -> URL? {
        guard url.isFileURL else { return nil }
        let canonical = url.resolvingSymlinksInPath().standardizedFileURL
        guard let values = try? canonical.resourceValues(forKeys: [.isRegularFileKey, .isDirectoryKey, .isPackageKey]),
              values.isPackage != true,
              values.isDirectory == true || (values.isRegularFile == true &&
                                             notesTypes.contains(canonical.pathExtension.lowercased())) else { return nil }
        return canonical
    }

    @MainActor func pickNotes(near current: URL?, completion: @escaping @MainActor (URL) -> Void) {
        let picker = NSOpenPanel()
        picker.title = "Apuntes para " + name
        picker.message = "Selecciona un documento o una carpeta. Jarvis recordará tu elección en este Mac."
        picker.prompt = "Usar apuntes"
        picker.canChooseFiles = true
        picker.canChooseDirectories = true
        picker.allowsMultipleSelection = false
        picker.allowedContentTypes = Self.contentTypes
        picker.directoryURL = current?.deletingLastPathComponent()
            ?? FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
        picker.begin { response in
            Task { @MainActor in
                if response == .OK, let url = picker.url { completion(url) }
            }
        }
    }

    func rememberNotes(_ url: URL, defaults: UserDefaults = .standard) -> Bool {
        guard let verified = Self.notesURL(url) else { return false }
        defaults.set(verified.path, forKey: preferencesKey)
        return true
    }

    func resources(defaults: UserDefaults = .standard,
                   downloads: URL? = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first) -> [StudyResource] {
        let notionTitle = topic.map { item in
            ["Kant", "Antinomias de Kant"].contains(item.title) ? "Filosofía" : item.title
        } ?? "educación secundaria"
        let notion = URL(string: "https://app.notion.com/p/" + (topic?.notionID ?? Self.academicPage))!
        let classroom = SchoolClassroom.home
        var items = [
            StudyResource(title: "Notion · " + notionTitle, url: notion),
            StudyResource(title: "Classroom · colegio", url: classroom)
        ]
        let notes: URL?
        if let saved = defaults.string(forKey: preferencesKey),
           let chosen = Self.notesURL(URL(fileURLWithPath: saved)) {
            notes = chosen
        } else if let downloads, let name = topic?.suggestedFile,
                  let suggested = Self.notesURL(downloads.appendingPathComponent(name)),
                  suggested.deletingLastPathComponent().resolvingSymlinksInPath() == downloads.resolvingSymlinksInPath() {
            notes = suggested
        } else {
            notes = nil
        }
        if let notes {
            let name = FileManager.default.displayName(atPath: notes.path)
            items.append(StudyResource(title: "apuntes · " + name, url: notes))
        }
        return items
    }
}

