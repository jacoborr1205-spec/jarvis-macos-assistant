import AppKit
import ApplicationServices

@MainActor enum ChromeTests {
    // All live diagnostics use a fresh, separate profile and only look at the PID
    // we launched. They must never attach to an existing personal window.
    static func live(publicSite:Bool = false) async -> Bool {
        guard AXIsProcessTrusted(), let chrome=NSWorkspace.shared.urlForApplication(withBundleIdentifier:ChromeAccess.bundleID),
              let binary=Bundle(url:chrome)?.executableURL else {print("Need Chrome and Accessibility");return false}
        let url = publicSite ? URL(string:"https://www.iana.org/")! : ChromeSample.index
        let profile=FileManager.default.temporaryDirectory.appendingPathComponent("JarvisChromeTest-"+UUID().uuidString)
        let process=Process()
        process.executableURL=binary
        process.arguments=["--user-data-dir="+profile.path,"--no-first-run","--no-default-browser-check","--disable-sync","--disable-background-networking","--disable-component-update","--disable-default-apps",url.absoluteString]
        process.standardOutput=FileHandle.nullDevice;process.standardError=FileHandle.nullDevice
        do {
            try process.run()
            defer {if process.isRunning {process.terminate()}}
            let agent=ChromeAccess(limitPID:process.processIdentifier)
            let h=try await agent.waitForNew(url,excluding:[],pid:process.processIdentifier)
            print("Isolated tab identified")
            let page=try await agent.read(h,wait:11)
            print("Initial",page.snapshot.text.count,page.controls.count,page.snapshot.partial)
            let opened:TabPage
            if !publicSite {
                guard let button=page.resolved(.expand("Ver temas")),page.safeLinks.isEmpty else {
                    print("Missing disclosure",page.controls.map { [$0.label,String($0.permitted),String(describing:$0.expanded)] });return false
                }
                print("Button",try await agent.dispatch(button,from:page))
                opened=try await agent.verify(button,after:page,timeout:4)
            } else {opened=page}
            let name=publicSite ? "Domain Names" : "Magnetismo"
            print("Matching destinations",opened.matches(.follow(name)).map { ($0.link?.path ?? "-", $0.permitted) })
            guard let link=opened.resolved(.follow(name)) else {print("No eligible link",opened.safeLinks.map(\.label).prefix(12));return false}
            print("Link",try await agent.dispatch(link,from:opened))
            let result=try await agent.verify(link,after:opened,timeout:18)
            print("Same tab",result.handle.sameTab(as:h),"read",result.snapshot.text.count,"chars")
            guard result.handle.sameTab(as:h),result.url==link.link,
                  publicSite ? result.url.path=="/domains" : result.snapshot.text.contains("energía cinética") else {return false}
            do {try await agent.revalidate(page);return false} catch TabProblem.different {}
            print("Stale page rejected")
            return true
        } catch {print("Chrome test issue",error);return false}
    }
}

@MainActor extension ChromeTests {
    static func preview()->TabPage {
        // Fake handles exist only for rendering and unit tests. No AX reads or actions.
        let ref=AXUIElementCreateApplication(getpid())
        let title="Magnetismo · Práctica de Jarvis"
        let tab=TabHandle(pid:getpid(),window:ref,tab:ref,url:ChromeSample.lesson,title:title)
        let snap=BrowserSnapshot(url:tab.url,title:title,
              text:"Magnetismo\nUn campo magnético uniforme puede curvar la trayectoria de una partícula cargada sin cambiar su rapidez.\nFuerza magnética. La fuerza es perpendicular a la velocidad y al campo. Su módulo es |q| v B sen θ, donde θ es el ángulo entre la velocidad y el campo.\nMovimiento circular. Si la velocidad es perpendicular al campo y solo actúa la fuerza magnética, el radio es r = m v / (|q| B) en el régimen no relativista.",
              headings:["Magnetismo"],links:[],partial:false,loadedAt:Date())
        return .init(handle:tab,area:ref,snapshot:snap,controls:[])
    }
    static func checks()->[Bool] {
        var out=[Bool]()
        func check(_ actual:Bool,_ message:String) {
            if !actual { print("Chrome check failed",message) }
            out.append(actual)
        }
        let publicURL=URL(string:"https://www.iana.org/")!
        let start=URL(string:"https://www.iana.org/domains")!
        let alternate=URL(string:"https://www.iana.org/other")!
        for phrase in ["Lee mi pestaña de Chrome","¿Qué hay en esta pestaña?","Jarvis, ¿qué ves en Chrome?","Qué botones y enlaces hay en la pestaña actual de Chrome","¿Qué pone en la pestaña de Chrome?","Mira la pestaña activa de Chrome","Lee la web que tengo abierta en Chrome","lee la pestaña de chrome por favor"] {
            check(TabRoute.parse(phrase) == .plan(.init()),phrase)
        }
        for phrase in ["Resume esta pestaña de Chrome","Resúmeme la página que tengo abierta en Chrome","Hazme un resumen de la pestaña actual","¿Me puedes resumir la pestaña de Chrome?","En Chrome, lee la pestaña y resúmela","Dame las ideas principales de la pestaña activa de Chrome","Quiero que me resumas lo que tengo abierto en Chrome","Dime de qué va la página que tengo abierta en Chrome"] {
            check(TabRoute.parse(phrase) == .plan(.init(actions:[.summary])),phrase)
        }
        for phrase in ["prueba de Chrome","Demo de Chrome"] {check(TabRoute.parse(phrase) == .plan(.demo),phrase)}
        for phrase in ["Abre IANA en Chrome, sigue el enlace Domain Names y resúmela","En Chrome, abre IANA y entra en Domain Names y hazme un resumen","Jarvis, en Chrome entra en www.iana.org, pulsa el enlace Domain Names y resúmelo"] {
            if case .plan(let req)?=TabRoute.parse(phrase) {
                check(req.start.map(WebURLPolicy.documentIdentity)==WebURLPolicy.documentIdentity(publicURL) && req.actions.count==2 && req.actions.first?.target=="domain names" && req.actions.last == .summary,phrase)
            } else {check(false,phrase)}
        }
        check(TabRoute.parse("Busca campo en mi pestaña de Chrome") == .plan(.init(actions:[.locate("campo")])),"search in tab")
        check(TabRoute.parse("En Chrome, despliega Ver temas, sigue el enlace Magnetismo y resúmelo") ==
              .plan(.init(actions:[.expand("ver temas"),.follow("magnetismo"),.summary])),"disclosure sequence")
        check(TabRoute.parse("En Chrome, pulsa el botón Más detalles") == .plan(.init(actions:[.expand("mas detalles")])),"button")
        check(TabRoute.parse("En Chrome, sigue el enlace de «Domain Names»") == .plan(.init(actions:[.follow("domain names")])),"follow")
        for phrase in ["abre Chrome","abre chess.com en Chrome","Abre Chrome y abre la Calculadora","Entra en IANA, sigue el enlace Domain Names y resúmela","Mejor en Chrome","Busca en Google magnetismo","¿Qué es Chrome?"] {
            check(TabRoute.parse(phrase)==nil,"old route "+phrase)
        }
        for phrase in ["En Chrome, pulsa Enviar","En Chrome, pulsa el botón de comprar","No leas mi pestaña de Chrome","En Chrome, sigue el enlace Notas y cierra la ventana","En Chrome, abre https://example.com/delete y resúmela","Abre en Chrome y borra toda la pestaña","En Chrome, pulsa Permitir","Lee esta pestaña y manda el resumen","En Chrome, sigue el enlace Descargar","En Chrome, lee mi contraseña","Resume la pestaña de Chrome y envía el texto a otra persona","En Chrome, abre IANA, mira el tiempo y resúmela"] {
            if case .plan?=TabRoute.parse(phrase) {check(false,phrase)} else {check(true,phrase)}
        }
        for raw in ["chrome://settings/","file:///tmp/archivo.html","http://example.org","https://localhost/","https://accounts.google.com/","https://example.net/private?token=abc","https://example.net/check-out/payment","https://example.com/logout","https://mail.google.com/","https://example.net/submit","https://example.net/id.zip","https://example.net/borrar","https://example.net/confirm","https://example.net/authorize"] {
            check(!ChromeGuard.readable(URL(string:raw)!),"unsafe "+raw)
        }
        for raw in ["https://other.example/domains","https://www.iana.org/?q=a","https://www.iana.org/#link","https://www.iana.org/","https://www.iana.org/account","https://www.iana.org/reset-password"] {
            check(!ChromeGuard.mayFollow(publicURL,URL(string:raw)!),"link "+raw)
        }
        for verb in ["Eliminar recurso","Borrar","Autorizar","Comprar ya","Iniciar sesión","Descargar PDF","Pagar","Aceptar","Enviar respuesta","Cancel\u{202E}ar","Transferir","Confirmar","Guardar"] {check(!ChromeGuard.label(verb),verb)}
        check(ChromeGuard.mayFollow(ChromeSample.index,ChromeSample.lesson),"bundle pair")
        check(!ChromeGuard.mayFollow(ChromeSample.index,publicURL),"bundle exit")
        check(!ChromeGuard.mayFollow(publicURL,ChromeSample.lesson),"external to local")
        let p=preview()
        func item(_ target:URL?,_ label:String="Domain Names",_ ok:Bool=true)->TabControl {
            .init(element:p.area,label:label,link:target,isLink:target != nil,expanded:target==nil ? false : nil,permitted:ok)
        }
        func fake(_ items:[TabControl],_ partial:Bool=false)->TabPage {
            let snap=BrowserSnapshot(url:publicURL,title:"IANA",text:"Dominios",headings:[],links:[],partial:partial,loadedAt:Date())
            return .init(handle:p.handle,area:p.area,snapshot:snap,controls:items)
        }
        let follow=TabInstruction.follow("domain names")
        check(fake([item(start)]).resolved(follow)?.link==start,"unique")
        check(fake([item(start),item(start)]).resolved(follow)?.link==start,"repeated label same URL")
        check(fake([item(start),item(alternate)]).resolved(follow)==nil,"ambiguous destinations")
        check(fake([item(start,"Domain Names",false)]).resolved(follow)==nil,"blocked")
        check(fake([item(start,"More Domain Names")]).resolved(follow)==nil,"partial name")
        check(fake([item(start)],true).resolved(follow)==nil,"partial document")
        check(fake([item(nil)]).resolved(follow)==nil,"wrong role")
        check(fake([item(nil),item(nil)]).resolved(.expand("Domain Names"))==nil,"two buttons")
        check(fake([item(start),item(nil)]).resolved(.activate("Domain Names"))==nil,"mixed roles")
        check(fake([item(start),item(nil)]).resolved(.expand("Domain Names"))?.isLink==false,"button intent")
        let a=ExecutionTests.make()
        a.send("Prueba de Chrome")
        check(a.showChrome && !a.busy && !a.canOpenTool && a.chromeRequest == .demo,"chat opens review only")
        a.showChrome=false
        a.send("En Chrome, sigue el enlace Domain Names y resúmelo")
        check(a.showChrome && a.chromeRequest.actions == [follow,.summary] && a.pending.isEmpty,"current tab request")
        a.showChrome=false
        a.send("En Chrome, pulsa el botón Pagar")
        check(!a.showChrome && a.pending.isEmpty && !a.busy,"reject")
        return out
    }
}

@MainActor final class ChromeTestProfile {
    private let before = Set(NSRunningApplication.runningApplications(withBundleIdentifier:ChromeAccess.bundleID).map(\.processIdentifier))
    private let profile=FileManager.default.temporaryDirectory.appendingPathComponent("JarvisPractice-"+UUID().uuidString)
    private var owned:NSRunningApplication?
    func prepare(_ config:NSWorkspace.OpenConfiguration,address:URL)throws {
        guard address==ChromeSample.index,owned==nil else {throw TabProblem.blocked}
        config.createsNewApplicationInstance=true
        config.arguments=["--user-data-dir="+profile.path,"--no-first-run","--no-default-browser-check","--disable-sync","--disable-background-networking","--disable-component-update","--disable-default-apps"]
    }
    func track(_ running:NSRunningApplication)throws {
        guard running.bundleIdentifier==ChromeAccess.bundleID,!before.contains(running.processIdentifier) else {throw TabProblem.closed}
        owned=running
    }
    func duplicateLesson(in pid:pid_t)throws {
        guard let owned,!owned.isTerminated,owned.processIdentifier==pid,
              let binary=owned.executableURL,FileManager.default.fileExists(atPath:profile.path) else {throw TabProblem.closed}
        let process=Process()
        process.executableURL=binary
        process.arguments=["--user-data-dir="+profile.path,"--no-first-run","--no-default-browser-check",ChromeSample.lesson.absoluteString]
        process.standardOutput=FileHandle.nullDevice;process.standardError=FileHandle.nullDevice
        try process.run()
    }
    func end() {if let owned,!owned.isTerminated {owned.terminate()}}
}

@MainActor extension ChromeTests {
    static func journey() async->Bool {
        let agent=ExecutionTests.make()
        agent.send("Prueba de Chrome")
        guard agent.showChrome,agent.chromeRequest == .demo,agent.pending.isEmpty else {return false}
        let profile=ChromeTestProfile()
        defer {profile.end()}
        let s=ChromeSession(agent.chromeRequest,diagnostic:profile)
        guard s.canStart else {print("Missing permission");return false}
        s.start(nil,owner:agent)
        s.start(nil,owner:agent)
        let deadline=ContinuousClock.now.advanced(by:.seconds(74))
        var previous=0
        while s.isBusy && ContinuousClock.now<deadline {
            try? await Task.sleep(for:.milliseconds(95))
            if s.done.count != previous {print("Progress",s.done.count,s.activity);previous=s.done.count}
        }
        print("Chrome plan",s.phase,s.done.count,s.notice,"Output characters",s.output.count)
        guard s.phase == .done,s.done.count==s.request.labels.count,s.done.count==5,
              let p=s.page,p.url==ChromeSample.lesson,s.output.count>35,
              p.snapshot.text.contains("energía cinética"),agent.messages.last?.text.contains(s.output)==true,
              agent.recentContext.reading != nil,agent.recentContext.website == nil else {s.stop();return false}
        let hits=agent.messages.count
        s.resume()
        guard !s.isBusy,agent.messages.count==hits else {return false}
        let audit=ChromeAccess(limitPID:p.handle.pid)
        do {
            try await audit.revalidate(p)
            let current=ChromeSession(TabRequest(),access:audit)
            current.discover()
            while current.isBusy && ContinuousClock.now<deadline {try? await Task.sleep(for:.milliseconds(50))}
            guard current.chosen?.sameTab(as:p.handle)==true else {print("Could not select existing window");return false}
            current.start(current.chosen,owner:nil)
            while current.isBusy && ContinuousClock.now<deadline {try? await Task.sleep(for:.milliseconds(50))}
            guard current.phase == .done,current.page?.url == p.url else {print("Active tab failure",current.notice);return false}
            print("Re-read existing tab verified")
            current.review(TabRequest(actions:[.summary]))
            current.stop()
            try? await Task.sleep(for:.milliseconds(100))
            guard current.page == nil,current.done.isEmpty,!current.isBusy else {return false}
            // A URL by itself is insufficient to identify a tab, even inside a single window.
            try profile.duplicateLesson(in:p.handle.pid)
            let other=try await audit.waitForNew(p.url,excluding:[p.handle],pid:p.handle.pid)
            guard other.url==p.url,CFEqual(other.window,p.handle.window),!other.sameTab(as:p.handle) else {
                print("Expected another tab in the same window");return false
            }
            do {try await audit.revalidate(p);return false}
            catch TabProblem.switched {print("Rejected a different tab at the same URL");return true}
        } catch {print("Verification failed",error);return false}
    }
}

@MainActor extension ChromeTests {
    // Opt-in regression against the normal Chrome profile. Only opens and reads
    // the bundled practice pages, leaves the user's existing tabs untouched.
    static func normalJourney() async -> Bool {
        let session=ChromeSession(.demo)
        guard session.canStart else {print("Missing permission");return false}
        session.start(nil,owner:nil)
        let deadline=ContinuousClock.now.advanced(by:.seconds(74))
        var previous=0
        while session.isBusy && ContinuousClock.now<deadline {
            try? await Task.sleep(for:.milliseconds(95))
            if session.done.count != previous {print("Progress",session.done.count,session.activity);previous=session.done.count}
        }
        print("Normal Chrome",session.phase,session.done.count,session.notice,"Output characters",session.output.count)
        guard session.phase == .done,session.done.count == 5,
              let p=session.page,p.url==ChromeSample.lesson,
              p.snapshot.text.contains("energía cinética"),session.output.count>35 else {session.stop();return false}
        return true
    }
}
