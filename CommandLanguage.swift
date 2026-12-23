import Foundation

extension String {
    func has(_ pattern:String) -> Bool { range(of:pattern,options:[.regularExpression,.caseInsensitive]) != nil }
    func replacingPattern(_ pattern:String,_ replace:String = "") -> String {
        replacingOccurrences(of:pattern,with:replace,options:[.regularExpression,.caseInsensitive])
    }
    func group(_ pattern:String,_ index:Int = 1) -> String? {
        guard let re = try? NSRegularExpression(pattern:pattern,options:.caseInsensitive),
              let m = re.firstMatch(in:self,range:NSRange(startIndex...,in:self)),index < m.numberOfRanges,
              let r = Range(m.range(at:index),in:self) else { return nil }
        return String(self[r])
    }
}

enum PanelDestination {
    case web(WebRequest), document(DocumentRequest), calculator(CalculatorRequest)
    case study(TimedStudyRequest), agenda(AgendaFilter)
    var summary:String {
        switch self {
        case .web(let r):
            var s = "Revisar en Web · " + r.input
            if !r.topic.isEmpty { s += " → buscar " + r.topic }
            if r.summarize { s += " → resumen local" }
            if !r.follow.isEmpty { s += " → enlace " + r.follow }
            return s
        case .document(let r): return "Revisar en Archivos · \(r.scope.rawValue) · \(r.query)"
        case .calculator(let r): return "Preparar en Calculadora · " + r.expression
        case .study(let r): return NaturalIntent.timed(r).label
        case .agenda(let f): return "Consultar Agenda · " + f.label
        }
    }
}

struct AgendaFilter: Equatable {
    var period: AgendaPeriod
    var subject: String? = nil
    var kind: String? = nil
    var otherKinds: [String] = []
    var kindLabel: String? { kind.map { ([$0] + otherKinds).joined(separator:" o ") } }
    var label:String { [Optional(period.rawValue),subject,kindLabel].compactMap { $0 }.joined(separator:" · ") }
    var filtered:Bool { subject != nil || kind != nil }
    func includes(_ item:AgendaItem) -> Bool {
        guard kind == nil || kind == item.kind || otherKinds.contains(item.kind) else { return false }
        guard let subject else { return true }
        return (item.subject ?? "").components(separatedBy:", ").contains(subject)
    }
    static func parse(_ q:String,previous:AgendaFilter? = nil) -> AgendaFilter? {
        let term = IntentRouter.topic(in:q)
        guard term != "materia por elegir",let period = IntentRouter.period(in:q),
              !q.has(#"\b(?:pasado manana|ayer|lunes|martes|miercoles|jueves|viernes|sabado|domingo|mes|fin de semana)\b"#) else { return nil }
        var filter = previous ?? .init(period:period)
        if q.has(#"\b(?:hoy|manana|semana|dias)\b"#) { filter.period = period }
        if let topic = StudyTopic.all.first(where:{ $0.aliases.contains(term) }) {
            filter.subject = ["Kant","Antinomias de Kant"].contains(topic.title) ? "Filosofía" : topic.title
        }
        let kinds = [(#"\bexamen(?:es)?\b"#,"Examen"),(#"\bentregas?\b"#,"Entrega"),(#"\b(?:tareas?|deberes)\b"#,"Tarea")].filter { q.has($0.0) }
        if let hit = kinds.first {
            filter.kind = hit.1
            filter.otherKinds = kinds.dropFirst().map { $0.1 }
        }
        if q.has(#"\b(?:todas las materias|todas las asignaturas)\b"#) { filter.subject = nil }
        if q.has(#"\b(?:todo|todos los pendientes)\b"#) { filter.kind = nil; filter.otherKinds = [] }
        return filter
    }
}

enum MissingDetail {
    case browser, address, root, period(String), subject(Int?), search
    var prompt:String {
        switch self {
        case .browser: return "¿Qué navegador prefieres, Chrome o Safari?"
        case .address: return "¿Qué página quieres abrir? Puedes decir el dominio, por ejemplo «chess punto com»."
        case .root: return "¿De qué número quieres la raíz cuadrada en la Calculadora?"
        case .period: return "¿Para cuándo consulto la Agenda? Puedes elegir hoy, mañana, esta semana, la próxima o los próximos siete días."
        case .subject(let min): return "¿Qué materia quieres repasar" + (min.map { " durante \($0) minutos" } ?? "") + "?"
        case .search: return "¿Qué quieres buscar en Google?"
        }
    }
}

enum PlanDecision {
    case simple(NaturalIntent), panel(PanelDestination), workflow(WorkflowRequest)
    case recent(RecentRoute), memory(MemoryRoute), ask(MissingDetail)
    case source(String), uncertain([String]), blocked(String)
    static let incomplete = PlanDecision.blocked("No puedo validar todos los pasos juntos. He dejado el plan sin ejecutar. Puedes empezar por una sola tarea.")
}

enum CommandLanguage {
    static let verbs = ["abre","abreme","abrir","abrelo","busca","buscame","buscar","prepara","preparame","organiza","organizame","montame","ponme","calcula","calculame","muestra","revisa","consulta","encuentra","visita","estudiar","repasar"]
    static let names = ["classroom","notion","safari","chrome","calculadora","calendario","descargas","documentos","ajustes","finder","portal"]
    static let subjects = Array(Set(StudyTopic.all.flatMap(\.aliases).filter { !$0.contains(" ") && $0.count >= 5 }))
    static let studyWords = ["estudio","estudiar","repasar","sesion","minutos","repaso","horas","temporizador"] + subjects
    static let open = #"^(?:(?:quiero|necesito|me gustar[ií]a|vamos a)\s+)?(?:me )?(?:[aá]bre(?:me|s)?|abrir(?:me)?|abras|abrieses|abrieras|abrime|pon(?:me|er|es|gas)|ponerme|visita(?:r|me)?|inicia(?:r)?|arranca(?:r)?|[ée]ntra(?:r)? (?:en|a)|ir a|ve a|(?:ll[eé]vame|llevarme) (?:al|a)|accede(?:r)? a|navega(?:r)? (?:a|por|en))\s+"#

    // One insertion, removal, substitution or transposition. Only for a known
    // slot vocabulary; never fuzzy-match a URL, a number, a search or a path.
    static func near(_ token:String,in words:[String]) -> String? {
        if words.contains(token) { return token }
        guard (4...20).contains(token.count),token.allSatisfy(\.isLetter) else { return nil }
        let a = Array(token)
        let candidates = words.filter { word in
            guard word.count >= 5,abs(word.count-a.count) <= 1 else { return false }
            let b = Array(word)
            if a.count == b.count {
                let different = a.indices.filter { a[$0] != b[$0] }
                if different.count == 1 { return true }
                guard different.count == 2,different[0]+1 == different[1] else { return false }
                let i = different[0]
                return a[i] == b[i+1] && a[i+1] == b[i]
            }
            let (short,long) = a.count < b.count ? (a,b) : (b,a)
            let first = short.indices.first { short[$0] != long[$0] } ?? short.count
            return short.dropFirst(first).elementsEqual(long.dropFirst(first+1))
        }
        return candidates.count == 1 ? candidates.first : nil
    }

    static func cleaned(_ raw:String) -> String {
        var s = IntentRouter.clean(raw).replacingPattern(#"\s+"#," ")
            .replacingPattern(#"^(?:(?:oye|vale|venga|bueno|a ver(?! si)|pues|porfa(?:vor)?|por favor|jarvis|ahora|primero)[,:\s¿¡]+)+"#)
            .replacingPattern(#"[, ]+(?:porfa|porfi|por favor|cuando puedas|si puedes|muchas gracias|gracias)$"#)
        s = IntentRouter.clean(s)
        if IntentRouter.protected(IntentRouter.normalized(s),raw:raw) { return s }
        s = s.replacingPattern(#"^(?:(?:a ver si|me gustar[ií]a que|te importar[ií]a|ser[ií]a posible|me har[ií]as el favor de|(?:me )?(?:puedes|podr[ií]as)|(?:quiero|necesito) que|me vendr[ií]a bien que)\s+)+"#)
        if s.has(#"^(?:tengo|dispongo|me quedan|solo tengo)\b"#) {
            s = s.replacingPattern(#"[, ]+(?:m[oó]ntame algo|organ[ií]zame algo|hazme un plan)$"#)
        }
        if let first = s.split(separator:" ").first {
            let f = ControlIntent.normalize(String(first))
            if !["como","sobre","tengo","puedo","donde","quien","cuando","cual","cuanto","hacer","quiero","dime","tienes","vamos","preparar","imagina","sabes","entiendes","explica","busco","abrio","estoy","estudie","estas","abrela","pones","visitar","sigue","entre","muestra","ensena"].contains(f),
               let word = near(f,in:verbs),word != f { s = word + String(s.dropFirst(first.count)) }
        }
        return s
    }
    static func studyText(_ s:String) -> String {
        guard !s.contains("."),!s.has(#"\b(?:busca\w*|pdf|archivo|google|internet|documento|web|www|recuerda|memoria)\b"#),
              s.count < 400,s.has(#"\b(?:estudi\w*|repa\w*|tengo|ses\w*|monta\w*|prepara\w*|organiz\w*|hazme|dedica\w*|min\w*|horas?|agenda|examen\w*)\b"#) else { return s }
        return s.split(separator:" ").map { part -> String in
            let word = String(part)
            if ["fisico","quimico","inglesa","historia","sesiones","estudie","estudia","estudios","estudian","repasa","minuto","hora","estudiando","estudias","dedicar","estoy","sesion","menos","tengo","repasos","pasado","primero","segundo","ultima","tenia","queria","quiero","revisa","clase","antes","tarea","tareas"].contains(word) { return word }
            return near(word,in:studyWords) ?? word
        }.joined(separator:" ")
    }
    static func app(_ raw:String) -> Action? {
        var t = IntentRouter.normalized(raw).replacingPattern(#"^(?:la (?:app|aplicacion) (?:de )?|la carpeta (?:de )?|el |la |los |las |mi |mis )"#)
        t = t.replacingPattern(#"^(?:google |el )(?=classroom|chrome)"#)
        if t.has(#"^class ?room (?:del cole(?:gio)?|con (?:mi |la )?cuenta (?:del cole(?:gio)?|escolar))$"#) { t = "classroom" }
        if t == "class room" { t = "classroom" }
        if t == "calcu" { t = "calculadora" }
        guard !t.contains("."),!t.has(#"\b(?:o|y|no|sin)\b"#) else { return nil }
        let corrected = near(t,in:names) ?? t
        if let a = Toolset.direct("abre " + corrected),a.count == 1,a[0].key != "search" { return a[0] }
        return nil
    }
    static func domain(_ input:String) -> String? {
        let original = IntentRouter.clean(input)
        let t = ControlIntent.normalize(original)
        if let known = ["iana":"https://www.iana.org/","wikipedia":"https://es.wikipedia.org/","rae":"https://www.rae.es/","boe":"https://www.boe.es/"][t] { return known }
        var token = original
        if t.has(#"^(?:[a-z0-9-]+(?: punto |[.]))+[a-z]{2,}$"#),t.contains(" punto ") {
            token = t.replacingOccurrences(of:" punto ",with:".")
        }
        guard !token.has(#"\s|\.(?:pdf|txt|docx|xlsx|pptx|md)$"#),
              let checked = WebURLPolicy.parsed(token) else { return nil }
        return checked.absoluteString
    }
    static func frontApp(_ q:String) -> Action? {
        let anchored = q.group(#"^(?:trae(?:me)?|pon(?:me)?|quiero tener|pasa(?:me)?|coloca\w*) (.+?) (?:en (?:un )?primer plano|a primer plano|delante|al frente|en pantalla)$"#)
            ?? q.group(#"^(?:trae(?:me)?|pon(?:me)?|pasa(?:me)?) (?:en primer plano|a primer plano|al frente|delante) (.+)$"#)
        return anchored.flatMap(app)
    }
    static func fileRequest(_ q:String) -> DocumentRequest? {
        guard !q.has(#"\b(?:internet|google|drive|notion|classroom|y luego|despues|o|mueve|elimina)\b"#),
              let target = q.group(#"^(?:donde (?:tengo|esta|guarde|deje|descargue|met[ií]|se guardo)|no encuentro|se me (?:perdio|ha perdido)|necesito (?:localizar|encontrar)|me (?:buscas|localizas|encuentras)|tienes (?:a mano|localizado)) (.+)$"#),
              target.has(#"\b(?:pdf|archivo|documento|boletin|apuntes)\b"#),
              case .plan(let doc) = DocumentIntent.route("busca " + target),
              !doc.query.isEmpty else { return nil }
        return doc
    }

    static func navigation(_ raw:String) -> PlanDecision? {
        let folded = IntentRouter.normalized(raw)
        guard raw.has(open) || folded.has(#"^(?:[a-z0-9-]+ punto )+[a-z]{2,}$"#) ||
              folded.has(#"^(?:https://|www\.)\S+$"#) || domain(raw) != nil && raw.contains(".") else { return nil }
        var target = raw.replacingPattern(open)
        if target.has(#"^(?:el |mi |un )?navegador$"#) { return .ask(.browser) }
        if target.has(#"^(?:la |una )?(?:web|p[aá]gina(?: web)?|direcci[oó]n web)$"#) { return .ask(.address) }
        var browser: String?
        for pattern in [#"\s+(?:en|con|usando|desde) (?:el |mi )?(?:navegador )?(?:google )?(chrome|safari|navegador)$"#,
                        #"^(?:en |con |usando |desde )?(?:google )?(chrome|safari) (?:en |con )?(?=(?:https://|www\.|\S+\.|\S+ punto ))"#] {
            if let b = target.group(pattern) {
                guard browser == nil else { return .incomplete }
                browser = b.lowercased()
                target = target.replacingPattern(pattern)
            }
        }
        target = target.replacingPattern(#"^(?:(?:la )?(?:web|p[aá]gina)(?: web)? (?:de )?|el sitio(?: web)? (?:de )?|la (?:app|aplicaci[oó]n) de )"#)
        if let address = domain(target) {
            if let browser {
                guard let a = Toolset.validate(browser == "safari" ? "safariURL" : browser == "chrome" ? "chromeURL" : "browserURL",address) else { return .incomplete }
                return .simple(.actions([a]))
            }
            return .panel(.web(WebRequest(input:address)))
        }
        if browser == nil,let value = app(target) { return .simple(.actions([value])) }
        if target.has(#"^(?:https?://|www\.|\S+\.|\S+ punto )"#) && !target.has(#"\.(?:pdf|txt|docx|xlsx|pptx|md)\b"#) {
            return .blocked("No puedo validar esa dirección completa. Usa un dominio público HTTPS o revisa el destino en Web.")
        }
        return nil
    }
}
