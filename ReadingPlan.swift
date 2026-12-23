import Foundation
import WebKit

enum ReadingStep {
    case page(URL), link(String), matches(String), summary
    var icon:String {
        switch self { case .page: return "globe"; case .link: return "link"; case .matches: return "magnifyingglass"; case .summary: return "text.alignleft" }
    }
    var title:String {
        switch self {
        case .page(let url): return "Leer en sesión aislada · " + url.absoluteString
        case .link(let name): return "Seguir el enlace exacto «\(name)» en el mismo sitio"
        case .matches(let query): return "Localizar «\(query)» en el texto"
        case .summary: return "Resumir la lectura en el Mac"
        }
    }
    var valid:Bool {
        switch self {
        case .page(let url): return Self.publicPage(url)
        case .link(let q),.matches(let q): return !q.isEmpty && q.count <= 150 && MemoryPrivacy.safeContent(q)
        case .summary: return true
        }
    }
    static func publicPage(_ url:URL) -> Bool {
        guard url.scheme == "https",WebURLPolicy.parsed(url.absoluteString) == url,
              let host = url.host, url.query == nil, url.fragment == nil,
              Toolset.validate("browserURL",url.absoluteString) != nil else { return false }
        let privateSites = ["classroom.google.com","drive.google.com","docs.google.com","accounts.google.com","mail.google.com","app.notion.com","notion.so"]
        return !privateSites.contains(where:{ host == $0 || host.hasSuffix("." + $0) })
    }

    static func steps(for request:WebRequest) -> [WorkflowStep]? {
        guard request.mode == .address,
              let url = WebURLPolicy.parsed(request.input), publicPage(url) else { return nil }
        var ops:[ReadingStep] = [.page(url)]
        if !request.follow.isEmpty { ops.append(.link(request.follow)) }
        if !request.topic.isEmpty { ops.append(.matches(request.topic)) }
        if request.summarize { ops.append(.summary) }
        return ops.allSatisfy(\.valid) ? ops.map(WorkflowStep.reading) : nil
    }

    // Only whole, ordered chains are admitted. A suffix may narrow the task, never
    // grant a new tool. Keep the original URL's case even when command verbs are folded.
    static func compose(_ raw:String, explicit:Bool) -> GoalPlan? {
        guard raw.count <= 700,GoalPlanner.safe(raw) else { return nil }
        var input = IntentRouter.clean(raw)
        let end = #"(?:\s*,\s*(?:y\s+)?|\s*;\s*|\s+y\s+)(?:(?:luego|despu[eé]s|por [uú]ltimo)\s+)?(?:res[uú]me(?:lo|la|melo|mela|me su contenido|me el contenido)|hazme un resumen(?: de (?:la p[aá]gina|su contenido))?|dame las ideas principales)[.?!]*$"#
        let suffix = input.range(of:end,options:[.caseInsensitive,.regularExpression])
        if let suffix { input = String(input[..<suffix.lowerBound]) }
        let parts = WorkflowIntent.clauses(input)
        guard !parts.isEmpty, parts.count <= 5, !parts.contains(where:\.isEmpty) else { return nil }
        var apps:[Action] = []
        for (i,part) in parts.enumerated() {
            if let time = Toolset.direct(part), time.count == 1, time.first?.key == "time" {
                apps.append(contentsOf:time)
                continue
            }
            if let opening = GoalPlanner.localOpenings(part) {
                apps.append(contentsOf:opening.actions)
                continue
            }
            guard case .plan(var request) = WebIntent.route(parts[i...].joined(separator:" y ")),
                  request.mode == .address, !request.input.isEmpty else { return nil }
            request.summarize = suffix != nil
            let extra = !request.follow.isEmpty || !request.topic.isEmpty
            guard explicit || (!apps.isEmpty && (extra || request.summarize)) || (extra && request.summarize),
                  !request.follow.has(#"\by (?:abre|sigue|busca|entra|visita|haz|ve |dime|resume)"#),
                  let ops = steps(for:request), apps.count + ops.count <= 5 else { return nil }
            return GoalPlan(source:"En este Mac",original:raw,actions:GoalPlanner.unique(apps),panel:.web(request))
        }
        return nil
    }
}

enum PageAttempt {
    case loaded(BrowserSnapshot), temporary(String), rejected(String)
}

@MainActor final class PlanReader {
    private var snapshot:BrowserSnapshot?
    private var selection:[ReadingContext.Passage]?
    private(set) var answer:String?
    private(set) var lastRecovered = false
    private(set) var choices:[BrowserLink] = []
    private var selected:BrowserLink?

    private func allowedLink(_ link:BrowserLink,on page:BrowserSnapshot) -> Bool {
        page.links.contains(link) && ReadingStep.publicPage(link.url) &&
        WebURLPolicy.linkAllowed(link.title,url:link.url) && WebURLPolicy.sameOrigin(page.url,link.url) &&
        WebURLPolicy.documentIdentity(link.url) != WebURLPolicy.documentIdentity(page.url)
    }

    func choose(_ candidate:BrowserLink) -> Bool {
        guard let page = snapshot,choices.contains(candidate),allowedLink(candidate,on:page) else { return false }
        selected = candidate
        choices = []
        return true
    }
    func discardText() { snapshot = nil; selection = nil; selected = nil; choices = [] }

    static func load(_ url:URL) async -> PageAttempt {
        guard ReadingStep.publicPage(url), !Task.isCancelled else { return .rejected("Destino no permitido.") }
        let web = WebNavigator()
        defer { web.cancel() }
        web.navigate(url)
        while web.phase.busy && !Task.isCancelled { try? await Task.sleep(for:.milliseconds(75)) }
        guard !Task.isCancelled else { return .rejected("Lectura detenida.") }
        if web.phase == .ready, let data = web.snapshot { return .loaded(data) }
        if web.temporaryFailure { return .temporary("La conexión con la página se interrumpió.") }
        return .rejected(web.message.isEmpty ? "No pude leer esa página." : web.message)
    }

    private func read(_ target:URL,services:ExecutionServices,assistant:Assistant,publish:Bool,
                      progress:(String)->Void,allowed:()->Bool) async -> WorkflowResult {
        guard ReadingStep.publicPage(target),allowed() else { return .failed("No puedo leer este destino automáticamente. Revísalo en Navegador web.") }
        for attempt in 0...1 {
            guard allowed() else { return .failed("Lectura interrumpida.") }
            let result = await services.load(target)
            guard allowed() else { return .failed("La autorización de lectura ya no está activa.") }
            switch result {
            case .temporary(let reason):
                guard attempt == 0 else { return .failed(reason + " Comprueba tu conexión y reintenta este paso.") }
                progress("Se interrumpió la conexión. Reintentando una vez la misma lectura…")
                await services.pause(800)
            case .rejected(let reason): return .failed(reason)
            case .loaded(let data):
                guard ReadingStep.publicPage(data.url), WebURLPolicy.sameOrigin(target,data.url),
                      WebURLPolicy.documentIdentity(target) == WebURLPolicy.documentIdentity(data.url) else {
                    return .failed("El destino final ha cambiado. Revisa la redirección en Navegador web.")
                }
                guard ReadingContext(snapshot:data) != nil else { return .failed("No encontré texto legible en la página de destino.") }
                snapshot = data; selection = nil
                lastRecovered = attempt == 1
                if publish {
                    assistant.recentContext.rememberWebRead(data)
                    answer = "Página leída en sesión aislada · " + data.url.absoluteString
                }
                return .verified(data.url.absoluteString + " · \(data.text.count) caracteres visibles" + (data.partial ? " · lectura parcial" : ""))
            }
        }
        return .failed("No hay lectura disponible.")
    }

    func run(_ op:ReadingStep,services:ExecutionServices,assistant:Assistant,intermediate:Bool,progress:(String)->Void,allowed:()->Bool) async -> WorkflowResult {
        lastRecovered = false
        guard allowed(),op.valid else { return .failed("Lectura no autorizada.") }
        if case .page(let url) = op {
            progress("Leyendo en una sesión aislada…")
            return await read(url,services:services,assistant:assistant,publish:!intermediate,progress:progress,allowed:allowed)
        }
        guard let page = snapshot,let context = ReadingContext(snapshot:page) else { return .failed("Falta la lectura anterior.") }
        switch op {
        case .link(let label):
            let destination:BrowserLink
            if let selected { destination = selected }
            else {
                switch BrowserTools.resolve(label,in:page) {
                case .automatic(let link): destination = link
                case .missing: return .failed("El enlace pedido no aparece en la página leída.")
                case .choose(let matches):
                    choices = matches.filter { allowedLink($0,on:page) }
                    guard !choices.isEmpty else { return .failed("Los candidatos requieren revisión en Navegador web.") }
                    return .failed("Hay varias coincidencias. Elige el destino para continuar.")
                case .confirmation(let link):
                    guard allowedLink(link,on:page) else { return .failed("El destino requiere una revisión independiente en Navegador web.") }
                    choices = [link]
                    return .failed("El nombre se parece, pero no coincide exactamente. Comprueba el destino.")
                }
            }
            guard allowedLink(destination,on:page) else { return .failed("No pude comprobar el destino del enlace.") }
            progress("Enlace encontrado. Leyendo el destino…")
            let result = await read(destination.url,services:services,assistant:assistant,publish:true,progress:progress,allowed:allowed)
            if result.ok { selected = nil }
            return result
        case .matches(let query):
            let parts = page.passages(topic:query).filter { MemoryPrivacy.safeContent($0.text) }
            guard !parts.isEmpty else { return .failed("No encontré «\(query)» en el texto disponible.") }
            selection = parts.prefix(5).map { .init(location:"Coincidencia",text:String($0.text.prefix(750))) }
            answer = "Coincidencias con «\(query)»\n" + parts.prefix(2).map { String($0.text.prefix(360)) }.joined(separator:"\n") + "\nFuente · " + page.url.absoluteString
            return .verified("Fragmentos encontrados en el texto leído: \(parts.count).")
        case .summary:
            let passages = selection ?? context.select("Resume el texto")
            progress("Preparando el resumen en este Mac…")
            let generated = await services.summarize(passages)?.trimmingCharacters(in:.whitespacesAndNewlines)
            guard allowed() else { return .failed("Resumen interrumpido.") }
            let footer = "\n\nFuente · " + page.url.absoluteString + " · selección parcial"
            guard let text = generated,MemoryPrivacy.safeContent(text) else {
                answer = "No pude generar el resumen local. Estos son dos fragmentos de la lectura.\n" + passages.prefix(2).map { String($0.text.prefix(320)) }.joined(separator:"\n") + footer
                return .failed("Falló el resumen local. Puedes reintentarlo sin volver a cargar la página.")
            }
            answer = text + footer
            return .verified("Resumen local generado con \(passages.count) fragmentos. Revisa el contenido con la fuente.")
        case .page: return .failed("Destino no válido.")
        }
    }
}
