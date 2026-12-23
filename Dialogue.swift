import Foundation
import FoundationModels

// The language model chooses a goal and quotes evidence. No invented commands,
// application identifiers, durations, web destinations or file paths cross this boundary.
enum SemanticGoal: String, CaseIterable {
    case talk, study, agenda, openApp, website, findFile, searchWeb, calculator, screen, clarify
}

enum LocalUnderstanding {
    static func checked(_ goal: SemanticGoal, quote: String, raw: String) -> PlanDecision? {
        let q = IntentRouter.normalized(raw), value = IntentRouter.clean(quote)
        let literal = !value.isEmpty && value.count <= 400 && raw.range(of:value,options:[.caseInsensitive,.diacriticInsensitive]) != nil
        guard !IntentRouter.protected(q,raw:raw), !q.has(CommandPlanner.risk),
              !q.has(#"\b(?:no|nunca|ni|sin permiso|si acaso|en vez de|supongamos|imaginemos)\b"#),
              WorkflowIntent.clauses(raw).count == 1 else { return nil }
        switch goal {
        case .talk: return .simple(.conversation)
        case .study: return CommandPlanner.studyPlan(q,inferred:true)
        case .agenda:
            guard q.has(CommandPlanner.event) || q.has(#"\b(?:me toca|para cuando|que hay para|me vence|me queda por hacer)\b"#) else { return nil }
            guard let filter = AgendaFilter.parse(q) else { return .ask(.period(q)) }
            return .panel(.agenda(filter))
        case .openApp:
            // The named app can also be recovered directly from a focus command.
            // A generated phrase never serves as evidence by itself.
            let focus = CommandLanguage.frontApp(q)
            guard let a = focus ?? (literal ? CommandLanguage.app(value) : nil),
                  !q.has(#"\b(?:archivo|pdf|buscar|busca|diferencia|comparar|o|y)\b|://|\w\.\w"#),
                  !CalculatorRequest.calculationRequested(q),
                  q.has(#"\b(?:abr\w*|pon\w*|entr\w*|llev\w*|necesit\w*|arranc\w*|primer plano|inici\w*|mostrar\w*|ir a|sac\w*|ense[nñ]\w*|tira\w*|usar|pas\w*|enciend\w*)\b"#)
            else { return nil }
            let mentioned = Set(q.split(whereSeparator:{ !$0.isLetter }).compactMap { CommandLanguage.app(String($0))?.key })
            guard mentioned.subtracting([a.key]).isEmpty else { return nil }
            return .simple(.actions([a]))
        case .website:
            guard literal, let url = CommandLanguage.domain(value),
                  let token = raw.split(whereSeparator:\.isWhitespace).first(where: { IntentRouter.clean(String($0)).lowercased() == value.lowercased() }),
                  let originalURL = CommandLanguage.domain(String(token)), originalURL == url,
                  !q.has(#"\b(?:y|o|chrome|safari)\b"#) else { return nil }
            return .panel(.web(.init(input:originalURL)))
        case .searchWeb, .findFile:
            if case .findFile = goal, let doc = CommandLanguage.fileRequest(q) { return .panel(.document(doc)) }
            guard literal, let range = raw.range(of:value,options:[.caseInsensitive,.diacriticInsensitive]),
                  !q.has(#"\b(?:envia|manda|borra|y luego|despues)\b"#) else { return nil }
            let term = String(raw[range])
            guard term.count < IntentRouter.clean(raw).count else { return nil }
            if case .findFile = goal {
                guard q.has(#"\b(?:pdf|documento|archivo|apuntes|boletin|descargas|escritorio)\b"#), term.count <= 180,
                      !q.has(#"\b(?:google|internet|drive|classroom|notion)\b"#) else { return nil }
                let folder: DocumentScope = q.has(#"\bescritorio\b"#) ? .desktop : q.has(#"\bdocumentos\b"#) ? .documents : .downloads
                return .panel(.document(.init(query:term,kind:q.has(#"\bpdf\b"#) ? .pdf : .all,scope:folder)))
            }
            guard q.has(#"\b(?:google|internet|en la web)\b"#), !q.has(#"\b(?:mis archivos|mi mac|mis documentos|mi memoria|mis notas)\b"#),
                  let a = Toolset.validate("search",term) else { return nil }
            return .simple(.actions([a]))
        case .calculator: return CommandPlanner.calculation(q).map { .panel(.calculator($0)) }
        case .screen:
            guard q.has(#"\b(?:ventana|pantalla)\b"#) else { return nil }
            return .simple(.vision)
        case .clarify: return nil
        }
    }

    @MainActor static func infer(_ raw: String) async throws -> PlanDecision? {
        let session = LanguageModelSession(instructions:"""
        Clasifica una petición de Usuario, en español. No actúes ni contestes. Copia en quote solo palabras literales del mensaje cuando proceda.
        talk: conversación, preguntas de clase, explicación o consejos; nunca conviertas una mención o ejemplo en una orden.
        study: organizar tiempo de estudio. agenda: ver tareas y fechas. openApp: traer al frente una aplicación o carpeta, copia su nombre.
        website: visitar un sitio, copia el dominio completo. findFile: localizar un archivo local, copia el tema o nombre.
        searchWeb: búsqueda explícita en Internet, copia la consulta. calculator: operar en la app Calculadora. screen: analizar pantalla.
        Si es una orden ambigua, peligrosa o con objetivos que no puedes separar, usa clarify.
        """)
        let q = IntentRouter.normalized(raw)
        // Constrain the local decoder to *possible* domains. A readable result
        // does not imply authorization. checked() still validates every value.
        var candidates: [SemanticGoal] = [.talk,.clarify]
        if q.has(CommandPlanner.study) || !IntentRouter.topic(in:q).isEmpty { candidates.append(.study) }
        if q.has(CommandPlanner.event) || q.has(#"\b(?:me toca|para cuando|que hay para|me vence|me queda por hacer)\b"#) { candidates.append(.agenda) }
        if q.split(whereSeparator:{ !$0.isLetter }).contains(where:{ CommandLanguage.app(String($0)) != nil }) { candidates.append(.openApp) }
        if q.has(#"(?:\w\.\w| punto |\b(?:wikipedia|iana|boe|rae)\b)"#) { candidates.append(.website) }
        if q.has(#"\b(?:pdf|documento|archivo|apuntes|boletin|descargas|escritorio)\b"#) { candidates.append(.findFile) }
        if q.has(#"\b(?:google|internet|en la web)\b"#) { candidates.append(.searchWeb) }
        if q.has(#"\b(?:calculadora|calcu)\b"#) { candidates.append(.calculator) }
        if q.has(#"\b(?:pantalla|ventana)\b"#) { candidates.append(.screen) }
        let goal = DynamicGenerationSchema(name:"Goal",anyOf:candidates.map(\.rawValue))
        let quotes = raw.split(whereSeparator:\.isWhitespace).map { IntentRouter.clean(String($0)) }
            .filter { !$0.isEmpty && (CommandLanguage.app($0) != nil || CommandLanguage.domain($0) != nil) }
        let needsFreeText = candidates.contains(.findFile) || candidates.contains(.searchWeb)
        let choices = Array(Set(quotes)).sorted()
        let quoted: DynamicGenerationSchema = needsFreeText || choices.isEmpty
            ? .init(type:String.self) : .init(name:"Mention",anyOf:choices)
        var properties: [DynamicGenerationSchema.Property] = [
            .init(name:"goal",description:"El objetivo único del usuario.",schema:goal)
        ]
        if needsFreeText || !choices.isEmpty {
            properties.append(.init(name:"quote",description:"Nombre o término que aparece en el mensaje.",schema:quoted))
        }
        let schema = try GenerationSchema(root:.init(name:"Choice",properties:properties),dependencies:[])
        let answer = try await session.respond(to:raw, schema:schema, options:.init(sampling:.greedy,maximumResponseTokens:180))
        guard let kind = SemanticGoal(rawValue:try answer.content.value(String.self,forProperty:"goal")) else { return nil }
        let quote = (try? answer.content.value(String.self,forProperty:"quote")) ?? ""
        if CommandLine.arguments.contains("--understanding-live-test") { print("Local suggestion",kind.rawValue,quote.prefix(80)) }
        return checked(kind,quote:quote,raw:raw)
    }

    @MainActor static func resolve(_ clauses: [String], active: Bool) async throws -> PlanDecision? {
        guard (1...3).contains(clauses.count) else { return nil }
        var result: [PlanDecision] = []
        for raw in clauses {
            try Task.checkCancellation()
            let clean = CommandLanguage.cleaned(raw)
            let direct = CommandPlanner.one(clean,active:active)
            if case .uncertain = direct {
                guard let resolved = try await infer(raw) else { return nil }
                result.append(resolved)
            } else { result.append(direct) }
        }
        return CommandPlanner.combine(result)
    }
}

// Short-lived, typed dialogue. New independent turns clear any unfilled slot.
// A correction prepares a new review. It cannot confirm or replay an action.
struct TaskDialogue {
    var missing: MissingDetail?
    var previous: PanelDestination?
    var updated: Date = .distantPast

    mutating func record(_ d: PlanDecision) {
        missing = nil
        previous = nil
        switch d {
        case .ask(let detail): missing = detail
        case .panel(let p): previous = p
        default: break
        }
        updated = Date()
    }

    static func durationAnswer(_ q: String, previous: String) -> PlanDecision? {
        let reply = NaturalDuration.colloquial(q)
            .replacingPattern(#"^(?:(?:no,? |y |pues |mejor |solo |unos |unas |durante |de |que sean |ponme |hazlo de |ahora |en vez de eso |esta vez |aproximadamente |alrededor de )+)"#)
            .replacingPattern(#"\s*,?\s+(?:mas o menos|aproximadamente|por ahi|o asi)$"#)
        if reply.has(#"^(?:un (?:rato|ratito|ratillo)|un poco|poco tiempo|lo que veas|no se|lo que tu digas)$"#) {
            return .simple(.askDuration(previous))
        }
        let topic = IntentRouter.topic(in:reply)
        guard !reply.has(#"\b(?:abre\w*|busca\w*|borra\w*|no|ni|quiero|estudiar|estudio|sesion|pon\w*|agenda|examen|cuanto|tengo|ver|hacer|consulta\w*|calcula\w*)\b"#) else { return nil }
        var rest = reply
        if let t = StudyTopic.all.first(where: { $0.aliases.contains(topic) }) {
            for alias in t.aliases.sorted(by: { $0.count > $1.count }) {
                rest = rest.replacingPattern(#"\b"# + NSRegularExpression.escapedPattern(for:alias) + #"\b"#," ")
            }
        }
        if let span = rest.range(of:#"\s+(?:de|para)\s+(?!hora\b)[a-z]+(?: [a-z]+)?$"#,options:.regularExpression),
           !rest.has(CommandPlanner.risk) {
            let time = String(rest[..<span.lowerBound])
            if NaturalDuration.standalone(time),case .minutes(let n) = NaturalDuration.parse(time,allowBare:true) {
                return .ask(.subject(n))
            }
        }
        rest = rest.replacingPattern(#"\b(?:de(?! hora\b)|para|pero|durante|solo|mejor|unos|unas)\b"#," ")
            .replacingPattern(#"\s+"#," ").trimmingCharacters(in:CharacterSet(charactersIn:" ,"))
            .replacingPattern(#"^(?:y )|(?: y)$"#)
        guard NaturalDuration.standalone(rest) else {
            if rest.has(#"^(?:entre |(?:\d+|[a-z]+) o )"#),case .invalid = NaturalDuration.parse(rest) { return .simple(.askDuration(previous)) }
            return nil
        }
        let subject = topic.isEmpty ? previous : topic
        switch NaturalDuration.parse(rest,allowBare:true) {
        case .minutes(let n): return .panel(.study(.init(minutes:n,requestedTopic:subject)))
        case .invalid: return .simple(.askDuration(subject))
        case .absent: return nil
        }
    }

    func follow(_ raw: String) -> PlanDecision? {
        guard Date().timeIntervalSince(updated) < 600 else { return nil }
        let q = IntentRouter.normalized(raw)
        if missing != nil && ["no","dejalo","da igual","olvidalo","cancelar","cancela","nada"].contains(q) {
            return .blocked("De acuerdo, he descartado la petición.")
        }
        let reply = q.replacingPattern(#"^(?:(?:no,? |pero |mejor |y |ahora |pues |esta vez |quiero |de |para |con |en |el |la |solo )+)"#)
        guard !reply.isEmpty, !reply.has(CommandPlanner.risk), !reply.has(#"\b(?:no|nunca|ni|si|luego|despues)\b"#),
              WorkflowIntent.clauses(raw).count == 1 else { return nil }
        if let missing {
            switch missing {
            case .browser:
                if ["chrome","safari","google chrome"].contains(reply), let a = CommandLanguage.app(reply) { return .simple(.actions([a])) }
            case .address:
                if let address = CommandLanguage.domain(IntentRouter.clean(raw)) { return .panel(.web(.init(input:address))) }
            case .root:
                let number = reply.replacingPattern(#"^(?:del |numero |del numero )"#)
                if let r = CalculatorRequest.parse(command:"raiz cuadrada de " + number) { return .panel(.calculator(r)) }
            case .period(let query):
                let period = reply == "proxima" || reply == "que viene" ? "proxima semana" : reply
                if period.has("^(?:" + CommandPlanner.timeframe + ")$"),
                   let range = IntentRouter.period(in:period) {
                    var f = AgendaFilter.parse(query.replacingPattern(CommandPlanner.timeframe," ")) ?? .init(period:range)
                    f.period = range
                    return .panel(.agenda(f))
                }
            case .subject(let minutes):
                if let t = StudyTopic.all.first(where:{ $0.aliases.contains(reply) }) {
                    if let m = minutes { return .panel(.study(.init(minutes:m,requestedTopic:t.aliases[0]))) }
                    return .simple(.askDuration(t.aliases[0]))
                }
            case .search:
                if !q.has(CommandPlanner.taskSignal), !IntentRouter.protected(q,raw:raw), !q.has(#"\b(?:mis|mi|pdf|documento|archivo|clave|correo|contraseña)\b"#), MemoryPrivacy.allowed(raw), let a = Toolset.validate("search",raw) { return .simple(.actions([a])) }
            }
        }
        guard let previous, q.has(#"^(?:no,? mejor|no,? de|mejor|pero|y |ahora |en vez de|hazlo |esta vez |lo mismo |otra (?:igual|de)|cambia\w* )"#) else { return nil }
        switch previous {
        case .study(let prev):
            if let d = Self.durationAnswer(q,previous:prev.requestedTopic) { return d }
            if let t = StudyTopic.all.first(where:{ $0.aliases.contains(reply) }) {
                return .panel(.study(.init(minutes:prev.minutes,requestedTopic:t.aliases[0])))
            }
        case .agenda(let f):
            if reply.has(#"^(?:hoy|manana|esta semana|proxima semana|semana que viene|proximos (?:7|siete) dias|(?:los |las )?(?:examenes|entregas|tareas)(?: de (?:hoy|manana))?|todo|todas las materias)$"#) ||
                StudyTopic.all.contains(where:{ $0.aliases.contains(reply) }) {
                if let next = AgendaFilter.parse(reply,previous:f) { return .panel(.agenda(next)) }
            }
        case .calculator(let c):
            if c.requiresScientific {
                let v = reply.replacingPattern(#"^(?:del |numero |raiz de )"#)
                if let r = CalculatorRequest.parse(command:"raiz cuadrada de " + v) { return .panel(.calculator(r)) }
            }
        case .web(let w):
            if ["safari","chrome","google chrome"].contains(reply), let url = WebURLPolicy.destination(w.input,mode:w.mode),
               w.follow.isEmpty,w.topic.isEmpty,let a = Toolset.validate(reply == "safari" ? "safariURL" : "chromeURL",url.absoluteString) { return .simple(.actions([a])) }
        case .document(var doc):
            if doc.recent == nil, let scope = DocumentScope.allCases.first(where: { $0 != .custom && ControlIntent.normalize($0.rawValue) == reply }) {
                doc.scope = scope
                return .panel(.document(doc))
            }
        }
        return nil
    }
}
