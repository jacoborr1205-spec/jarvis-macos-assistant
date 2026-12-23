import SwiftUI
import AppKit

@MainActor struct ContentView: View {
    @StateObject private var assistant:Assistant
    @State private var sidebar = true
    @FocusState private var inputFocused:Bool
    @Environment(\.accessibilityReduceMotion) private var reduce
    private let preview:Bool

    init(assistant:Assistant? = nil,preview:Bool = false) {
        _assistant = StateObject(wrappedValue:assistant ?? Assistant())
        self.preview = preview
    }
    private var home:Bool {
        assistant.messages.count <= 1 && assistant.pending.isEmpty && assistant.proposedIntent == nil &&
        !assistant.busy && assistant.studyTimer == nil
    }
    var body: some View {
        GeometryReader { geo in
            let compact = geo.size.height < 705
            HStack(spacing:0) {
                if sidebar {
                    DeskSidebar(assistant:assistant,compact:compact,newChat:clear)
                        .frame(width:226).transition(.move(edge:.leading))
                    Rectangle().fill(line).frame(width:1)
                }
                VStack(spacing:0) {
                    toolbar
                    VStack(spacing:0) {
                        if home {
                            WelcomeView(signal:assistant.signal,canInsert:canInsert,choose:choose)
                        } else {
                            Conversation(assistant:assistant)
                        }
                        if !assistant.error.isEmpty { notice }
                        StudyTimerCard(assistant:assistant)
                        Composer(assistant:assistant,focused:$inputFocused,compact:compact)
                    }.frame(maxWidth:828).frame(maxWidth:.infinity)
                }.frame(maxWidth:.infinity,maxHeight:.infinity)
                    .background { Backdrop(home:home) }
            }
        }.background(base).preferredColorScheme(.dark)
            .frame(minWidth:900,minHeight:620)
            .onAppear {
                inputFocused = true
                guard !preview else { return }
                assistant.checkConnection(selectWhenReady:true)
            }
            .onDisappear { if !preview { assistant.stopAll() } }
            .onReceive(NSWorkspace.shared.notificationCenter.publisher(for:NSWorkspace.willSleepNotification)) { _ in
                if !preview { assistant.directRun.cancel() }
                if !preview && assistant.studyTimer?.phase == .running { assistant.studyControl(.pause,speak:false) }
            }
            .onChange(of:assistant.listening) { _,listening in if !listening { inputFocused = true } }
            .onChange(of:assistant.canOpenTool) { _,ready in if ready && !preview { inputFocused = true } }
            .sheet(isPresented:$assistant.showVision) { VisionSheet(assistant:assistant,question:assistant.visionQuestion) }
            .sheet(isPresented:$assistant.showControl) { ControlSheet(search:assistant.controlQuery, calculator:assistant.calculatorRequest) }
            .sheet(isPresented:$assistant.showAgenda) { AgendaSheet(period: assistant.agendaPeriod,filter:assistant.agendaFilter) }
            .sheet(isPresented:$assistant.showMemory) {
                MemorySheet(assistant: assistant, memory: assistant.personalMemory, recent: assistant.recentContext,
                            tab: assistant.memoryTab, query: assistant.memoryQuery, draft: assistant.memoryDraft)
            }
            .sheet(isPresented:$assistant.showChrome) {
                ChromeSheet(assistant:assistant,request:assistant.chromeRequest)
            }
            .sheet(isPresented:$assistant.showWeb) {
                if let request = assistant.webRequest { BrowserSheet(assistant: assistant, request: request) }
            }
            .sheet(isPresented:$assistant.showDocuments) {
                if let request = assistant.documentRequest { DocumentSheet(assistant: assistant, request: request) }
            }
            .sheet(isPresented:$assistant.showWorkflow,onDismiss:{ assistant.finishWorkflow() }) {
                if let request = assistant.workflowRequest { WorkflowSheet(assistant: assistant, request: request, goal: assistant.goalPlan) }
            }
            .sheet(isPresented:$assistant.showStudyPlanner) {
                if let request = assistant.timedStudy {
                    StudyPlannerSheet(assistant: assistant, request: request)
                }
            }
    }

    private func clear() { assistant.clear(); inputFocused = true }
    private var canInsert:Bool {
        !assistant.listening && (assistant.draft.isEmpty || Starter.allCases.contains { $0.example == assistant.draft })
    }
    private func choose(_ prompt:String) {
        guard canInsert else { return }
        assistant.draft = prompt
        inputFocused = true
    }
    private var toolbar:some View {
        HStack(spacing:9) {
            QuietButton(icon:"sidebar.left",label:sidebar ? "Ocultar barra lateral" : "Mostrar barra lateral") {
                withAnimation(reduce ? nil : .easeInOut(duration:0.19)) { sidebar.toggle() }
            }.keyboardShortcut("b",modifiers:.command)
            Rectangle().fill(line).frame(width:1,height:17)
            Text(sidebar ? "Conversación" : "Jarvis").font(.system(size:14,weight:.medium)).padding(.leading,4)
            if !sidebar { QuietButton(icon:"square.and.pencil",label:"Nuevo chat",action:clear).keyboardShortcut("n",modifiers:.command) }
            Spacer(minLength:8)
            HStack(spacing:8) {
                SignalLight(signal:assistant.signal)
                Text(assistant.signalText).font(.system(size:12,weight:.medium)).lineLimit(1)
            }.foregroundStyle(assistant.signal.tone).padding(.horizontal,11).frame(height:28)
                .background(assistant.signal.tone.opacity(0.068),in:Capsule())
                .accessibilityElement(children:.combine)
            QuietButton(icon:assistant.audioEnabled ? "speaker.wave.2" : "speaker.slash",
                        label:assistant.audioEnabled ? "Silenciar respuestas" : "Activar voz") { assistant.toggleAudio() }
                .keyboardShortcut("s",modifiers:[.command,.shift])
            QuietButton(icon:"stop.circle",label:"Detener y pausar el estudio · Esc",tone:assistant.signal == .idle ? quietInk : .orange) {
                assistant.stopAll()
            }.keyboardShortcut(.escape,modifiers:[])
        }.padding(.trailing,20).padding(.leading,sidebar ? 18 : 88).frame(height:62)
            .background { Color.clear.contentShape(Rectangle()).gesture(WindowDragGesture()) }
    }
    private var notice:some View {
        HStack(spacing:9) {
            Image(systemName:"exclamationmark.triangle")
            Text(assistant.error).font(.callout).textSelection(.enabled).fixedSize(horizontal:false,vertical:true)
            Spacer()
            QuietButton(icon:"xmark",label:"Cerrar aviso") { assistant.error = "" }
        }.foregroundStyle(Color(ink:0xFFBB94)).padding(.horizontal,11).padding(.vertical,4)
            .insetSurface(.orange).padding(.horizontal,24).padding(.bottom,10)
    }
}

private struct Backdrop:View {
    let home:Bool
    var body:some View {
        GeometryReader { geo in
            let width = geo.size.width
            let height = geo.size.height
            ZStack {
                base
                RadialGradient(colors:[Color(ink:0x143577).opacity(home ? 0.39 : 0.12),.clear],center:UnitPoint(x:0.41,y:0.32),startRadius:0,endRadius:min(width*0.62,556))
                RadialGradient(colors:[Color(ink:0x422C82).opacity(home ? 0.21 : 0.07),.clear],center:UnitPoint(x:0.69,y:0.4),startRadius:0,endRadius:420)
                if home {
                    Canvas { ctx,_ in
                        for i in 1...114 {
                            let x = width * (0.5+0.48*sin(Double(i)*157.47))
                            let y = height * (0.08+0.54*abs(sin(Double(i)*38.41)))
                            let r:Double = i%9 == 0 ? 1.6 : 1
                            ctx.fill(Path(ellipseIn:CGRect(x:x,y:y,width:r,height:r)),with:.color(skyBlue.opacity(i%3 == 0 ? 0.46 : 0.20)))
                        }
                    }.mask(LinearGradient(colors:[.clear,.white,.white,.clear,.clear],startPoint:.top,endPoint:.bottom))
                }
            }
        }.allowsHitTesting(false)
    }
}

enum Starter: String, CaseIterable {
    case study = "Planificar estudio", agenda = "Revisar agenda", files = "Buscar apuntes"
    var example:String {
        switch self {
        case .study: return "Me queda una hora, repártela entre mates y química. Dale el doble a química y déjame Classroom a mano"
        case .agenda: return "¿Qué tengo pendiente esta semana?"
        case .files: return "Busca en Descargas el PDF de magnetismo"
        }
    }
    var caption:String {
        switch self {
        case .study: return "Repartir una hora de estudio"
        case .agenda: return "Ver los pendientes de la semana"
        case .files: return "Encontrar material de física"
        }
    }
    var tool:DeskTool {
        switch self { case .study: return .study; case .agenda: return .agenda; case .files: return .documents }
    }
}

private struct WelcomeView:View {
    let signal:LiveSignal
    let canInsert:Bool
    let choose:(String)->Void
    private var greeting:String {
        switch Calendar.current.component(.hour,from:Date()) {
        case 6..<13: return "Buenos días, "
        case 13..<21: return "Buenas tardes, "
        default: return "Buenas noches, "
        }
    }
    var body:some View {
        GeometryReader { geo in
            let compact = geo.size.height < 480
            let side = min(268,max(98,(geo.size.height-170)*0.70))
            VStack(spacing:0) {
                Spacer(minLength:0)
                Aura(signal:signal).frame(width:side,height:side)
                HStack(spacing:0) {
                    Text(greeting)
                    Text("Usuario").foregroundStyle(LinearGradient(colors:[cyan,skyBlue,iris],startPoint:.leading,endPoint:.trailing))
                }.font(.system(size:compact ? 30 : 36,weight:.semibold)).tracking(-1.1)
                    .accessibilityElement(children:.combine).padding(.top,compact ? 2 : 8)
                Text(signal == .listening ? "Te escucho. Revisa el dictado antes de enviarlo." : "¿En qué te ayudo hoy?")
                    .font(.system(size:compact ? 15 : 17)).foregroundStyle(mutedInk).padding(.top,8)
                Spacer(minLength:10)
                if geo.size.height > 315 {
                    HStack(spacing:12) {
                        ForEach(Starter.allCases,id:\.self) { item in
                            Button { choose(item.example) } label:{
                                VStack(alignment:.leading,spacing:0) {
                                    HStack {
                                        Image(systemName:item.tool.symbol).font(.system(size:18,weight:.medium)).foregroundStyle(item.tool.color)
                                        Spacer()
                                        Image(systemName:"arrow.up.left").font(.system(size:12,weight:.medium)).foregroundStyle(quietInk)
                                    }.frame(height:21)
                                    Text(item.rawValue).font(.system(size:14,weight:.medium)).padding(.top,compact ? 10 : 14)
                                    Text(item.caption).font(.system(size:12)).foregroundStyle(mutedInk).lineLimit(1)
                                        .minimumScaleFactor(0.86).padding(.top,4)
                                }.padding(.horizontal,15).padding(.vertical,compact ? 12 : 16)
                                    .background(LinearGradient(colors:[item.tool.color.opacity(0.069),Color.white.opacity(0.025)],startPoint:.topLeading,endPoint:.bottomTrailing),in:RoundedRectangle(cornerRadius:15))
                                    .overlay(RoundedRectangle(cornerRadius:15).stroke(line))
                            }.buttonStyle(HoverStyle(tone:item.tool.color,radius:15)).disabled(!canInsert)
                                .help(canInsert ? "Insertar en el borrador · " + item.example : "Termina el mensaje antes de elegir un ejemplo")
                        }
                    }.padding(.bottom,compact ? 14 : 22)
                }
                Spacer().frame(height:4)
            }.frame(maxWidth:.infinity,maxHeight:.infinity)
        }.padding(.horizontal,24)
    }
}
