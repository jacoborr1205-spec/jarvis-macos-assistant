import SwiftUI
import Foundation

// Local, in-memory state. Inject monotonic seconds to make transitions deterministic.
struct StudyTimer {
    enum Phase: Equatable { case running, paused, finished }
    enum Outcome: Equatable { case completed, skipped, ended }
    struct Record {
        let block: StudyBlock
        let elapsed: TimeInterval
        let outcome: Outcome
    }

    let subject: String
    let blocks: [StudyBlock]
    private(set) var phase: Phase = .running
    private(set) var index = 0
    private(set) var remaining: TimeInterval
    private(set) var records: [Record] = []
    private(set) var endedEarly = false
    private var deadline: TimeInterval?

    init?(subject: String, blocks: [StudyBlock], now: TimeInterval) {
        guard !subject.isEmpty, let first = blocks.first,
              blocks.allSatisfy({ (1...180).contains($0.minutes) }),
              (10...180).contains(blocks.reduce(0) { $0 + $1.minutes }) else { return nil }
        self.subject = subject
        self.blocks = blocks
        remaining = TimeInterval(first.minutes * 60)
        deadline = now + remaining
    }

    var active: Bool { phase != .finished }
    var current: StudyBlock? { active ? blocks[index] : nil }
    var totalMinutes: Int { blocks.reduce(0) { $0 + $1.minutes } }
    var completedCount: Int { records.filter { $0.outcome == .completed }.count }
    var skippedCount: Int { records.filter { $0.outcome == .skipped }.count }
    var studied: TimeInterval { records.filter { !$0.block.isBreak }.reduce(0) { $0 + $1.elapsed } }
    var rested: TimeInterval { records.filter { $0.block.isBreak }.reduce(0) { $0 + $1.elapsed } }
    var progress: Double {
        guard let block = current else { return endedEarly ? 0 : 1 }
        return max(0, min(1, 1 - remaining / Double(block.minutes * 60)))
    }

    static func time(_ seconds: TimeInterval, roundUp: Bool = false) -> String {
        let whole = Int(max(0, roundUp ? ceil(seconds) : floor(seconds)))
        return String(format: "%02d:%02d", whole / 60, whole % 60)
    }

    // A delayed callback completes at most one block, never silently skips the next.
    @discardableResult mutating func tick(now: TimeInterval) -> Bool {
        guard phase == .running, let deadline else { return false }
        remaining = max(0, min(remaining, deadline - now))
        guard remaining == 0 else { return false }
        advance(.completed, now: now)
        return true
    }

    @discardableResult mutating func pause(now: TimeInterval) -> Bool {
        guard phase == .running else { return false }
        tick(now: now)
        guard phase == .running else { return false }
        phase = .paused
        deadline = nil
        return true
    }

    @discardableResult mutating func resume(now: TimeInterval) -> Bool {
        guard phase == .paused else { return false }
        phase = .running
        deadline = now + remaining
        return true
    }

    @discardableResult mutating func skip(now: TimeInterval) -> Bool {
        guard active else { return false }
        if tick(now: now) { return true }
        advance(.skipped, now: now)
        return true
    }

    @discardableResult mutating func finish(now: TimeInterval) -> Bool {
        guard active else { return false }
        tick(now: now)
        guard active else { return true }
        record(.ended)
        endedEarly = true
        phase = .finished
        deadline = nil
        return true
    }

    private mutating func record(_ outcome: Outcome) {
        let block = blocks[index]
        records.append(Record(block: block,
                              elapsed: max(0, Double(block.minutes * 60) - remaining),
                              outcome: outcome))
    }

    private mutating func advance(_ outcome: Outcome, now: TimeInterval) {
        record(outcome)
        if index + 1 == blocks.count {
            phase = .finished
            deadline = nil
            remaining = 0
            return
        }
        index += 1
        remaining = Double(blocks[index].minutes * 60)
        deadline = phase == .running ? now + remaining : nil
    }

    var summary: String {
        let status = endedEarly ? "Sesión finalizada antes de tiempo" :
            (skippedCount > 0 ? "Sesión finalizada" : "Sesión completada")
        return "\(status) · \(subject). Tiempo de estudio en el reloj: \(Self.time(studied)); descanso: \(Self.time(rested)). Bloques completados: \(completedCount)/\(blocks.count); saltados: \(skippedCount)."
    }
}

enum StudyTimerCommand: Equatable {
    case pause, resume, skip, finish, status

    static func parse(_ raw: String) -> Self? {
        var query = ControlIntent.normalize(raw)
            .trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "¿?¡!.,;")))
        for prefix in ["oye, jarvis, ", "oye jarvis, ", "oye jarvis ", "jarvis, ", "jarvis "] where query.hasPrefix(prefix) {
            query = String(query.dropFirst(prefix.count))
            break
        }
        for suffix in [", por favor", " por favor"] where query.hasSuffix(suffix) {
            query = String(query.dropLast(suffix.count))
            break
        }
        switch query {
        case "pausa la sesion", "pausa la sesion de estudio", "pausa el estudio", "pausa el temporizador": return .pause
        case "reanuda la sesion", "reanuda la sesion de estudio", "continua la sesion", "reanuda el temporizador", "continua el estudio": return .resume
        case "siguiente bloque", "salta el bloque", "salta este bloque", "pasa al siguiente bloque": return .skip
        case "termina la sesion", "finaliza la sesion", "termina la sesion de estudio", "finaliza la sesion de estudio", "finaliza el estudio": return .finish
        case "cuanto queda de la sesion", "cuanto queda del bloque", "cuanto tiempo queda de estudio", "estado de la sesion": return .status
        default: return nil
        }
    }
}

struct StudyTimerCard: View {
    @ObservedObject var assistant: Assistant

    var body: some View {
        if let timer = assistant.studyTimer {
            VStack(alignment: .leading, spacing: 9) {
                HStack {
                    Label(timer.active ? "Estudio · " + timer.subject : "Resumen · " + timer.subject,
                          systemImage: timer.active ? "timer" : "checkmark.circle")
                        .font(.system(size: 13, weight: .semibold)).foregroundStyle(cyan)
                        .lineLimit(1)
                    Spacer()
                    if timer.active {
                        Text(timer.phase == .paused ? "En pausa" : "Bloque \(timer.index + 1) de \(timer.blocks.count)")
                            .font(.caption).foregroundStyle(timer.phase == .paused ? Color.orange : Color.secondary)
                    } else {
                        Button("Cerrar resumen") { assistant.dismissStudyTimer() }
                            .controlSize(.small)
                    }
                }
                if let block = timer.current {
                    HStack(alignment: .center, spacing: 14) {
                        Text(StudyTimer.time(timer.remaining, roundUp: true))
                            .font(.system(size: 30, weight: .medium, design: .monospaced))
                            .foregroundStyle(cyan)
                            .accessibilityLabel("Tiempo restante " + StudyTimer.time(timer.remaining,roundUp:true))
                        VStack(alignment: .leading, spacing: 5) {
                            Text(block.title).font(.callout.weight(.medium)).lineLimit(2)
                            ProgressView(value: timer.progress).tint(iris)
                        }
                    }
                    HStack {
                        Text("\(timer.totalMinutes) min previstos · \(timer.completedCount) completados")
                            .font(.caption).foregroundStyle(.secondary)
                        Spacer(minLength: 4)
                        Button(timer.phase == .paused ? "Reanudar" : "Pausar") {
                            assistant.studyControl(timer.phase == .paused ? .resume : .pause)
                        }.keyboardShortcut(.space, modifiers: [.option])
                        Button("Siguiente") { assistant.studyControl(.skip) }
                        Button("Finalizar") { assistant.studyControl(.finish) }
                    }.controlSize(.small)
                } else {
                    Text(timer.endedEarly ? "Finalizada antes de tiempo" :
                         (timer.skippedCount == 0 ? "Todos los bloques completados" : "Finalizada con bloques saltados"))
                        .font(.caption).foregroundStyle(.secondary)
                    HStack(spacing: 20) {
                        metric("Estudio", StudyTimer.time(timer.studied))
                        metric("Descanso", StudyTimer.time(timer.rested))
                        metric("Bloques completos", "\(timer.completedCount)/\(timer.blocks.count)")
                        metric("Saltados", "\(timer.skippedCount)")
                        Spacer(minLength: 0)
                    }
                    Text("El temporizador mide el tiempo transcurrido. No verifica lo estudiado.").font(.caption2).foregroundStyle(.secondary)
                }
            }
            .padding(12)
            .insetSurface(timer.phase == .paused ? .orange : iris)
            .padding(.horizontal, 24).padding(.bottom, 10)
            .accessibilityElement(children: .contain)
        }
    }

    private func metric(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(value).font(.system(size: 19, weight: .medium, design: .monospaced))
                .foregroundStyle(cyan)
            Text(label).font(.caption2).foregroundStyle(.secondary)
        }
    }
}

enum StudyTimerTests {
    static func run() -> [Bool] {
        let blocks = StudyBlock.schedule(minutes: 45, activity: nil)
        func make() -> StudyTimer { StudyTimer(subject: "Prueba", blocks: blocks, now: 100)! }
        var a = make()
        var results = [a.current?.minutes == 5 && a.remaining == 300 && a.index == 0]
        results.append(!a.tick(now: 130) && a.remaining == 270)
        results.append(a.pause(now: 145) && a.remaining == 255 && a.phase == .paused)
        results.append(!a.tick(now: 1000) && a.remaining == 255)
        results.append(a.resume(now: 1000) && a.phase == .running)
        results.append(!a.tick(now: 1254) && a.remaining == 1)
        results.append(a.tick(now: 1255) && a.index == 1 && a.remaining == 2100 && a.completedCount == 1)
        results.append(!a.tick(now: 1255) && a.records.count == 1)
        results.append(a.tick(now: 3355) && a.index == 2 && a.remaining == 300)
        results.append(a.tick(now: 3655) && !a.active && a.completedCount == 3 && a.studied == 2700)
        results.append(!a.tick(now: 4000) && !a.resume(now: 4000) && !a.skip(now: 4000) && !a.finish(now: 4000))
        var b = make()
        results.append(b.skip(now: 115) && b.remaining == 2100 && b.records.first?.elapsed == 15 && b.skippedCount == 1)
        results.append(b.pause(now: 125) && b.skip(now: 500) && b.phase == .paused && b.remaining == 300)
        results.append(b.finish(now: 600) && b.endedEarly && b.studied == 25 && b.completedCount == 0)
        var c = make()
        results.append(c.tick(now: 9999) && c.index == 1 && c.remaining == 2100 && c.completedCount == 1)
        var d = make()
        results.append(d.skip(now: 400) && d.index == 1 && d.skippedCount == 0 && d.completedCount == 1)
        var e = StudyTimer(subject: "Prueba", blocks: StudyBlock.schedule(minutes: 90, activity: nil), now: 0)!
        _ = e.skip(now: 0); _ = e.skip(now: 0)
        results.append(e.current?.isBreak == true && e.remaining == 300)
        _ = e.skip(now: 30); _ = e.finish(now: 45)
        results.append(e.studied == 15 && e.rested == 30 && e.skippedCount == 3)
        results.append(StudyTimer(subject: "", blocks: [], now: 0) == nil)
        results.append(StudyTimer.time(59.1, roundUp: true) == "01:00" && StudyTimer.time(59.9) == "00:59")
        results.append(StudyTimerCommand.parse("Jarvis, pausa la sesión, por favor.") == .pause)
        results.append(StudyTimerCommand.parse("Reanuda la sesión de estudio") == .resume)
        results.append(StudyTimerCommand.parse("¿Cuánto queda del bloque?") == .status)
        results.append(StudyTimerCommand.parse("Siguiente bloque") == .skip)
        results.append(StudyTimerCommand.parse("Termina la sesión") == .finish)
        results.append(StudyTimerCommand.parse("No termines la sesión") == nil &&
                       StudyTimerCommand.parse("Explica qué es pausar la sesión") == nil)
        return results
    }
}

