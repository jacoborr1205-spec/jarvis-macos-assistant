import Foundation
import AppKit

@MainActor enum ExecutionTests {
    static let home = URL(string:"https://fixture.example/")!
    static let target = URL(string:"https://fixture.example/domains")!
    static let demo = "Abre Notas, entra en IANA, sigue el enlace Domain Names y resúmela"
    static let example = "Dime la hora, entra en IANA, sigue el enlace Domain Names y resúmela"

    static func make() -> Assistant {
        let disk = MemoryDisk(file:FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+".json"))
        let a = Assistant(memoryDisk:disk)
        a.audioEnabled = false
        return a
    }

    static func snapshot(_ url:URL,links:[BrowserLink] = [],body:String = "Información sobre los dominios. Texto de la página de prueba.") -> BrowserSnapshot {
        .init(url:url,title:"Prueba",text:body,headings:[],links:links,partial:false,loadedAt:Date())
    }

    static func checks() -> [Bool] {
        let a = make()
        var tests = [Bool]()
        func check(_ ok:Bool,_ name:String) {
            tests.append(ok)
            if !ok { print("Execution test failed:",name) }
        }
        let notes = Toolset.validate("notes")!
        let web = Toolset.validate("browserURL",target.absoluteString)!
        let folder = Toolset.validate("documents")!
        let school = Toolset.validate("classroom")!
        let resource = StudyResource(title:"Colegio",url:SchoolClassroom.home)
        let steps:[WorkflowStep] = [.action(notes),.action(web),.action(folder)]
        check(WorkflowStep.distinct(steps+steps).count == 3,"identical openings")
        check(WorkflowStep.distinct([.action(school),.resource(resource)]).count == 1,"school landing")
        check(WorkflowStep.distinct([.action(web),.action(Toolset.validate("browserURL",home.absoluteString)!)]).count == 2,"different URLs")
        check(steps[0].applicationID == "com.apple.Notes","process identity")
        check(!WorkflowStep.action(school).checksProcessOnly,"browser status remains partial")
        check(WorkflowStep.action(school).applicationID == "com.google.Chrome","school Chrome")
        check(WorkflowStep.action(Action(key:"invalid",argument:"")).readiness(a).issue != nil,"unapproved")
        check(WorkflowStep.timer("Prueba",[]).readiness(a).issue != nil,"invalid timer")
        let missing = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+".pdf")
        check(WorkflowStep.resource(.init(title:"PDF",url:missing)).readiness(a).issue != nil,"missing notes")
        check(WorkflowStep.resource(.init(title:"Página",url:target)).readiness(a).issue != nil,"not a study resource")
        var state = WorkflowExecution(steps)
        state.block(2,"Falta el recurso.")
        check(state.statuses == [.skipped,.skipped,.failed] && !state.succeeded,"preflight stops all")
        check(state.retryFailed() && state.beginNext() == 0,"restart untouched suffix")
        state.finish(0,result:.verified("OK")); _ = state.beginNext(); state.sent(1)
        state.finish(1,result:.unconfirmed("wait"))
        check(!state.succeeded && state.completedActions.isEmpty && state.retryTitle == "Volver a comprobar","pending verification")
        check(state.retryFailed() && state.submitted.contains(1) && state.beginNext() == 1,"no replay")
        state.cancel()
        check(!state.succeeded && !state.canRetry && state.statuses == [.verified,.accepted,.skipped],"stop while checking")
        state.finish(1,result:.verified("late"))
        check(state.statuses[1] == .accepted,"no late update")
        var confirmed = WorkflowExecution([.action(web)])
        _ = confirmed.beginNext(); confirmed.finish(0,result:.accepted("OK"))
        check(!confirmed.summary.contains("Plan comprobado") && confirmed.summary.contains("sin verificar"),"partial receipt")
        confirmed.cancel()
        check(!confirmed.succeeded && confirmed.completedActions.isEmpty,"late cancellation blocks handoff")
        let pending = WorkflowExecution(steps)
        check(!pending.succeeded && !pending.summary.contains("completado"),"no false completion")
        for blocked in ["http://fixture.example","https://fixture.example/?q=a","https://app.notion.com/p/test",
                        "https://classroom.google.com/","https://fixture.example/login","https://fixture.example/file.zip",
                        "https://fixture.example/#abc","https://fixture.example/submit","https://localhost/"] {
            check(!ReadingStep.publicPage(URL(string:blocked)!),"manual page")
        }
        check(ReadingStep.steps(for:.init(input:"magnetismo",mode:.google)) == nil,"no auto search")
        check(ReadingStep.steps(for:.init(input:"www.iana.org",follow:"Domains",summarize:true))?.count == 3,"three reading steps")
        for phrase in [demo,example,"Abre el Finder y entra en www.iana.org y resúmela","Entra en IANA, sigue el enlace Domains y hazme un resumen","Abre Notas, entra en www.iana.org y busca la palabra domains"] {
            let plan = GoalTests.plan(phrase)
            if case .web(let req)? = plan?.panel {
                check(ReadingStep.steps(for:req) != nil && (req.summarize || !req.topic.isEmpty),"reading chain " + phrase)
            } else { check(false,"unrouted " + phrase) }
        }
        for phrase in ["No abras Notas y entra en IANA y resúmela",
                       "Abre Notas, entra en IANA y borra mis apuntes y resúmela",
                       "Envía un correo y entra en IANA y resúmela",
                       "Abre Notas, entra en IANA y resúmela y cierra Finder",
                       "Abre Notas, entra en IANA y publica un resumen",
                       "Abre Notas y entra en https://fixture.example/Login y resúmela",
                       "Explícame cómo abre Notas y entra en IANA y resúmela"] {
            check(ReadingStep.compose(phrase,explicit:true) == nil,"unsafe chain")
        }
        let preserved = ReadingStep.compose("Abre Notas, entra en https://fixture.example/CaseSensitive y resúmela",explicit:false)
        if case .web(let r)? = preserved?.panel {
            check(r.input.hasSuffix("/CaseSensitive"),"URL case")
        } else { check(false,"URL case route") }
        return tests
    }

    static func wait(_ runner:PlanRunner) async -> Bool {
        let limit = ProcessInfo.processInfo.systemUptime + 8
        while runner.running && ProcessInfo.processInfo.systemUptime < limit { try? await Task.sleep(for:.milliseconds(2)) }
        return !runner.running
    }

    // Isolate effects with counters. Real plan, state transitions, checks and retry logic.
    static func flow() async -> Bool {
        let a = make()
        let notes = WorkflowStep.action(Toolset.validate("notes")!)
        let school = WorkflowStep.action(Toolset.validate("classroom")!)
        let time = WorkflowStep.action(Toolset.validate("time")!)
        let timer = WorkflowStep.timer("Química",StudyBlock.schedule(minutes:30,activity:nil))
        var verified = true
        func check(_ flag:Bool,_ label:String) {
            if !flag { print("Execution scenario failed:",label); verified = false }
        }
        var services = ExecutionServices()
        var calls = [String](), live = false, checks = 0, reject = false
        services.inspect = { _,_ in .ready }
        services.pause = { _ in await Task.yield() }
        services.live = { _ in checks += 1; return live }
        services.send = { step,assistant in
            calls.append(step.title)
            if case .timer = step { return step.perform(assistant:assistant) }
            if case .action(let app) = step,app.key == "time" { return reject ? .failed("fixture") : step.perform(assistant:assistant) }
            return .accepted("fixture")
        }
        var endings = 0
        let completion:(WorkflowExecution,String?) -> Void = { _,_ in endings += 1 }
        let app = PlanRunner(services:services)
        app.start([notes,notes,school,timer],assistant:a,completion:completion)
        check(!app.start([time],assistant:a,completion:completion),"double submit blocked")
        check(await wait(app) && calls == [notes.title] && app.execution?.statuses == [.unconfirmed,.skipped,.skipped] && a.studyTimer == nil,"slow launch holds timer")
        check(app.retry(assistant:a),"observe again")
        check(await wait(app) && calls.count == 1 && app.retryPossible,"repeat timeout does not re-open")
        live = true
        check(app.retry(assistant:a),"resume")
        check(await wait(app) && app.execution?.statuses == [.verified,.accepted,.verified] &&
              calls == [notes.title,school.title,timer.title] && endings == 3 && a.studyTimer?.totalMinutes == 30,"one launch and one timer")
        check(!app.retry(assistant:a),"no retry success")
        a.studyControl(.finish,speak:false); a.dismissStudyTimer()
        calls = []; checks = 0
        var slow = services
        slow.live = { _ in checks += 1; return checks > 12 }
        let slowRunner = PlanRunner(services:slow)
        slowRunner.start([notes,time],assistant:a,completion:completion)
        check(await wait(slowRunner) && calls == [notes.title,time.title] && slowRunner.execution?.recovered == [0],"slow launch recovered")
        calls = []; reject = true
        let failure = PlanRunner(services:services)
        failure.start([school,time,timer],assistant:a,completion:completion)
        check(await wait(failure) && calls == [school.title,time.title] && a.studyTimer == nil,"failure stops timer")
        reject = false
        check(failure.retry(assistant:a),"retry failed")
        check(await wait(failure) && calls == [school.title,time.title,time.title,timer.title] && a.studyTimer?.active == true,"retry only pending")
        a.studyControl(.finish,speak:false); a.dismissStudyTimer()
        var readiness = services
        calls = []; var available = false
        readiness.inspect = { step,_ in if case .timer = step,!available { return .unavailable("fixture") };return .ready }
        let early = PlanRunner(services:readiness)
        early.start([school,timer],assistant:a,completion:completion)
        check(await wait(early) && calls.isEmpty,"preflight prevents partial")
        available = true
        check(early.retry(assistant:a),"preflight retry")
        check(await wait(early) && calls == [school.title,timer.title],"preflight starts from untouched step")
        a.studyControl(.finish,speak:false); a.dismissStudyTimer()
        calls = []; var fresh = true
        var expiry = services
        expiry.pause = { _ in fresh = false }
        let stale = PlanRunner(services:expiry)
        stale.start([notes,timer],assistant:a,isValid:{fresh},completion:completion)
        check(await wait(stale) && calls == [notes.title] && a.studyTimer == nil && !stale.retry(assistant:a),"expired approval")
        calls = []; var delayed = services
        delayed.pause = { _ in try? await Task.sleep(for:.milliseconds(250)) }
        let cancelled = PlanRunner(services:delayed)
        cancelled.start([school,timer],assistant:a,completion:completion)
        let untilSent = ContinuousClock.now.advanced(by:.seconds(2))
        while calls.isEmpty && cancelled.running && ContinuousClock.now < untilSent { await Task.yield() }
        cancelled.cancel()
        try? await Task.sleep(for:.milliseconds(20))
        check(calls == [school.title] && !cancelled.retryPossible && a.studyTimer == nil,"interruption stops suffix")
        let direct = make()
        direct.pending = [Toolset.validate("time")!]
        check(direct.confirm() && !direct.confirm(), "one inline approval")
        check(await wait(direct.directRun) && !direct.busy && direct.pending.isEmpty &&
              direct.directRun.execution?.succeeded == true &&
              direct.messages.last?.text.hasPrefix("Hoy es ") == true, "inline result")
        let student = make()
        student.send(demo)
        check(student.showWorkflow && student.goalPlan?.actions.map(\.key) == ["notes"] && student.pending.isEmpty && !student.busy,"normal chat approval")
        check(await readingFlow(a,services:services),"read, follow, retry and summarize")
        return verified
    }


    private static func readingFlow(_ a:Assistant,services:ExecutionServices) async -> Bool {
        var test = services
        var pages = [URL](), summaries = 0, opened = 0, text = ""
        let first = snapshot(home,links:[.init(title:"Domains",url:target)],body:"Página de origen sin el texto final.")
        let second = snapshot(target,body:"El magnetismo es el tema de destino. Las fuerzas entre corrientes se estudian en Física.")
        test.send = {_,_ in opened += 1; return .accepted("fixture") }
        test.load = { url in
            pages.append(url)
            if pages.count == 2 { return .temporary("fixture") }
            return .loaded(url == home ? first : second)
        }
        test.summarize = { passages in
            summaries += 1
            guard passages.first?.text.contains("magnetismo") == true else { return nil }
            return summaries == 1 ? nil : "Resumen del destino."
        }
        let steps:[WorkflowStep] = [.action(Toolset.validate("notes")!),.reading(.page(home)),.reading(.link("Domains")),.reading(.matches("magnetismo")),.reading(.summary)]
        let runner = PlanRunner(services:test)
        runner.start(steps,assistant:a) { _,answer in text = answer ?? "" }
        guard await wait(runner),runner.execution?.issue == 4,runner.execution?.recovered == [2],text.contains("fragmentos"),
              pages == [home,target,target],opened == 1,summaries == 1,runner.retry(assistant:a) else { print("Web failure checkpoint",runner.execution?.details ?? []);return false }
        guard await wait(runner),runner.execution?.succeeded == true,pages == [home,target,target],opened == 1,
              summaries == 2,text.contains("Resumen del destino"),a.recentContext.website?.url == target else { print("Web retry failed");return false }
        for links:[BrowserLink] in [
            [], [.init(title:"Domains",url:URL(string:"https://other.example/part")!)],
            [.init(title:"Domains",url:target),.init(title:"Domains",url:URL(string:"https://fixture.example/another")!)],
            [.init(title:"All Domains",url:target)], [.init(title:"Domains",url:URL(string:"https://fixture.example/delete")!)]
        ] {
            pages = []
            let source = snapshot(home,links:links)
            test.load = { url in pages.append(url); return .loaded(source) }
            let blocked = PlanRunner(services:test)
            blocked.start(Array(steps.dropFirst()),assistant:a) { _,_ in }
            guard await wait(blocked),blocked.execution?.issue == 1,pages == [home],summaries == 2 else { print("Ambiguous follow");return false }
        }
        let disambiguation = PlanRunner(services: {
            var service = test
            let several = snapshot(home,links:[.init(title:"Domains",url:target),.init(title:"Domains",url:URL(string:"https://fixture.example/other")!)])
            service.load = { url in pages.append(url);return .loaded(url == home ? several : second) }
            service.summarize = { _ in "Resumen tras elegir." }
            return service
        }())
        pages = []
        disambiguation.start(steps,assistant:a) { _,_ in }
        guard await wait(disambiguation),disambiguation.choices.count == 2,
              !disambiguation.retry(assistant:a),
              !disambiguation.continueWith(.init(title:"Domains",url:URL(string:"https://fixture.example/not-offered")!),assistant:a),
              let picked = disambiguation.choices.first,disambiguation.continueWith(picked,assistant:a),
              !disambiguation.continueWith(picked,assistant:a),
              await wait(disambiguation),disambiguation.execution?.succeeded == true, pages == [home,target], opened == 2 else {
            print("Manual choice lost its checkpoint");return false
        }
        for result in [PageAttempt.loaded(snapshot(target)),.loaded(snapshot(home,body:"  ")),.rejected("HTTP error"),.temporary("timeout")] {
            pages = []
            test.load = { url in pages.append(url);return result }
            let limit = PlanRunner(services:test)
            limit.start(Array(steps.dropFirst()),assistant:a) { _,_ in }
            let maxReads:Int = if case .temporary = result { 2 } else { 1 }
            guard await wait(limit),limit.execution?.issue == 0,pages.count == maxReads,summaries == 2 else { print("Network limit");return false }
        }
        var began = false,finishes = 0
        test.load = { _ in began = true;try? await Task.sleep(for:.milliseconds(500));return .loaded(first) }
        let late = PlanRunner(services:test)
        late.start(Array(steps.dropFirst()),assistant:a) { _,_ in finishes += 1 }
        let untilBegan = ContinuousClock.now.advanced(by:.seconds(2))
        while !began && late.running && ContinuousClock.now < untilBegan { await Task.yield() }
        late.cancel()
        late.start([.action(Toolset.validate("time")!)],assistant:a) { _,_ in finishes += 1 }
        guard await wait(late),began,finishes == 2,late.execution?.succeeded == true,a.recentContext.website?.url == target else { print("Late result");return false }
        print("Bounded checks, retries, cancellation, study, link policy and local summary verified")
        return true
    }

    // Explicit, optional live diagnostic. Only two public GETs from an isolated WebKit
    // session, a local clock read and an on-device summary. No app is opened.
    static func live() async -> Bool {
        let a = make()
        let runner = PlanRunner()
        a.send(example)
        guard a.showWorkflow, a.pending.isEmpty, !a.busy, let proposal = a.goalPlan,proposal.actions.map(\.key) == ["time"],
              case .web(let request)? = proposal.panel,let web = ReadingStep.steps(for:request) else { print("Invalid public proposal"); return false }
        a.startedWorkflow()
        let chain = proposal.actions.map(WorkflowStep.action) + web
        runner.start(chain,assistant:a) { _,_ in }
        let limit = ProcessInfo.processInfo.systemUptime + 85
        while runner.running && ProcessInfo.processInfo.systemUptime < limit { try? await Task.sleep(for:.milliseconds(80)) }
        if runner.running { runner.cancel() }
        guard let plan = runner.execution else { return false }
        for (index,status) in plan.statuses.enumerated() {
            print("Public test",index+1,status.label,plan.details[index].prefix(175))
        }
        for link in runner.choices { print("Candidate",link.title.prefix(60),link.url.path) }
        return plan.succeeded && plan.statuses == [.verified,.verified,.verified,.verified] &&
               plan.summary.contains("Son las ") && a.recentContext.website?.url.path == "/domains" &&
               (runner.output?.count ?? 0) > 60 && runner.output?.contains("https://www.iana.org/domains") == true
    }
}
