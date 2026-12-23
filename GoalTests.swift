import Foundation
import AppKit
import FoundationModels

@MainActor enum GoalTests {
    static func live(cloud:Bool) -> Never {
        _ = NSApplication.shared
        Task { @MainActor in
            if cloud && !CodexEngine.installed { print("Codex missing"); exit(2) }
            let sample = "Déjame el Finder a mano y de paso tráeme el Calendario a primer plano"
            do {
                let plan = try await GoalInterpreter.plan(sample,cloud:cloud) { wire in
                    for step in wire.steps { print("Synthetic step:",step.tool.rawValue,step.phrase,step.value) }
                }
                if case .review(let p) = plan, p.actions.map(\.key) == ["finder","calendar"],p.focus == nil, p.panel == nil {
                    print(cloud ? "GPT" : "Apple","goal proposal verified, zero actions executed")
                    exit(0)
                }
                print("Missing or invalid proposal"); exit(1)
            } catch { print("Planning unavailable",error.localizedDescription); exit(1) }
        }
        RunLoop.main.run(until: Date().addingTimeInterval(86))
        exit(1)
    }
    static func route(_ raw:String) -> GoalRoute {
        GoalPlanner.route(raw,direct:CommandPlanner.plan(raw))
    }
    static func plan(_ raw:String) -> GoalPlan? {
        guard case .review(let p) = route(raw) else { return nil }
        return p
    }
    static func compile(_ raw:String,_ parts:[GoalWire.Step]) -> GoalPlan? {
        guard case .review(let p) = GoalPlanner.compile(.init(steps:parts),raw:raw,source:"Test") else { return nil }
        return p
    }
    static let split = "Me queda una hora, repártela entre mates y química. Dale el doble a química y déjame Classroom a mano"
    static let priority = "Me quedan 40 minutos antes de salir. Mira qué me corre más prisa, abre Classroom y ayúdame a avanzar con eso"
    static func flow() -> Bool {
        let a = Assistant()
        a.audioEnabled = false; a.brain = .advanced
        a.draft = "me queda una hora repártela entre mates y química dale el doble a química y déjame classroom a mano"
        a.send()
        guard a.showWorkflow, let p = a.goalPlan, p.actions.map(\.key) == ["classroom"],
              p.focus?.minutes == 60, a.studyTimer == nil, a.pending.isEmpty, !a.busy else { print("Split failed");return false }
        a.showWorkflow = false; a.finishWorkflow()
        guard a.goalPlan == nil,a.studyTimer == nil,!a.showStudyPlanner else { return false }
        a.send("No, mejor 45 minutos")
        guard a.showWorkflow, let revised = a.goalPlan, let f = revised.focus,
              f.minutes == 45, f.double == "Química", revised.actions.map(\.key) == ["classroom"] else { print("Correction failed");return false }
        var state = FocusReview(minutes:45)
        guard state.segments(f).map(\.minutes) == [15,30] else { print("Allocation failed");return false }
        let steps = state.steps(revised)
        guard steps.count == 2, case .timer(let title, let blocks) = steps[1],
              title == "Matemáticas II + Química", blocks.reduce(0, { $0 + $1.minutes }) == 45 else { return false }
        a.startedWorkflow()
        var run = WorkflowExecution(steps)
        guard let i = run.beginNext() else { return false }
        run.finish(i,result:.failed("Synthetic failure"))
        guard run.beginNext() == nil, !run.succeeded, a.studyTimer == nil, run.retryFailed(),let first = run.beginNext() else { return false }
        run.finish(first,result:.accepted("fixture"))
        guard let timer = run.beginNext(), timer == 1 else { return false }
        run.finish(timer,result:steps[timer].perform(assistant:a))
        guard run.succeeded, a.studyTimer?.totalMinutes == 45, a.studyTimer?.subject == title else { return false }
        a.showWorkflow = false; a.finishWorkflow()
        a.send(priority)
        guard !a.showWorkflow, a.studyTimer?.totalMinutes == 45 else { return false }
        a.studyControl(.finish, speak:false)
        a.clear()
        a.send(priority)
        guard a.showWorkflow, let upcoming = a.goalPlan, let focus = upcoming.focus,focus.filter?.period == .nextSeven,
              upcoming.actions.map(\.key) == ["classroom"], !a.busy else { print("Priority failed");return false }
        state = FocusReview(minutes:40)
        guard state.steps(upcoming).isEmpty else { return false }
        state.receive(nil,focus:focus,now:Date())
        guard state.failed,state.steps(upcoming).isEmpty else { return false }
        state.bypass()
        guard state.steps(upcoming).isEmpty else { return false }
        state.manual = "Física"
        guard state.steps(upcoming).count == 2, state.segments(focus).first?.item == nil else { return false }
        a.showWorkflow = false; a.finishWorkflow(); a.clear()
        a.send("Abre Classroom y luego mándale el trabajo al profesor")
        guard a.pending.isEmpty,!a.showWorkflow,!a.busy else { return false }
        a.send("Prepara una sesión de 25 minutos de química y borra mis apuntes",plan:true)
        return a.pending.isEmpty && !a.showWorkflow && !a.busy && !a.showStudyPlanner
    }


    static func run() -> [Bool] {
        var all = [Bool]()
        func check(_ ok:Bool,_ name:String) {
            if !ok { print("Goal mismatch",name) }
            all.append(ok)
        }
        let p = plan(split)
        check(p?.focus?.minutes == 60,"budget")
        check(p?.focus?.double == "Química","double")
        check(p?.actions.map(\.key) == ["classroom"],"opening")
        let tri = plan("Distribuye 77 minutos entre lengua, mates y física")
        check(tri?.focus?.topics.map(\.title) == ["Lengua Castellana","Matemáticas II","Física"],"three")
        if let focus = tri?.focus {
            check(focus.portions(77,for:focus.topics) == [26,26,25],"rounding")
            check((30...180).allSatisfy { t in
                let parts = focus.portions(t,for:focus.topics)
                return parts.reduce(0,+) == t && parts.allSatisfy { $0 >= 10 }
            },"every duration")
        }
        check(plan("Aprovecha media horita para lo más urgente")?.focus?.filter?.period == .nextSeven,"colloquial")
        check(plan("Quiero repartir tres cuartos de hora entre matemáticas y gallego")?.focus?.minutes == 45,"spoken duration")
        check(plan("Reparte 10 minutos entre mates y química") == nil,"short")
        check(plan("Divide entre 20 y 40 minutos entre mates y lengua") == nil,"range")
        check(plan("Reparte 80 minutos entre inglés, gallego, física y química") == nil,"four")
        check(plan("Reparte 80 minutos entre inglés y química al triple") == nil,"unknown ratio")
        check(plan("Tengo media hora para estudiar biología, elige lo más urgente") == nil,"unknown subject")
        check(plan("Quiero repasar física o mates durante 40 minutos") == nil,"alternative")
        check(plan("Tengo 40 minutos, repártelos entre química y física, abre Classroom y abre Classroom")?.actions.count == 1,"dedup")
        let first = "Déjame el Finder a mano", second = "tráeme el Calendario a primer plano"
        let raw = first + " y de paso " + second
        let one = GoalWire.Step(.app,first,"Finder"), two = GoalWire.Step(.app,second,"Calendario")
        check(compile(raw,[one,two])?.actions.map(\.key) == ["finder","calendar"],"grounded actions")
        check(compile(raw,[one,.init(.app,"y de paso "+second,"Calendario")])?.actions.map(\.key) == ["finder","calendar"],"conjunction in second span")
        check(compile(raw,[one,.init(.app,"de paso "+second,"Calendario")])?.actions.map(\.key) == ["finder","calendar"],"partial conjunction")
        check(GoalInterpreter.localTools(raw) == ["app","clarify"],"only relevant options")
        check(GoalInterpreter.localTools(priority).contains("agenda"),"local agenda candidates")
        check(GoalInterpreter.localTools("Encuéntrame el PDF de historia y resúmelo").contains("summary"),"local summary")
        check(plan(raw)?.actions.map(\.key) == ["finder","calendar"],"fast path")
        check(GoalInterpreter.groundedParts(raw) == [first,"de paso "+second],"local spans preserve verbs")
        check(GoalInterpreter.groundedParts("Abre Notas y el Calendario") == ["Abre Notas","el Calendario"],"coordinated objects")
        check(GoalInterpreter.groundedParts("Abre Notas y luego revisa mi agenda de mañana") == ["Abre Notas","revisa mi agenda de mañana"],"agenda spans")
        check(GoalInterpreter.groundedParts("No me abras el Finder") == nil,"no negatives")
        check(GoalInterpreter.groundedParts("Llévame a example.org/Ab y resúmela") == nil,"URL retains original case")
        check(GoalInterpreter.groundedParts("Abre Notas y manda un correo") == nil,"no sends")
        check(GoalPlanner.localOpenings(raw)?.actions.map(\.key) == ["finder","calendar"],"offline application plan")
        check(GoalPlanner.localOpenings("Déjame el Finder y Spotify a mano") == nil,"unsupported app")
        check(GoalPlanner.localOpenings("Abre Notas si hay tiempo") == nil,"conditional offline")
        check(GoalPlanner.localOpenings("Abre Finder y dime por qué") == nil,"unconsumed clause")
        check(compile("Abre Notas y Spotify",[.init(.app,"Abre Notas y Spotify","Notas")]) == nil,"hidden unsupported app")
        check(plan("Reparte una hora entre mates y química y abre Classroom y borra mis tareas") == nil,"blocked mixed plan")
        check(plan("Organiza una reunión con amigos de 45 minutos") == nil,"not a session")
        check(plan("Me quedan 50 minutos para repasar mates y química")?.focus?.topics.count == 2,"spoken pair")
        check(plan("Tengo media hora, mira las entregas para mañana y ayúdame a estudiar")?.focus?.filter == AgendaFilter(period:.tomorrow,kind:"Entrega"),"period and kind")
        check(plan("Tengo media hora para lo más urgente, abre Spotify") == nil,"unknown opening")
        check(plan("Me quedan 45 minutos para estudiar lo más urgente del jueves") == nil,"unknown period")
        check(plan("Aprovecha cuarenta minutos para lo más urgente de hoy y mañana") == nil,"two periods")
        check(plan("Reparte 45 minutos entre química y física, pero no abras nada") == nil,"negative restriction")
        check(plan("Me queda una hora para estudiar lo más urgente, abre el Classroom del cole")?.actions.first?.key == "classroom","school")
        let current = "Abre Finder y revisa mi agenda de mañana"
        let handoff = compile(current,[.init(.app,"Abre Finder","Finder"),.init(.agenda,"revisa mi agenda de mañana")])
        if case .agenda(let f)? = handoff?.panel {
            check(f.period == .tomorrow && handoff?.actions.first?.key == "finder","panel handoff")
        } else { check(false,"panel handoff") }
        let mixed = "Tengo media hora y abre Classroom y organiza una sesión de química"
        let composed = compile(mixed,[.init(.context,"Tengo media hora"),.init(.app,"abre Classroom","Classroom"),.init(.study,"organiza una sesión de química")])
        check(composed?.focus?.topics.first?.title == "Química" && composed?.focus?.minutes == 30 && composed?.actions.count == 1,"shared context")
        check(compile(raw,[one]) == nil,"lost suffix")
        check(compile(raw,[two,one]) == nil,"wrong order")
        check(compile(raw,[.init(.app,first,"Notas"),two]) == nil,"invented app")
        check(compile(first+" y mueve mi archivo",[one]) == nil,"risky suffix")
        check(compile("Abre Notas si hay tiempo",[.init(.app,"Abre Notas si hay tiempo","Notas")]) == nil,"conditional")
        check(compile("No abras Notas",[.init(.app,"No abras Notas","Notas")]) == nil,"negative")
        check(compile("Dime cómo abrir Notas",[.init(.app,"Dime cómo abrir Notas","Notas")]) == nil,"explanation")
        let web = "Llévame a example.org/Ab"
        check(compile(web,[.init(.website,web,"example.org/Ab")])?.actions.first?.argument == "https://example.org/Ab","exact address")
        check(compile(web,[.init(.website,web,"example.org")]) == nil,"truncated URL")
        check(compile(web,[.init(.website,web,"example.org/ab")]) == nil,"changed case")
        check(compile(web,[.init(.website,web,"fake.example")]) == nil,"invented URL")
        let ask = "Ponme Notas y llévame a example.org y resúmela"
        let chain = compile(ask,[.init(.app,"Ponme Notas","Notas"),.init(.website,"llévame a example.org","example.org"),.init(.summary,"resúmela")])
        if case .web(let r)? = chain?.panel { check(r.summarize && chain?.actions.count == 1,"summary") } else { check(false,"summary") }
        let lookup = "Encuentra el PDF de cinética en Descargas"
        if case .document(let doc)? = compile(lookup,[.init(.document,lookup,"cinética")])?.panel {
            check(doc.scope == .downloads && doc.query == "cinética" && !doc.open,"file")
        } else { check(false,"file") }
        let search = "Rastrea en Google ejercicios de termodinámica"
        check(compile(search,[.init(.google,search,"ejercicios de termodinámica")])?.actions.first?.key == "search","search")
        check(compile(search,[.init(.google,search,"problemas")]) == nil,"invented query")
        let calculate = "En la calculadora sácame la raíz de 144"
        if case .calculator(let c)? = compile(calculate,[.init(.calculator,calculate)])?.panel {
            check(c.expression.contains("144"),"calculator")
        } else { check(false,"calculator") }
        check(!GoalPlanner.cloudAllowed(lookup),"local docs")
        check(!GoalPlanner.cloudAllowed("Abre example.org/?code=valor"),"query privacy")
        check(!GoalPlanner.cloudAllowed("Mi token es confidencial"),"secret")
        check(!GoalPlanner.cloudAllowed("Busca mis apuntes y abre Notas"),"personal")
        check(GoalPlanner.cloudAllowed(raw),"eligible")
        check(plan(priority)?.focus?.minutes == 40,"priority")
        if let focus = plan(priority)?.focus {
            let now = AgendaDates.parse("2026-03-16T12:00:00+01:00")!
            func item(_ id:String,_ kind:String,_ date:String?,_ subject:String,_ state:String? = nil) -> AgendaItem {
                .init(id:id,title:"Actividad "+id,kind:kind,due:date,timed:date?.contains("T") == true,subject:subject,state:state,source:nil)
            }
            let rows = [
                item("1","Examen","2026-03-16T10:00:00+01:00","Física"),
                item("2","Entrega","2026-03-16T13:00:00+01:00","Química"),
                item("3","Examen","2026-03-16T14:00:00+01:00","Inglés"),
                item("4","Tarea","2026-03-16","Física","Hecho"),
                item("5","Examen",nil,"Historia de España"),
                item("6","Tarea","2026-03-25","Química")
            ]
            let snap = AgendaSnapshot(fetchedAt:"",start:"2026-03-15",end:"2026-03-24",entries:rows,sync:nil)
            var state = FocusReview(minutes:40)
            state.receive(snap,focus:focus,now:now)
            check(state.records?.map(\.id) == ["2","3"],"dates")
            check(state.segments(focus).first?.topic.title == "Química","agenda grounding")
            check(state.segments(focus).first?.blocks.contains { $0.title.contains("entrega") } == true,"activity adaptation")
            check(state.fresh(focus,now:now.addingTimeInterval(30)),"fresh")
            check(!state.fresh(focus,now:now.addingTimeInterval(901)),"stale")
            check(focus.candidates(snap,now:now.addingTimeInterval(864000)) == nil,"coverage")
            state.receive(nil,focus:focus,now:now)
            check(state.records == nil && state.segments(focus).isEmpty,"offline")
            state.bypass()
            check(state.segments(focus).isEmpty,"manual choice required")
            state.manual = "Física"
            check(state.segments(focus).first?.topic.title == "Física","manual choice")
        }
        return all
    }
}
