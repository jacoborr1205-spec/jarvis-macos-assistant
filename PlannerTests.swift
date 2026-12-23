import Foundation
import FoundationModels
import AppKit

@MainActor enum PlannerTests {
    static func label(_ d:PlanDecision) -> String {
        switch d {
        case .panel(.web(let r)): return "web " + r.input
        case .panel(.study(let r)): return "study \(r.requestedTopic) \(r.minutes)"
        case .panel(.agenda(let f)): return "agenda " + f.label
        case .panel(.calculator(let r)): return "calc " + r.expression
        case .panel(.document(let r)): return "doc " + r.query
        case .simple(.actions(let steps)): return "apps " + steps.map(\.key).joined(separator:" ")
        case .simple(.conversation): return "chat"
        case .simple(.askDuration(let topic)): return "duration " + topic
        case .simple(.clarify),.blocked: return "stop"
        case .simple(let i): return i.label
        case .workflow(.actions(let steps)): return "chain " + steps.map(\.key).joined(separator:" ")
        case .workflow(.study(let r)): return "agenda+study \(r.topic) \(r.minutes ?? 0)"
        case .workflow(.sequence(let a,let destination)): return a.map(\.key).joined(separator:" ") + " then " + label(.panel(destination))
        case .ask: return "ask"
        case .uncertain: return "infer"
        case .source: return "reading"
        case .recent: return "recent"
        case .memory: return "memory"
        }
    }

    static func run() -> [Bool] {
        let cases = [
            ("¿Dónde guardé el PDF de termodinámica?","doc termodinamica"),
            ("Trae Classroom a primer plano","apps classroom"),
            ("Abre chess.com","web https://chess.com"),
            ("Abre https://www.iana.org","web https://www.iana.org"),
            ("Puedes abrirme la página de IANA","web https://www.iana.org/"),
            ("Oye Jarvis, me abres chess punto com, porfa","web https://chess.com"),
            ("Vale, ¿podrías llevarme a la web de IANA?","web https://www.iana.org/"),
            ("Ponme www.iana.org en Safari","apps safariURL"),
            ("Quiero que abras chess.com en Chrome","apps chromeURL"),
            ("Entra en https://example.com/AbC?q=Kant","web https://example.com/AbC?q=Kant"),
            ("Me puedes abrir Google Classroom del cole","apps classroom"),
            ("Ábreme Classrom y luego Notion","chain classroom notion"),
            ("Abre la calculdaora","apps calculator"),
            ("Quiero entrar en Classroom","apps classroom"),
            ("Oye, ¿me pones la calcu?","apps calculator"),
            ("A ver si me pones la calculadora","apps calculator"),
            ("Abre el navegador","ask"),("Abre una página","ask"),
            ("Abre la calculadora y sácame la raíz de 144","calc √(144)"),
            ("¿En la calculadora me haces la raíz de 81?","calc √(81)"),
            ("Sácame en la calculadora la raíz de 121","calc √(121)"),
            ("En la calcu hazme 7 + 5","calc 7 + 5"),
            ("¿Puedes sacar la raíz en la calculadora?","ask"),
            ("Hazme una sesión de 40 minutos de quimica","study quimica 40"),
            ("Quiero repasar física","duration fisica"),
            ("Tengo media hora libre para física, móntame algo","study fisica 30"),
            ("Me vendría bien dedicar 45 minutos a Kant","study kant 45"),
            ("Tengo 35 min para mates","study matematicas 35"),
            ("Me quedan tres cuartos de hora para repasar cinética","study quimica 45"),
            ("Organizame una sesoin de 25 min de quimcia","study quimica 25"),
            ("Ponme 1 h y 15 minutos para física","study fisica 75"),
            ("Ponme una sesión de 15 minutos de Inglés","study ingles 15"),
            ("Quiero estudiar 25 o 45 minutos de Kant","duration kant"),
            ("Quiero estudiar entre treinta y cuarenta minutos de Kant","duration kant"),
            ("Voy a repasar Química veinte o treinta minutos","duration quimica"),
            ("Quiero estudiar Física treinta y cinco minutos","study fisica 35"),
            ("Voy a repasar Física o Química media hora","ask"),
            ("Quiero estudiar biología durante media hora","ask"),
            ("Tengo 45 minutos libres, ¿qué debería estudiar?","study  45"),
            ("Abre Notion y luego entra en chess.com","notion then web https://chess.com"),
            ("Primero abre Chrome, luego abre Notion y dime la hora","chain chrome notion time"),
            ("Abre Classroom y prepárame una sesión de 30 minutos de mates","classroom then study matematicas 30"),
            ("solo puedo estudiar 30 minutos de quimica, abre classroom y prepara una sesion de estudio","classroom then study quimica 30"),
            ("Tengo media horita libre para física, abre Classroom y organiza una sesión","classroom then study fisica 30"),
            ("Hoy solo tengo 25 minutillos para repasar mates, abre Notion y luego abre Classroom y organiza un plan de estudio","notion classroom then study matematicas 25"),
            ("Dispongo de 45 minutos, abre Chrome y monta una sesión de Química","chrome then study quimica 45"),
            ("Abre Classroom, solo tengo 40 minutos de física, prepara una sesión","classroom then study fisica 40"),
            ("Tengo 35 min para mates, prepara una sesión","study matematicas 35"),
            ("Solo puedo estudiar 30 minutos de química, abre Classroom y prepara una sesión de física","stop"),
            ("Solo puedo estudiar 30 minutos de química, abre Classroom y prepara una sesión de 60 minutos","stop"),
            ("Tengo 20 o 30 minutos de química, abre Classroom y prepara una sesión","stop"),
            ("Tengo 30 minutos de química, manda un correo y prepara una sesión","stop"),
            ("Si tengo 30 minutos de química, abre Classroom y prepara una sesión","chat"),
            ("Abre Notion y busca el PDF de química","notion then doc quimica"),
            ("Abre Safari y calcula 12 + 8 en la calculadora","safari then calc 12 + 8"),
            ("Revisa mi agenda de mañana y prepara una sesión de estudio de 25 minutos","agenda+study  25"),
            ("Mira qué tengo pendiente de Química, abre los recursos que necesito y organízame una sesión de estudio de 45 minutos","agenda+study quimica 45"),
            ("¿Qué exámenes tengo esta semana de Física?","agenda Esta semana · Física · Examen"),
            ("Qué entregas tengo de mates mañana","agenda Mañana · Matemáticas II · Entrega"),
            ("Agenda de hoy","agenda Hoy"),
            ("Qué tengo pendiente hoy o mañana","ask"),
            ("Vuelve a abrir la última página","recent"),
            ("Recuerda que me gustan las tablas","memory"),
            ("No abras Chrome","chat"),("Ni se te ocurra abrir Safari","chat"),
            ("Explícame cómo abrir Notion","chat"),("Si te pido abrir Classroom, ¿cómo lo harías?","chat"),
            ("Dime si puedes abrir Google Chrome","chat"),
            ("Traduce «abre Chrome»","chat"),("Me gustaría saber cómo se calcula la raíz de 4","chat"),
            ("Cómo se usa la calculadora","chat"),
            ("Abre Notion y borra esto","stop"),("Abre la calculadora y envía la respuesta","stop"),
            ("Abre Chrome y no abras Safari","stop"),("Abre chess.com y compra algo","stop"),
            ("Abre Chrome y luego pulsa el botón","stop"),
            ("Abre Notion y luego elimina el archivo","stop"),
            ("Abre https://127.0.0.1/","stop"),("Abre http://example.com","stop"),
            ("Visita https://example.com/login","stop"),("Abre https://user:pass@example.com","stop"),
            ("Abre Chrome y luego abre Safari y luego abre Finder y luego abre Mail y luego abre Notion y luego abre Drive","stop"),
            ("Haz la raíz cúbica de 27 con la calculadora","stop"),
            ("Busca mi boletín de Química, ábrelo y dime qué ejercicios hay sobre cinética","doc boletin de quimica")
        ]
        var out = [Bool]()
        for (text,expected) in cases {
            let actual = label(CommandPlanner.plan(text))
            if actual != expected { print("Route mismatch:",text,"→",actual,"expected",expected) }
            out.append(actual == expected)
        }
        let base = URL(string:"https://chess.com/")!
        let redirect = URL(string:"https://www.chess.com/")!
        let a = Toolset.validate("notion")!
        var retry = WorkflowExecution([.action(a),.action(a),.action(a)])
        _ = retry.beginNext(); retry.finish(0,result:.accepted("OK"))
        _ = retry.beginNext(); retry.finish(1,result:.failed("fail"))
        let retried = retry.retryFailed()
        let next = retry.beginNext()
        retry.finish(1,result:.accepted("OK"))
        _ = retry.beginNext(); retry.finish(2,result:.verified("OK"))
        var cancelled = WorkflowExecution([.action(a)])
        cancelled.cancel()
        let filter = AgendaFilter(period:.today,subject:"Química",kind:"Examen")
        let fixture = AgendaItem(id:"a",title:"A",kind:"Examen",due:nil,timed:false,subject:"Química",state:nil,source:nil)
        let web = BrowserSnapshot(url:base,title:"Ejemplo",text:String(repeating:"Información general.\n",count:55) + "El magnetismo es el tema de este fragmento.",headings:[],links:[],partial:true,loadedAt:Date())
        let reading = ReadingContext(snapshot:web)
        let webSummary:Bool = { if case .panel(.web(let r)) = CommandPlanner.plan("Entra en www.iana.org y resúmela") { return r.summarize && r.input == "https://www.iana.org" }; return false }()
        let docSummary:Bool = { if case .panel(.document(let r)) = CommandPlanner.plan("Busca el PDF de Kant y hazme un resumen") { return r.summarize && r.read && !r.open && r.query == "kant" }; return false }()
        let multi = AgendaFilter.parse("que examenes y tareas tengo de quimica hoy")
        let alternate = AgendaFilter.parse("manana",previous:multi)
        let homework = AgendaItem(id:"b",title:"B",kind:"Tarea",due:nil,timed:false,subject:"Química",state:nil,source:nil)
        let assignment = AgendaItem(id:"c",title:"C",kind:"Entrega",due:nil,timed:false,subject:"Química",state:nil,source:nil)
        func duration(_ reply:String) -> String {
            TaskDialogue.durationAnswer(reply,previous:"fisica").map(label) ?? "none"
        }
        let classroomAction = Toolset.validate("classroom")!
        let genericClassroom = Toolset.validate("chromeURL",SchoolClassroom.home.absoluteString)!
        let classroomHome = StudyResource(title:"Prueba",url:SchoolClassroom.home)
        let hub = StudyResource(title:"Hub",url:URL(string:Toolset.links["notion"]!)!)
        let subjectPage = StudyResource(title:"Materia",url:URL(string:"https://app.notion.com/p/fixture")!)
        var failedClassroom = WorkflowExecution([.action(classroomAction)])
        _ = failedClassroom.beginNext(); failedClassroom.finish(0,result:.failed("fixture"))
        let checks = [
            webSummary,docSummary,
            classroomHome.alreadyRequested(after:[classroomAction]),
            !classroomHome.alreadyRequested(after:[genericClassroom]),
            !classroomHome.alreadyRequested(after:failedClassroom.completedActions),
            hub.alreadyRequested(after:[a]),!subjectPage.alreadyRequested(after:[a]),
            cancelled.completedActions.isEmpty,retry.completedActions.count == 3,
            multi?.includes(fixture) == true, multi?.includes(homework) == true, multi?.includes(assignment) == false,
            alternate?.period == .tomorrow,alternate?.includes(homework) == true,
            AgendaFilter.parse("entregas",previous:multi)?.includes(homework) == false,
            duration("un cuarto de hora") == "study fisica 15",
            duration("media horita") == "study fisica 30",
            duration("una horilla") == "study fisica 60",
            duration("veinte minutitos") == "study fisica 20",
            duration("unos 25 minutillos mas o menos") == "study fisica 25",
            duration("una horita y media") == "study fisica 90",
            duration("tres cuartos de horita") == "study fisica 45",
            duration("un ratito") == "duration fisica",
            duration("media horita y abre Notion") == "none",
            label(CommandPlanner.plan("Quiero repasar física media horita")) == "study fisica 30",
            duration("tres cuartos de hora") == "study fisica 45",
            duration("una hora y veinte minutos") == "study fisica 80",
            duration("mejor cuarenta y cinco de quimica") == "study quimica 45",
            duration("30 minutos de biologia") == "ask",
            duration("30 minutos y envia un correo") == "none",
            duration("entre treinta y cuarenta minutos") == "duration fisica",
            LocalUnderstanding.checked(.openApp,quote:"safari",raw:"Abre Chrome") == nil,
            LocalUnderstanding.checked(.openApp,quote:"chrome",raw:"No abras Chrome") == nil,
            LocalUnderstanding.checked(.openApp,quote:"calculadora",raw:"En la Calculadora haz 5+3") == nil,
            LocalUnderstanding.checked(.website,quote:"example.com",raw:"Llévame a example.com.evil.com") == nil,
            LocalUnderstanding.checked(.website,quote:"example.com",raw:"Llévame a example.com/B") == nil,
            LocalUnderstanding.checked(.website,quote:"otra.com",raw:"Llévame a example.com") == nil,
            LocalUnderstanding.checked(.searchWeb,quote:"datos",raw:"Busca esto en Google") == nil,
            LocalUnderstanding.checked(.searchWeb,quote:"mis archivos",raw:"Busca mis archivos en mi Mac") == nil,
            LocalUnderstanding.checked(.study,quote:"Kant",raw:"Abre la calculadora") == nil,
            LocalUnderstanding.checked(.calculator,quote:"5+5",raw:"Abre la calculadora") == nil,
            LocalUnderstanding.checked(.openApp,quote:"Classroom",raw:"Trae Classroom a primer plano") != nil,
            LocalUnderstanding.checked(.findFile,quote:"termoquímica",raw:"Dónde tengo el PDF de termoquímica") != nil,
            WebNavigator.wwwAlternative(from:base,to:redirect) == redirect,
            WebNavigator.wwwAlternative(from:base,to:URL(string:"https://www.chess.com.bad.org/")!) == nil,
            WebNavigator.wwwAlternative(from:base,to:URL(string:"https://www.chess.com/?secret=x")!) == nil,
            WebNavigator.wwwAlternative(from:base,to:URL(string:"https://www.chess.com/other")!) == nil,
            Toolset.validate("chromeURL","http://example.com") == nil,
            Toolset.validate("safariURL","https://example.com/delete") == nil,
            Toolset.validate("chromeURL","https://example.com/installer.pkg") == nil,
            Toolset.validate("browserURL","https://localhost") == nil,
            Toolset.validate("chromeURL","https://example.com/?access_token=x") == nil,
            filter.includes(fixture),!AgendaFilter(period:.today,subject:"Física").includes(fixture),
            !AgendaFilter(period:.today,kind:"Tarea").includes(fixture),
            retried && next == 1 && retry.succeeded,!retry.retryFailed(),!cancelled.retryFailed(),
            reading?.select("¿Qué dice sobre magnetismo?").contains { $0.text.contains("magnetismo") } == true,
            ReadingContext.requested("Resúmeme esa página",hasRead:true),
            ReadingContext.requested("Resúmelo en tres líneas",hasRead:true),
            !ReadingContext.requested("Abre la página de IANA",hasRead:true),
            !ReadingContext.requested("Resúmelo y envíalo",hasRead:true),
            TaskDialogue.durationAnswer("25 minutos y luego abre Chrome",previous:"fisica") == nil
        ]
        for (i,c) in checks.enumerated() where !c { print("Planner guard mismatch",i+1) }
        return out + checks
    }

    static func flow() -> Bool {
        let a = Assistant()
        a.audioEnabled = false
        a.brain = .advanced // Deterministic turns must work with GPT disconnected.
        func check(_ condition:Bool,_ caseName:String) -> Bool {
            if !condition || a.busy { print("Dialogue failed:",caseName,a.messages.last?.text.prefix(160) ?? "") }
            return condition && !a.busy
        }
        a.send("solo puedo estudiar 30 minutos de quimica, abre classroom y prepara una sesion de estudio")
        guard check(a.showWorkflow && a.pending.isEmpty && !a.showStudyPlanner,"contextual plan approval"),
              case .sequence(let contextualActions,let contextualPanel)? = a.workflowRequest,
              contextualActions.map(\.key) == ["classroom"],
              label(.panel(contextualPanel)) == "study quimica 30" else { return false }
        a.showWorkflow = false
        a.finishWorkflow()
        guard check(!a.showStudyPlanner,"contextual plan not executed automatically") else { return false }
        var done = WorkflowExecution(contextualActions.map(WorkflowStep.action))
        guard let step = done.beginNext() else { return false }
        done.finish(step,result:.accepted("fixture"))
        a.continueWorkflow(to:contextualPanel,execution:done)
        a.finishWorkflow()
        let school = StudyResource(title:"Classroom",url:SchoolClassroom.home)
        let activityResource = StudyResource(title:"Actividad",url:URL(string:"https://classroom.google.com/c/fixture/a/fixture/details")!)
        let otherResource = StudyResource(title:"Notion",url:URL(string:"https://app.notion.com/p/fixture")!)
        guard check(a.showStudyPlanner && school.alreadyRequested(after:a.studyPriorOpenings) &&
                    activityResource.alreadyRequested(after:a.studyPriorOpenings) &&
                    !otherResource.alreadyRequested(after:a.studyPriorOpenings),"no duplicate Classroom opening") else { return false }
        a.showStudyPlanner = false
        a.send("Prepara una sesión de 30 minutos de Química")
        guard check(a.showStudyPlanner && a.studyPriorOpenings.isEmpty &&
                    !school.alreadyRequested(after:a.studyPriorOpenings),"new independent plan opens resources") else { return false }
        a.showStudyPlanner = false
        a.clear()
        a.send("Quiero repasar mates")
        a.send("Un ratito")
        guard check(a.waitingStudyTopic == "matematicas" && !a.showStudyPlanner,"unspecified duration") else { return false }
        a.send("Media horita")
        guard check(a.showStudyPlanner && a.timedStudy?.minutes == 30 && a.timedStudy?.requestedTopic == "matematicas","duration") else { return false }
        a.showStudyPlanner = false
        a.send("No, mejor 45 minutos de química")
        guard check(a.showStudyPlanner && a.timedStudy?.minutes == 45 && a.timedStudy?.requestedTopic == "quimica","study correction") else { return false }
        a.showStudyPlanner = false
        a.send("¿Y de física?")
        guard check(a.timedStudy?.requestedTopic == "fisica" && a.timedStudy?.minutes == 45 && a.showStudyPlanner,"subject correction") else { return false }
        a.showStudyPlanner = false
        a.send("Quiero repasar Física o Química durante 35 min")
        a.send("Química")
        guard check(a.showStudyPlanner && a.timedStudy?.requestedTopic == "quimica" && a.timedStudy?.minutes == 35,"choice") else { return false }
        a.showStudyPlanner = false
        a.send("Qué exámenes tengo esta semana de física")
        a.showAgenda = false
        a.send("¿Y mañana?")
        guard check(a.showAgenda && a.agendaFilter == AgendaFilter(period:.tomorrow,subject:"Física",kind:"Examen"),"agenda follow-up") else { return false }
        a.showAgenda = false
        a.send("Abre el navegador"); a.send("Chrome")
        guard check(a.pending.map(\.key) == ["chrome"],"browser") else { return false }
        a.send("No, mejor Safari"); a.send("Y Notion")
        guard check(a.pending.map(\.key) == ["safari","notion"],"edit plan") else { return false }
        a.send("Cancela")
        guard check(a.pending.isEmpty,"cancel") else { return false }
        a.send("Abre una web"); a.send("chess punto com")
        guard check(a.showWeb && a.webRequest?.input == "https://chess.com","website") else { return false }
        a.showWeb = false; a.send("Mejor en Chrome")
        guard check(a.pending.first?.key == "chromeURL" && a.pending.first?.argument == "https://chess.com","switch browser") else { return false }
        a.cancelPlan()
        a.send("En la calculadora sácame la raíz")
        a.send("144")
        guard check(a.showControl && a.calculatorRequest?.expression == "√(144)","root") else { return false }
        a.showControl = false; a.send("¿Y de 169?")
        guard check(a.showControl && a.calculatorRequest?.expression == "√(169)","root correction") else { return false }
        a.showControl = false; a.send("Abre Notion y luego entra en chess.com")
        guard a.showWorkflow, case .sequence(let actions,let dest)? = a.workflowRequest, actions.map(\.key) == ["notion"],!a.showWeb else { print("Sequence failed"); return false }
        a.showWorkflow = false; a.finishWorkflow()
        guard !a.showWeb else { return false }
        var completed = WorkflowExecution(actions.map(WorkflowStep.action))
        guard let n = completed.beginNext() else { return false }
        completed.finish(n,result:.accepted("fixture"))
        a.continueWorkflow(to:dest,execution:completed); a.finishWorkflow()
        guard check(a.showWeb && a.webRequest?.input == "https://chess.com" && a.afterWorkflow == nil,"handoff") else { return false }
        a.showWeb = false
        let snap = BrowserSnapshot(url:URL(string:"https://example.org/")!,title:"Example",text:"Texto de prueba para lectura local.",headings:[],links:[],partial:false,loadedAt:Date())
        a.recentContext.rememberWebsite(url:snap.url,title:snap.title)
        a.send("Resúmela")
        guard check(a.messages.last?.text.contains("Cargar y leer") == true && a.recentContext.reading == nil,"unread site") else { return false }
        let missing = StudyResource(title:"Prueba",url:FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".pdf"))
        let started = a.startStudyTimer(subject:"Prueba",blocks:StudyBlock.schedule(minutes:30,activity:nil),resources:[missing])
        guard check(!started && a.studyTimer == nil && a.pending.isEmpty && a.messages.last?.text.contains("No he iniciado") == true,"unavailable resource stops timer") else { return false }
        a.recentContext.rememberWebRead(snap)
        a.send("Busca en esa web prueba")
        guard check(a.showWeb && a.webRequest?.topic == "prueba" && a.webRequest?.input == snap.url.absoluteString,"recent web") else { return false }
        a.showWeb = false; a.clear()
        guard check(a.recentContext.reading == nil && a.recentContext.website == nil,"clear") else { return false }
        a.send("Quiero estudiar Kant")
        a.send("Abre Chrome")
        return check(a.waitingStudyTopic == nil && a.pending.map(\.key) == ["chrome"] && a.studyTimer == nil,"change request")
    }

    static func siteDiagnostics() -> Bool {
        _ = NSApplication.shared
        let browser = WebNavigator()
        let url = URL(string:"https://chess.com/")!
        browser.navigate(url)
        let deadline = Date().addingTimeInterval(28)
        while browser.phase.busy && Date() < deadline {
            RunLoop.main.run(until:Date().addingTimeInterval(0.05))
        }
        let hasChrome = NSWorkspace.shared.urlForApplication(withBundleIdentifier:"com.google.Chrome") != nil
        print("Chess:",browser.phase.label,browser.message,"redirect:",browser.suggestedRedirect?.absoluteString ?? "none","Chrome:",hasChrome)
        let ok = hasChrome && (browser.phase == .ready || browser.suggestedRedirect?.host == "www.chess.com")
        browser.cancel()
        return ok
    }
    static func live() {
        _ = NSApplication.shared
        Task { @MainActor in
            var count = 0
            let samples = [
                ("Trae Classroom a primer plano","apps classroom"),
                ("Me vendría de perlas repasar física durante media hora","study fisica 30"),
                ("¿Dónde guardé el PDF de termodinámica?","doc termodinamica"),
                ("¿Qué diferencia hay entre el fenómeno y el noúmeno?","chat")
            ]
            for (raw,expected) in samples {
                do {
                    let result = try await LocalUnderstanding.infer(raw).map(label) ?? "unresolved"
                    if ControlIntent.normalize(result) == expected { count += 1 }
                    print("Local model:",raw,"→",result)
                } catch { print("Local model failed:",error.localizedDescription) }
            }
            print("Local classification:",count,"/",samples.count)
            do {
                let output = try await ReadingContext.explain("¿En qué aula se reúne el grupo?",from:[.init(location:"Texto local",text:"El grupo de repaso se reúne en el aula 42 los miércoles.")])
                print("Local reading:",output.prefix(180))
                exit(output.contains("42") && count == samples.count ? 0 : 1)
            } catch { print(error.localizedDescription); exit(1) }
        }
        RunLoop.main.run(until: Date().addingTimeInterval(95))
        exit(1)
    }
}
