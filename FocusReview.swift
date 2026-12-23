import SwiftUI

struct FocusReview {
    var minutes = 0
    var manual = ""
    var offline = false
    var attempted = false
    var checked: Date?
    var records: [AgendaItem]?
    var failed: Bool { attempted && checked == nil }

    mutating func receive(_ snapshot: AgendaSnapshot?, focus: GoalFocus, now: Date) {
        attempted = true; offline = false; checked = nil; records = nil; manual = ""
        guard let rows = focus.candidates(snapshot,now:now) else { return }
        records = rows; checked = now
    }

    mutating func bypass() {
        checked = nil; records = nil; manual = ""; offline = true
    }

    func fresh(_ focus:GoalFocus, now:Date) -> Bool {
        guard let filter = focus.filter, !offline else { return true }
        guard let checked, records != nil else { return false }
        let age = now.timeIntervalSince(checked)
        return age >= 0 && age < 900 &&
            filter.period.window(now:now).start == filter.period.window(now:checked).start &&
            !(records ?? []).contains(where: { $0.timed && $0.kind == "Examen" && ($0.date ?? .distantFuture) < now })
    }

    func segments(_ focus:GoalFocus) -> [GoalFocus.Segment] {
        guard focus.filter == nil || offline || records != nil else { return [] }
        return focus.segments(total:minutes,chosen:manual,candidates:records ?? [])
    }
    func steps(_ plan:GoalPlan) -> [WorkflowStep] {
        let actions = plan.actions.map(WorkflowStep.action)
        guard let focus = plan.focus else { return actions }
        let segments = segments(focus)
        let blocks = segments.flatMap(\.blocks)
        guard !segments.isEmpty, blocks.reduce(0,{ $0 + $1.minutes }) == minutes else { return [] }
        let subject = segments.map { $0.topic.title }.joined(separator:" + ")
        return actions + [.timer(subject,blocks)]
    }
}

@MainActor struct FocusReviewView: View {
    let focus: GoalFocus
    @Binding var review: FocusReview
    @ObservedObject var agenda: AgendaModel
    let locked: Bool
    let active: Bool

    var body: some View {
        VStack(alignment:.leading,spacing:9) {
            if let filter = focus.filter {
                Label("Agenda · " + filter.label,systemImage:"calendar").font(.headline)
                Text("Consulta de solo lectura. Los datos se usan en el Mac para ordenar por fecha límite. Ignoro tareas hechas, actividades sin fecha y exámenes pasados.").font(.caption).foregroundStyle(.secondary)
                if !locked {
                    HStack {
                        Button(review.attempted ? "Volver a consultar" : "Consultar Agenda") {
                            Task { await refresh() }
                        }.disabled(agenda.loading)
                        if agenda.loading { ProgressView().controlSize(.small) }
                        if !review.offline {
                            Button("Planificar sin Agenda") { review.bypass() }.disabled(agenda.loading)
                        }
                    }
                }
                if review.offline {
                    Text("Plan manual. No se usará la Agenda para decidir la prioridad.").foregroundStyle(.orange)
                } else if review.failed && !agenda.loading {
                    Text(agenda.error ?? "No he podido comprobar este periodo. Actualiza la Agenda o elige el plan manual.").foregroundStyle(.orange)
                } else if let rows = review.records {
                    Label("Consulta realizada · \(rows.count) pendientes con fecha",systemImage:"checkmark.circle").foregroundStyle(.green).font(.caption)
                    if let notice = agenda.snapshot?.sync?.notice(now:Date()) {
                        Text(notice.0).font(.caption).foregroundStyle(notice.1 ? .orange : .secondary)
                    } else { Text("No puedo confirmar la última sincronización con Classroom.").font(.caption).foregroundStyle(.secondary) }
                    if rows.isEmpty {
                        Text("No hay coincidencias con fecha. Puedes elegir qué estudiar sin asignar una prioridad.").foregroundStyle(.orange)
                    } else if let first = rows.first, focus.topics.isEmpty, review.manual.isEmpty,
                              !StudyTopic.all.contains(where:{ $0.title == first.subject }) {
                        Text("La primera actividad no tiene una materia que reconozca. Elige la materia que corresponda.").foregroundStyle(.orange)
                    }
                    if !locked {
                        TimelineView(.periodic(from:Date(),by:10)) { clock in
                            if !review.fresh(focus,now:clock.date) {
                                Text("La prioridad puede haber cambiado. Vuelve a consultar la Agenda antes de ejecutar.").foregroundStyle(.orange)
                            }
                        }
                    }
                }
            }
            if focus.topics.isEmpty && (focus.filter == nil || review.records != nil || review.offline) {
                Picker("Materia",selection:$review.manual) {
                    Text(review.records?.isEmpty == false ? "Según la primera fecha" : "Elige una materia").tag("")
                    ForEach(StudyTopic.all,id:\.title) { t in Text(t.title).tag(t.title) }
                }.disabled(agenda.loading || locked)
            }
            HStack {
                if review.minutes == 0 {
                    Text("¿Cuánto tiempo tienes?").fontWeight(.medium)
                    ForEach([20,30,45,60,90].filter { $0 >= focus.minimum },id:\.self) { n in
                        Button("\(n) min") { review.minutes = n }
                    }
                } else {
                    Stepper("Tiempo total · \(review.minutes) minutos",value:$review.minutes,in:focus.minimum...180)
                    Spacer()
                    if let double = focus.double { Text("Doble para " + double).font(.caption) }
                }
            }.disabled(locked)
            let portions = review.segments(focus)
            if !portions.isEmpty {
                TimeAllocation(segments:portions)
            }
            if active && !locked { Text("Hay una sesión activa. Termínala antes de iniciar este plan.").foregroundStyle(.orange) }
        }.frame(maxWidth:.infinity,alignment:.leading)
    }

    private func refresh() async {
        guard !locked, !agenda.loading else { return }
        review = FocusReview(minutes:review.minutes)
        let success = await agenda.refresh()
        guard !Task.isCancelled else { return }
        review.receive(success && agenda.live ? agenda.snapshot : nil,focus:focus,now:Date())
    }
}

private struct TimeAllocation:View {
    let segments:[GoalFocus.Segment]
    private var total:Double { Double(max(1,segments.reduce(0){ $0+$1.minutes })) }
    private let colors:[Color] = [cyan,iris,mintLight]
    var body:some View {
        VStack(alignment:.leading,spacing:11) {
            GeometryReader { geo in
                let usable = max(0,geo.size.width-CGFloat(segments.count-1)*4)
                HStack(spacing:4) {
                    ForEach(Array(segments.enumerated()),id:\.element.topic.title) { i,part in
                        Capsule().fill(colors[i % colors.count])
                            .frame(width:usable*Double(part.minutes)/total)
                    }
                }
            }.frame(height:7).accessibilityHidden(true)
            ForEach(Array(segments.enumerated()),id:\.element.topic.title) { i,part in
                let tint = colors[i % colors.count]
                VStack(alignment:.leading,spacing:5) {
                    HStack {
                        Circle().fill(tint).frame(width:7,height:7)
                        Text(part.topic.title).font(.system(size:14,weight:.medium))
                        Spacer()
                        Text("\(part.minutes) min").font(.system(size:14,weight:.semibold)).monospacedDigit().foregroundStyle(tint)
                    }.accessibilityElement(children:.combine)
                    if let item = part.item, let date = item.date {
                        let stamp = AgendaDates.display(date,template:item.timed ? "d MMM HH:mm" : "d MMM")
                        Text("\(item.kind) · \(stamp) · \(item.title)").font(.callout).foregroundStyle(cyan)
                    }
                    DisclosureGroup("Ver bloques · \(part.blocks.count)") {
                        ForEach(part.blocks) { block in
                            HStack(alignment:.top,spacing:10) {
                                Text("\(block.minutes) min").foregroundStyle(tint).monospacedDigit().frame(width:42,alignment:.leading)
                                Text(String(block.title.dropFirst(part.topic.title.count + 3))).foregroundStyle(mutedInk)
                                Spacer()
                            }.padding(.vertical,2)
                        }
                    }.font(.caption).foregroundStyle(mutedInk).tint(tint)
                }
            }
        }.padding(14).insetSurface(skyBlue)
    }
}
