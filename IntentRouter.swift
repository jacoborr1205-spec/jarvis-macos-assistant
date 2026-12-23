import Foundation
import FoundationModels

// A closed vocabulary of requests. The planner reuses these single-tool intents after checking complete clauses.
enum NaturalIntent {
    case timer(StudyTimerCommand)
    case agenda(AgendaPeriod)
    case timed(TimedStudyRequest)
    case resources(StudyRequest)
    case askDuration(String)
    case calculator(CalculatorRequest)
    case control(String)
    case vision
    case actions([Action])
    case clarify(String)
    case conversation
    case interpret

    var label: String {
        switch self {
        case .timer(let command):
            switch command {
            case .pause: return "Pausar la sesión"
            case .resume: return "Reanudar la sesión"
            case .skip: return "Pasar al siguiente bloque"
            case .finish: return "Finalizar la sesión"
            case .status: return "Consultar el estado de la sesión"
            }
        case .agenda(let period): return "Consultar la Agenda · " + period.rawValue
        case .timed(let request): return "Preparar estudio · \(request.minutes) min" + (request.requestedTopic.isEmpty ? "" : " · " + request.requestedTopic)
        case .resources(let study): return "Preparar recursos de " + study.name
        case .askDuration(let topic): return "Preparar una sesión" + (topic.isEmpty ? "" : " de " + topic)
        case .calculator(let request): return "Preparar en Calculadora: " + request.expression
        case .control(let target): return target.isEmpty ? "Abrir control de aplicaciones" : "Buscar control: " + target
        case .vision: return "Seleccionar una ventana para analizar"
        case .actions(let actions): return actions.map(\.description).joined(separator: " · ")
        case .clarify(let message): return message
        case .conversation: return "Conversación"
        case .interpret: return "Interpretar solicitud"
        }
    }
}

enum NaturalDuration {
    case absent, invalid, minutes(Int)

    private static let words: [String: Int] = {
        var result = ["un":1, "una":1, "uno":1, "dos":2, "tres":3, "cuatro":4, "cinco":5, "seis":6, "siete":7,
            "ocho":8, "nueve":9, "diez":10, "once":11, "doce":12, "trece":13, "catorce":14, "quince":15,
            "dieciseis":16, "diecisiete":17, "dieciocho":18, "diecinueve":19, "veinte":20, "veintiuno":21,
            "veintiun":21, "veintidos":22, "veintitres":23, "veinticuatro":24, "veinticinco":25,
            "veintiseis":26, "veintisiete":27, "veintiocho":28, "veintinueve":29, "cien":100,
            "ciento veinte":120, "ciento cincuenta":150, "ciento ochenta":180]
        for (tens, value) in [("treinta",30), ("cuarenta",40), ("cincuenta",50), ("sesenta",60),
                              ("setenta",70), ("ochenta",80), ("noventa",90)] {
            result[tens] = value
            for (unit, number) in [("uno",1),("un",1),("dos",2),("tres",3),("cuatro",4),("cinco",5),
                                  ("seis",6),("siete",7),("ocho",8),("nueve",9)] {
                result[tens + " y " + unit] = value + number
            }
        }
        return result
    }()

    private static let number = words.keys.sorted { $0.count > $1.count }.joined(separator:"|")
    private static let numeral = #"(?:-?\d+(?:[,.]\d+)?|"# + number + ")"
    static func colloquial(_ input:String) -> String {
        input.replacingPattern(#"\b(?:horitas|horillas)\b"#,"horas")
            .replacingPattern(#"\b(?:horita|horilla)\b"#,"hora")
            .replacingPattern(#"\b(?:minutitos|minutillos)\b"#,"minutos")
            .replacingPattern(#"\b(?:minutito|minutillo)\b"#,"minuto")
    }
    static func standalone(_ s: String) -> Bool {
        let minutes = numeral + #"\s*(?:mins?|minutos?)"#
        let hours = numeral + #"\s*(?:horas?|h)(?:\s*(?:y )?(?:media|cuarto|"# + minutes + "))?"
        let special = #"media hora|(?:tres cuartos|(?:un )?cuarto) de hora|hora y (?:media|cuarto)"#
        return s.has("^(?:" + [special,numeral,minutes,hours].joined(separator:"|") + ")$")
    }

    static func parse(_ raw: String, allowBare: Bool = false) -> Self {
        let q = colloquial(IntentRouter.normalized(raw))
        if allowBare, let n = Int(q) ?? words[q] { return (10...180).contains(n) ? .minutes(n) : .invalid }
        // Reject ranges and alternatives rather than choosing an endpoint.
        let range = #"\b(?:entre\s+"# + numeral + #"\s+y\s+"# + numeral + "|" +
            numeral + #"\s*(?:-|o|a)\s*"# + numeral + #")\s*(?:min\w*|h\w*)\b"#
        if IntentRouter.matches(range,q) { return .invalid }
        let pattern = #"(?<![\w\d])(-?\d+(?:[,.]\d+)?|media|"# + number + #")\s*(minutos?|mins?|horas?|h)(?:\s+y\s+(media|cuarto))?(?!\w)"#
        let regex = try! NSRegularExpression(pattern: pattern)
        let found = regex.matches(in: q, range: NSRange(q.startIndex..., in: q))
        if found.isEmpty {
            if IntentRouter.matches(#"\btres cuartos de hora\b"#, q) { return .minutes(45) }
            if IntentRouter.matches(#"\bhora y media\b"#, q) { return .minutes(90) }
            if IntentRouter.matches(#"\bhora y cuarto\b"#, q) { return .minutes(75) }
            if IntentRouter.matches(#"\b(?:un )?cuarto de hora\b"#, q) { return .minutes(15) }
            if IntentRouter.matches(#"\b(?:minutos?|mins?|horas?|h)\b"#, q) { return .invalid }
            return .absent
        }
        var values: [(Double, Bool, Range<String.Index>)] = []
        for match in found {
            guard let span = Range(match.range, in: q) else { return .invalid }
            func group(_ i: Int) -> String { Range(match.range(at: i), in: q).map { String(q[$0]) } ?? "" }
            let quantity = group(1), hour = group(2).hasPrefix("h"), fraction = group(3)
            let base = quantity == "media" && hour ? 0.5 : (Double(quantity.replacingOccurrences(of: ",", with: ".")) ?? words[quantity].map(Double.init))
            guard let base, base > 0, (fraction.isEmpty || hour) else { return .invalid }
            let total = base * (hour ? 60 : 1) + (fraction == "media" ? 30 : (fraction == "cuarto" ? 15 : 0))
            values.append((total, hour, span))
        }
        // "una hora y veinte minutos" is additive; unrelated durations are ambiguous.
        if values.count > 1 {
            guard values.count == 2, values[0].1, !values[1].1 else { return .invalid }
            let between = q[values[0].2.upperBound..<values[1].2.lowerBound].trimmingCharacters(in: .whitespaces)
            guard ["", "y"].contains(between) else { return .invalid }
        }
        let value = values.reduce(0.0) { $0 + $1.0 }
        guard value.isFinite, (10...180).contains(value), value.rounded() == value else { return .invalid }
        return .minutes(Int(value))
    }
}

enum IntentRouter {
    static func matches(_ pattern: String, _ q: String) -> Bool { q.range(of: pattern, options: .regularExpression) != nil }

    static func clean(_ raw: String) -> String {
        var q = raw.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "¿?¡!.,;")))
        q = q.replacingOccurrences(of: #"^(?:oye\s*,?\s*)?jarvis\s*[,;:]?\s*"#, with: "", options: [.regularExpression, .caseInsensitive])
        q = q.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "¿?¡!.,;")))
        q = q.replacingOccurrences(of: #"^(?:por favor\s*[,;:]?\s*)|(?:\s*[,;:]?\s*por favor)$"#, with: "", options: [.regularExpression, .caseInsensitive])
        return q.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "¿?¡!.,;")))
    }

    static func normalized(_ raw: String) -> String {
        ControlIntent.normalize(clean(raw)).replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
    }

    static func topic(in q: String) -> String {
        let candidates = StudyTopic.all.flatMap { topic in topic.aliases.map { (alias: $0, topic: topic) } }
            .sorted { $0.alias.count > $1.alias.count }
        var remaining = q
        var hits: [StudyTopic] = []
        for candidate in candidates {
            let pattern = #"\b"# + NSRegularExpression.escapedPattern(for: candidate.alias) + #"\b"#
            if matches(pattern, remaining) {
                if !hits.contains(where: { $0.title == candidate.topic.title }) { hits.append(candidate.topic) }
                remaining = remaining.replacingOccurrences(of: pattern, with: " ", options: .regularExpression)
            }
        }
        if hits.count == 1 { return hits[0].aliases[0] }
        // A specific topic is not the same as a different subject. Never pick between alternatives.
        if hits.count > 1 {
            if hits.allSatisfy({ ["Kant","Antinomias de Kant","Filosofía"].contains($0.title) }) &&
                !matches(#"\b(?:o|y)\b"#, remaining),
               let specific = hits.first(where: { $0.title == "Antinomias de Kant" }) { return specific.aliases[0] }
            return "materia por elegir"
        }
        return ""
    }

    static func studyTopic(_ q: String) -> String {
        let known = topic(in: q)
        guard known.isEmpty else { return known }
        // An explicitly mentioned but unmapped subject must not be silently replaced by the Agenda.
        if matches(#"\b(?:estudiar|repasar|estudio de|repaso de|estudiando|repasando)\s+(?!durante\b|ahora\b|hoy\b|por\b|para\b|un\b|una\b|el tiempo\b|\d|media hora\b|cuarto\b|dos\b|tres\b|diez\b|quince\b|veint\w*\b|treinta\b|cuarenta\b|cincuenta\b|sesenta\b|setenta\b|ochenta\b|noventa\b|cien\b|ciento\b|algo\b|que\b|esta semana\b)[a-z]+"#, q) {
            return "materia por elegir"
        }
        return ""
    }

    static func period(in q: String) -> AgendaPeriod? {
        var choices: [AgendaPeriod] = []
        if matches(#"\b(?:la semana que viene|(?:la )?proxima semana|semana proxima)\b"#, q) { choices.append(.nextWeek) }
        if matches(#"\b(?:proximos (?:7|siete) dias)\b"#, q) { choices.append(.nextSeven) }
        if matches(#"\besta semana\b"#, q) { choices.append(.week) }
        if matches(#"\bmanana\b"#, q) { choices.append(.tomorrow) }
        if matches(#"\bhoy\b"#, q) { choices.append(.today) }
        return choices.count > 1 ? nil : choices.first ?? .week
    }

    static func protected(_ q: String, raw: String) -> Bool {
        // Quoted/conditional, negative and explanatory statements are not instructions.
        if raw.contains("\"") || raw.contains("«") || raw.contains("»") || raw.contains("“") || raw.contains("”") { return true }
        return matches(#"^(?:no\b|nunca\b|si\b|imagina\b|supongamos\b|que pasaria\b|que significa\b|que es\b|que son\b|por que\b|como\b|explica\b|explicame\b|define\b|traduce\b|escribe\b|redacta\b|dime como\b|dime que significa\b|dime por que\b|me explicas\b)"#, q)
    }

    static func route(_ raw: String, activeStudy: Bool = false) -> NaturalIntent {
        let original = clean(raw), q = normalized(raw)
        guard !q.isEmpty else { return .conversation }
        if ["como va la sesion", "como va mi sesion", "como va el estudio"].contains(q) { return .timer(.status) }
        if protected(q, raw: raw) { return .conversation }
        if matches(#"\by (?:envia|borra|elimina|compra|paga|publica|comparte|transfiere|desinstala|formatea)\b"#, q) &&
            matches(#"^(?:abre|pon|quiero|necesito|prepara|organiza|puedes|podrias)\b"#, q) {
            return .clarify("La petición incluye otra acción que no puedo ejecutar de forma segura. No he hecho ningún cambio.")
        }

        // Reuse and preserve the validated existing routes, after common normalization.
        if let command = StudyTimerCommand.parse(q) { return .timer(command) }
        let timerContext = activeStudy || matches(#"\b(?:sesion|temporizador|bloque|estudio)\b"#, q)
        if timerContext {
            let timerRules: [(String, StudyTimerCommand)] = [
                (#"^(?:(?:puedes|podrias) )?(?:pausa(?:r|me)?|pon en pausa|deten momentaneamente)(?: (?:la|el|mi) (?:sesion(?: de estudio)?|estudio|temporizador|bloque))?$"#, .pause),
                (#"^(?:(?:puedes|podrias) )?(?:reanuda(?:r|me)?|continua(?:r)?|sigue|sigamos)(?: (?:con )?(?:la|el|mi) (?:sesion(?: de estudio)?|estudio|temporizador|bloque))?$"#, .resume),
                (#"^(?:siguiente|salta(?:te)?(?: el| este)? bloque|pasa(?:me)? al siguiente(?: bloque)?|avanza al siguiente bloque)$"#, .skip),
                (#"^(?:acaba|termina|finaliza|para|deten|cancela)(?: (?:la|el|mi) (?:sesion(?: de estudio)?|estudio|temporizador))$"#, .finish),
                (#"^(?:cuanto (?:tiempo )?(?:me )?(?:queda|falta)(?: (?:para acabar|para terminar|de estudio|de la sesion|del bloque))?|como va (?:la|mi) sesion)$"#, .status)
            ]
            // "como va" is exempt only if it was not classified as an explanatory question.
            if let rule = timerRules.first(where: { matches($0.0, q) }) { return .timer(rule.1) }
        }

        // Work out study intent compositionally: a study goal + time + optional subject.
        let studySignal = matches(#"\b(?:estudiar|estudio|estudiando|repasar|repaso|repasando|sesion de estudio|deberia estudiar)\b"#, q)
        let studyGoal = matches(#"^(?:(?:puedes|podrias|me puedes|me podrias) )?(?:prepara\w*|organiza\w*|planifica\w*|programa\w*|monta\w*|pon\w*|inicia\w*|empieza\w*|activa\w*|quiero|necesito|vamos a|me gustaria|ayuda\w*|tengo|dispongo|voy a|que deberia|que me recomiendas|que puedo|dedica\w*)\b"#, q)
            || matches(#"\b(?:que deberia estudiar|que estudio|que me recomiendas estudiar|que puedo estudiar)\b"#, q)
        if let legacy = StudyRequest.parse(q) {
            switch NaturalDuration.parse(q) {
            case .minutes(let minutes): return .timed(.init(minutes: minutes, requestedTopic: studyTopic(q)))
            case .invalid: return .askDuration(studyTopic(q))
            case .absent:
                // The old 'Estudio' button and explicit resource-preparation commands still work.
                if q.hasPrefix("quiero estudiar") || q.hasPrefix("vamos a estudiar") {
                    return .askDuration(studyTopic(q))
                }
                return .resources(legacy)
            }
        }
        if studySignal && studyGoal {
            // If combined with a separate action, ask rather than ignore half the request.
            if matches(#"\by (?:abre|envia|borra|escribe|pulsa|busca|cierra)\b"#, q) {
                return .clarify("Puedo preparar la sesión de estudio. ¿Quieres que la hagamos primero?")
            }
            switch NaturalDuration.parse(q) {
            case .minutes(let minutes): return .timed(.init(minutes: minutes, requestedTopic: studyTopic(q)))
            case .invalid: return .askDuration(studyTopic(q))
            case .absent: return .askDuration(studyTopic(q))
            }
        }
        if let period = AgendaPeriod.parse(q) { return .agenda(period) }
        if matches(#"^(?:(?:puedes|podrias|me puedes) )?(?:muestra\w*|ensena\w*|consulta\w*|revisa\w*|abre\w*|dime|que|cuales|tengo|hay)\b"#, q)
            && matches(#"\b(?:agenda|tareas|entregas|examenes|examen|pendiente|pendientes|deberes|obligaciones)\b"#, q) {
            if let range = period(in: q) { return .agenda(range) }
            return .clarify("¿Qué periodo quieres consultar: hoy, mañana, esta semana o la próxima?")
        }
        if let command = CalculatorRequest.command(in: q) {
            return CalculatorRequest.parse(command: command).map(NaturalIntent.calculator) ?? .clarify("No puedo preparar ese cálculo. Indica dos números para suma, resta, multiplicación o división, o un número no negativo para la raíz cuadrada.")
        }
        // Strip polite request framing, not the content of the operation.
        var directBody = q.replacingOccurrences(of: #"^(?:a ver si|me gustaria que|me vendria bien que|te importaria|seria posible)\s+"#, with: "", options: .regularExpression)
        directBody = directBody.replacingOccurrences(of: #"^(?:me puedes|me podrias|puedes|podrias|quiero que|necesito que)\s+"#, with: "", options: .regularExpression)
        for (infinitive, command) in [("pulsar ", "pulsa "), ("presionar ", "presiona "), ("hacer clic en ", "haz clic en "), ("mirar ", "mira "), ("analizar ", "analiza "), ("leer ", "lee ")] where directBody.hasPrefix(infinitive) {
            directBody = command + directBody.dropFirst(infinitive.count)
            break
        }
        let calcBody = directBody.replacingOccurrences(of: #"^(?:calcular|calculame)\s+"#, with: "calcula ", options: .regularExpression)
        if let command = CalculatorRequest.command(in: calcBody) {
            return CalculatorRequest.parse(command: command).map(NaturalIntent.calculator) ?? .clarify("Indica dos números y una operación para la Calculadora.")
        }
        // A request for an unsupported calculation must not degrade into simply opening the app.
        if IntentRouter.matches(#"\bcalculadora\b"#, q) && CalculatorRequest.calculationRequested(q)
            && !IntentRouter.matches(#"^(?:busca|investiga|muestra|explica)\b"#, q) {
            return .clarify("Quiero asegurarme de realizar el cálculo, no solo abrir la Calculadora. Puedo hacer operaciones de dos números o raíces cuadradas de números no negativos. ¿Qué operación quieres?")
        }
        if VisionIntent.wanted(q) || VisionIntent.wanted(directBody) ||
            matches(#"^(?:muestra\w*|describe\w*|analiza\w*|mira\w*|lee\w*|observa\w*) (?:lo que hay en )?(?:mi |la |esta )(?:pantalla|ventana)$"#, directBody) ||
            matches(#"^que (?:hay|aparece|tengo abierto|esta pasando) en (?:mi|la|esta) (?:pantalla|ventana)$"#, q) {
            return .vision
        }
        if let target = ControlIntent.query(q) ?? ControlIntent.query(directBody) {
            return .control(target)
        }
        if matches(#"^(?:busca(?:me|r)?|investiga(?:me)?)\s+(?:en (?:google|internet)\s+)?"#, directBody) {
            let trailing = original.replacingOccurrences(of: #"^(?:(?:me puedes|me podr[ií]as|puedes|podr[ií]as|quiero que|necesito que)\s+)?(?:busca(?:me|r)?|b[uú]scame|investiga(?:me)?)\s+(?:en (?:google|internet)\s+)?"#, with: "", options: [.regularExpression, .caseInsensitive])
            if trailing != original, let action = Toolset.validate("search", trailing) { return .actions([action]) }
        }
        if let actions = Toolset.direct(q) { return .actions(actions) }
        let appBody = directBody.replacingOccurrences(of: #"^(?:ponme|me pones|me pongas|pon|poner|llevame (?:a|al)|entra en|accede a|abre|abrir|abrime|abreme|me abres|me abras|abr[aá]s|inicia|arranca|quiero (?:abrir|entrar en|acceder a)|necesito (?:abrir|entrar en|acceder a))\s+"#, with: "abre ", options: .regularExpression)
        if appBody != directBody, let actions = Toolset.direct(appBody) { return .actions(actions) }
        if matches(#"\b(?:el navegador|mi navegador|un navegador)\b"#, q) && appBody.hasPrefix("abre ") {
            return .clarify("¿Qué navegador quieres abrir: Chrome o Safari?")
        }
        if matches(#"^(?:que hora tenemos|que hora hay|me dices la hora|dime que hora es|dime la fecha de hoy|en que dia estamos)$"#, q) {
            return .actions([Action(key: "time", argument: "")])
        }
        if matches(#"\b(?:elimina|borra|desinstala|formatea|envia|publica|compra|paga|transfiere|comparte|ejecuta comandos)\b"#, q) &&
            matches(#"^(?:elimina|borra|desinstala|formatea|envia|publica|compra|paga|transfiere|comparte|haz|abre|quiero|necesito|puedes|podrias)\b"#, q) {
            return .clarify("Esa acción no está entre las que puedo ejecutar de forma segura. No he hecho ningún cambio.")
        }
        // A local language model can reason about less predictable wording. Ordinary questions go straight to conversation.
        if matches(#"^(?:quien|quienes|cual|cuales|cuando|donde|que opinas|que piensas|que diferencia|que sabes|cuanto cuesta|hola|buenas|gracias|adios)\b"#, q) {
            return .conversation
        }
        // Open-ended local interpretation instead of a fixed list of allowed utterances.
        return .interpret
    }

    static func followUp(_ raw: String, topic: String) -> NaturalIntent? {
        let q = normalized(raw)
        if ["cancela", "cancelar", "olvidalo", "da igual", "no", "nada", "dejalo"].contains(q) {
            return .clarify("De acuerdo, no he iniciado ninguna sesión.")
        }
        if ["sin temporizador", "solo recursos", "solo apuntes"].contains(q) {
            let selected = StudyTopic.all.first { $0.aliases.contains(topic) }
            return .resources(StudyRequest(topic: selected, query: topic == "materia por elegir" ? "" : topic))
        }
        if ["si", "vale", "de acuerdo", "ok"].contains(q) {
            return .askDuration(topic)
        }
        switch NaturalDuration.parse(q, allowBare: true) {
        case .minutes(let minutes):
            // Don't consume an unrelated command just because it has a duration.
            let simple = matches(#"^(?:mejor |unos |unas |durante |de |pues |aproximadamente |para )?(?:-?\d|un\b|una\b|uno\b|dos\b|tres\b|media\b|cuarto\b|diez\b|quince\b|veint\w*|treinta\b|cuarenta\b|cincuenta\b|sesenta\b|setenta\b|ochenta\b|noventa\b|cien\b|ciento\b)"#, q)
            guard simple else { return nil }
            let updated = IntentRouter.topic(in: q)
            return .timed(.init(minutes: minutes, requestedTopic: updated.isEmpty ? topic : updated))
        case .invalid:
            if matches(#"^(?:-?\d|unos |unas |media |una |dos |tres )"#, q) { return .askDuration(topic) }
            return nil
        case .absent: return nil
        }
    }
}

// Model output remains a proposal. It cannot run commands or choose arbitrary files/URLs.
struct IntentProposal: Decodable {
    let kind: String
    let argument: String

    static func parse(_ response: String, input: String) -> NaturalIntent? {
        var raw = response.trimmingCharacters(in: .whitespacesAndNewlines)
        if raw.hasPrefix("```"), raw.hasSuffix("```"), let line = raw.firstIndex(of: "\n") {
            raw = String(raw[raw.index(after: line)...].dropLast(3)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard raw.count <= 2000, let data = raw.data(using: .utf8),
              let proposal = try? JSONDecoder().decode(Self.self, from: data),
              proposal.argument.count <= 400 else { return nil }
        let q = IntentRouter.normalized(input)
        let value = proposal.argument.trimmingCharacters(in: .whitespacesAndNewlines)
        // The small local model may hallucinate arguments. Require independent input evidence.
        func mentions(_ aliases: [String]) -> Bool {
            aliases.contains { IntentRouter.matches(#"\b"# + NSRegularExpression.escapedPattern(for: $0) + #"\b"#, q) }
        }
        let aliases: [String: [String]] = [
            "safari": ["safari"], "chrome": ["chrome"], "finder": ["finder"], "notes": ["notas"],
            "calendar": ["calendario"], "mail": ["mail", "correo"], "calculator": ["calculadora"],
            "settings": ["ajustes", "preferencias del sistema"], "music": ["musica"],
            "classroom": ["classroom"], "notion": ["notion"], "portal": ["portal"],
            "drive": ["drive"], "downloads": ["descargas"], "documents": ["documentos"]
        ]
        switch proposal.kind {
        case "study":
            let topic = IntentRouter.studyTopic(q)
            guard !IntentRouter.topic(in: q).isEmpty || mentions(["estudiar","estudio","repasar","repaso","estudiando","repasando","apuntes"]) else {
                return .clarify("¿Qué te gustaría hacer exactamente? Puedo organizar una sesión de estudio si quieres.")
            }
            switch NaturalDuration.parse(q) {
            case .minutes(let minutes): return .timed(.init(minutes: minutes, requestedTopic: topic))
            case .absent: return .askDuration(topic.isEmpty && !value.isEmpty ? "materia por elegir" : topic)
            case .invalid: return .askDuration(topic)
            }
        case "agenda":
            let periods: [String: AgendaPeriod] = ["today": .today, "tomorrow": .tomorrow, "week": .week, "nextWeek": .nextWeek, "nextSeven": .nextSeven]
            guard let selected = periods[value], mentions(["agenda","tarea","tareas","entrega","entregas","examen","examenes","pendiente","pendientes","deberes","obligaciones","que tengo que hacer"]),
                  let actual = IntentRouter.period(in: q), actual == selected else { return nil }
            return .agenda(selected)
        case "open":
            let keys = value.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
            guard (1...5).contains(keys.count), Set(keys).count == keys.count,
                  !keys.contains("search"), !keys.contains("time"),
                  !(keys.contains("calculator") && CalculatorRequest.calculationRequested(q)),
                  keys.allSatisfy({ key in aliases[key].map(mentions) == true }) else { return nil }
            let actions = keys.compactMap { Toolset.validate($0) }
            return actions.count == keys.count ? .actions(actions) : nil
        case "search":
            let needle = ControlIntent.normalize(value)
            guard !needle.isEmpty, q.contains(needle), mentions(["busca","buscame","buscar","google","internet","investiga","investigar"]) else { return nil }
            return Toolset.validate("search", value).map { .actions([$0]) }
        case "calculator":
            guard mentions(["calculadora"]), let request = CalculatorRequest.parse(command: ControlIntent.normalize(value)) else { return nil }
            if let original = CalculatorRequest.command(in: q).flatMap({ CalculatorRequest.parse(command: $0) }),
               original.expression == request.expression { return .calculator(request) }
            func compact(_ text: String) -> String {
                text.replacingOccurrences(of: "−", with: "-").replacingOccurrences(of: "×", with: "*")
                    .replacingOccurrences(of: "÷", with: "/").replacingOccurrences(of: ".", with: ",")
                    .replacingOccurrences(of: #"\s+"#, with: "", options: .regularExpression)
            }
            let expression = NSRegularExpression.escapedPattern(for: compact(request.expression))
            guard IntentRouter.matches(#"(?<![0-9,])"# + expression + #"(?![0-9,])"#, compact(q)) else { return nil }
            return .calculator(request)
        case "vision": return value.isEmpty && mentions(["pantalla","ventana"]) ? .vision : nil
        case "control":
            guard value.count <= 100, !ControlIntent.risky(value, bundle: ""),
                  mentions(["control","boton","pulsa","pulsar","clic","click","presiona","toca","pincha"]),
                  value.isEmpty || q.contains(ControlIntent.normalize(value)) else { return nil }
            return .control(value)
        case "timer":
            let commands: [String: StudyTimerCommand] = ["pause": .pause, "resume": .resume, "skip": .skip, "finish": .finish, "status": .status]
            return commands[value].map(NaturalIntent.timer)
        case "conversation": return .conversation
        case "clarify": return .clarify("¿Puedes concretar qué quieres que haga? No he ejecutado nada.")
        default: return nil
        }
    }


}


enum IntentRouterTests {
    static func run() -> [Bool] {
        func timed(_ input: String, _ minutes: Int, _ topic: String) -> Bool {
            if case .timed(let request) = IntentRouter.route(input) {
                return request.minutes == minutes && request.requestedTopic == topic
            }
            return false
        }
        func ask(_ input: String, _ expected: String) -> Bool {
            if case .askDuration(let topic) = IntentRouter.route(input) { return topic == expected }
            return false
        }
        func action(_ input: String, _ keys: [String]) -> Bool {
            if case .actions(let actions) = IntentRouter.route(input) { return actions.map(\.key) == keys }
            return false
        }
        func agenda(_ input: String, _ expected: AgendaPeriod) -> Bool {
            if case .agenda(let period) = IntentRouter.route(input) { return period == expected }
            return false
        }
        func conversation(_ input: String) -> Bool {
            if case .conversation = IntentRouter.route(input) { return true }
            return false
        }
        func timer(_ input: String, _ expected: StudyTimerCommand, active: Bool = false) -> Bool {
            if case .timer(let command) = IntentRouter.route(input, activeStudy: active) { return command == expected }
            return false
        }
        let negative = ["No abras Chrome", "No quiero estudiar Física durante 45 minutos", "Si te pido que abras Notion, ¿qué pasa?",
                        "Explica cómo abrir Safari", "¿Qué es una sesión de estudio?", "Traduce «abre Chrome»",
                        "Imagina que te digo abre la calculadora", "¿Cómo se usa el temporizador?"]
        return [
            timed("Organízame media hora para estudiar Química", 30, "quimica"),
            timed("Tengo 45 minutos libres, ¿qué debería estudiar?", 45, ""),
            timed("Ponme a estudiar Kant durante una hora", 60, "kant"),
            ask("Necesito repasar Física", "fisica"),
            timed("Jarvis, ¿puedes organizarme una sesión de estudio de 45 minutos de Kant?", 45, "kant"),
            timed("Quiero estudiar Mates 25 min", 25, "matematicas"),
            timed("Vamos a repasar Historia durante una hora y veinte minutos", 80, "historia"),
            timed("Planifica 1,5 horas de estudio de Química", 90, "quimica"),
            timed("Oye, Jarvis, prepárame una sesión de estudio de diez minutos, por favor", 10, ""),
            timed("Dedica un cuarto de hora a repasar Kant", 15, "kant"),
            timed("Necesito estudiar biología durante 30 minutos", 30, "materia por elegir"),
            timed("Organiza 45 minutos para estudiar Física o Química", 45, "materia por elegir"),
            timed("Prepárame una sesión de estudio de antinomias de Kant de 45 minutos", 45, "antinomias"),
            timed("Planifica tres cuartos de hora para estudiar", 45, ""),
            ask("Quiero estudiar cinco minutos de Kant", "kant"),
            ask("Organízame 30 o 40 minutos para estudiar Física", "fisica"),
            ask("Me gustaría estudiar", ""),
            action("Ponme Classroom", ["classroom"]),
            action("¿Me puedes abrir Google Chrome, por favor?", ["chrome"]),
            action("Llévame a mi Notion", ["notion"]),
            action("Quiero entrar en Classroom", ["classroom"]),
            action("Abre Notion y Safari", ["notion","safari"]),
            action("¿Me dices la hora?", ["time"]),
            {
                if case .actions(let actions) = IntentRouter.route("Jarvis, búscame en Google el efecto fotoeléctrico") {
                    return actions.first?.key == "search" && actions.first?.argument == "el efecto fotoeléctrico"
                }
                return false
            }(),
            agenda("Enséñame mis tareas de mañana", .tomorrow),
            agenda("¿Qué exámenes tengo esta semana?", .week),
            agenda("Consulta mi agenda para los próximos siete días", .nextSeven),
            agenda("Muestra mis entregas de la semana que viene", .nextWeek),
            {
                if case .calculator(let request) = IntentRouter.route("¿Puedes calcular 7 + 5 en la calculadora?") { return request.expression == "7 + 5" }
                return false
            }(),
            { if case .vision = IntentRouter.route("¿Qué hay en mi pantalla?") { return true }; return false }(),
            { if case .control(let target) = IntentRouter.route("¿Puedes pulsar el botón 7?") { return target == "7" }; return false }(),
            timer("Pon en pausa el estudio", .pause),
            timer("Sigamos", .resume, active: true),
            timer("Pásame al siguiente bloque", .skip),
            timer("¿Cuánto tiempo me queda?", .status, active: true),
            timer("Para la sesión", .finish),
            timer("¿Cómo va mi sesión?", .status, active: true),
            negative.allSatisfy(conversation),
            { if case .clarify = IntentRouter.route("Abre mi navegador") { return true }; return false }(),
            { if case .clarify = IntentRouter.route("Abre Chrome y envía un mensaje") { return true }; return false }(),
            { if case .timed(let r)? = IntentRouter.followUp("media hora", topic: "fisica") { return r.minutes == 30 && r.requestedTopic == "fisica" }; return false }(),
            { if case .timed(let r)? = IntentRouter.followUp("45", topic: "kant") { return r.minutes == 45 && r.requestedTopic == "kant" }; return false }(),
            { if case .timed(let r)? = IntentRouter.followUp("mejor 45 minutos", topic: "kant") { return r.minutes == 45 && r.requestedTopic == "kant" }; return false }(),
            { if case .resources(let r)? = IntentRouter.followUp("solo recursos", topic: "fisica") { return r.name == "Física" }; return false }(),
            IntentRouter.followUp("Abre Safari", topic: "fisica") == nil,
            { if case .interpret = IntentRouter.route("Me gustaría que pusieses la aplicación del colegio en primer plano") { return true }; return false }(),
            { if case .conversation = IntentProposal.parse(#"{"kind":"conversation","argument":""}"#, input: "Quiero saber qué es Kant") { return true }; return false }(),
            { if case .actions(let a)? = IntentProposal.parse(#"{"kind":"open","argument":"classroom,chrome"}"#, input: "Ponme Classroom y Chrome") { return a.map(\.key) == ["classroom","chrome"] }; return false }(),
            IntentProposal.parse(#"{"kind":"open","argument":"shell"}"#, input: "Haz algo") == nil,
            IntentProposal.parse(#"{"kind":"control","argument":"Enviar"}"#, input: "Haz algo") == nil,
            IntentProposal.parse(#"{"kind":"agenda","argument":"inventado"}"#, input: "Agenda") == nil,
            IntentProposal.parse(#"{"kind":"calculator","argument":"calcula 7 + 5 y envía el resultado"}"#, input: "Calcula") == nil,
            { if case .timed(let request)? = IntentProposal.parse(#"{"kind":"study","argument":"Kant"}"#, input: "Me vendría bien dedicar 45 minutos a Kant") { return request.minutes == 45 && request.requestedTopic == "kant" }; return false }(),
            { if case .askDuration? = IntentProposal.parse(#"{"kind":"study","argument":"Kant"}"#, input: "Me vendría bien preparar Kant") { return true }; return false }(),
            { if case .resources(let r) = IntentRouter.route("Prepara una sesión de estudio de Kant") { return r.name == "Kant" }; return false }(),
            { if case .resources = IntentRouter.route("Modo estudio") { return true }; return false }(),
            action("A ver si me pones la calculadora", ["calculator"]),
            { if case .interpret = IntentRouter.route("Me vendría bien dedicar 45 minutos a Kant") { return true }; return false }(),
            IntentProposal.parse(#"{"kind":"calculator","argument":"calcula 7 + 5"}"#, input: "A ver si me pones la calculadora") == nil,
            IntentProposal.parse(#"{"kind":"open","argument":"chrome"}"#, input: "Abre mi navegador") == nil,
            IntentProposal.parse(#"{"kind":"open","argument":"classroom,chrome"}"#, input: "Abre Classroom") == nil,
            IntentProposal.parse(#"{"kind":"agenda","argument":"today"}"#, input: "Muestra mis tareas mañana") == nil,
            { if case .clarify? = IntentProposal.parse(#"{"kind":"study","argument":"organizar"}"#, input: "Me interesa hacer algo productivo") { return true }; return false }(),
            IntentProposal.parse(#"{"kind":"search","argument":"comprar un producto"}"#, input: "Busca física") == nil,
            { if case .calculator(let r)? = IntentProposal.parse(#"{"kind":"calculator","argument":"calcula 7 + 5"}"#, input: "Me calculas 7+5 en la calculadora") { return r.expression == "7 + 5" }; return false }(),
            IntentProposal.parse(#"{"kind":"calculator","argument":"calcula 7 + 5"}"#, input: "Me calculas 17+50 en la calculadora") == nil,
            { if case .calculator(let r) = IntentRouter.route("Sácame la raíz de 144 en la calculadora") { return r.expression == "√(144)" && r.requiresScientific && r.expectedControls.map { $0[0] } == ["borrar todo","1","4","4","raiz cuadrada","es igual a"] }; return false }(),
            { if case .calculator(let r) = IntentRouter.route("¿Me puedes calcular la raíz cuadrada de veinticinco con la calculadora?") { return r.expression == "√(25)" }; return false }(),
            { if case .calculator(let r) = IntentRouter.route("Abre la calculadora y calcula la raíz cuadrada de 64") { return r.expression == "√(64)" }; return false }(),
            { if case .calculator(let r) = IntentRouter.route("Calcula en la calculadora la raíz del 81") { return r.expression == "√(81)" }; return false }(),
            { if case .calculator(let r) = IntentRouter.route("En la calculadora, √(2,25)") { return r.expression == "√(2,25)" }; return false }(),
            { if case .calculator(let r) = IntentRouter.route("Hazme la raíz de noventa y nueve en la calculadora") { return r.expression == "√(99)" }; return false }(),
            { if case .clarify = IntentRouter.route("Calcula la raíz cúbica de 27 en la calculadora") { return true }; return false }(),
            { if case .clarify = IntentRouter.route("Calcula la raíz de menos 9 en la calculadora") { return true }; return false }(),
            { if case .clarify = IntentRouter.route("Haz la raíz cuadrada de 9 y luego suma 6 en la calculadora") { return true }; return false }(),
            IntentProposal.parse(#"{"kind":"open","argument":"calculator"}"#, input: "Sácame la raíz de 144 en la calculadora") == nil,
            IntentProposal.parse(#"{"kind":"calculator","argument":"raiz cuadrada de 16"}"#, input: "Sácame la raíz de 144 en la calculadora") == nil,
            { if case .calculator(let r)? = IntentProposal.parse(#"{"kind":"calculator","argument":"raiz cuadrada de 144"}"#, input: "Sácame la raíz de 144 en la calculadora") { return r.expression == "√(144)" }; return false }(),
            action("Abre la calculadora", ["calculator"])
        ]
    }

    @MainActor static func flow() -> Bool {
        let assistant = Assistant()
        assistant.audioEnabled = false
        assistant.brain = .advanced
        assistant.send("Necesito repasar Física")
        guard assistant.waitingStudyTopic == "fisica", !assistant.busy, assistant.pending.isEmpty else { return false }
        assistant.send("Media hora")
        guard assistant.showStudyPlanner, assistant.timedStudy?.minutes == 30,
              assistant.timedStudy?.requestedTopic == "fisica", !assistant.busy else { return false }
        assistant.showStudyPlanner = false
        assistant.send("Tengo 45 minutos libres, ¿qué debería estudiar?")
        guard assistant.showStudyPlanner, assistant.timedStudy?.minutes == 45,
              assistant.timedStudy?.requestedTopic == "", !assistant.busy else { return false }
        assistant.showStudyPlanner = false
        assistant.send("Ponme Classroom")
        guard assistant.pending.map(\.key) == ["classroom"], !assistant.busy else { return false }
        assistant.cancelPlan()
        assistant.send("Enséñame mis tareas de mañana")
        guard assistant.showAgenda, assistant.agendaPeriod == .tomorrow, !assistant.busy else { return false }
        assistant.showAgenda = false
        assistant.send("Necesito repasar Kant")
        assistant.send("Cancela")
        guard assistant.waitingStudyTopic == nil, !assistant.busy else { return false }
        return true
    }
}

