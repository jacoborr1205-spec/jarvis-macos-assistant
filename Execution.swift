import AppKit
import SwiftUI

enum Readiness {
    case ready, unavailable(String), blocked(String)
    var issue:String? {
        switch self { case .ready: return nil; case .blocked(let s),.unavailable(let s): return s }
    }
}

extension WorkflowStep {
    // This is the identity of the process to observe, never a claim about a browser tab.
    var applicationID:String? {
        switch self {
        case .action(let a):
            if let resource = a.studyResource { return WorkflowStep.resource(resource).applicationID }
            switch a.key {
            case "chromeURL","classroom": return "com.google.Chrome"
            case "safariURL": return "com.apple.Safari"
            default: return Toolset.apps[a.key]
            }
        case .resource(let resource): return resource.url.host == SchoolClassroom.home.host ? "com.google.Chrome" : nil
        default: return nil
        }
    }
    var checksProcessOnly:Bool {
        if case .action(let action) = self { return Toolset.apps[action.key] != nil }
        return false
    }
    @MainActor func readiness(_ assistant:Assistant) -> Readiness {
        if let id = applicationID, NSWorkspace.shared.urlForApplication(withBundleIdentifier:id) == nil {
            return .unavailable("No encuentro la aplicación en este Mac. Comprueba que esté instalada.")
        }
        switch self {
        case .action(let action):
            if let resource = action.studyResource { return WorkflowStep.resource(resource).readiness(assistant) }
            guard Toolset.validate(action.key,action.argument) != nil else { return .blocked("Acción no permitida.") }
            if action.key == "classroom",case .failed(let reason) = SchoolClassroom.submit(checkOnly:true) {
                return .blocked(reason)
            }
            if ["downloads","documents"].contains(action.key) {
                let folder:FileManager.SearchPathDirectory = action.key == "downloads" ? .downloadsDirectory : .documentDirectory
                guard let url = FileManager.default.urls(for:folder,in:.userDomainMask).first,
                      (try? url.resourceValues(forKeys:[.isDirectoryKey]))?.isDirectory == true else {
                    return .unavailable("La carpeta no está disponible.")
                }
            }
        case .resource(let resource):
            if let issue = resource.readiness() { return resource.url.isFileURL ? .unavailable(issue) : .blocked(issue) }
        case .timer(let name,let blocks):
            guard assistant.studyTimer?.active != true else { return .blocked("Ya hay un temporizador en marcha.") }
            guard StudyTimer(subject:name,blocks:blocks,now:0) != nil else { return .blocked("Revisa la duración de los bloques.") }
        case .reading(let op):
            guard op.valid else { return .blocked("La lectura propuesta no está permitida.") }
        }
        return .ready
    }

    // Collapse duplicate openings within the current approval, never across user requests.
    static func distinct(_ steps:[WorkflowStep]) -> [WorkflowStep] {
        var seen = Set<String>()
        return steps.filter { step in
            let key:String
            switch step {
            case .action(let a):
                if a.key == "time" { return true }
                if let resource = a.studyResource { key = "resource:" + resource.url.absoluteString }
                else if a.key == "classroom" { key = "resource:" + SchoolClassroom.home.absoluteString }
                else { key = a.key + "\n" + a.argument }
            case .resource(let r): key = "resource:" + r.url.absoluteString
            default: return true
            }
            return seen.insert(key).inserted
        }
    }
}

// Side effects and observations are separate. Tests use the same runner with a simulated Mac.
@MainActor struct ExecutionServices {
    var inspect:(WorkflowStep,Assistant) -> Readiness = { $0.readiness($1) }
    var send:(WorkflowStep,Assistant) -> WorkflowResult = { $0.perform(assistant:$1) }
    var live:(String) -> Bool = { id in
        NSRunningApplication.runningApplications(withBundleIdentifier:id).contains { !$0.isTerminated && $0.isFinishedLaunching }
    }
    var pause:(Int) async -> Void = { milliseconds in try? await Task.sleep(for:.milliseconds(milliseconds)) }
    var load:(URL) async -> PageAttempt = { await PlanReader.load($0) }
    var summarize:([ReadingContext.Passage]) async -> String? = { passages in
        try? await ReadingContext.explain("Resume la lectura en español en un máximo de cuatro puntos claros para el nivel del usuario.",from:passages)
    }
}

@MainActor final class PlanRunner:ObservableObject {
    @Published private(set) var execution:WorkflowExecution?
    @Published private(set) var running = false
    private var work:Task<Void,Never>?
    private var ticket = UUID()
    private var approvedAt = ContinuousClock.now
    private let services:ExecutionServices
    private var reader = PlanReader()
    private var available:() -> Bool = { true }
    private var onFinish:((WorkflowExecution,String?) -> Void)?
    init(services:ExecutionServices? = nil) { self.services = services ?? ExecutionServices() }

    var output:String? { reader.answer }
    var choices:[BrowserLink] { running ? [] : reader.choices }
    @discardableResult func continueWith(_ link:BrowserLink,assistant:Assistant) -> Bool {
        guard retryPossible,stillValid,let state = execution, let i = state.issue,
              case .reading(.link) = state.steps[i], reader.choose(link) else { return false }
        return retry(assistant:assistant)
    }
    var retryPossible:Bool { !running && execution?.canRetry == true }
    var stillValid:Bool {
        let age = approvedAt.duration(to:.now)
        return age >= .zero && age < .seconds(900) && available()
    }
    @discardableResult
    func start(_ steps:[WorkflowStep],assistant:Assistant,isValid:@escaping () -> Bool = {true},
               completion:@escaping (WorkflowExecution,String?) -> Void) -> Bool {
        guard !running,!steps.isEmpty,steps.count <= 10,isValid() else { return false }
        reader = PlanReader()
        execution = WorkflowExecution(WorkflowStep.distinct(steps))
        approvedAt = .now
        available = isValid
        onFinish = completion
        launch(assistant)
        return true
    }
    @discardableResult func retry(assistant:Assistant) -> Bool {
        guard retryPossible, choices.isEmpty, stillValid, execution?.retryFailed() == true else { return false }
        launch(assistant)
        return true
    }
    func reset() {
        cancel(announce:false)
        reader = PlanReader()
        execution = nil; onFinish = nil; available = { true }
    }
    func cancel(announce:Bool = true) {
        guard running else { return }
        ticket = UUID()
        work?.cancel(); work = nil
        execution?.cancel()
        running = false
        if announce, let execution { onFinish?(execution,nil) }
        onFinish = nil; available = { true }
        reader = PlanReader()
    }
    private func launch(_ assistant:Assistant) {
        let id = UUID()
        ticket = id; running = true
        work = Task { @MainActor [weak self,weak assistant] in
            guard let self,let assistant,self.ticket == id,!Task.isCancelled else { return }
            await self.drive(assistant,id:id)
            guard self.ticket == id,!Task.isCancelled,let final = self.execution else { return }
            self.running = false; self.work = nil
            let completion = self.onFinish
            if !final.canRetry { self.onFinish = nil; self.available = { true } }
            completion?(final,self.reader.answer)
            if !final.canRetry { self.reader.discardText() }
        }
    }
    private func valid(_ id:UUID) -> Bool { running && ticket == id && !Task.isCancelled }
    private func drive(_ assistant:Assistant,id:UUID) async {
        guard let initial = execution else { return }
        // Check the whole remaining plan before the first side effect. A temporarily
        // unavailable resource is checked twice. No opening is sent during this pass.
        for i in initial.steps.indices where initial.statuses[i] == .pending {
            guard valid(id) else { return }
            if initial.submitted.contains(i) { continue }
            let step = initial.steps[i]
            var check = services.inspect(step,assistant)
            if case .unavailable = check {
                await services.pause(550)
                guard valid(id) else { return }
                check = services.inspect(step,assistant)
                if check.issue == nil { execution?.recoveredAt(i) }
            }
            if let issue = check.issue { execution?.block(i,issue); return }
        }
        while valid(id),let i = execution?.beginNext() {
            let step = initial.steps[i]
            guard stillValid else {
                execution?.finish(i,result:.failed("El plan ha caducado o ha cambiado el contexto. Revisa una propuesta nueva.")); return
            }
            let result:WorkflowResult
            if execution?.submitted.contains(i) == true {
                // Already dispatched on a previous run. A retry is observation only.
                result = await observe(step,index:i,id:id)
            } else if let problem = services.inspect(step,assistant).issue {
                result = .failed(problem)
            } else if case .reading(let op) = step {
                let current = reader
                let intermediate = initial.steps.dropFirst(i+1).contains { step in
                    if case .reading(.link) = step { return true }
                    return false
                }
                result = await current.run(op,services:services,assistant:assistant,intermediate:intermediate,
                    progress:{ [weak self] message in
                        guard let self,self.valid(id) else { return }
                        self.execution?.update(i,message)
                    }, allowed:{ [weak self] in self?.valid(id) == true && self?.stillValid == true })
                guard valid(id) else { return }
                if current.lastRecovered && result.ok { execution?.recoveredAt(i) }
            } else {
                let receipt = services.send(step,assistant)
                if case .accepted = receipt,step.applicationID != nil {
                    execution?.sent(i)
                    result = await observe(step,index:i,id:id)
                } else { result = receipt }
            }
            guard valid(id) else { return }
            execution?.finish(i,result:result)
            guard result.ok,execution?.statuses.contains(.pending) == true else { return }
            await services.pause(300)
        }
    }
    private func observe(_ step:WorkflowStep,index:Int,id:UUID) async -> WorkflowResult {
        guard let bundle = step.applicationID else { return .unconfirmed("No he podido comprobar la apertura.") }
        // Two observation windows with a longer interval on slow starts. No second launch.
        for n in 0...24 {
            guard valid(id) else { return .unconfirmed("Comprobación detenida.") }
            if services.live(bundle) {
                if n >= 10 { execution?.recoveredAt(index) }
                if step.checksProcessOnly { return .verified("La aplicación está en ejecución.") }
                return .accepted("El navegador está en ejecución. No he comprobado el contenido de la pestaña.")
            }
            if n == 0 { execution?.update(index,"Comprobando el arranque en macOS…") }
            if n == 10 { execution?.update(index,"La app tarda en arrancar. Vuelvo a comprobarla sin abrir otra copia…") }
            if n < 24 { await services.pause(n < 10 ? 120 : 320) }
        }
        return .unconfirmed("macOS aceptó la apertura, pero la app aún no aparece activa. Puedo comprobarlo otra vez sin volver a abrirla.")
    }
}

struct PlanLinks:View {
    @ObservedObject var runner:PlanRunner
    @ObservedObject var assistant:Assistant
    var body:some View {
        VStack(alignment:.leading,spacing:10) {
            Label("Elige el enlace que quieres leer",systemImage:"link").font(.headline)
            ForEach(runner.choices) { link in
                HStack(spacing:12) {
                    VStack(alignment:.leading,spacing:4) {
                        Text(verbatim:link.title).fontWeight(.medium)
                        Text(verbatim:link.url.absoluteString).font(.caption).foregroundStyle(mutedInk)
                            .textSelection(.enabled).fixedSize(horizontal:false,vertical:true)
                    }
                    Spacer()
                    Button("Leer y continuar") { runner.continueWith(link,assistant:assistant) }
                        .disabled(!runner.stillValid).accessibilityLabel("Leer y continuar con " + link.title)
                }.padding(12).insetSurface(skyBlue)
            }
        }
    }
}
