import AppKit
import ApplicationServices

enum TabProblem:Error,Equatable,LocalizedError {
    case minimized, permission, closed, switched, different, unavailable, blocked, busy, incomplete, unconfirmed, focus, ambiguous, expired, missing, empty, localModel, newTab
    var errorDescription:String? {
        switch self {
        case .minimized:return "Puedo leer la ventana minimizada, pero para pulsar un control tiene que estar visible. Mantén seleccionada la misma pestaña y pulsa «Restaurar y seguir»."
        case .permission:return "Activa Accesibilidad para Jarvis en Ajustes del Sistema. Vuelve aquí y comprueba el permiso."
        case .closed:return "Ya no encuentro esa ventana de Chrome. Vuelve a elegirla."
        case .switched:return "La pestaña seleccionada ha cambiado. He detenido el plan para evitar actuar en otra."
        case .different:return "La página ha cambiado o el destino es distinto del esperado. Revisa la pestaña y prepara un nuevo plan."
        case .unavailable:return "Chrome aún no muestra una página legible. Espera a que termine de cargar, deja la pestaña seleccionada y vuelve a comprobar."
        case .blocked:return "El control no es un enlace permitido ni un botón desplegable disponible. Revísalo tú en Chrome."
        case .busy:return "Chrome sigue cargando. Puedo comprobar el resultado otra vez."
        case .incomplete:return "La lectura está incompleta. Revisa los controles detectados antes de elegir."
        case .unconfirmed:return "No pude verificar el resultado en esa pestaña. Puedes volver a comprobarlo sin repetir la pulsación."
        case .focus:return "Chrome no tiene el foco en el control esperado. He detenido la acción antes de enviar ninguna tecla."
        case .ambiguous:return "Hay más de una coincidencia o el nombre es aproximado. Comprueba el destino antes de continuar."
        case .expired:return "Han pasado 15 minutos. Vuelve a revisar la pestaña."
        case .missing:return "No encuentro ese elemento en la lectura. Puedes revisar los controles o actualizar la página en Chrome."
        case .empty:return "La pestaña no ofrece texto accesible suficiente para esta consulta."
        case .localModel:return "El modelo local no pudo responder. Conservé la lectura para que puedas reintentarlo."
        case .newTab:return "No puedo identificar la nueva pestaña de forma inequívoca. Deja abierta la página de destino y vuelve a comprobar."
        }
    }
}

struct TabHandle:Identifiable,@unchecked Sendable {
    let id = UUID()
    let pid:pid_t
    let window:AXUIElement
    let tab:AXUIElement
    let url:URL
    let title:String
    var minimized=false
    var label:String { (minimized ? "Minimizada · " : "") + ChromeGuard.display(url) + "  ·  " + title }
    func sameTab(as other:Self)->Bool {
        other.pid == pid && CFEqual(window,other.window) && CFEqual(tab,other.tab)
    }
}

struct TabControl:Identifiable,@unchecked Sendable {
    let id = UUID()
    let element:AXUIElement
    let label:String
    let link:URL?
    let isLink:Bool
    let expanded:Bool?
    let permitted:Bool
    func same(as other:Self)->Bool {
        CFEqual(element,other.element) && label == other.label && link == other.link &&
        isLink == other.isLink && expanded == other.expanded && permitted == other.permitted
    }
    var explanation:String {
        if !permitted {return "Solo lectura"}
        if let link {return ChromeSample.contains(link) ? ChromeGuard.display(link) : link.absoluteString}
        return expanded == true ? "Ya está desplegado" : "Desplegar"
    }
}

struct TabPage:@unchecked Sendable {
    let handle:TabHandle
    let area:AXUIElement
    let snapshot:BrowserSnapshot
    let controls:[TabControl]
    var url:URL {snapshot.url}
    var source:String {ChromeGuard.display(url)+" · "+snapshot.title}
    var safeLinks:[TabControl] {controls.filter { $0.permitted && $0.isLink }}
    func matches(_ step:TabInstruction)->[TabControl] {
        guard let q = step.target else {return []}
        let options = controls.filter { item in
            switch step {
            case .expand:return !item.isLink
            case .follow:return item.isLink
            case .activate:return true
            default:return false
            }
        }
        let exact = options.filter{ ChromeGuard.key($0.label) == ChromeGuard.key(q) }
        if !exact.isEmpty {return exact}
        return options.filter{DocumentTerms.matches(q,text:$0.label)}
    }
    func resolved(_ step:TabInstruction)->TabControl? {
        let options = matches(step)
        guard !snapshot.partial,let q = step.target,let first = options.first,first.permitted,
              ChromeGuard.key(first.label) == ChromeGuard.key(q) else {return nil}
        // Navigation and footer can point to the exact same document.
        if options.count > 1 {
            guard first.isLink,let url=first.link,options.allSatisfy({ $0.isLink && $0.permitted && $0.link==url }) else {return nil}
        }
        return first
    }
}

// Keep cross-process AX calls off the main thread. Only the selected document
// is traversed, never other tabs, embedded web views or editable subtrees.
actor ChromeAccess {
    static let bundleID = "com.google.Chrome"
    private let limitPID:pid_t?
    init(limitPID:pid_t? = nil) {self.limitPID = limitPID}
    private func attr(_ x:AXUIElement,_ name:String)->CFTypeRef? {AXControls.value(x,name)}
    private func string(_ x:AXUIElement,_ name:String)->String {AXControls.string(x,name)}
    private func flag(_ x:AXUIElement,_ name:String)->Bool {attr(x,name) as? Bool == true}
    private func children(_ x:AXUIElement)->[AXUIElement] {attr(x,"AXChildren") as? [AXUIElement] ?? []}
    private func url(_ x:AXUIElement)->URL? {
        if let u = attr(x,"AXURL") as? URL {return u}
        return URL(string:string(x,"AXURL"))
    }
    private func document(_ window:AXUIElement)->URL? {
        let s = string(window,"AXDocument")
        return s.isEmpty ? nil : URL(string:s)
    }
    private func application(_ pid:pid_t)throws->AXUIElement {
        guard AXIsProcessTrusted() else {throw TabProblem.permission}
        guard (limitPID == nil || limitPID == pid),let target=NSRunningApplication(processIdentifier:pid),
              !target.isTerminated,target.bundleIdentifier == Self.bundleID else {throw TabProblem.closed}
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app,0.55)
        return app
    }
    // Chrome can expose an AXGroup as AXWindow and repeat the same tab along
    // multiple accessibility paths. Verify actual ancestry and native identity.
    private func belongs(_ element:AXUIElement,to window:AXUIElement)->Bool {
        var node:AXUIElement?=element
        for _ in 0..<42 {
            guard let x=node else {return false}
            if CFEqual(x,window) {return true}
            if string(x,"AXRole")=="AXWindow" {return false}
            guard let parent=attr(x,"AXParent"),CFGetTypeID(parent)==AXUIElementGetTypeID() else {return false}
            node=(parent as! AXUIElement)
        }
        return false
    }
    private func current(_ h:TabHandle)throws->URL {
        try Task.checkCancellation()
        let root = try application(h.pid)
        guard (attr(root,"AXWindows") as? [AXUIElement] ?? []).contains(where:{CFEqual($0,h.window)}) else {throw TabProblem.closed}
        guard flag(h.tab,"AXSelected"),belongs(h.tab,to:h.window) else {throw TabProblem.switched}
        guard let value=document(h.window) else {throw TabProblem.busy}
        return value
    }
    private struct Tree {
        var areas:[AXUIElement] = []
        var tabs:[AXUIElement] = []
        var budget = 1400
        var visited:Set<AXUIElement> = []
    }
    private func shell(_ el:AXUIElement,_ d:Int,_ tree:inout Tree) {
        guard !Task.isCancelled,tree.budget>0,d<28 else {return}
        guard tree.visited.insert(el).inserted else {return}
        tree.budget-=1
        switch string(el,"AXRole") {
        case "AXWebArea":tree.areas.append(el)
        case "AXRadioButton":
            if string(el,"AXSubrole") == "AXTabButton",flag(el,"AXSelected") {tree.tabs.append(el)}
        case "AXWindow","AXGroup","AXTabGroup","AXScrollArea","AXSplitGroup","AXList","AXUnknown":
            for y in children(el) where tree.budget>0 {shell(y,d+1,&tree)}
        default:break
        }
    }
    private func structure(_ window:AXUIElement)throws->Tree {
        var tree = Tree()
        shell(window,0,&tree)
        try Task.checkCancellation()
        guard tree.budget>0,tree.tabs.count==1 else {throw TabProblem.unavailable}
        return tree
    }
    func windows(matching requested:URL? = nil,only process:pid_t? = nil)throws->[TabHandle] {
        guard AXIsProcessTrusted() else {throw TabProblem.permission}
        var choices:[TabHandle] = []
        for program in NSRunningApplication.runningApplications(withBundleIdentifier:Self.bundleID)
            where !program.isTerminated && (limitPID == nil || program.processIdentifier == limitPID)
                && (process == nil || program.processIdentifier == process) {
            let pid = program.processIdentifier
            guard let app = try? application(pid) else {continue}
            // Reading a role asks Chrome to populate the native accessibility tree.
            _ = attr(app,"AXRole")
            _ = attr(app,"AXFocusedWindow")
            for w in (attr(app,"AXWindows") as? [AXUIElement] ?? []).prefix(32) {
                try Task.checkCancellation()
                guard string(w,"AXSubrole") == "AXStandardWindow",
                      let address = document(w),ChromeGuard.readable(address),
                      requested.map({WebURLPolicy.documentIdentity($0)==WebURLPolicy.documentIdentity(address)}) ?? true,
                      let tree=try? structure(w), let active=tree.tabs.first else {continue}
                let name = string(w,"AXTitle").replacingOccurrences(of:" - Google Chrome",with:"")
                let h = TabHandle(pid:pid,window:w,tab:active,url:address,
                                  title:MemoryPrivacy.safeContent(name) ? String(name.prefix(115)) : "Pestaña",minimized:flag(w,"AXMinimized"))
                if (try? current(h)) == address {choices.append(h)}
            }
        }
        return choices
    }
    func waitForNew(_ address:URL,excluding previous:[TabHandle],pid:pid_t?) async throws->TabHandle {
        let end=ContinuousClock.now.advanced(by:.seconds(17))
        repeat {
            try Task.checkCancellation()
            let possible = try windows(matching:address,only:pid).filter { h in
                (pid == nil || h.pid == pid) && !previous.contains(where:{h.sameTab(as:$0)})
            }
            if possible.count == 1,let first = possible.first {return first}
            if possible.count>1 {throw TabProblem.newTab}
            try await Task.sleep(for:.milliseconds(260))
        } while ContinuousClock.now<end
        throw TabProblem.newTab
    }
    private func area(_ h:TabHandle,_ expected:URL)throws->AXUIElement {
        guard try current(h)==expected else {throw TabProblem.different}
        let tree = try structure(h.window)
        guard let active=tree.tabs.first,CFEqual(h.tab,active) else {throw TabProblem.switched}
        guard tree.areas.count==1,let page=tree.areas.first,url(page)==expected,
              flag(page,"AXLoaded"), !flag(page,"AXElementBusy") else {throw TabProblem.busy}
        return page
    }
    private func control(_ el:AXUIElement,on origin:URL)->TabControl? {
        let role=string(el,"AXRole")
        guard role=="AXLink" || role=="AXButton" || role=="AXDisclosureTriangle" else {return nil}
        var name=string(el,"AXTitle")
        if name.isEmpty {name=string(el,"AXDescription")}
        name=name.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !name.isEmpty,MemoryPrivacy.safeContent(name),name.count<=240 else {return nil}
        let isLink=role=="AXLink"
        let target = isLink ? url(el) : nil
        var expanded:Bool?
        if !isLink {
            var names:CFArray?
            if AXUIElementCopyAttributeNames(el,&names) == .success,
               (names as? [String])?.contains("AXExpanded") == true {expanded=attr(el,"AXExpanded") as? Bool}
        }
        let allowed = flag(el,"AXEnabled") && ChromeGuard.label(name) &&
            (isLink ? (target.map{ChromeGuard.mayFollow(origin,$0) && (ChromeSample.contains($0) || WebURLPolicy.linkAllowed(name,url:$0))} ?? false) : expanded != nil)
        return .init(element:el,label:name,link:target,isLink:isLink,expanded:expanded,permitted:allowed)
    }
    private struct Content {
        var controls:[TabControl]=[]
        var headings:[String]=[]
        var lines:[String]=[]
        var count=0
        var remaining=1550
        var partial=false
        let deadline=ContinuousClock.now.advanced(by:.seconds(8))
        mutating func add(_ raw:String) {
            let text=raw.trimmingCharacters(in:.whitespacesAndNewlines)
            guard !text.isEmpty,text != lines.last else {return}
            guard text.count<=12000, count+text.count<=48000 else {partial=true;return}
            guard MemoryPrivacy.safeContent(text) else {return}
            lines.append(text);count+=text.count
        }
    }
    private func visit(_ x:AXUIElement,_ d:Int,_ origin:URL,_ data:inout Content) throws {
        try Task.checkCancellation()
        guard data.remaining>0, d<40,ContinuousClock.now<data.deadline else {data.partial=true;return}
        data.remaining-=1
        let role=string(x,"AXRole")
        switch role {
        case "AXLink","AXButton","AXDisclosureTriangle":
            if let item=control(x,on:origin) {
                data.controls.append(item)
                if item.isLink {data.add(item.label)}
            }
            return
        case "AXStaticText":
            if !flag(x,"AXEditable") {data.add(string(x,"AXValue"))}
            return
        case "AXHeading":
            let label=string(x,"AXTitle")
            if MemoryPrivacy.safeContent(label) {data.headings.append(String(label.prefix(180)))}
        case "AXWebArea","AXTextField","AXTextArea","AXComboBox","AXSearchField","AXCheckBox","AXRadioButton","AXPopUpButton","AXMenu","AXToolbar","AXPasswordField","AXSlider","AXListBox":return
        case "":data.partial=true;return
        default:break
        }
        if flag(x,"AXEditable") || string(x,"AXSubrole").has(#"(?i)secure|password|iframe|editable|textentry"#) {return}
        for child in children(x) {
            guard data.remaining>0,ContinuousClock.now<data.deadline else {data.partial=true;break}
            try visit(child,d+1,origin,&data)
        }
    }
    private func inspect(_ h:TabHandle,expected:URL)throws->TabPage {
        guard ChromeGuard.readable(expected) else {throw TabProblem.blocked}
        let page=try area(h,expected)
        var data=Content()
        for child in children(page) {
            try visit(child,1,expected,&data)
            if data.remaining<=0 {data.partial=true;break}
        }
        guard !data.lines.isEmpty || !data.controls.isEmpty else {throw TabProblem.unavailable}
        let final=try area(h,expected)
        guard CFEqual(page,final) else {throw TabProblem.different}
        let raw=string(page,"AXTitle")
        let title=MemoryPrivacy.safeContent(raw) ? String(raw.prefix(180)) : ChromeGuard.display(expected)
        let ref = TabHandle(pid:h.pid,window:h.window,tab:h.tab,url:expected,title:title,minimized:flag(h.window,"AXMinimized"))
        let links=data.controls.compactMap { item -> BrowserLink? in
            guard item.permitted,let link=item.link else {return nil};return BrowserLink(title:item.label,url:link)
        }
        let snapshot=BrowserSnapshot(url:expected,title:title,text:data.lines.joined(separator:"\n"),headings:data.headings,
                                     links:links,partial:data.partial,loadedAt:Date())
        return .init(handle:ref,area:page,snapshot:snapshot,controls:data.controls)
    }
    func read(_ h:TabHandle,wait:Double = 4) async throws->TabPage {
        let deadline=ContinuousClock.now.advanced(by:.seconds(wait))
        repeat {
            try Task.checkCancellation()
            do {return try inspect(h,expected:h.url)}
            catch TabProblem.busy {} catch TabProblem.unavailable {}
            try await Task.sleep(for:.milliseconds(260))
        } while ContinuousClock.now<deadline
        throw TabProblem.unavailable
    }
    func revalidate(_ page:TabPage)throws {
        guard CFEqual(try area(page.handle,page.url),page.area) else {throw TabProblem.different}
    }
    // Only called by the explicit “Restaurar y seguir” button. A different
    // document, tab or window invalidates the plan before any further dispatch.
    func restore(_ page:TabPage) async throws {
        try revalidate(page)
        let handle=page.handle
        if flag(handle.window,"AXMinimized") {
            try Task.checkCancellation()
            guard AXControls.settable(handle.window,"AXMinimized"),
                  AXUIElementSetAttributeValue(handle.window,"AXMinimized" as CFString,kCFBooleanFalse) == .success else {throw TabProblem.minimized}
            for _ in 0..<18 {
                try await Task.sleep(for:.milliseconds(90))
                if !flag(handle.window,"AXMinimized") {break}
            }
        }
        try requireVisible(handle)
        try revalidate(page)
    }
    private func requireVisible(_ handle:TabHandle)throws {
        // A missing AXMinimized value does not grant permission to interact.
        guard (attr(handle.window,"AXMinimized") as? Bool)==false else {throw TabProblem.minimized}
    }
    private func check(_ item:TabControl,_ page:TabPage)throws {
        try requireVisible(page.handle)
        try revalidate(page)
        guard item.permitted,item.expanded != true,
              page.controls.contains(where:{$0.id == item.id}),
              let live=control(item.element,on:page.url),item.same(as:live) else {throw TabProblem.different}
        var parent:CFTypeRef?=item.element
        for _ in 0..<42 {
            guard let node=parent,CFGetTypeID(node)==AXUIElementGetTypeID() else {break}
            if CFEqual(node,page.area) {try requireVisible(page.handle);return}
            parent=attr(node as! AXUIElement,"AXParent")
        }
        throw TabProblem.different
    }
    @MainActor private static func bringForward(_ pid:pid_t)throws {
        guard let app=NSRunningApplication(processIdentifier:pid),app.bundleIdentifier==bundleID else {throw TabProblem.closed}
        if app.isActive {return}
        guard NSApp.isActive,app.activate(options:[]) else {throw TabProblem.focus}
    }
    private func focused(_ h:TabHandle,_ item:TabControl)throws->Bool {
        try requireVisible(h)
        let root=try application(h.pid)
        guard let actual=attr(root,"AXFocusedUIElement"),let win=attr(root,"AXFocusedWindow"),CFGetTypeID(win)==AXUIElementGetTypeID() else {return false}
        return CFEqual(actual,item.element) && flag(item.element,"AXFocused") && belongs(win as! AXUIElement,to:h.window)
            && NSRunningApplication(processIdentifier:h.pid)?.isActive == true
    }
    // A successful platform return only means dispatched. The caller must observe
    // the expected postcondition and must not send a second activation to recover.
    func dispatch(_ item:TabControl,from page:TabPage) async throws->String {
        let h=page.handle
        try check(item,page)
        let actions=AXControls.actions(item.element)
        if actions.contains("AXPress") {
            try Task.checkCancellation()
            let code=AXUIElementPerformAction(item.element,"AXPress" as CFString)
            return code == .success ? "Pulsación accesible" : "Pulsación sin acuse de recibo"
        }
        try await Self.bringForward(h.pid)
        try check(item,page)
        let root=try application(h.pid)
        if let w=attr(root,"AXFocusedWindow"),CFGetTypeID(w)==AXUIElementGetTypeID(),!belongs(w as! AXUIElement,to:h.window) {
            guard AXUIElementPerformAction(h.window,"AXRaise" as CFString) == .success else {throw TabProblem.focus}
        }
        try Task.checkCancellation()
        guard AXControls.settable(item.element,"AXFocused"),
              AXUIElementSetAttributeValue(item.element,"AXFocused" as CFString,kCFBooleanTrue) == .success else {throw TabProblem.focus}
        for _ in 0..<12 {
            if try focused(h,item) {break}
            try await Task.sleep(for:.milliseconds(80))
        }
        try check(item,page)
        let key:CGKeyCode=item.isLink ? 36 : 49
        guard let down=CGEvent(keyboardEventSource:nil,virtualKey:key,keyDown:true),
              let up=CGEvent(keyboardEventSource:nil,virtualKey:key,keyDown:false),try focused(h,item)
        else {throw TabProblem.focus}
        down.flags=[];up.flags=[]
        try requireVisible(h)
        try Task.checkCancellation()
        down.postToPid(h.pid);up.postToPid(h.pid)
        return item.isLink ? "Intro en el enlace enfocado" : "Espacio en el botón enfocado"
    }
    func verify(_ item:TabControl,after page:TabPage,timeout:Double = 13) async throws->TabPage {
        let end=ContinuousClock.now.advanced(by:.seconds(timeout))
        var seenTarget=false
        repeat {
            try Task.checkCancellation()
            do {
                let currentURL=try current(page.handle)
                if let target=item.link {
                    if currentURL==target {
                        seenTarget=true
                        let next=try inspect(page.handle,expected:target)
                        guard next.handle.sameTab(as:page.handle) else {throw TabProblem.switched}
                        return next
                    }
                    if currentURL != page.url || seenTarget {throw TabProblem.different}
                } else {
                    guard currentURL==page.url else {throw TabProblem.different}
                    try revalidate(page)
                    if let updated=control(item.element,on:page.url),updated.label == item.label,updated.expanded == true {
                        try await Task.sleep(for:.milliseconds(140))
                        let next=try inspect(page.handle,expected:page.url)
                        guard CFEqual(next.area,page.area), next.controls.contains(where:{$0.same(as:updated)}) else {throw TabProblem.different}
                        return next
                    }
                }
            } catch TabProblem.busy {} catch TabProblem.unavailable {}
            try await Task.sleep(for:.milliseconds(210))
        } while ContinuousClock.now<end
        throw TabProblem.unconfirmed
    }
}

