import Foundation

// Parse the whole utterance before exposing any executable step. Specialized
// tools own dependent operations. Other steps must have a typed composition.
enum CommandPlanner {
    static let risk = #"\b(?:envia(?:r|me|lo|la|s)?|manda(?:r|me|lo|la|s)?|borra(?:r|lo|la|s)?|elimina(?:r|lo|la|s)?|compra(?:r|lo|la|s)?|paga(?:r|lo|la|s)?|publica(?:r|lo|la|s)?|comparte\w*|compartir|descarga(?:r|lo|la|me)?|sube(?:lo|la)?|ejecuta(?:r)?|transfiere|desinstala\w*|formatea\w*|instala(?:r)?|escribe(?:le)?|cierra|autoriza|inicia sesion(?! de estudio))\b"#
    static let taskSignal = #"^(?:abre\w*|abr[iáa]\w*|ve a|entra\w*|visita\w*|necesito|quiero|me|vamos|pon\w*|lleva\w*|busca\w*|investiga\w*|localiza\w*|encuentra\w*|puedes|podrias|revisa\w*|mira\w*|consulta\w*|haz\w*|dime|lee\w*|muestra\w*|analiza\w*|saca\w*|calcula\w*|organiza\w*|prepara\w*|inicia\w*|empieza\w*|planifica\w*|tengo|monta\w*|que tengo|arranca\w*|accede)\b"#
    static let event = #"\b(?:agenda|pendientes?|tareas?|entregas?|examen(?:es)?|deberes|obligaciones|que tengo que hacer)\b"#
    static let study = #"\b(?:estudio|estudiar|estudiando|repasar|repaso|repasando|sesion|ponerme con|ponerme a|dedicar\w*|prepararme para|hincar los codos)\b"#
    static let timeframe = #"\b(?:hoy|manana|esta semana|(?:la )?proxima semana|semana (?:proxima|que viene)|proximos (?:siete|7) dias)\b"#

    static func plan(_ input:String,active:Bool = false) -> PlanDecision {
        guard input.count <= 2000 else { return .blocked("La petición es demasiado larga para interpretarla como orden. Divide el texto en partes más cortas.") }
        if let m = MemoryIntent.route(input) { return .memory(m) }
        if let r = RecentIntent.route(input) { return .recent(r) }
        let clean = CommandLanguage.cleaned(input)
        let q = IntentRouter.normalized(clean)
        if let direct = StudyTimerCommand.parse(clean) { return .simple(.timer(direct)) }
        if ["como va la sesion","como va mi sesion","como va el estudio"].contains(q) { return .simple(.timer(.status)) }
        if let file = CommandLanguage.fileRequest(q), !input.contains("\""), !input.contains("«"), !q.has(risk), WorkflowIntent.clauses(input).count == 1 { return .panel(.document(file)) }
        if IntentRouter.protected(q,raw:input) || q.has(#"^(?:ni se te ocurra|me gustaria saber|quiero (?:saber|entender)|dime si|que pasa si|en caso de|supon que|me pregunto|ejemplo de|me puedes explicar)\b"#) {
            return .simple(.conversation)
        }
        if let m = MemoryIntent.route(clean) { return .memory(m) }
        if let r = RecentIntent.route(clean) { return .recent(r) }
        if q.has(risk) && (q.has(taskSignal) || q.has("^" + risk)) {
            return .blocked("La petición incluye una acción que no puedo ejecutar. He detenido el plan completo antes de empezar.")
        }
        if q.has(taskSignal) && q.has(#"\b(?:no|nunca|ni|salvo|a menos que|si puedes evitarlo)\b"#) {
            return .blocked("Hay una condición o una negación en la petición. ¿Qué quieres que prepare exactamente?")
        }
        if q.has(#"\b(?:calculadora|calcu)\b"#),CalculatorRequest.calculationRequested(q),
           let op = calculation(q) { return .panel(.calculator(op)) }
        if let match = clean.range(of:#"(?:,?\s+y\s+(?:luego\s+)?|,\s*|;\s*)(?:res[uú]me(?:lo|la|melo|mela|me su contenido|me el contenido)|hazme un resumen(?: de (?:la pagina|la p[aá]gina|su contenido|ese documento))?|dame las ideas principales)$"#,options:[.regularExpression,.caseInsensitive]) {
            let leading = String(clean[..<match.lowerBound])
            guard WorkflowIntent.clauses(leading).count == 1 else { return .incomplete }
            switch one(leading,active:active) {
            case .panel(.web(var r)) where !r.input.isEmpty:
                r.summarize = true
                return .panel(.web(r))
            case .panel(.document(var d)) where d.kind != .office:
                d.read = true; d.summarize = true
                return .panel(.document(d))
            default: return .incomplete
            }
        }
        let parts = WorkflowIntent.clauses(clean)
        guard parts.count > 1 else { return one(clean,active:active) }
        guard parts.count <= 5,!parts.contains(where:{ $0.isEmpty }) else { return .incomplete }
        if let contextual = contextualStudy(parts,active:active) { return contextual }
        if case .plan(let doc) = DocumentIntent.route(clean) { return .panel(.document(doc)) }
        if WebIntent.clauses(clean).count == parts.count,case .plan(let web) = WebIntent.route(clean) { return .panel(.web(web)) }
        if let d = academicPlan(parts) { return d }
        guard q.has(taskSignal) else { return .simple(.conversation) }
        var decisions: [PlanDecision] = []
        for (i,p) in parts.enumerated() {
            let item = CommandLanguage.cleaned(p)
            if i > 0, let a = CommandLanguage.app(item) { decisions.append(.simple(.actions([a]))) }
            else { decisions.append(one(item,active:active)) }
        }
        if decisions.contains(where:{ if case .uncertain = $0 { return true }; return false }) {
            guard parts.count <= 3,
                  !decisions.contains(where:{ if case .blocked = $0 { return true }; return false }) else { return .incomplete }
            return .uncertain(parts)
        }
        return combine(decisions)
    }

    static func combine(_ decisions:[PlanDecision]) -> PlanDecision {
        guard decisions.count > 1 else { return decisions.first ?? .incomplete }
        var actions: [Action] = []
        var finalPanel: PanelDestination?
        for (i,d) in decisions.enumerated() {
            switch d {
            case .simple(.actions(let steps)):
                guard !steps.isEmpty,steps.allSatisfy({ $0.studyResource == nil && Toolset.validate($0.key,$0.argument) != nil }) else { return .incomplete }
                actions += steps
            case .panel(let panel) where i == decisions.count-1: finalPanel = panel
            case .panel(.web(let r)) where r.mode == .address && r.follow.isEmpty && r.topic.isEmpty && !r.summarize:
                guard let url = WebURLPolicy.parsed(r.input),let a = Toolset.validate("browserURL",url.absoluteString) else { return .incomplete }
                actions.append(a)
            default: return .incomplete
            }
        }
        guard !actions.isEmpty,actions.count + (finalPanel == nil ? 0 : 1) <= 5 else { return .incomplete }
        if let finalPanel { return .workflow(.sequence(actions,finalPanel)) }
        return .workflow(.actions(actions))
    }

    // The user's time budget and subject can be supplied before or between commands.
    // Only consume a fully recognized time-budget clause; preserve every actual action.
    static func contextualStudy(_ components:[String],active:Bool) -> PlanDecision? {
        guard components.count >= 2 else { return nil }
        let parts = components.map { IntentRouter.normalized(CommandLanguage.cleaned($0)) }
        let contextPrefix = "^" + WorkflowIntent.studyBudgetLead + #"\s+(.+)$"#
        let contexts = parts.dropLast().enumerated().compactMap { (i,p) -> (Int,String)? in
            p.group(contextPrefix).map { (i,$0) }
        }
        guard !contexts.isEmpty else { return nil }
        let last = parts.last!
        let studyCommand = #"^(?:prepara(?:me)?|organiza(?:me)?|planifica(?:me)?|monta(?:me)?|haz(?:me)?|pon(?:me)?) (?:una |un |la |mi |el )?(?:sesion(?: de estudio)?|plan de estudio|repaso|estudio|algo para estudiar)\b\s*(.*)$"#
        guard let tail = last.group(studyCommand) else { return nil }
        guard contexts.count == 1, !parts.joined(separator:" ").has(risk),
              !parts.joined(separator:" ").has(#"\b(?:no|nunca|ni|salvo|a menos que|si acaso|si puedes evitarlo)\b"#) else { return .incomplete }
        let (index,rawBudget) = contexts[0]
        let budget = NaturalDuration.colloquial(rawBudget)
            .replacingPattern(#"\b(?:libres?|disponibles?)\b"#," ")
            .replacingPattern(#"\b(?:para (?:estudiar|repasar|dedicar(?:le)?)|de estudio)\b"#," ")
            .replacingPattern(#"\s+"#," ").trimmingCharacters(in:.whitespaces)
        guard case .panel(.study(let constraint))? = TaskDialogue.durationAnswer(budget,previous:""),
              constraint.requestedTopic != "materia por elegir" else {
            return .blocked("Indica una sola duración de estudio entre 10 y 180 minutos y, si quieres, una materia configurada. No he ejecutado el plan.")
        }
        var topic = constraint.requestedTopic
        if !tail.isEmpty {
            let suffix = tail.replacingPattern(#"^(?:de |para |sobre )"#)
            if let t = StudyTopic.all.first(where:{ $0.aliases.contains(suffix) }) {
                guard topic.isEmpty || topic == t.aliases[0] else { return .incomplete }
                topic = t.aliases[0]
            } else if case .panel(.study(let final))? = TaskDialogue.durationAnswer(tail,previous:topic),
                      final.minutes == constraint.minutes,
                      topic.isEmpty || final.requestedTopic == topic {
                topic = final.requestedTopic
            } else {
                return .incomplete
            }
        }
        let study = PlanDecision.panel(.study(.init(minutes:constraint.minutes,requestedTopic:topic)))
        let actions = components.dropLast().enumerated().filter { $0.offset != index }
            .map { one(CommandLanguage.cleaned($0.element),active:active) }
        return actions.isEmpty ? study : combine(actions + [study])
    }

    static func academicPlan(_ components:[String]) -> PlanDecision? {
        guard (2...3).contains(components.count) else { return nil }
        let parts = components.map { CommandLanguage.studyText(IntentRouter.normalized($0)) }
        let first = parts[0],last = parts.last!
        guard first.has(event),first.has(#"^(?:mira\w*|revisa\w*|consulta\w*|dime|comprueba\w*|lee\w*|que tengo|ensena\w*|muestra\w*)\b"#),
              last.has(study) || last.has(#"^(?:monta\w*|organiza\w*|prepara\w*|planifica\w*) (?:algo|una|un|el estudio|mi estudio)\b"#) else { return nil }
        if components.count == 3 && !parts[1].has(#"^(?:abre\w*|prepara\w*|pon\w*) (?:todos )?(?:(?:los|mis|el|las|unos) )?(?:recursos|apuntes|materiales)(?: que (?:necesito|voy a necesitar|me hagan falta)| necesarios| de estudio| para estudiar)?$"#) { return .incomplete }
        let whole = parts.joined(separator:" ")
        let subject = IntentRouter.topic(in:whole)
        guard subject != "materia por elegir",!last.has(#"\b(?:control|app|navegador|chrome|safari|notion|drive|calculadora|web|pdf|archivo|abre|pulsa)\b"#),
              let period = AgendaFilter.parse(first)?.period else { return .incomplete }
        if subject.isEmpty && (first.has(#"\bde (?!hoy\b|manana\b|esta semana\b|la (?:proxima )?semana\b|los proximos\b)[a-z]+"#) ||
            IntentRouter.studyTopic(last) == "materia por elegir") { return .incomplete }
        let duration:Int?
        switch NaturalDuration.parse(whole) {
        case .invalid: return .blocked("Indica una sola duración entre 10 y 180 minutos para el plan de estudio.")
        case .minutes(let n): duration = n
        case .absent: duration = nil
        }
        return .workflow(.study(.init(topic:subject,minutes:duration,period:first.has(timeframe) ? period : .nextSeven)))
    }

    static func calculation(_ q:String) -> CalculatorRequest? {
        guard q.has(#"\b(?:calculadora|calcu)\b"#) else { return nil }
        let s = q.replacingPattern(#"\bcalcu\b"#,"calculadora")
        if let command = CalculatorRequest.command(in:s),let r = CalculatorRequest.parse(command:command) { return r }
        let body = s.replacingPattern(#"^(?:abre(?:me)?|abrir|ponme|usa|utiliza|con|en|usando) (?:la )?calculadora(?: cientifica)?(?:,? y| para|,|:)?\s+"#)
            .replacingPattern(#" (?:en|con|usando) (?:la |mi )?calculadora(?: cientifica)?$"#)
            .replacingPattern(#"^(?:me )?(?:puedes |podrias )?(?:sacar(?:me)?|saca(?:me|s)?|hacer(?:me)?|haz(?:me)?|calcula(?:r|rme|me|s)?|halla(?:me)?|cuanto (?:es|da)|dime cuanto (?:es|da)) (?:la )?"#)
            .replacingPattern(#"^la (?=raiz)"#)
        return CalculatorRequest.parse(command:body) ?? CalculatorRequest.parse(command:"calcula " + body)
    }

    static func studyPlan(_ q:String,inferred:Bool = false) -> PlanDecision? {
        let t = CommandLanguage.studyText(q)
        let topic = IntentRouter.topic(in:t)
        let duration = NaturalDuration.parse(t)
        let time:Int?
        if case .minutes(let m) = duration { time = m } else { time = nil }
        let anchored = t.has(#"^(?:quiero|necesito|pon\w*|prepara\w*|inicia\w*|empieza\w*|activa\w*|tengo|dispongo|me (?:quedan|gustaria|vendria bien|apetece|pongo|pones|organizas)|voy a|vamos|a estudiar|a repasar|monta\w*|haz\w*|organiz\w*|planifica\w*|programa\w*|dedica\w*|repasar|estudiar|ayuda\w*|sesion|solo tengo|puedo dedicar|echame una mano|arranca\w*|temporizador|que (?:estudio|deberia|hago|puedo|me recomiendas))\b"#)
        guard (anchored || inferred) && (t.has(study) || !topic.isEmpty && (time != nil || inferred)) else { return nil }
        if t.has(#"\b(?:correo|navegador|archivo|pdf|en google|mi pantalla|boton|en la calculadora|inicia sesion en|sesion de (?:fotos|cine|juego|spotify))\b"#) { return nil }
        if t.has(#"^(?:prepara(?:me)? (?:una |mi |la )?sesion de estudio|modo estudio|abre el modo estudio|activa el modo estudio|prepara el estudio)\b"#),case .absent = duration,topic != "materia por elegir" {
            if let r = StudyRequest.parse(t) { return .simple(.resources(r)) }
        }
        if topic == "materia por elegir" || (topic.isEmpty && (IntentRouter.studyTopic(t) == "materia por elegir" || t.has(#"\bsesion (?:de |para )(?!estudio\b|repaso\b|hoy\b|manana\b|\d|media\b|una\b|un\b|cuarenta\b|treinta\b|veinte\b|quince\b)[a-z]+"#))) {
            return .ask(.subject(time))
        }
        if let n = time { return .panel(.study(.init(minutes:n,requestedTopic:topic))) }
        return .simple(.askDuration(topic))
    }

    static func one(_ raw:String,active:Bool) -> PlanDecision {
        let q = IntentRouter.normalized(raw)
        guard !q.isEmpty,!IntentRouter.protected(q,raw:raw) else { return .simple(.conversation) }
        if let c = StudyTimerCommand.parse(q) { return .simple(.timer(c)) }
        if let route = RecentIntent.route(raw) { return .recent(route) }
        if q.has(#"\b(?:calculadora|calcu)\b"#) && CalculatorRequest.calculationRequested(q) {
            if let calc = calculation(q) { return .panel(.calculator(calc)) }
            if q.has(#"\braiz(?: cuadrada)?(?: de)?(?: (?:en|con) (?:la )?calculadora)?$"#),!q.has(#"[0-9]"#) { return .ask(.root) }
            return .blocked("¿Qué operación quieres hacer en la Calculadora? Puedo preparar una raíz cuadrada o una operación de dos números.")
        }
        if let app = CommandLanguage.frontApp(q) { return .simple(.actions([app])) }
        if let doc = CommandLanguage.fileRequest(q) { return .panel(.document(doc)) }
        if let d = CommandLanguage.navigation(raw) { return d }
        if let route = WebIntent.route(raw) {
            switch route {
            case .plan(let w): return .panel(.web(w))
            case .clarify(let message): return .blocked(message)
            }
        }
        if let route = DocumentIntent.route(raw) {
            switch route {
            case .plan(let r): return .panel(.document(r))
            case .clarify(let message): return .blocked(message)
            }
        }
        if q.has(#"^(?:busca(?:me|r)?|investiga(?:me)?) (?:en )?(?:google|internet)$"#) { return .ask(.search) }
        if let actions = Toolset.direct(raw),actions.first?.key != "search" { return .simple(.actions(actions)) }
        let corrected = CommandLanguage.studyText(q)
        if let _ = AgendaPeriod.parse(q) { return .panel(.agenda(AgendaFilter.parse(q) ?? .init(period:.week))) }
        if corrected.has(event),!corrected.has(#"^(?:busca\w* en (?:internet|google)|investiga\w*|preparame un examen|hazme un examen)\b"#),
           corrected.has(#"^(?:agenda|mi agenda|que|cuales|tengo|hay|dime|me dices|muestra\w*|ensena\w*|abre\w*|mira\w*|consulta\w*|revisa\w*|comprueba\w*|cuando (?:es|tengo|hay)|para cuando|alguna?\b|se me (?:viene|acumula)|me queda)\b"#),
           !corrected.has(#"\b(?:repasar|estudiar|estudiando|sesion)\b"#) {
            if let filter = AgendaFilter.parse(corrected) { return .panel(.agenda(filter)) }
            if IntentRouter.topic(in:corrected) == "materia por elegir" { return .blocked("¿De qué asignatura quieres ver los pendientes? Puedo filtrar una materia cada vez.") }
            return .ask(.period(corrected))
        }
        if let d = studyPlan(corrected) { return d }
        switch IntentRouter.route(raw,activeStudy:active) {
        case .agenda(let p): return .panel(.agenda(.init(period:p)))
        case .timed(let r): return .panel(.study(r))
        case .calculator(let r): return .panel(.calculator(r))
        case .interpret: return .uncertain([raw])
        case let intent: return .simple(intent)
        }
    }
}
