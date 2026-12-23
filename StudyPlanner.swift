import SwiftUI
import AppKit

struct TimedStudyRequest {
    let minutes: Int
    let requestedTopic: String
}

enum TimedStudyIntent {
    case plan(TimedStudyRequest)
    case invalidDuration

    private static let spokenMinutes: [String: Int] = [
        "un": 1, "una": 1, "dos": 2, "tres": 3, "diez": 10, "quince": 15,
        "veinte": 20, "veinticinco": 25, "treinta": 30, "treinta y cinco": 35,
        "cuarenta": 40, "cuarenta y cinco": 45, "cincuenta": 50, "cincuenta y cinco": 55,
        "sesenta": 60, "setenta y cinco": 75, "noventa": 90
    ]

    static func parse(_ normalizedQuery: String) -> TimedStudyIntent? {
        let pattern = #"(?<!\S)(-?[0-9]{1,4}\s*|(?:media|(?:treinta|cuarenta|cincuenta|setenta) y cinco|[a-z]+)\s+)(minutos?|min|horas?|h)(?:\s+(y media|y cuarto))?(?=$|\s)"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let matches = regex.matches(in: normalizedQuery, range: NSRange(normalizedQuery.startIndex..., in: normalizedQuery))
        guard let match = matches.first else { return nil }
        guard matches.count == 1, let span = Range(match.range, in: normalizedQuery) else { return .invalidDuration }

        func part(_ index: Int) -> String {
            Range(match.range(at: index), in: normalizedQuery).map { String(normalizedQuery[$0]) } ?? ""
        }

        let quantity = part(1).trimmingCharacters(in: .whitespaces)
        let isHour = part(2).hasPrefix("h")
        let fraction = part(3)
        let minutes: Int
        if quantity == "media", isHour, fraction.isEmpty {
            minutes = 30
        } else if let value = Int(quantity) ?? spokenMinutes[quantity], isHour || fraction.isEmpty {
            let extra = fraction == "y media" ? 30 : (fraction == "y cuarto" ? 15 : 0)
            minutes = value * (isHour ? 60 : 1) + extra
        } else {
            return .invalidDuration
        }
        guard (10...180).contains(minutes) else { return .invalidDuration }

        var before = String(normalizedQuery[..<span.lowerBound]).trimmingCharacters(in: .whitespaces)
        var after = String(normalizedQuery[span.upperBound...]).trimmingCharacters(in: .whitespaces)
        if ["de", "durante"].contains(before) { before = "" }
        for suffix in [" durante", " de"] where before.hasSuffix(suffix) {
            before = String(before.dropLast(suffix.count))
            break
        }
        for prefix in ["para estudiar ", "para ", "sobre ", "de "] where after.hasPrefix(prefix) {
            after = String(after.dropFirst(prefix.count))
            break
        }
        guard before.isEmpty || after.isEmpty else { return .invalidDuration }
        return .plan(TimedStudyRequest(minutes: minutes, requestedTopic: before.isEmpty ? after : before))
    }
}

struct StudyBlock: Identifiable {
    let title: String
    let minutes: Int
    let isBreak: Bool
    var id: String { title }

    init(title: String, minutes: Int, isBreak: Bool = false) {
        self.title = title
        self.minutes = minutes
        self.isBreak = isBreak
    }

    static func schedule(minutes: Int, activity: AgendaItem?) -> [StudyBlock] {
        let edge = minutes >= 90 ? 10 : (minutes >= 30 ? 5 : max(2, minutes / 5))
        let middle = minutes - 2 * edge
        let practice = activity?.kind == "Entrega" ? "Avanza en la entrega" : "Practica con ejercicios o preguntas"
        var blocks = [StudyBlock(title: "Revisa los apuntes y fija un objetivo", minutes: edge)]
        if middle >= 55 {
            let first = (middle - 5) / 2
            blocks.append(StudyBlock(title: practice, minutes: first))
            blocks.append(StudyBlock(title: "Pausa", minutes: 5, isBreak: true))
            blocks.append(StudyBlock(title: "Retoma la práctica y revisa errores", minutes: middle - 5 - first))
        } else {
            blocks.append(StudyBlock(title: practice, minutes: middle))
        }
        blocks.append(StudyBlock(title: "Corrige y anota qué repasar después", minutes: edge))
        return blocks
    }
}

struct StudyRecommendation {
    let topic: StudyTopic
    let item: AgendaItem

    static func pick(from snapshot: AgendaSnapshot, now: Date) -> StudyRecommendation? {
        let window = AgendaPeriod.nextSeven.window(now: now)
        guard snapshot.covers(window) else { return nil }
        let order = ["Examen": 0, "Entrega": 1, "Tarea": 2]
        let candidates = snapshot.items(in: window).compactMap { item -> StudyRecommendation? in
            guard let date = item.date, !item.timed || date >= now,
                  order[item.kind] != nil,
                  let topic = StudyTopic.all.first(where: { $0.title == item.subject }) else { return nil }
            return StudyRecommendation(topic: topic, item: item)
        }
        return candidates.min { left, right in
            let lhs = left.item.date ?? .distantFuture
            let rhs = right.item.date ?? .distantFuture
            let lhsDay = AgendaDates.calendar.startOfDay(for: lhs)
            let rhsDay = AgendaDates.calendar.startOfDay(for: rhs)
            return (lhsDay, order[left.item.kind] ?? 3, lhs, left.item.id)
                < (rhsDay, order[right.item.kind] ?? 3, rhs, right.item.id)
        }
    }
}

struct StudyPlannerSheet: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var agenda = AgendaModel()
    @ObservedObject var assistant: Assistant
    let request: TimedStudyRequest

    @State private var selectedTitle: String?
    @State private var userSelected = false
    @State private var recommendation: StudyRecommendation?
    @State private var notesError = ""
    @State private var notesRevision = UUID()
    @State private var opened = false
    @State private var finishedLoading = false

    private var selectedStudy: StudyRequest? {
        guard let topic = StudyTopic.all.first(where: { $0.title == selectedTitle }) else { return nil }
        return StudyRequest(topic: topic, query: topic.title)
    }
    private var selectedActivity: AgendaItem? {
        recommendation?.topic.title == selectedTitle ? recommendation?.item : nil
    }
    private var allResources: [StudyResource] {
        _ = notesRevision
        guard let study = selectedStudy else { return [] }
        return study.resources().map { resource in
            if resource.url.host == "classroom.google.com", let link = selectedActivity?.classroomURL {
                return StudyResource(title: "Google Classroom · actividad", url: link)
            }
            return resource
        }
    }

    var body: some View {
        let options = allResources
        let confirmed = options.filter { !$0.alreadyRequested(after:assistant.studyPriorOpenings) }
        let previous = options.filter { $0.alreadyRequested(after:assistant.studyPriorOpenings) }
        VStack(alignment: .leading, spacing: 15) {
            HStack(spacing: 10) {
                ToolEmblem("book",iris)
                Text("Sesión de estudio · \(request.minutes) min").font(.title2.weight(.semibold))
                Spacer()
                Button("Cerrar") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    subjectPicker
                    HStack(alignment: .top, spacing: 15) {
                        schedule
                        resourcePreview(confirmed, previous:previous)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack {
                Spacer()
                Button("Cancelar") { dismiss() }
                Button("Abrir recursos") {
                    guard !opened, !confirmed.isEmpty else { return }
                    opened = true
                    dismiss()
                    assistant.openStudyResources(confirmed)
                }.buttonStyle(.bordered)
                    .disabled(confirmed.isEmpty || opened)
                Button("Iniciar sin abrir") { start([]) }
                    .disabled(selectedStudy == nil || opened || assistant.studyTimer?.active == true)
                Button("Abrir e iniciar") { if !confirmed.isEmpty { start(confirmed) } }
                    .buttonStyle(.borderedProminent).tint(cyan).foregroundStyle(.black)
                    .disabled(confirmed.isEmpty || opened || assistant.studyTimer?.active == true)
            }
        }
        .padding(22).frame(width: 720, height: 525)
        .toolSurface()
        .task {
            let explicit = StudyTopic.all.first {
                $0.aliases.contains(request.requestedTopic) ||
                ControlIntent.normalize($0.title) == request.requestedTopic
            }
            selectedTitle = explicit?.title
            let live = await agenda.refresh()
            guard !Task.isCancelled else { return }
            if live, let snapshot = agenda.snapshot {
                recommendation = StudyRecommendation.pick(from: snapshot, now: Date())
                if !userSelected, request.requestedTopic.isEmpty {
                    selectedTitle = recommendation?.topic.title
                }
            }
            finishedLoading = true
        }
    }

    private func start(_ confirmed:[StudyResource]) {
        guard !opened, let study = selectedStudy else { return }
        let blocks = StudyBlock.schedule(minutes: request.minutes, activity: selectedActivity)
        let started = assistant.startStudyTimer(subject: study.name, blocks: blocks, resources: confirmed)
        if started || !confirmed.isEmpty {
            // Report failed resources in chat without replaying successful steps.
            opened = true
            dismiss()
        }
    }

    private var subjectPicker: some View {
        VStack(alignment: .leading, spacing: 8) {
            Picker("Materia", selection: Binding(
                get: { selectedTitle },
                set: { selectedTitle = $0; userSelected = true; notesError = "" }
            )) {
                Text("Elige una materia").tag(nil as String?)
                ForEach(StudyTopic.all, id: \.title) { topic in Text(topic.title).tag(Optional(topic.title)) }
            }.frame(maxWidth: 350)
            if let item = selectedActivity {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "calendar").foregroundStyle(cyan)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(verbatim: item.title).font(.callout.weight(.medium))
                        let date = item.date.map { AgendaDates.display($0, template: item.timed ? "EEE d MMM HH:mm" : "EEE d MMM") }
                        Text([Optional(item.kind), date, Optional(item.statusLabel)].compactMap { $0 }.joined(separator: " · "))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Link("Ver en Notion", destination: item.notionURL).font(.caption)
                }
            } else if !finishedLoading {
                HStack(spacing: 8) { ProgressView().controlSize(.small); Text("Consultando la Agenda…").font(.caption) }
            } else if selectedTitle == nil {
                let reason = agenda.live
                    ? "Elige una materia. No he encontrado pendientes con fecha y asignatura para los próximos 7 días."
                    : "Elige la materia para continuar. La Agenda en directo no está disponible."
                Text(reason).font(.caption).foregroundStyle(.secondary)
            }
            if finishedLoading, agenda.live {
                if let notice = agenda.snapshot?.sync?.notice(now: Date()), notice.1 {
                    Label(notice.0, systemImage: "exclamationmark.triangle")
                        .font(.caption).foregroundStyle(.orange)
                } else if agenda.snapshot?.sync == nil {
                    Text("No se pudo comprobar la sincronización de Classroom.").font(.caption).foregroundStyle(.orange)
                }
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private var schedule: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Bloques de estudio",systemImage:"timer").font(.headline).foregroundStyle(iris)
            ForEach(StudyBlock.schedule(minutes: request.minutes, activity: selectedActivity)) { block in
                HStack(alignment: .firstTextBaseline, spacing: 9) {
                    Text("\(block.minutes) min").font(.caption.weight(.semibold)).foregroundStyle(cyan)
                        .monospacedDigit().frame(width: 42, alignment: .leading)
                    Text(block.title).font(.callout).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
            }
        }.padding(14).frame(maxWidth: .infinity, alignment: .topLeading)
         .insetSurface(skyBlue)
    }

    private func resourcePreview(_ preview:[StudyResource], previous previousResources:[StudyResource]) -> some View {
        let notes = preview.first(where: { $0.url.isFileURL })
        return VStack(alignment: .leading, spacing: 10) {
            Label("Recursos",systemImage:"folder").font(.headline).foregroundStyle(cyan)
            if let study = selectedStudy {
                ForEach(preview, id: \.url) { resource in
                    Label(resource.title, systemImage: resource.url.isFileURL ? "doc" : "link")
                        .font(.callout).lineLimit(2)
                }
                ForEach(previousResources, id: \.url) { resource in
                    Label(resource.url.host == SchoolClassroom.home.host ? "Classroom · apertura ya solicitada en el plan" : resource.title + " · apertura ya solicitada",
                          systemImage:"checkmark.circle")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Button(notes == nil ? "Elegir apuntes…" : "Cambiar apuntes…") {
                    let title = selectedTitle
                    study.pickNotes(near: notes?.url) { url in
                        guard selectedTitle == title else { return }
                        if study.rememberNotes(url) {
                            notesError = ""
                            notesRevision = UUID()
                        } else {
                            notesError = "Elige un documento de apuntes o una carpeta."
                        }
                    }
                }.controlSize(.small)
                if !notesError.isEmpty { Text(notesError).font(.caption).foregroundStyle(.orange) }
            } else {
                Text("Selecciona una materia para ver sus recursos.").font(.caption).foregroundStyle(.secondary)
            }
        }.padding(14).frame(maxWidth: .infinity, alignment: .topLeading)
         .insetSurface(skyBlue)
    }
}

