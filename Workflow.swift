import SwiftUI
import AppKit

struct WorkflowStudyRequest {
    let topic: String
    let minutes: Int?
    let period: AgendaPeriod
}

enum WorkflowRequest {
    case actions([Action])
    case study(WorkflowStudyRequest)
    case sequence([Action], PanelDestination)
}

enum WorkflowRoute {
    case plan(WorkflowRequest)
    case clarify(String)
}

enum WorkflowIntent {
    // Split only sequencing markers, or a conjunction followed by an action verb.
    // The individual clauses must all pass the closed router; no partial execution.
    static let verbs = #"[aá]bre\w*|abrir|b[uú]sca\w*|buscar|investiga\w*|entra|accede|pon\w*|mira\w*|consulta\w*|revisa\w*|organ[ií]za\w*|prep[aá]ra\w*|planifica\w*|inicia\w*|empieza\w*|env[ií]a\w*|borra\w*|elimina\w*|compra\w*|paga\w*|publica\w*|comparte\w*|cierra\w*|escribe\w*|pulsa\w*|calcula\w*|descarga\w*|manda\w*|haz\w*|ejecuta\w*|cambia\w*|dime|comprueba\w*|lee\w*|me puedes|quiero que|necesito que|no\b|ponerte|ve a|navega\w*|visita\w*|sigue|encuentra\w*|localiza\w*|monta\w*|estudia\w*|repasa\w*|ll[eé]va\w*|s[aá]ca\w*|pausa\w*|salta\w*|det[eé]n\w*|configura\w*|guarda\w*|mueve\w*|transfiere\w*|sube\w*|instala\w*|autoriza\w*"#
    static let studyBudgetLead = #"(?:(?:hoy|ahora) )?(?:(?:s[oó]lo|solamente|[uú]nicamente|apenas) )?(?:tengo|dispongo de|me quedan|cuento con|puedo (?:estudiar|repasar|dedicar(?:le)?))"#
    static func clauses(_ raw: String) -> [String] {
        let cleaned = IntentRouter.clean(raw)
        let pattern = #"\s*(?:[,;]\s*)?(?:y\s+)?(?:luego|despu[eé]s|a continuaci[oó]n)\s*[:,]?\s+(?=\S)|\s*;\s*|(?:\s*,\s*(?:y\s+)?|\s+y\s+)(?:tambi[eé]n\s+)?(?=(?:"# + verbs + #")\b)"# + #"|\s*,\s*(?="# + studyBudgetLead + #"\s+)"#
        let regex = try! NSRegularExpression(pattern: pattern, options: [.caseInsensitive])
        var result: [String] = [], start = cleaned.startIndex
        for match in regex.matches(in: cleaned, range: NSRange(cleaned.startIndex..., in: cleaned)) {
            guard let span = Range(match.range, in: cleaned) else { continue }
            result.append(String(cleaned[start..<span.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines))
            start = span.upperBound
        }
        result.append(String(cleaned[start...]).trimmingCharacters(in: .whitespacesAndNewlines))
        return result
    }

    static func route(_ raw: String) -> WorkflowRoute? {
        let q = IntentRouter.normalized(raw)
        if IntentRouter.protected(q, raw: raw) { return nil }
        let components = clauses(raw), normalized = components.map(IntentRouter.normalized)
        let read = #"^(?:(?:puedes|podrias|me puedes) )?(?:mira\w*|consulta\w*|revisa\w*|comprueba\w*|dime|busca\w*|lee\w*|que tengo)\b"#
        let agenda = #"\b(?:pendiente\w*|agenda|tareas?|entregas?|examenes|examen|deberes)\b"#
        let resource = #"^(?:abre\w*|abrir|prepara\w*|pon\w*) (?:todos )?(?:(?:los|mis|el|las|unos) )?(?:recursos|apuntes|materiales)(?: (?:que necesito|que voy a necesitar|que me hagan falta|necesarios|de estudio|de la materia|correspondientes|para estudiar))?$"#
        let study = #"^(?:organiza\w*|prepara\w*|planifica\w*|inicia\w*|monta\w*|empieza\w*|pon\w*) (?:una |la |mi )?(?:sesion de estudio|estudio|sesion|repaso)\b"#
        let refusal: WorkflowRoute = .clarify("No puedo ejecutar todos los pasos de esa orden. No he hecho cambios. Puedes encadenar aperturas y búsquedas, o revisar la Agenda, abrir recursos y preparar una sesión de estudio.")
        guard components.count > 1 else {
            // Existing independent requests keep their original routing.
            return nil
        }
        let first = normalized[0]
        // Explanations and arbitrary prose containing conjunctions are not workflows.
        guard IntentRouter.matches(#"^(?:(?:puedes|podrias|me puedes|quiero que|necesito que) )?(?:abre\w*|abrir|busca\w*|buscar|investiga\w*|entra|accede|pon\w*|mira\w*|consulta\w*|revisa\w*|comprueba\w*|dime|lee\w*|organiza\w*|prepara\w*|planifica\w*|inicia\w*|que tengo)\b"#, first) else { return nil }
        if IntentRouter.matches(#"\b(?:no|nunca|sin permiso)\b"#, q) { return refusal }
        if IntentRouter.matches(read, first), IntentRouter.matches(agenda, first),
           normalized.last.map({ IntentRouter.matches(study, $0) }) == true {
            guard (2...3).contains(normalized.count),
                  normalized.count == 2 || IntentRouter.matches(resource, normalized[1]),
                  let last = normalized.last,
                  !IntentRouter.matches(#"\b(?:envia|borra|elimina|compra|paga|publica|comparte|descarga|cierra|escribe|pulsa|calcula|ejecuta|manda)\b"#, q)
            else { return refusal }
            // No arbitrary subject substitution on ambiguous or unmapped subjects.
            let topic = IntentRouter.topic(in: q)
            if topic == "materia por elegir" {
                return .clarify("¿De qué única materia quieres preparar la sesión? No he abierto nada.")
            }
            if topic.isEmpty, IntentRouter.matches(#"\b(?:pendientes?|tareas?|examenes|entregas?|agenda|recursos|estudio) (?:de|sobre) (?!hoy\b|manana\b|esta semana\b|la proxima semana\b|los proximos\b|estudio\b|la materia\b|\d|una hora\b|media hora\b|cuarenta\b|treinta\b|veinte\b|quince\b|cincuenta\b|sesenta\b|noventa\b|diez\b)[a-z]+"#, q) {
                return .clarify("No reconozco esa materia. Indica una asignatura configurada o pide una sesión según tu Agenda.")
            }
            let minutes: Int?
            switch NaturalDuration.parse(last) {
            case .minutes(let n): minutes = n
            case .absent: minutes = nil
            case .invalid: return .clarify("Indica una duración entre 10 y 180 minutos, sin rangos ni alternativas.")
            }
            guard let parsedPeriod = IntentRouter.period(in: first) else {
                return .clarify("¿Qué periodo de la Agenda quieres consultar?")
            }
            let explicitPeriod = IntentRouter.matches(#"\b(?:hoy|manana|esta semana|proxima semana|semana que viene|proximos (?:7|siete) dias)\b"#, first)
            return .plan(.study(.init(topic: topic, minutes: minutes, period: explicitPeriod ? parsedPeriod : .nextSeven)))
        }
        var actions: [Action] = []
        for clause in components {
            guard case .actions(let candidates) = IntentRouter.route(clause), !candidates.isEmpty,
                  candidates.allSatisfy({ $0.studyResource == nil && Toolset.validate($0.key, $0.argument) != nil }) else { return refusal }
            actions.append(contentsOf: candidates)
        }
        guard (2...5).contains(actions.count) else { return refusal }
        return .plan(.actions(actions))
    }
}

enum WorkflowStep {
    case action(Action)
    case resource(StudyResource)
    case timer(String, [StudyBlock])
    case reading(ReadingStep)
    var deskSymbol:String {
        switch self {
        case .action(let action): return action.deskSymbol
        case .resource(let resource): return resource.url.isFileURL ? "doc.text" : "link"
        case .timer: return "timer"
        case .reading(let op): return op.icon
        }
    }
    var title: String {
        switch self {
        case .action(let action): return action.description
        case .resource(let resource): return resource.description
        case .reading(let op): return op.title
        case .timer(let subject, let blocks): return "Iniciar estudio de \(subject) · \(blocks.reduce(0) { $0 + $1.minutes }) min"
        }
    }

    @MainActor func perform(assistant: Assistant) -> WorkflowResult {
        switch self {
        case .action(let action):
            return assistant.submitAction(action)
        case .resource(let resource):
            return resource.submit()
        case .reading: return .failed("Este paso requiere el lector aislado.")
        case .timer(let subject, let blocks):
            guard assistant.beginApprovedTimer(subject:subject,blocks:blocks),
                  let timer = assistant.studyTimer, timer.active, timer.subject == subject,
                  timer.totalMinutes == blocks.reduce(0, { $0 + $1.minutes }) else {
                return .failed("No se pudo iniciar el temporizador.")
            }
            return .verified("Temporizador activo y comprobado en Jarvis.")
        }
    }


}

enum WorkflowResult {
    case accepted(String), verified(String), failed(String), unconfirmed(String)
    var ok: Bool { switch self { case .verified,.accepted: return true; default: return false } }
    var message: String {
        switch self { case .accepted(let message), .verified(let message), .failed(let message), .unconfirmed(let message): return message }
    }
}

enum WorkflowStatus: Equatable {
    case pending, running, accepted, verified, failed, skipped, unconfirmed
    var label: String {
        switch self {
        case .pending: return "Pendiente"
        case .running: return "En ejecución"
        case .accepted: return "Solicitud enviada"
        case .verified: return "Comprobado"
        case .unconfirmed: return "Por comprobar"
        case .failed: return "Falló"
        case .skipped: return "No ejecutado"
        }
    }
    var icon: String {
        switch self {
        case .pending: return "circle"
        case .running: return "arrow.trianglehead.clockwise"
        case .accepted: return "arrow.up.right.circle"
        case .verified: return "checkmark.circle.fill"
        case .unconfirmed: return "clock.badge.questionmark"
        case .failed: return "xmark.circle.fill"
        case .skipped: return "minus.circle"
        }
    }
    var color: Color {
        switch self {
        case .accepted: return skyBlue
        case .verified: return mintLight
        case .unconfirmed: return .orange
        case .failed: return .red
        case .running: return .cyan
        default: return .secondary
        }
    }
}

struct WorkflowExecution {
    let steps: [WorkflowStep]
    private(set) var statuses: [WorkflowStatus]
    private(set) var details: [String]
    private(set) var stopped = false
    private(set) var cancelled = false
    private(set) var submitted = Set<Int>()
    private(set) var recovered = Set<Int>()
    init(_ steps: [WorkflowStep]) {
        self.steps = steps
        statuses = Array(repeating:.pending,count:steps.count)
        details = Array(repeating:"",count:steps.count)
    }
    mutating func beginNext() -> Int? {
        guard !stopped, !statuses.contains(.running), let index = statuses.firstIndex(of:.pending) else { return nil }
        statuses[index] = .running
        return index
    }
    mutating func update(_ index:Int,_ message:String) {
        guard statuses.indices.contains(index), statuses[index] == .running else { return }
        details[index] = message
    }
    mutating func sent(_ index:Int) {
        guard statuses.indices.contains(index), statuses[index] == .running else { return }
        submitted.insert(index)
    }
    mutating func recoveredAt(_ index:Int) { recovered.insert(index) }
    mutating func finish(_ index: Int, result: WorkflowResult) {
        guard statuses.indices.contains(index), statuses[index] == .running else { return }
        details[index] = result.message
        switch result {
        case .accepted: statuses[index] = .accepted
        case .verified: statuses[index] = .verified
        case .unconfirmed: submitted.insert(index); statuses[index] = .unconfirmed; halt()
        case .failed: statuses[index] = .failed; halt()
        }
        if result.ok && recovered.contains(index) { details[index] += " Recuperado automáticamente." }
    }
    // A problem found before dispatch leaves the whole unattempted suffix available to retry.
    mutating func block(_ index:Int,_ reason:String) {
        guard statuses.indices.contains(index), statuses[index] == .pending else { return }
        statuses[index] = submitted.contains(index) ? .unconfirmed : .failed
        details[index] = reason
        halt()
    }
    private mutating func halt() {
        stopped = true
        for i in statuses.indices where statuses[i] == .pending {
            statuses[i] = .skipped
            details[i] = "El plan se detuvo antes de este paso."
        }
    }
    mutating func cancel() {
        cancelled = true
        for i in statuses.indices where statuses[i] == .running {
            statuses[i] = submitted.contains(i) ? .accepted : .skipped
            details[i] = submitted.contains(i) ? "Solicitud enviada antes de detener el plan." : "Paso interrumpido."
        }
        halt()
    }
    var succeeded: Bool { !stopped && !steps.isEmpty && statuses.allSatisfy { $0 == .accepted || $0 == .verified } }
    var completedActions: [Action] {
        guard succeeded else { return [] }
        return steps.compactMap { step in if case .action(let action) = step { return action }; return nil }
    }
    var issue: Int? { statuses.firstIndex { $0 == .failed || $0 == .unconfirmed } }
    var canRetry: Bool { stopped && !cancelled && issue != nil && !statuses.contains(.running) }
    var retryTitle: String {
        if let issue, submitted.contains(issue) { return "Volver a comprobar" }
        return "Reintentar pendientes"
    }
    mutating func retryFailed() -> Bool {
        guard canRetry else { return false }
        for i in steps.indices where statuses[i] == .skipped || statuses[i] == .failed || statuses[i] == .unconfirmed {
            statuses[i] = .pending; details[i] = ""
        }
        stopped = false
        return true
    }
    var summary: String {
        let verified = statuses.filter { $0 == .verified }.count
        let sent = statuses.filter { $0 == .accepted }.count
        let count = verified + sent
        let prefix: String
        if cancelled { prefix = "Plan detenido. Los pasos anteriores no se han deshecho." }
        else if let i = issue { prefix = "Me he detenido en «\(steps[i].title)». \(details[i])" }
        else if !succeeded { prefix = "Plan en curso." }
        else if case .reading(.summary)? = steps.last { prefix = "He generado el resumen en este Mac." }
        else if sent > 0 { prefix = sent == 1 ? "He enviado la solicitud de apertura." : "He enviado las solicitudes de apertura." }
        else { prefix = "Plan comprobado." }
        let clock = steps.indices.compactMap { i -> String? in
            guard statuses[i] == .verified, case .action(let a) = steps[i], a.key == "time" else { return nil }
            return details[i]
        }.joined(separator:" ")
        var result = (clock.isEmpty ? "" : clock + "\n") + prefix + " \(count)/\(steps.count) " + (steps.count == 1 ? "paso procesado." : "pasos procesados.")
        if sent > 0 { result += " Aperturas sin verificar el contenido: \(sent)." }
        if !recovered.isEmpty { result += recovered.count == 1 ? " He recuperado un paso automáticamente." : " He recuperado \(recovered.count) pasos automáticamente." }
        return result
    }
}

enum WorkflowPlanning {
    static func items(_ snapshot: AgendaSnapshot, period: AgendaPeriod, now: Date, topic: StudyTopic?) -> [AgendaItem]? {
        let window = period.window(now: now)
        guard snapshot.covers(window) else { return nil }
        let subject = topic.map { ["Kant", "Antinomias de Kant"].contains($0.title) ? "Filosofía" : $0.title }
        let order = ["Examen": 0, "Entrega": 1, "Tarea": 2]
        let today = AgendaDates.calendar.startOfDay(for: now)
        return snapshot.items(in: window).filter { item in
            guard let date = item.date, order[item.kind] != nil,
                  subject == nil || subject == item.subject else { return false }
            // Past exams cannot be upcoming priorities. Keep dated unfinished deliveries/tasks,
            // including overdue ones in the requested period, for review.
            return item.kind != "Examen" || (item.timed ? date >= now : date >= today)
        }.sorted { lhs, rhs in
            let l = lhs.date ?? .distantFuture, r = rhs.date ?? .distantFuture
            return (AgendaDates.calendar.startOfDay(for: l), order[lhs.kind] ?? 3, l, lhs.id)
                < (AgendaDates.calendar.startOfDay(for: r), order[rhs.kind] ?? 3, r, rhs.id)
        }
    }
    static func resources(topic: StudyTopic, activity: AgendaItem?) -> [StudyResource] {
        var result = StudyRequest(topic: topic, query: topic.aliases[0]).resources()
        if let activity {
            let resource = StudyResource(title: "Agenda · " + activity.title, url: activity.notionURL)
            result.insert(resource, at: 0)
            if let classroom = activity.classroomURL {
                // Use the exact activity rather than duplicate Classroom home.
                result.removeAll { $0.url == SchoolClassroom.home }
                result.insert(StudyResource(title: "Classroom · " + activity.title, url: classroom), at: 1)
            }
        }
        return result
    }
}

@MainActor struct WorkflowSheet: View {
    @ObservedObject var assistant: Assistant
    let request: WorkflowRequest
    let goal: GoalPlan?
    @State private var review = FocusReview()
    @Environment(\.dismiss) private var dismiss
    @StateObject private var agenda = AgendaModel()
    @State private var topicKey = ""
    @State private var minutes = 45
    @State private var checkedAt: Date?
    @StateObject private var runner = PlanRunner()
    @State private var initial = false
    @State private var reviewSeparately = false
    private var execution:WorkflowExecution? { runner.execution }
    private var running:Bool { runner.running }
    private var destination:PanelDestination? {
        if case .sequence(_,let next) = request { return next }; return nil
    }
    private var finalSteps:[WorkflowStep]? {
        switch destination {
        case .web(let r) where r.summarize || !r.follow.isEmpty || !r.topic.isEmpty:
            return ReadingStep.steps(for:r)
        case .study(let r):
            guard let t = StudyTopic.all.first(where:{ $0.aliases.contains(r.requestedTopic) }),
                  (10...180).contains(r.minutes) else { return nil }
            return [.timer(t.title,StudyBlock.schedule(minutes:r.minutes,activity:nil))]
        default: return nil
        }
    }
    private var inlineFinal:Bool { finalSteps != nil && !reviewSeparately }
    private var remainingPanel:PanelDestination? { inlineFinal ? nil : destination }
    private var includesTimer:Bool {
        if inlineFinal,case .study = destination { return true }
        return goal?.focus != nil || study != nil
    }
    private var executeLabel:String {
        if inlineFinal {
            if case .study = destination { return "Ejecutar e iniciar" }
            return "Ejecutar y leer"
        }
        return destination == nil ? "Ejecutar plan" : "Ejecutar pasos previos"
    }
    private var study: WorkflowStudyRequest? { if case .study(let s) = request { return s }; return nil }
    private var topic: StudyTopic? { StudyTopic.all.first { $0.aliases.first == topicKey } }
    private var items: [AgendaItem]? {
        guard let study, let snapshot = agenda.snapshot, agenda.live, let checkedAt else { return nil }
        return WorkflowPlanning.items(snapshot, period: study.period, now: checkedAt, topic: topic)
    }
    private var activity: AgendaItem? { items?.first }
    private var blocks: [StudyBlock] { StudyBlock.schedule(minutes: minutes, activity: activity) }
    private var steps:[WorkflowStep] {
        let all = preliminary + (inlineFinal ? finalSteps ?? [] : [])
        return WorkflowStep.distinct(all)
    }
    private var preliminary: [WorkflowStep] {
        if let goal { return review.steps(goal) }
        switch request {
        case .actions(let actions), .sequence(let actions,_): return actions.map(WorkflowStep.action)
        case .study:
            guard let topic, items != nil else { return [] }
            return WorkflowPlanning.resources(topic: topic, activity: activity).map(WorkflowStep.resource) + [.timer(topic.title, blocks)]
        }
    }
    private var canContinue: Bool {
        if includesTimer && assistant.studyTimer?.active == true { return false }
        if let focus = goal?.focus {
            return !agenda.loading && assistant.studyTimer?.active != true && review.fresh(focus,now:Date())
        }
        return study == nil || (assistant.studyTimer?.active != true && checkedAt.map { Date().timeIntervalSince($0) < 900 } == true)
    }
    private var ready: Bool {
        guard execution == nil, canContinue else { return false }
        if study != nil {
            return agenda.live && !agenda.loading && checkedAt.map { Date().timeIntervalSince($0) < 900 } == true && assistant.studyTimer?.active != true
        }
        return true
    }
    private var display:[WorkflowStep] { execution?.steps ?? steps }
    private var progressLabel:String {
        guard let execution else { return "Comprueba los pasos antes de dar permiso." }
        let count = execution.statuses.filter { $0 == .accepted || $0 == .verified }.count
        if !runner.choices.isEmpty { return "Elige un enlace para continuar sin repetir pasos." }
        if execution.statuses.contains(.unconfirmed) { return "Falta comprobar el arranque de una aplicación." }
        if execution.statuses.contains(.failed) { return "Se ha detenido el plan por un error." }
        if execution.stopped { return "Plan detenido" }
        if running && count == 0 && !execution.statuses.contains(.running) { return "Comprobando los recursos antes de empezar…" }
        return "\(count) de \(display.count) pasos procesados"
    }

    var body: some View {
        // The confirmation captures the exact resources that were presented.
        let approved = display
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing:12) {
                ToolEmblem("list.bullet.clipboard",iris)
                VStack(alignment:.leading,spacing:3) {
                    Text(goal == nil ? "Plan de tareas" : "Plan por objetivos").font(.title2.weight(.semibold))
                    Text(progressLabel).font(.callout).foregroundStyle(mutedInk)
                }
                Spacer()
                if running { ProgressView().controlSize(.small) }
                Button(running ? "Detener plan" : "Cerrar") {
                    if running { runner.cancel() } else { dismiss() }
                }
            }
            Divider()
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        if let goal {
                            HStack(alignment:.top,spacing:11) {
                                JarvisMark().frame(width:22,height:22)
                                VStack(alignment:.leading,spacing:5) {
                                    Text(goal.source).font(.caption.weight(.medium)).foregroundStyle(cyan)
                                    Text(verbatim:goal.original).font(.system(size:14)).lineSpacing(2).fixedSize(horizontal:false,vertical:true).textSelection(.enabled)
                                }
                                Spacer(minLength:0)
                            }.padding(.vertical,4)
                            if let focus = goal.focus {
                                FocusReviewView(focus:focus,review:$review,agenda:agenda,locked:execution != nil,active:assistant.studyTimer?.active == true)
                            }
                        }
                        if let study { studyDetails(study) }
                        if finalSteps != nil {
                            VStack(alignment:.leading,spacing:6) {
                                Toggle("Revisar el último paso en su propio panel",isOn:$reviewSeparately)
                                    .toggleStyle(.switch).controlSize(.small).disabled(execution != nil)
                                if inlineFinal,case .study = destination {
                                    Text("Se iniciará el temporizador al terminar las aperturas indicadas. Activa la revisión para elegir otros recursos.").font(.caption).foregroundStyle(mutedInk)
                                    if assistant.studyTimer?.active == true && execution == nil {
                                        Text("Ya hay un temporizador activo. Termina la sesión antes de empezar otra.").foregroundStyle(.orange)
                                    }
                                } else if inlineFinal {
                                    Text("Se leerá texto público en una sesión aislada. Solo se seguirá un enlace exacto y único del mismo sitio.").font(.caption).foregroundStyle(mutedInk)
                                }
                            }.frame(maxWidth:.infinity,alignment:.leading).padding(11).insetSurface(skyBlue)
                        }
                        if !approved.isEmpty {
                            VStack(alignment:.leading,spacing:10) {
                                SectionName(execution == nil ? "Acciones del plan" : "Ejecución")
                                ForEach(Array(approved.enumerated()), id: \.offset) { index, step in
                                    if index > 0 { Divider() }
                                    StepLine(index:index,icon:step.deskSymbol,title:step.title,
                                             status:execution?.statuses[index] ?? .pending,detail:execution?.details[index])
                                }
                            }.padding(14).insetSurface()
                        }
                        if let destination = remainingPanel {
                            Divider()
                            Label(destination.summary,systemImage:"arrow.forward.circle").font(.callout)
                            Text("El último paso se revisa en su propio panel. Se habilita cuando terminan las aperturas anteriores.").font(.caption).foregroundStyle(.secondary)
                        }
                        if !runner.choices.isEmpty {
                            PlanLinks(runner:runner,assistant:assistant).id("choices")
                        }
                        if !running,let output = runner.output {
                            Text(verbatim:output).font(.system(size:14)).lineSpacing(3).textSelection(.enabled)
                                .fixedSize(horizontal:false,vertical:true).frame(maxWidth:.infinity,alignment:.leading)
                                .padding(14).insetSurface(cyan).id("answer")
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
                .onChange(of:running) { _,active in
                    guard !active else { return }
                    if !runner.choices.isEmpty { proxy.scrollTo("choices",anchor:.top) }
                    else if runner.output != nil { proxy.scrollTo("answer",anchor:.top) }
                }
            }
            if let execution, !running {
                Text(resultText(execution)).font(.callout).lineLimit(4).textSelection(.enabled)
            }
            Divider()
            HStack(spacing:14) {
                Label("Una apertura externa solo confirma el envío a macOS. El plan se detiene si falla un paso.",systemImage:"info.circle")
                    .font(.caption).foregroundStyle(mutedInk).fixedSize(horizontal:false,vertical:true)
                Spacer(minLength:8)
                if execution == nil {
                    if let destination = remainingPanel, approved.isEmpty, goal?.focus == nil {
                        Button("Revisar en el panel") {
                            assistant.reviewPanel(destination)
                            dismiss()
                        }.buttonStyle(.borderedProminent)
                    } else {
                        Button(executeLabel) { start(approved) }.buttonStyle(.borderedProminent).disabled(!ready || approved.isEmpty)
                    }
                } else if !running {
                    if let destination = remainingPanel, execution?.succeeded == true {
                        Button("Continuar al panel") {
                            guard let execution, execution.succeeded else { return }
                            assistant.continueWorkflow(to:destination, execution:execution)
                            dismiss()
                        }.buttonStyle(.borderedProminent)
                    } else if runner.retryPossible,let execution {
                        if canContinue && runner.stillValid {
                            if runner.choices.isEmpty {
                                Button(execution.retryTitle) { if canContinue { _ = runner.retry(assistant:assistant) } }.buttonStyle(.borderedProminent)
                            } else {
                                Text("Elige un enlace de la lista").font(.caption).foregroundStyle(cyan)
                            }
                        } else {
                            Text("Revisa un plan nuevo. El anterior ya no es válido.").font(.caption).foregroundStyle(.orange)
                        }
                    } else { Button("Listo") { dismiss() }.buttonStyle(.borderedProminent) }
                }
            }
        }
        .padding(22).frame(width: 710, height: 640).toolSurface()
        .interactiveDismissDisabled(running)
        .task {
            guard !initial else { return }; initial = true
            review.minutes = goal?.focus?.minutes ?? 0
            guard let study else { return }
            topicKey = study.topic
            minutes = study.minutes ?? 45
            await refresh()
        }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for:NSWorkspace.willSleepNotification)) { _ in
            if running { runner.cancel() }
        }
        .onDisappear { runner.reset() }
    }

    @ViewBuilder private func studyDetails(_ study: WorkflowStudyRequest) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Label("Agenda · \(study.period.rawValue)", systemImage: "calendar").font(.headline)
                Spacer()
                if agenda.loading { ProgressView().controlSize(.small) }
                else if agenda.live, checkedAt != nil { Label("Consulta en directo", systemImage: "checkmark.circle").foregroundStyle(.green).font(.caption) }
                if execution == nil {
                    Button("Actualizar") { Task { await refresh() } }.disabled(agenda.loading)
                }
            }
            if let error = agenda.error { Text(error).font(.caption).foregroundStyle(.orange) }
            if !agenda.loading && !agenda.live {
                Text("No se ha podido consultar la Agenda en directo. Configura la conexión desde Agenda y vuelve a intentarlo. No se abrirán recursos ni se iniciará el temporizador.").foregroundStyle(.orange)
            } else if agenda.live && items == nil {
                Text("El periodo solicitado no está cubierto. Actualiza la Agenda.").foregroundStyle(.orange)
            }
            if let warning = agenda.snapshot?.sync?.notice(now: Date()), agenda.live {
                Text(warning.0).font(.caption).foregroundStyle(warning.1 ? .orange : .secondary)
            } else if agenda.live { Text("No se dispone de un estado de sincronización de Classroom.").font(.caption).foregroundStyle(.orange) }
            Picker("Materia", selection: $topicKey) {
                Text("Elige una materia").tag("")
                ForEach(StudyTopic.all, id: \.title) { t in Text(t.title).tag(t.aliases[0]) }
            }.disabled(execution != nil || agenda.loading || !study.topic.isEmpty)
            Stepper("Duración: \(minutes) minutos", value: $minutes, in: 10...180, step: 1).disabled(execution != nil)
            if let items {
                if items.isEmpty { Text("No consta ninguna actividad pendiente con fecha en este periodo para la materia seleccionada. Puedes estudiar igualmente sus recursos.").font(.caption).foregroundStyle(.secondary) }
                else {
                    Text("\(items.count) actividad(es) pendiente(s) con fecha").font(.subheadline.bold())
                    ForEach(Array(items.prefix(4))) { item in
                        HStack {
                            Text(item.title).lineLimit(2)
                            Spacer()
                            Text(item.date.map { AgendaDates.display($0, template: "d MMM") } ?? "").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    if items.count > 4 { Text("Y \(items.count - 4) más. El plan prioriza la primera.").font(.caption).foregroundStyle(.secondary) }
                }
                if let snapshot = agenda.snapshot, !snapshot.undated.isEmpty {
                    Text("Hay \(snapshot.undated.count) pendientes sin fecha en la Agenda general; no se usan para elegir prioridad.").font(.caption).foregroundStyle(.secondary)
                }
                if topic != nil {
                    Text("Bloques").font(.subheadline.bold())
                    ForEach(blocks) { block in
                        Text("\(block.minutes) min · \(block.title)").font(.caption)
                    }
                }
            }
            if assistant.studyTimer?.active == true && execution == nil { Text("Ya hay una sesión activa. Finalízala antes de iniciar este plan.").foregroundStyle(.orange) }
        }.padding(12).background(.quaternary.opacity(0.2), in: RoundedRectangle(cornerRadius: 10))
    }

    private func refresh() async {
        checkedAt = nil
        guard await agenda.refresh(), !Task.isCancelled, let study, let snapshot = agenda.snapshot else { return }
        let now = Date()
        checkedAt = now
        if study.topic.isEmpty, topicKey.isEmpty,
           let item = WorkflowPlanning.items(snapshot, period: study.period, now: now, topic: nil)?.first(where: {
               entry in StudyTopic.all.contains { $0.title == entry.subject }
           }), let selected = StudyTopic.all.first(where: { $0.title == item.subject }) {
            topicKey = selected.aliases[0]
        }
    }

    private func resultText(_ state:WorkflowExecution) -> String {
        if state.succeeded,let panel = remainingPanel { return "Falta revisar el último paso · " + panel.summary }
        return state.summary
    }

    private func start(_ frozen:[WorkflowStep]) {
        guard !running,ready,!frozen.isEmpty else { return }
        let panel = remainingPanel, focus = goal?.focus, selection = review
        let date = checkedAt, period = study?.period, chosen = activity
        let timer = includesTimer
        let owner = assistant
        owner.startedWorkflow()
        runner.start(frozen,assistant:owner,isValid:{ [weak owner] in
            guard let owner,!timer || owner.studyTimer?.active != true else { return false }
            let now = Date()
            if let focus { return selection.fresh(focus,now:now) }
            if let period {
                guard let date,(0..<900).contains(now.timeIntervalSince(date)),
                      period.window(now:now).start == period.window(now:date).start else { return false }
                if let chosen,chosen.kind == "Examen",chosen.timed,let due = chosen.date,due < now { return false }
            }
            return true
        },completion:{ [weak owner] state,output in
            guard let owner else { return }
            if state.succeeded,let panel {
                owner.add("Pasos previos procesados. Falta revisar el último paso · " + panel.summary,speak:false)
            } else {
                owner.add(state.summary,speak:output == nil && !state.cancelled,queueSpeech:true)
            }
            if let output { owner.add(output,speak:false) }
        })
    }

}

enum WorkflowTests {
    static func run() -> [Bool] {
        func keys(_ raw: String) -> [String]? {
            if case .plan(.actions(let actions)) = WorkflowIntent.route(raw) { return actions.map(\.key) }
            return nil
        }
        func study(_ raw: String) -> WorkflowStudyRequest? {
            if case .plan(.study(let request)) = WorkflowIntent.route(raw) { return request }
            return nil
        }
        func rejects(_ raw: String) -> Bool {
            if case .clarify = WorkflowIntent.route(raw) { return true }
            return false
        }
        let academic = "Jarvis, mira qué tengo pendiente de Química, abre los recursos que necesito y organízame una sesión de estudio de 45 minutos"
        let request = study(academic)
        let sample = Toolset.validate("notion")!
        var execution = WorkflowExecution([.action(sample), .action(sample), .action(sample)])
        let first = execution.beginNext() == 0
        execution.finish(0, result: .accepted("Solicitud enviada"))
        let second = execution.beginNext() == 1
        execution.finish(1, result: .failed("Error"))
        let stop = execution.beginNext() == nil && execution.statuses == [.accepted, .failed, .skipped]
        var cancelled = WorkflowExecution([.action(sample), .action(sample)])
        cancelled.cancel()
        var success = WorkflowExecution([.action(sample)])
        let began = success.beginNext() == 0
        success.finish(0, result: .verified("OK"))
        let now = AgendaDates.parse("2026-12-18T18:00:00Z")!
        let chem = StudyTopic.all.first { $0.title == "Química" }!
        let fixture = AgendaSnapshot(fetchedAt: "2026-12-18T18:00:00Z", start: "2026-12-14",
            end: "2027-01-04", entries: [
                AgendaItem(id: "task", title: "Tarea", kind: "Tarea", due: "2026-12-19", timed: false, subject: "Química", state: nil, source: nil),
                AgendaItem(id: "exam", title: "Examen", kind: "Examen", due: "2026-12-19", timed: false, subject: "Química", state: nil, source: nil),
                AgendaItem(id: "done", title: "Hecho", kind: "Entrega", due: "2026-12-18", timed: false, subject: "Química", state: "Hecho", source: nil),
                AgendaItem(id: "other", title: "Física", kind: "Examen", due: "2026-12-18", timed: false, subject: "Física", state: nil, source: nil),
                AgendaItem(id: "old", title: "Examen pasado", kind: "Examen", due: "2026-12-17", timed: false, subject: "Química", state: nil, source: nil),
                AgendaItem(id: "undated", title: "Sin fecha", kind: "Tarea", due: nil, timed: false, subject: "Química", state: nil, source: nil),
            ], sync: nil)
        let selected = WorkflowPlanning.items(fixture, period: .week, now: now, topic: chem)
        let uncovered = WorkflowPlanning.items(fixture, period: .week, now: AgendaDates.parse("2027-01-10")!, topic: chem)
        return [
            selected?.map(\.id) == ["exam", "task"], uncovered == nil,
            WorkflowPlanning.items(fixture, period: .week, now: now, topic: nil)?.first?.id == "other",
            keys("Abre Safari y también abre Notion") == ["safari", "notion"],
            keys("Abre Safari y dime la hora") == ["safari", "time"],
            keys("Abre Notion y busca en Google electromagnetismo") == ["notion", "search"],
            keys("Jarvis, abre Safari y después abre Notion") == ["safari", "notion"],
            keys("Abre Chrome; luego abre Classroom; abre Descargas") == ["chrome", "classroom", "downloads"],
            keys("Abre Safari y abre Notion y abre Finder") == ["safari", "notion", "finder"],
            keys("Abre Notion") == nil,
            WorkflowIntent.route("No abras Notion y abre Safari") == nil,
            WorkflowIntent.route("Explícame qué pasa si abre Notion y luego abre Safari") == nil,
            rejects("Abre Notion y luego borra un archivo"),
            rejects("Abre Safari y cierra Finder"),
            rejects("Abre Notion y luego pulsa el botón"),
            rejects("Abre Notion y después abre aplicación desconocida"),
            rejects("Abre Safari y después abre Chrome y después abre Finder y después abre Mail y después abre Calendario y después abre Notion"),
            request?.topic == "quimica", request?.minutes == 45, request?.period == .nextSeven,
            study("Revisa mis tareas de Física y prepara una sesión de estudio de media hora")?.minutes == 30,
            study("Consulta mi agenda de mañana y prepara una sesión de estudio")?.period == .tomorrow,
            rejects("Revisa mis tareas de Química y prepara una sesión de estudio de 5 minutos"),
            rejects("Revisa mis tareas de Química y Física y prepara una sesión de estudio de 45 minutos"),
            rejects("Revisa mis tareas de biología y prepara una sesión de estudio de 45 minutos"),
            first, second, stop, cancelled.statuses == [.skipped, .skipped], cancelled.beginNext() == nil,
            began && success.statuses == [.verified] && success.beginNext() == nil,
            success.summary.contains("1/1"),
        ]
    }
    @MainActor static func flow() -> Bool {
        let assistant = Assistant()
        assistant.audioEnabled = false
        assistant.send("Abre Safari y después abre Notion")
        guard assistant.showWorkflow, assistant.pending.isEmpty,
              case .actions(let actions)? = assistant.workflowRequest, actions.map(\.key) == ["safari", "notion"] else { return false }
        assistant.showWorkflow = false
        assistant.send("Mira qué tengo pendiente de Química, abre los recursos que necesito y organízame una sesión de estudio de 45 minutos")
        guard assistant.showWorkflow, assistant.pending.isEmpty, assistant.studyTimer == nil,
              case .study(let request)? = assistant.workflowRequest, request.topic == "quimica", request.minutes == 45 else { return false }
        assistant.showWorkflow = false
        assistant.send("Abre Notion y luego borra un archivo")
        return !assistant.showWorkflow && assistant.pending.isEmpty && assistant.studyTimer == nil
    }
}

