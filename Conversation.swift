import SwiftUI
import AppKit

struct Composer:View {
    @ObservedObject var assistant:Assistant
    let focused:FocusState<Bool>.Binding
    let compact:Bool
    private var ready:Bool {
        !assistant.draft.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty && !assistant.busy && !assistant.listening
    }
    private var footer:String {
        if assistant.listening { return "Dictado local · Detén el micrófono y revisa el texto antes de enviarlo." }
        if assistant.brain == .advanced { return "Las consultas complejas pueden usar texto y cuota de GPT. El audio se queda en el Mac." }
        return "Motor local · Sin consumo de cuota de GPT. Las acciones requieren tu confirmación."
    }
    private var prompt:String {
        if assistant.listening { return "Escuchando…" }
        if !assistant.pending.isEmpty { return "Corrige el plan o escribe «cancela»…" }
        return "Escribe o dicta un mensaje…"
    }
    var body:some View {
        VStack(spacing:compact ? 8 : 12) {
            VStack(alignment:.leading,spacing:compact ? 10 : 16) {
                TextField(prompt,text:$assistant.draft,axis:.vertical)
                    .textFieldStyle(.plain).font(.system(size:15)).lineLimit(1...(compact ? 3 : 5))
                    .focused(focused).padding(.horizontal,5).padding(.top,4)
                    .onKeyPress(keys:[.return],phases:.down) { key in
                        guard !key.modifiers.contains(.shift),!key.modifiers.contains(.option) else { return .ignored }
                        if ready { assistant.send(plan:key.modifiers.contains(.command)) }
                        return .handled
                    }.accessibilityLabel("Mensaje para Jarvis")
                HStack(spacing:10) {
                    Button { assistant.send(plan:true) } label:{
                        Label("Planificar",systemImage:"list.bullet.clipboard").font(.system(size:12,weight:.medium))
                            .foregroundStyle(ready ? cyan : mutedInk).padding(.horizontal,11).frame(height:30)
                            .background(Color.white.opacity(0.055),in:Capsule())
                    }.buttonStyle(HoverStyle(tone:cyan,radius:16)).disabled(!ready)
                        .keyboardShortcut(.return,modifiers:.command)
                        .help("Proponer un plan de varios pasos · ⌘↩")
                    Spacer()
                    if assistant.listening {
                        Text("Detener dictado").font(.callout).foregroundStyle(cyan)
                    }
                    QuietButton(icon:assistant.listening ? "stop.fill" : "mic.fill",
                                label:assistant.listening ? "Detener dictado" : "Dictar en el Mac · ⇧⌘M",
                                tone:assistant.listening ? cyan : mutedInk) { assistant.toggleMic() }
                        .keyboardShortcut("m",modifiers:[.command,.shift]).disabled(assistant.busy)
                    Button { assistant.send() } label:{
                        Image(systemName:"arrow.up").font(.system(size:17,weight:.bold)).foregroundStyle(Color(ink:0x06102A))
                            .frame(width:35,height:35)
                            .background(LinearGradient(colors:[cyan,skyBlue],startPoint:.topLeading,endPoint:.bottomTrailing),in:Circle())
                            .opacity(ready ? 1 : 0.62)
                    }.buttonStyle(.plain).disabled(!ready).accessibilityLabel("Enviar").help("Enviar · ↩")
                }
            }.padding(.horizontal,14).padding(.top,12).padding(.bottom,11)
                .background(LinearGradient(colors:[Color(ink:0x172236),Color(ink:0x14192A)],startPoint:.topLeading,endPoint:.bottomTrailing),in:RoundedRectangle(cornerRadius:20))
                .overlay(RoundedRectangle(cornerRadius:20).stroke(LinearGradient(colors:[cyan.opacity(assistant.listening ? 0.95 : focused.wrappedValue ? 0.55 : 0.26),skyBlue.opacity(0.31),iris.opacity(0.41)],startPoint:.topLeading,endPoint:.bottomTrailing),lineWidth:1))
                .shadow(color:skyBlue.opacity(focused.wrappedValue ? 0.08 : 0.025),radius:18,y:1)
            HStack(spacing:6) {
                Image(systemName:"lock").accessibilityHidden(true)
                Text(footer).lineLimit(2).multilineTextAlignment(.center)
            }.font(.system(size:11)).foregroundStyle(quietInk)
        }.padding(.horizontal,24).padding(.bottom,compact ? 12 : 20)
    }
}

struct Conversation:View {
    @ObservedObject var assistant:Assistant
    @Environment(\.accessibilityReduceMotion) private var reduce
    var body:some View {
        ScrollViewReader { reader in
            ScrollView {
                LazyVStack(alignment:.leading,spacing:20) {
                    ForEach(assistant.messages.dropFirst()) { row in
                        ChatLine(message:row)
                    }
                    if assistant.busy && !assistant.directRun.running {
                        HStack(spacing:10) {
                            ProgressView().controlSize(.small)
                            Text(assistant.status + "…").font(.callout).foregroundStyle(mutedInk)
                        }
                    }
                    if !assistant.pending.isEmpty { ActionReview(assistant:assistant) }
                    InlineProgress(assistant:assistant,runner:assistant.directRun)
                    if let proposed = assistant.proposedIntent {
                        VStack(alignment:.leading,spacing:12) {
                            Label("¿Es esto lo que quieres hacer?",systemImage:"questionmark.circle").font(.headline).foregroundStyle(cyan)
                            Text(proposed.label).textSelection(.enabled)
                            HStack {
                                Spacer()
                                Button("Cancelar") { assistant.cancelInterpretation() }
                                Button("Sí, continuar") { assistant.confirmInterpretation() }
                                    .buttonStyle(.borderedProminent).tint(actionBlue).disabled(assistant.listening || !assistant.draft.isEmpty)
                            }
                        }.padding(16).insetSurface(cyan)
                    }
                    Color.clear.frame(height:1).id("end")
                }.padding(.horizontal,26).padding(.top,12)
            }.defaultScrollAnchor(.bottom,for:.initialOffset)
                .onChange(of:assistant.messages.count) { _,_ in scroll(reader) }
                .onChange(of:assistant.busy) { _,busy in if busy { scroll(reader) } }
                .onChange(of:assistant.pending.first?.id) { _,id in if id != nil { scroll(reader) } }
        }
    }
    private func scroll(_ reader:ScrollViewProxy) {
        withAnimation(reduce ? nil : .easeOut(duration:0.18)) { reader.scrollTo("end",anchor:.bottom) }
    }
}

private struct ChatLine: View {
    let message:Message
    @State private var copied = false
    var body:some View {
        if message.user {
            HStack {
                Spacer(minLength:58)
                Text(verbatim:message.text).font(.system(size:14)).lineSpacing(3)
                    .textSelection(.enabled).fixedSize(horizontal:false,vertical:true)
                    .padding(.horizontal,16).padding(.vertical,12)
                    .background(Color(ink:0x203050),in:RoundedRectangle(cornerRadius:16))
                    .accessibilityLabel("Tú. " + message.text)
            }
        } else {
            HStack(alignment:.top,spacing:13) {
                JarvisMark().frame(width:25,height:25)
                VStack(alignment:.leading,spacing:6) {
                    HStack(spacing:10) {
                        Text("Jarvis").font(.system(size:13,weight:.semibold)).foregroundStyle(cyan)
                        Button {
                            let board = NSPasteboard.general
                            board.clearContents()
                            copied = board.setString(ReplyFormatting.spoken(message.text),forType:.string)
                        } label:{
                            Image(systemName:copied ? "checkmark" : "doc.on.doc").font(.system(size:11)).foregroundStyle(copied ? mintLight : quietInk).frame(width:24,height:22)
                        }.buttonStyle(HoverStyle()).help("Copiar respuesta").accessibilityLabel(copied ? "Copiada" : "Copiar respuesta")
                            .task(id:copied) { if copied { try? await Task.sleep(for:.seconds(1.7)); copied = false } }
                    }
                    Text(ReplyFormatting.markdown(message.text)).font(.system(size:15)).lineSpacing(4)
                        .textSelection(.enabled).fixedSize(horizontal:false,vertical:true)
                }
                Spacer(minLength:12)
            }
        }
    }
}

extension Action {
    var deskSymbol:String {
        if let resource = studyResource { return resource.url.isFileURL ? "doc.text" : "link" }
        switch key {
        case "classroom": return "person.3"
        case "downloads","documents","finder": return "folder"
        case "notion": return "square.grid.2x2"
        case "portal": return "graduationcap"
        case "search": return "magnifyingglass"
        case "time": return "clock"
        case "calculator": return "plus.forwardslash.minus"
        default: return Toolset.apps[key] == nil ? "globe" : "macwindow"
        }
    }
}

struct ActionReview:View {
    @ObservedObject var assistant:Assistant
    var body:some View {
        VStack(alignment:.leading,spacing:13) {
            HStack {
                Label(assistant.pendingStudy.map { "Sesión de estudio · " + $0.name } ?? "Revisar acciones",systemImage:"checkmark.shield")
                    .font(.system(size:15,weight:.semibold)).foregroundStyle(cyan)
                Spacer()
                Text("Sin ejecutar").font(.caption).foregroundStyle(Color(ink:0xFFCA7A))
            }
            ForEach(Array(assistant.pending.enumerated()),id:\.element.id) { index,action in
                StepLine(index:index,icon:action.deskSymbol,title:action.description,status:nil,detail:nil)
            }
            if assistant.pendingStudy != nil && !assistant.studyHasNotes {
                Text("Puedes añadir un PDF o una carpeta de apuntes.").font(.caption).foregroundStyle(mutedInk)
            }
            Divider()
            HStack {
                if assistant.pendingStudy != nil {
                    Button(assistant.studyHasNotes ? "Cambiar apuntes…" : "Elegir apuntes…") { assistant.chooseStudyNotes() }
                }
                Spacer()
                Button("Cancelar") { assistant.cancelPlan() }
                Button("Ejecutar") { assistant.confirm() }.buttonStyle(.borderedProminent).tint(actionBlue)
                    .disabled(assistant.listening || !assistant.draft.isEmpty)
            }
        }.padding(17).insetSurface(cyan).padding(.leading,37)
    }
}

struct StepLine:View {
    let index:Int
    let icon:String
    let title:String
    let status:WorkflowStatus?
    let detail:String?
    var body:some View {
        HStack(alignment:.center,spacing:12) {
            Text(String(format:"%02d",index+1)).font(.system(size:11,weight:.medium,design:.monospaced)).foregroundStyle(quietInk)
            Image(systemName:icon).font(.system(size:15)).foregroundStyle(skyBlue)
                .frame(width:30,height:30).background(skyBlue.opacity(0.09),in:RoundedRectangle(cornerRadius:8)).accessibilityHidden(true)
            VStack(alignment:.leading,spacing:4) {
                Text(title).font(.system(size:13,weight:.medium)).fixedSize(horizontal:false,vertical:true).textSelection(.enabled)
                if let detail,!detail.isEmpty { Text(detail).font(.caption).foregroundStyle(mutedInk).textSelection(.enabled) }
            }
            Spacer(minLength:4)
            if let status {
                Label(status.label,systemImage:status.icon).font(.caption.weight(.medium))
                    .foregroundStyle(status == .pending ? mutedInk : status.color).fixedSize()
            }
        }.accessibilityElement(children:.combine)
    }
}

private struct InlineProgress:View {
    @ObservedObject var assistant:Assistant
    @ObservedObject var runner:PlanRunner
    var body:some View {
        if let plan = runner.execution,runner.running || runner.retryPossible || plan.steps.count > 1 {
            VStack(alignment:.leading,spacing:11) {
                HStack {
                    SectionName(runner.running ? "En curso" : "Resultado por paso")
                    Spacer()
                    if runner.running {
                        ProgressView().controlSize(.small)
                        Button("Detener") { runner.cancel() }
                    } else {
                        if runner.retryPossible {
                            Button(plan.retryTitle) { assistant.retryApproved() }
                                .disabled(!assistant.canOpenTool || !assistant.draft.isEmpty)
                        }
                        Button("Cerrar") { runner.reset() }
                    }
                }
                ForEach(Array(plan.steps.enumerated()),id:\.offset) { i,step in
                    StepLine(index:i,icon:step.deskSymbol,title:step.title,status:plan.statuses[i],detail:plan.details[i])
                }
            }.padding(14).insetSurface(skyBlue).padding(.leading,37)
        }
    }
}
