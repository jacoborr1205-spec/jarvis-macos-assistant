import SwiftUI
import AppKit
import ApplicationServices

enum TabPhase { case review, working, choose, stopped, done }

@MainActor final class ChromeSession:ObservableObject {
    @Published private(set) var request:TabRequest
    @Published private(set) var phase:TabPhase = .review
    @Published private(set) var tabs:[TabHandle] = []
    @Published var selected:UUID?
    @Published private(set) var loading=false
    @Published private(set) var permitted=AXIsProcessTrusted()
    @Published private(set) var notice=""
    @Published private(set) var done:[String]=[]
    @Published private(set) var activity=""
    @Published private(set) var page:TabPage?
    @Published private(set) var choices:[TabControl]=[]
    @Published private(set) var output=""
    @Published private(set) var retry=false
    @Published private(set) var locating:String?
    @Published private(set) var trace=[InquiryStep]()
    @Published private(set) var evidence=[Evidence]()
    @Published private(set) var fileChoices=[InquiryFile]()
    @Published private(set) var notesFolder:URL?
    @Published private(set) var fromFile:InquiryFile?
    @Published private(set) var resultKind:InquiryAnswer?
    @Published private(set) var needsRestore=false
    @Published var exploreLinks=true
    @Published var editTopic=""
    @Published var editFormat:Inquiry.Format = .explain
    private var path=Exploration()
    private var allowedNavigation=false
    private var didSearchFiles=false
    private var selectedFile:InquiryFile?
    private var restoreApproved=false
    private var generator:InquiryAnswer.Generator = { try await InquiryAnswer.grounded($0,from:$1) }
    var isInquiry:Bool {request.inquiry != nil}
    var canAccess:Bool {permitted || request.inquiry?.scope == .notes}
    var correctedTopic:String? {Inquiry.topicFrom(editTopic)}
    var navigationCount:Int {path.actions}
    var resultSource:String {fromFile?.candidate.name ?? page?.source ?? "Consulta"}
    var resultPartial:Bool {fromFile?.extract.partial ?? page?.snapshot.partial ?? false}
    var chosen:TabHandle? {tabs.first(where:{$0.id==selected})}
    var canStart:Bool {
        guard canAccess,phase == .review,!loading else {return false}
        if let scope=request.inquiry?.scope {
            guard correctedTopic != nil,!scope.needsFolder || notesFolder != nil else {return false}
            if !scope.needsTab {return true}
        }
        return request.start != nil || chosen != nil
    }
    var verifying:Bool {pending != nil || opening != nil}
    var isBusy:Bool {phase == .working || loading}
    private var ticket=UUID()
    private var task:Task<Void,Never>?
    private let access:ChromeAccess
    private var opening:(url:URL,prior:[TabHandle],pid:pid_t?)?
    private var pending:(item:TabControl,before:TabPage,method:String)?
    private var pinned:TabControl?
    private var cursor=0
    private var target:TabHandle?
    private var approved=ContinuousClock.now
    private weak var assistant:Assistant?
    private var openedChrome=false
    private var delivered=false
    private var mayReturn=false
    private let preview:Bool
    private let diagnostic:ChromeTestProfile?

    init(_ request:TabRequest,access:ChromeAccess=ChromeAccess(),preview:TabPage?=nil,diagnostic:ChromeTestProfile?=nil,generate:InquiryAnswer.Generator?=nil) {
        self.diagnostic=diagnostic
        if let generate {generator=generate}
        self.request=request;self.access=access;self.preview=preview != nil
        editTopic=request.inquiry?.topic ?? ""
        editFormat=request.inquiry?.format ?? .explain
        if let preview {
            page=preview;target=preview.handle;phase = .done
            done=["Nueva pestaña identificada","Pestaña verificada","Apartado desplegado","Destino verificado","Resumen local generado"]
            output="La fuerza magnética desvía la partícula sin modificar su rapidez. En un campo uniforme perpendicular a su velocidad, la trayectoria es circular."
            if let inquiry=request.inquiry {
                evidence=TopicMatcher(inquiry.topic).evidence(preview)
                output+=" [1]"
                resultKind=InquiryAnswer(text:output,generated:true,degraded:false)
                trace=[.init("Lectura inicial","El índice está cerrado."),.init("Desplegué «Ver temas»","El apartado se abrió en la misma pestaña."),.init("Seguí «Magnetismo»","El título coincide con el tema."),.init("Encontré texto sobre el tema","2 fragmentos de la ficha."),.init("Preparé la explicación","Las referencias apuntan a la lectura.")]
            }
        }
    }
    func askPermission() {
        let options=[kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String:true] as CFDictionary
        permitted=AXIsProcessTrustedWithOptions(options)
        if permitted {discover()} else {notice=TabProblem.permission.localizedDescription}
    }
    func discover() {
        guard !preview,!isBusy,phase == .review else {return}
        permitted=AXIsProcessTrusted()
        guard canAccess else {notice=TabProblem.permission.localizedDescription;return}
        notice=""
        guard request.start==nil,request.inquiry?.scope != .notes else {return}
        tabs=[];selected=nil;loading=true
        let key=UUID();ticket=key
        task=Task { [weak self] in
            guard let self else {return}
            defer {if self.ticket==key {self.loading=false;self.task=nil}}
            do {
                var result=try await access.windows()
                if result.isEmpty {
                    try await Task.sleep(for:.milliseconds(500))
                    result=try await access.windows()
                }
                guard ticket==key,!Task.isCancelled else {return}
                tabs=result
                if result.count==1 {selected=result[0].id}
                if result.isEmpty {notice="Selecciona una página HTTPS en Chrome y pulsa Actualizar. Si la ventana está minimizada y no aparece, restáurala. También puedes usar la práctica local."}
            } catch {if ticket==key {notice=error.localizedDescription}}
        }
    }
    private func reset() {
        ticket=UUID();task?.cancel();task=nil;phase = .review
        tabs=[];selected=nil;loading=false;notice="";page=nil;choices=[];done=[]
        pending=nil;pinned=nil;opening=nil;cursor=0;target=nil;output="";activity="";retry=false
        openedChrome=false;delivered=false;locating=nil;mayReturn=false
        trace=[];evidence=[];fileChoices=[];fromFile=nil;resultKind=nil;path=Exploration()
        allowedNavigation=false;didSearchFiles=false;selectedFile=nil;notesFolder=nil
        needsRestore=false;restoreApproved=false;exploreLinks=true
    }
    func review(_ plan:TabRequest) {
        guard !isBusy,!preview else {return}
        reset();request=plan
        editTopic=plan.inquiry?.topic ?? "";editFormat=plan.inquiry?.format ?? .explain
        discover()
    }
    func start(_ tab:TabHandle?,owner:Assistant?) {
        guard canStart,!preview else {return}
        if let inquiry=request.inquiry {
            guard let topic=correctedTopic else {return}
            guard !inquiry.scope.needsFolder || notesFolder.flatMap(LocalDocuments.validatedRoot)==notesFolder && notesFolder != nil else {
                notice="Revisa el acceso a la carpeta y vuelve a elegirla.";return
            }
            request=Inquiry(topic:topic,scope:inquiry.scope,format:editFormat).request
            allowedNavigation=exploreLinks
        }
        if let start=request.start {
            guard ChromeGuard.destination(start) else {notice=TabProblem.blocked.localizedDescription;return}
        } else if request.inquiry?.scope != .notes {
            guard let tab,tab.id==chosen?.id else {notice=TabProblem.switched.localizedDescription;return}
            target=tab
        }
        assistant=owner;approved = .now;mayReturn=NSApp.isActive
        launch()
    }
    func select(_ item:TabControl) {
        guard phase == .choose,choices.contains(where:{$0.id==item.id}),item.permitted,!preview else {return}
        pinned=item;choices=[]
        launch()
    }
    func resume() {
        guard retry,phase == .stopped,!preview,!needsRestore else {return}
        launch()
    }
    // A user selection in the results is a new, explicit single-step approval.
    func act(_ item:TabControl) {
        guard phase == .done,!preview,!isInquiry,let page,item.permitted,item.expanded != true,
              page.controls.contains(where:{$0.id==item.id}) else {return}
        request=TabRequest(actions:[item.isLink ? .follow(item.label) : .expand(item.label)])
        target=page.handle;done=["Pestaña leída · "+page.snapshot.title];cursor=0;pinned=item
        approved = .now;mayReturn=NSApp.isActive;delivered=false;output="";locating=nil
        launch()
    }
    func summarize() {
        guard phase == .done,!preview,!isInquiry,let page else {return}
        request=TabRequest(actions:[.summary]);target=page.handle;cursor=0
        done=["Pestaña leída · "+page.snapshot.title];approved = .now;delivered=false;output="";locating=nil
        launch()
    }
    func stop() {
        let wasActive = phase == .working
        let submitted=verifying || openedChrome
        reset()
        if wasActive {
            phase = .stopped
            notice=submitted ? "Plan detenido. Las acciones ya enviadas a Chrome se mantienen." : "Plan detenido. Los pasos anteriores no se han deshecho."
        }
    }
    private func check(_ key:UUID)throws {
        try Task.checkCancellation()
        guard key==ticket else {throw CancellationError()}
        guard approved.duration(to:.now) < .seconds(900) else {throw TabProblem.expired}
    }
    private func launch() {
        guard phase != .working else {return}
        let refresh=retry && !verifying && !isInquiry && cursor<request.actions.count && request.actions[cursor].target==nil
        phase = .working;retry=false;needsRestore=false;notice="";activity=canAccess && request.inquiry?.scope == .notes ? "Comprobando la carpeta…" : "Comprobando la pestaña…"
        let key=UUID();ticket=key
        task=Task { [weak self] in
            guard let self else {return}
            do {
                if restoreApproved,let original=page {
                    restoreApproved=false
                    try check(key)
                    try await access.restore(original)
                    try check(key)
                }
                if refresh,let original=page {
                    let updated=try await access.read(original.handle)
                    try check(key)
                    guard CFEqual(original.area,updated.area) else {throw TabProblem.different}
                    page=updated
                }
                try await drive(key)
                try check(key)
                phase = .done;activity=""
                publish()
            } catch {
                guard ticket==key,!Task.isCancelled else {return}
                let failure=error as? TabProblem
                notice=error.localizedDescription
                if !fileChoices.isEmpty || ((failure == .ambiguous || failure == .incomplete) && !choices.isEmpty) {
                    phase = .choose
                } else {
                    phase = .stopped
                    needsRestore=failure == .minimized && !verifying
                    retry=[.minimized,.unconfirmed,.unavailable,.busy,.newTab,.missing,.empty,.localModel,.focus].contains(failure ?? .blocked)
                }
                if failure == .permission {permitted=false}
                activity=""
            }
            guard ticket==key else {return}
            task=nil
            if mayReturn,openedChrome,let h=target,NSWorkspace.shared.frontmostApplication?.processIdentifier==h.pid,
               phase != .stopped || retry {
                NSApp.activate()
            }
        }
    }
    private func publish() {
        if let goal=request.inquiry {
            guard !delivered,let assistant,let result=resultKind,!evidence.isEmpty else {return}
            delivered=true
            if let file=fromFile {
                assistant.recentContext.rememberDocument(file.candidate,root:file.root,opened:false,read:true,topic:goal.topic)
                assistant.recentContext.rememberFileRead(file.candidate,extract:file.extract)
            } else if let page {
                if !ChromeSample.contains(page.url) && page.url.query==nil && page.url.fragment==nil {
                    assistant.recentContext.rememberWebRead(page.snapshot)
                } else {assistant.recentContext.rememberTabText(page.snapshot)}
            }
            assistant.keepInquiry(goal)
            let refs=evidence.enumerated().map{"[\($0.offset+1)] "+$0.element.location+" · "+String($0.element.text.prefix(140))}.joined(separator:"\n")
            let support=result.generated ? "\n\n"+refs:""
            assistant.add(result.text+"\n\nFuente · "+resultSource+(resultPartial ? " · lectura parcial":"")+support,speak:false)
            return
        }
        guard !delivered,let assistant,let page else {return}
        delivered=true
        if !ChromeSample.contains(page.url) && page.url.query == nil && page.url.fragment == nil {
            assistant.recentContext.rememberWebRead(page.snapshot)
        } else {
            assistant.recentContext.rememberTabText(page.snapshot)
        }
        let info="Chrome · " + page.source + (page.snapshot.partial ? " · lectura parcial" : "")
        let detail = output.isEmpty ? "He leído \(page.snapshot.text.count) caracteres. He encontrado \(page.controls.filter(\.isLink).count) enlaces y \(page.controls.filter{!$0.isLink}.count) botones." : output
        assistant.add(info+"\n"+detail,speak:false)
    }
    private func initial(_ key:UUID) async throws {
        if let address=request.start,target==nil {
            if opening==nil {
                let prior = diagnostic == nil ? try await access.windows(matching:address) : []
                try check(key)
                guard let browser=NSWorkspace.shared.urlForApplication(withBundleIdentifier:ChromeAccess.bundleID) else {throw TabProblem.closed}
                activity="Abriendo en Chrome…"
                opening=(address,prior,nil)
                openedChrome=true
                let config=NSWorkspace.OpenConfiguration()
                config.activates=true
                if let diagnostic {try diagnostic.prepare(config,address:address)}
                do {
                    let launched=try await NSWorkspace.shared.open([address],withApplicationAt:browser,configuration:config)
                    if let diagnostic {try diagnostic.track(launched)}
                    try check(key)
                    opening=(address,prior,launched.processIdentifier)
                } catch is CancellationError {throw CancellationError()} catch {
                    if diagnostic != nil {opening=nil;throw TabProblem.blocked}
                    throw TabProblem.newTab
                }
            }
            guard let opening else {throw TabProblem.newTab}
            activity="Verificando la nueva pestaña…"
            let h=try await access.waitForNew(opening.url,excluding:opening.prior,pid:opening.pid)
            try check(key)
            target=h;self.opening=nil;done.append("Nueva pestaña identificada")
        }
        guard let h=target else {throw TabProblem.closed}
        activity="Leyendo el contenido accesible…"
        let loaded=try await access.read(h,wait:request.start==nil ? 5 : 14)
        try check(key)
        page=loaded;done.append("\(loaded.snapshot.text.count) caracteres · \(loaded.controls.count) controles" + (loaded.snapshot.partial ? " · lectura parcial" : ""))
    }
    private func drive(_ key:UUID) async throws {
        try check(key)
        guard canAccess else {throw TabProblem.permission}
        if let goal=request.inquiry {try await investigate(goal,key:key);return}
        if page==nil {try await initial(key)}
        while cursor<request.actions.count {
            try check(key)
            let step=request.actions[cursor]
            guard let p=page else {throw TabProblem.unavailable}
            if step.target != nil {
                try await navigate(step,from:p,key:key)
            } else {
                try await access.revalidate(p)
                try check(key)
                try await interpret(step,p,key:key)
            }
            try check(key);cursor+=1
        }
    }
    private func navigate(_ step:TabInstruction,from original:TabPage,key:UUID) async throws {
        if pending==nil {
            var p=original
            activity="Localizando el control…"
            var chosen=pinned ?? p.resolved(step)
            if chosen==nil,p.matches(step).isEmpty {
                activity="Comprobando si el contenido ha cambiado…"
                try await Task.sleep(for:.milliseconds(580))
                let fresh=try await access.read(p.handle)
                try check(key)
                guard CFEqual(fresh.area,p.area) else {throw TabProblem.different}
                p=fresh;page=p;chosen=p.resolved(step)
            }
            guard let item=chosen else {
                let matches=p.matches(step)
                choices=Array(matches.filter(\.permitted).prefix(24))
                if choices.isEmpty {throw matches.isEmpty ? TabProblem.missing : TabProblem.blocked}
                throw p.snapshot.partial ? TabProblem.incomplete : TabProblem.ambiguous
            }
            guard item.permitted,p.controls.contains(where:{$0.id==item.id}) else {throw TabProblem.different}
            try await access.revalidate(p)
            try check(key)
            if item.expanded==true {
                let fresh=try await access.read(p.handle)
                try check(key)
                guard fresh.controls.contains(where:{$0.same(as:item)}) else {throw TabProblem.different}
                page=fresh;done.append("Ya estaba desplegado · "+item.label);pinned=nil;return
            }
            activity=item.isLink ? "Siguiendo «"+item.label+"»…" : "Desplegando «"+item.label+"»…"
            openedChrome=true
            let method=try await access.dispatch(item,from:p)
            try check(key)
            pending=(item,p,method);pinned=nil
        }
        guard let action=pending else {throw TabProblem.unconfirmed}
        activity=action.item.isLink ? "Verificando el destino en la misma pestaña…" : "Comprobando que el apartado se abrió…"
        let result=try await access.verify(action.item,after:action.before)
        try check(key)
        page=result;target=result.handle;pending=nil
        let resultLabel = action.item.isLink ? "Destino verificado · "+result.snapshot.title : "Apartado desplegado · "+action.item.label
        done.append(resultLabel)
    }
    private func interpret(_ step:TabInstruction,_ p:TabPage,key:UUID) async throws {
        switch step {
        case .locate(let term):
            let parts=p.snapshot.passages(topic:term).filter{MemoryPrivacy.safeContent($0.text)}
            guard !parts.isEmpty else {throw TabProblem.missing}
            locating=term
            output=parts.prefix(3).map{String($0.text.prefix(450))}.joined(separator:"\n\n")
            done.append("Fragmentos encontrados · \(parts.count)")
        case .summary,.question:
            activity="Consultando el modelo local…"
            guard let context=ReadingContext(snapshot:p.snapshot) else {throw TabProblem.empty}
            let question:String
            if case .question(let q)=step {question=q}
            else if let locating {question="Resume qué dice la página sobre «\(locating)» en tres puntos breves."}
            else {question="Resume la página en español en tres puntos breves. Explica las ideas principales con claridad."}
            let snippets=context.select(question)
            let answer=try? await ReadingContext.explain(question,from:snippets)
            try check(key)
            try await access.revalidate(p)
            try check(key)
            guard let result=answer?.trimmingCharacters(in:.whitespacesAndNewlines),MemoryPrivacy.safeContent(result) else {throw TabProblem.localModel}
            output=result;done.append("Respuesta local · \(snippets.count) fragmentos")
        default:throw TabProblem.blocked
        }
    }
}


@MainActor extension ChromeSession {
    func restoreAndResume() {
        guard needsRestore,phase == .stopped,retry,!verifying,page != nil,!preview else {return}
        restoreApproved=true
        launch()
    }
    func editSource(_ scope:Inquiry.Scope) {
        guard !isBusy,!preview,phase == .review,isInquiry else {return}
        let topic=editTopic,format=editFormat,links=exploreLinks
        review(Inquiry(topic:topic,scope:scope,format:format).request)
        exploreLinks=links
    }
    func chooseNotes() {
        guard !isBusy,!preview,phase == .review,request.inquiry?.scope.needsFolder==true else {return}
        let panel=NSOpenPanel()
        panel.canChooseDirectories=true;panel.canChooseFiles=false;panel.allowsMultipleSelection=false
        panel.message="Elige una carpeta de apuntes. Solo buscaré dentro de ella, incluidas sus subcarpetas."
        panel.prompt="Elegir carpeta"
        if panel.runModal() == .OK,let url=panel.url {setNotes(url)}
    }
    func setNotes(_ url:URL) {
        guard phase == .review,!isBusy,!preview,request.inquiry?.scope.needsFolder==true else {return}
        notesFolder=LocalDocuments.validatedRoot(url)
        notice=notesFolder==nil ? "Elige una carpeta local concreta de apuntes." : ""
    }
    func chooseFile(_ candidate:InquiryFile) {
        guard phase == .choose,!preview,let valid=fileChoices.first(where:{$0.id==candidate.id}),
              valid.root==notesFolder,request.inquiry?.scope.needsFolder==true else {return}
        fileChoices=[];selectedFile=valid;launch()
    }
    func changeGoal() {
        guard !isBusy,!preview,let goal=request.inquiry else {return}
        let links=exploreLinks
        review(goal.request)
        exploreLinks=links
    }
    private func answer(_ goal:Inquiry,with found:[Evidence],source:TabPage?,file:InquiryFile?,key:UUID) async throws {
        try check(key)
        guard !found.isEmpty else {throw TabProblem.empty}
        let draft=try await InquiryAnswer.compose(goal,evidence:found,generate:generator,
            check:{try self.check(key)},progress:{self.activity=$0})
        try check(key)
        // Do not publish a result against text that changed while the model was running.
        if let source {
            try await access.revalidate(source)
            let current=try await access.read(source.handle)
            try check(key)
            guard CFEqual(current.area,source.area),
                  TopicMatcher(goal.topic).evidence(current)==found else {throw InquiryIssue.changed}
            page=current
        } else if let file {
            guard file.root==notesFolder,file.verified else {throw InquiryIssue.changed}
            fromFile=file
        } else {throw InquiryIssue.invalid}
        try check(key)
        evidence=found;resultKind=draft;output=draft.text
        trace.append(.init(draft.generated ? "Respuesta local preparada" : "Fragmentos recuperados",
                      draft.generated ? "Las referencias apuntan a los fragmentos mostrados. Comprueba los detalles con la fuente." :
                      (draft.degraded ? "El modelo no devolvió referencias válidas. Te muestro el texto original." : "Texto de la fuente elegida.")))
    }
    private func searchNotes(_ goal:Inquiry,key:UUID) async throws {
        try check(key)
        guard goal.scope.needsFolder,let folder=notesFolder else {throw InquiryIssue.invalid}
        if !didSearchFiles {
            activity="Revisando nombres y contenido en la carpeta elegida…"
            let worker=Task.detached(priority:.userInitiated){NotesSurvey.scan(folder,goal:goal)}
            let result=await withTaskCancellationHandler(operation:{await worker.value},onCancel:{worker.cancel()})
            try check(key)
            didSearchFiles=true
            trace.append(.init("Busqué en «"+folder.lastPathComponent+"»",result.summary))
            if let error=result.problem {throw InquiryIssue.absent(error)}
            guard !result.candidates.isEmpty else {
                throw InquiryIssue.absent("No encontré suficientes fragmentos sobre «\(goal.topic)» en los archivos revisados. Prueba otro término o una carpeta más concreta.")
            }
            if result.candidates.count>1 {
                fileChoices=result.candidates
                throw InquiryIssue.choice
            }
            selectedFile=result.candidates[0]
        }
        guard let file=selectedFile,file.root==folder,file.verified else {throw InquiryIssue.changed}
        trace.append(.init(file.candidate.name,"\(file.matches.count) fragmentos relacionados con el tema."))
        try await answer(goal,with:file.matches,source:nil,file:file,key:key)
    }
    private func advance(_ item:TabControl,on origin:TabPage,reason:String,key:UUID) async throws {
        try check(key)
        guard allowedNavigation,path.permitted(item,on:origin) else {throw TabProblem.blocked}
        let automatic=pinned==nil && pending==nil
        if pending==nil {
            let fresh=try await access.read(origin.handle)
            try check(key)
            guard CFEqual(origin.area,fresh.area),let live=fresh.controls.first(where:{$0.same(as:item)}),
                  path.permitted(live,on:fresh),let goal=request.inquiry else {throw InquiryIssue.changed}
            if pinned==nil {
                guard case .open(let still,_) = path.next(goal,on:fresh,mayNavigate:true),still.same(as:live) else {throw InquiryIssue.changed}
            }
            page=fresh;pinned=live
        }
        guard let p=page else {throw TabProblem.unavailable}
        let step:TabInstruction = item.isLink ? .follow(item.label) : .expand(item.label)
        do {try await navigate(step,from:p,key:key)}
        catch {
            // On resume an automatic choice must pass the complete policy again.
            if automatic && pending==nil {pinned=nil}
            throw error
        }
        try check(key)
        guard let newPage=page,newPage.handle.sameTab(as:origin.handle) else {throw TabProblem.switched}
        path.record(item,from:origin,to:newPage)
        trace.append(.init((item.isLink ? "Seguí «" : "Desplegué «")+item.label+"»",reason + (item.isLink ? " Destino comprobado." : " Apertura comprobada.")))
    }
    private func investigate(_ goal:Inquiry,key:UUID) async throws {
        guard Inquiry.topicFrom(goal.topic) != nil else {throw InquiryIssue.invalid}
        if goal.scope == .notes || didSearchFiles {try await searchNotes(goal,key:key);return}
        if page==nil {
            try await initial(key)
            try check(key)
            if let page {trace.append(.init("Leí la pestaña"+(page.handle.minimized ? " minimizada":""),page.source))}
        }
        var refreshed=false
        while let p=page {
            try check(key)
            if let pending {
                activity="Comprobando la acción ya enviada…"
                try await advance(pending.item,on:pending.before,reason:"Verifiqué la acción pendiente sin volver a pulsar.",key:key)
                refreshed=false;continue
            }
            try await access.revalidate(p)
            try check(key)
            if let pinned {
                try await advance(pinned,on:p,reason:"Continué con el control elegido.",key:key)
                refreshed=false;continue
            }
            activity="Comprobando qué información hay sobre «\(goal.topic)»…"
            switch path.next(goal,on:p,mayNavigate:allowedNavigation) {
            case .use(let found):
                trace.append(.init("Encontré texto sobre «"+goal.topic+"»","\(found.count) fragmentos útiles. Ya no necesito navegar."))
                try await answer(goal,with:found,source:p,file:nil,key:key)
                return
            case .ask(let offered,let why):
                choices=offered
                trace.append(.init("Necesito que elijas",why))
                throw TabProblem.ambiguous
            case .open(let item,let why):
                try await advance(item,on:p,reason:why,key:key)
                refreshed=false
            case .stop(let reason):
                if !refreshed {
                    refreshed=true
                    activity="Volviendo a leer por si el contenido llegó tarde…"
                    try await Task.sleep(for:.milliseconds(500))
                    let fresh=try await access.read(p.handle)
                    try check(key)
                    guard CFEqual(p.area,fresh.area) else {throw InquiryIssue.changed}
                    page=fresh
                    continue
                }
                trace.append(.init("Terminé de revisar Chrome",reason))
                guard goal.scope == .combined else {throw InquiryIssue.absent(reason)}
                try await searchNotes(goal,key:key)
                return
            }
        }
        throw TabProblem.closed
    }
}
