import SwiftUI
import AppKit

// Reproducible snapshots of our own views. This never captures the user's display.
@MainActor enum DesignPreview {
    static func render<V:View>(_ view:V,_ width:Int,_ height:Int,_ name:String,in directory:URL) throws {
        let rect = CGRect(x:0,y:0,width:width,height:height)
        let root = view.frame(width:rect.width,height:rect.height).environment(\.colorScheme,.dark)
        let host = NSHostingView(rootView:root)
        let window = NSWindow(contentRect:rect,styleMask:[.borderless],backing:.buffered,defer:false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named:.darkAqua)
        window.setFrameOrigin(NSPoint(x:-10000,y:-10000))
        window.contentView = host
        host.frame = rect
        window.orderFrontRegardless()
        defer { window.orderOut(nil); window.close() }
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until:Date().addingTimeInterval(0.35))
        host.layoutSubtreeIfNeeded()
        guard let rep = host.bitmapImageRepForCachingDisplay(in:rect) else { throw CocoaError(.fileWriteUnknown) }
        host.cacheDisplay(in:rect,to:rep)
        guard let data = rep.representation(using:.png,properties:[:]), data.count > 9000 else { throw CocoaError(.fileWriteUnknown) }
        try data.write(to:directory.appendingPathComponent(name+".png"),options:.atomic)
        print(name,rep.pixelsWide,rep.pixelsHigh,data.count)
    }

    static func keyboard() -> Bool {
        _ = NSApplication.shared.setActivationPolicy(.prohibited)
        let a = Assistant(memoryDisk:MemoryDisk(file:FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+".json")))
        a.audioEnabled = false
        a.draft = "Abre Classroom"
        let rect = CGRect(x:0,y:0,width:940,height:640)
        let host = NSHostingView(rootView:ContentView(assistant:a,preview:true).frame(width:rect.width,height:rect.height))
        let window = NSWindow(contentRect:rect,styleMask:[.titled,.fullSizeContentView],backing:.buffered,defer:false)
        window.isReleasedWhenClosed = false
        window.setFrameOrigin(NSPoint(x:-10000,y:-10000))
        window.contentView = host
        host.frame = rect
        window.orderFrontRegardless()
        defer { window.orderOut(nil); window.close() }
        host.layoutSubtreeIfNeeded()
        window.makeKey()
        RunLoop.main.run(until:Date().addingTimeInterval(0.45))
        print("Own window responder",String(describing:window.firstResponder.map { type(of:$0) }))
        guard let event = NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:[],timestamp:ProcessInfo.processInfo.systemUptime,
                                        windowNumber:window.windowNumber,context:nil,characters:"\r",charactersIgnoringModifiers:"\r",isARepeat:false,keyCode:36) else { return false }
        // Direct delivery to this private diagnostic window. Never post a system event.
        window.sendEvent(event)
        RunLoop.main.run(until:Date().addingTimeInterval(0.25))
        let ok = a.messages.filter(\.user).count == 1 && a.pending.map(\.key) == ["classroom"] && a.draft.isEmpty
        print("Return prepared exactly one approval",ok,"draft length",a.draft.count)
        a.cancelPlan()
        return ok
    }

    static func export(_ directory:URL) throws {
        _ = NSApplication.shared.setActivationPolicy(.prohibited)
        try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
        let disk = MemoryDisk(file:directory.appendingPathComponent(UUID().uuidString+".json"))
        let a = Assistant(memoryDisk:disk)
        a.brain = .advanced; a.gptConnected = true
        try render(ContentView(assistant:a,preview:true),1120,760,"inicio",in:directory)
        a.brain = .local
        try render(ContentView(assistant:a,preview:true),900,620,"compacta",in:directory)
        a.audioEnabled = false
        a.openShortcut("Classroom")
        guard a.signal == .approval, a.pending.map(\.key) == ["classroom"] else { throw CocoaError(.fileReadCorruptFile) }
        try render(ContentView(assistant:a,preview:true),1000,690,"accion",in:directory)
        a.cancelPlan(); a.clear()
        a.send(Starter.study.example)
        guard a.showWorkflow, let plan = a.goalPlan, let request = a.workflowRequest else { throw CocoaError(.fileReadCorruptFile) }
        a.showWorkflow = false
        try render(WorkflowSheet(assistant:a,request:request,goal:plan),710,640,"plan",in:directory)
        a.finishWorkflow()
        a.clear()
        a.send(ExecutionTests.demo)
        guard a.showWorkflow,let web = a.goalPlan,let chain = a.workflowRequest else { throw CocoaError(.fileReadCorruptFile) }
        a.showWorkflow = false
        try render(WorkflowSheet(assistant:a,request:chain,goal:web),710,640,"lectura",in:directory)
        a.finishWorkflow()
        a.clear()
        a.send("Solo puedo estudiar 30 minutos de química, abre Classroom y prepara una sesión de estudio")
        guard a.showWorkflow,let study = a.workflowRequest else { throw CocoaError(.fileReadCorruptFile) }
        a.showWorkflow = false
        try render(WorkflowSheet(assistant:a,request:study,goal:a.goalPlan),710,640,"sesion",in:directory)
        try render(ChromeSheet(assistant:a,request:.demo),730,606,"chrome",in:directory)
        try render(ChromeSheet(assistant:a,request:.demo,preview:ChromeTests.preview()),730,606,"chrome-result",in:directory)
        try render(ChromeSheet(assistant:a,request:Inquiry.demo.request),730,606,"objetivo",in:directory)
        try render(ChromeSheet(assistant:a,request:Inquiry.demo.request,preview:ChromeTests.preview()),730,606,"respuesta",in:directory)
        print("Native views rendered")
    }
}

// The checks only prepare, cancel and inspect models. Nothing is opened or submitted.
@MainActor enum DesignChecks {
    static func run() -> [Bool] {
        let disk = MemoryDisk(file:FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+".json"))
        func make() -> Assistant {
            let a = Assistant(memoryDisk:disk)
            a.audioEnabled = false
            return a
        }
        let a = make()
        var tests = [a.signal == .idle,a.canOpenTool]
        a.checkingConnection = true
        tests.append(a.signal == .checking)
        a.checkingConnection = false
        a.listening = true
        tests += [a.signal == .listening,!a.canOpenTool]
        a.listening = false; a.busy = true
        tests += [a.signal == .processing,!a.canOpenTool]
        a.busy = false; a.error = "Aviso"
        tests.append(a.signal == .problem)
        a.error = ""
        for (label,key) in [("Classroom","classroom"),("portal","portal"),("Notion","notion"),("Descargas","downloads")] {
            a.openShortcut(label)
            a.openShortcut(label)
            a.openTool(.memory)
            tests += [a.pending.map(\.key) == [key] && a.signal == .approval, !a.canOpenTool && !a.showMemory]
            a.cancelPlan()
        }
        a.draft = "borrador"
        a.openShortcut("Classroom")
        tests += [a.pending.isEmpty,a.draft == "borrador"]
        for tool in DeskTool.allCases {
            let state = make()
            state.draft = "sin enviar"
            state.openTool(tool,minutes:35)
            let panels = [state.showAgenda,state.showStudyPlanner,state.showDocuments,state.showWeb,state.showChrome,state.showControl,state.showVision,state.showMemory]
            tests += [panels.filter { $0 }.count == 1 && panels[DeskTool.allCases.firstIndex(of:tool)!],
                      state.draft == "sin enviar" && !state.canOpenTool && state.messages.count == 1]
            if tool == .study { tests.append(state.timedStudy?.minutes == 35) }
        }
        for item in Starter.allCases {
            let state = make()
            state.send(item.example)
            switch item {
            case .study: tests.append(state.showWorkflow && state.goalPlan?.focus?.minutes == 60 &&
                                      state.goalPlan?.actions.map(\.key) == ["classroom"])
            case .files: tests.append(state.showDocuments && state.documentRequest?.query == "magnetismo")
            case .agenda: tests.append(state.showAgenda && state.agendaPeriod == .week)
            }
            tests.append(!state.busy && state.pending.isEmpty)
        }
        let symbols = DeskTool.allCases.map(\.symbol) + ["list.bullet.clipboard","lock","square.and.pencil","cpu","mic.fill","arrow.up.left","person.2.fill","person.3.fill","arrow.down.circle.fill","graduationcap.fill","square.grid.2x2.fill","sidebar.left","chevron.up.chevron.down"]
        tests.append(symbols.allSatisfy { NSImage(systemSymbolName:$0,accessibilityDescription:nil) != nil })
        return tests
    }
}
