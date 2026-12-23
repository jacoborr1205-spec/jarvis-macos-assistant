import SwiftUI

enum DeskTool: String, CaseIterable {
    case agenda = "Agenda", study = "Modo estudio", documents = "Archivos", web = "Navegador web"
    case chrome = "Pestaña de Chrome", control = "Control del Mac", vision = "Visión de pantalla", memory = "Memoria"
    var symbol:String {
        switch self {
        case .agenda: return "calendar"
        case .study: return "book"
        case .documents: return "folder"
        case .web: return "globe"
        case .chrome: return "macwindow"
        case .control: return "cursorarrow.click.2"
        case .vision: return "viewfinder"
        case .memory: return "brain.head.profile"
        }
    }
    var color:Color {
        switch self {
        case .agenda,.web: return cyan
        case .study,.memory: return iris
        case .documents,.control: return skyBlue
        case .vision,.chrome: return mintLight
        }
    }
}

struct HoverStyle: ButtonStyle {
    var tone:Color = .white
    var radius:CGFloat = 9
    func makeBody(configuration:Configuration) -> some View {
        Interaction(label:configuration.label,pressed:configuration.isPressed,tone:tone,radius:radius)
    }
    private struct Interaction:View {
        let label:ButtonStyle.Configuration.Label
        let pressed:Bool
        let tone:Color
        let radius:CGFloat
        @State private var hovered = false
        @Environment(\.isEnabled) private var enabled
        var body:some View {
            label.contentShape(Rectangle()).background(tone.opacity(pressed ? 0.15 : hovered && enabled ? 0.08 : 0),in:RoundedRectangle(cornerRadius:radius))
                .opacity(enabled ? 1 : 0.48).onHover { hovered = $0 }
        }
    }
}

struct QuietButton:View {
    let icon:String
    let label:String
    var tone:Color = mutedInk
    let action:()->Void
    var body:some View {
        Button(action:action) {
            Image(systemName:icon).font(.system(size:15,weight:.medium))
                .foregroundStyle(tone).frame(width:32,height:32)
        }.buttonStyle(HoverStyle(tone:tone)).help(label).accessibilityLabel(label)
    }
}

struct SectionName:View {
    let text:String
    init(_ text:String) { self.text = text }
    var body:some View {
        Text(text.uppercased()).font(.system(size:10,weight:.semibold)).tracking(1.35).foregroundStyle(quietInk)
    }
}

struct EngineSettings:View {
    @ObservedObject var assistant:Assistant
    @State private var shown = false
    private var cloud:Bool { assistant.brain == .advanced }
    var body:some View {
        Button { shown.toggle() } label:{
            HStack(spacing:8) {
                Image(systemName: cloud ? "cpu" : "laptopcomputer")
                    .font(.system(size:17)).foregroundStyle(cloud ? iris : cyan)
                    .frame(width:32,height:32).background((cloud ? iris : cyan).opacity(0.10),in:RoundedRectangle(cornerRadius:9))
                VStack(alignment:.leading,spacing:4) {
                    Text(cloud ? "Motor híbrido" : "Motor local").font(.system(size:13,weight:.medium))
                    HStack(spacing:5) {
                        Circle().fill(assistant.checkingConnection ? quietInk : assistant.gptConnected ? mintLight : .orange).frame(width:5,height:5)
                        Text(assistant.checkingConnection ? "Comprobando…" : assistant.gptConnected ? "GPT conectado" : "GPT sin conectar")
                            .lineLimit(1).minimumScaleFactor(0.9).font(.system(size:11)).foregroundStyle(mutedInk)
                    }
                }
                Spacer(minLength:0)
                Image(systemName:"chevron.up.chevron.down").font(.system(size:11,weight:.semibold)).foregroundStyle(quietInk)
            }.padding(10).insetSurface()
        }.buttonStyle(HoverStyle(radius:13)).help("Ajustes del motor y conexión")
            .popover(isPresented:$shown,arrowEdge:.trailing) {
                VStack(alignment:.leading,spacing:14) {
                    Label("Motor de Jarvis",systemImage:"cpu").font(.headline)
                    Picker("Motor",selection:$assistant.brain) {
                        Text("Local").tag(BrainMode.local)
                        Text("Híbrido").tag(BrainMode.advanced)
                    }.pickerStyle(.segmented).labelsHidden().disabled(assistant.busy || !assistant.gptConnected)
                    Text(cloud ? "Las órdenes reconocidas se resuelven en el Mac. Para consultas y planes difíciles, el texto puede enviarse a GPT y consumir cuota de tu plan." : "Las consultas se procesan en el Mac con Apple Intelligence. No consumen cuota de GPT.")
                        .font(.callout).foregroundStyle(mutedInk).fixedSize(horizontal:false,vertical:true)
                    Divider()
                    HStack {
                        Text(assistant.checkingConnection ? "Comprobando…" : assistant.gptConnected ? "GPT conectado" : "GPT sin conectar")
                        Spacer()
                        Button("Comprobar") { assistant.checkConnection() }.disabled(assistant.checkingConnection || assistant.busy)
                    }
                    if !assistant.gptConnected {
                        Button("Conectar GPT") { shown = false; assistant.connectGPT() }.disabled(assistant.checkingConnection || assistant.busy)
                    }
                    Text("Jarvis  \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.20.0")  ·  macOS").font(.caption).foregroundStyle(quietInk)
                }.padding(18).frame(width:296).toolSurface()
            }
    }
}

struct DeskSidebar:View {
    @ObservedObject var assistant:Assistant
    let compact:Bool
    let newChat:()->Void
    @State private var studyOptions = false
    @State private var minutes = 45
    var body:some View {
        VStack(alignment:.leading,spacing:0) {
            HStack(spacing:8) {
                JarvisMark().frame(width:37,height:37)
                Text("Jarvis").font(.system(size:25,weight:.semibold)).tracking(-0.75)
                Spacer()
            }.padding(.horizontal,7).padding(.bottom,compact ? 14 : 22)
            Button(action:newChat) {
                HStack(spacing:11) {
                    Image(systemName:"square.and.pencil").font(.system(size:14,weight:.medium))
                    Text("Nuevo chat").font(.system(size:13,weight:.medium))
                    Spacer()
                    Text("⌘N").foregroundStyle(quietInk).font(.system(size:11,weight:.medium))
                }.padding(.horizontal,12).frame(height:38).foregroundStyle(.white)
                    .background(skyBlue.opacity(0.105),in:RoundedRectangle(cornerRadius:10))
                    .overlay(RoundedRectangle(cornerRadius:10).stroke(skyBlue.opacity(0.20)))
            }.buttonStyle(HoverStyle(tone:skyBlue)).keyboardShortcut("n",modifiers:.command).help("Limpiar el chat y el contexto temporal")
            ScrollView {
                VStack(alignment:.leading,spacing:1) {
                    section("Organización")
                    tool(.agenda)
                    tool(.study)
                        .popover(isPresented:$studyOptions,arrowEdge:.trailing) { studyMenu }
                    section("Herramientas")
                    ForEach(Array(DeskTool.allCases.dropFirst(2)),id:\.self) { item in tool(item) }
                    section("Accesos rápidos")
                    VStack(spacing:5) {
                        HStack(spacing:6) {
                            shortcut("person.2.fill","Classroom",mintLight)
                            shortcut("square.grid.2x2.fill","Notion",.white)
                        }
                        HStack(spacing:6) {
                            shortcut("graduationcap.fill","portal",iris)
                            shortcut("arrow.down.circle.fill","Descargas",skyBlue)
                        }
                    }.padding(.top,3)
                }.padding(.bottom,10)
            }.scrollBounceBehavior(.basedOnSize)
            EngineSettings(assistant:assistant).padding(.top,8)
        }.padding(.horizontal,15).padding(.bottom,16).padding(.top,compact ? 34 : 43)
            .background(LinearGradient(colors:[Color(ink:0x101827),Color(ink:0x0C111D)],startPoint:.topLeading,endPoint:.bottomTrailing))
    }
    private func section(_ title:String) -> some View {
        SectionName(title).padding(.leading,11).padding(.top,compact ? 13 : 22).padding(.bottom,7)
    }
    private func tool(_ item:DeskTool) -> some View {
        Button {
            if item == .study { studyOptions = true }
            else { assistant.openTool(item) }
        } label:{
            HStack(spacing:12) {
                Image(systemName:item.symbol).foregroundStyle(item.color).font(.system(size:15,weight:.regular)).frame(width:18)
                Text(item.rawValue).font(.system(size:13,weight:.regular)).foregroundStyle(Color(ink:0xDFE6F4))
                Spacer()
            }.padding(.horizontal,11).frame(height:compact ? 32 : 37)
        }.buttonStyle(HoverStyle(tone:item.color)).disabled(!assistant.canOpenTool)
    }
    private var studyMenu:some View {
        VStack(alignment:.leading,spacing:14) {
            Label("Sesión de estudio",systemImage:"book").font(.headline)
            Stepper("\(minutes) minutos",value:$minutes,in:10...180)
            HStack { ForEach([20,30,45,60],id:\.self) { n in
                Button("\(n) min") { minutes = n }.controlSize(.small)
            } }
            Button("Elegir materia y recursos") {
                studyOptions = false
                assistant.openTool(.study,minutes:minutes)
            }.buttonStyle(.borderedProminent).disabled(assistant.studyTimer?.active == true)
            if assistant.studyTimer?.active == true {
                Text("Termina la sesión actual antes de iniciar otra.").font(.caption).foregroundStyle(mutedInk)
            }
            Button("Solo abrir recursos…") { studyOptions = false; assistant.openTool(.study) }
        }.padding(18).frame(width:280).toolSurface()
    }
    private func shortcut(_ icon:String,_ label:String,_ tone:Color) -> some View {
        Button { assistant.openShortcut(label) } label:{
            HStack(spacing:5) {
                Image(systemName:icon).font(.system(size:11)).foregroundStyle(tone).frame(width:15)
                Text(label).font(.system(size:11,weight:.medium)).lineLimit(1).minimumScaleFactor(0.9)
                    .foregroundStyle(Color(ink:0xDAE3F5))
                Spacer(minLength:0)
            }.padding(.horizontal,6).frame(maxWidth:.infinity).frame(height:compact ? 28 : 32)
                .background(Color.white.opacity(0.048),in:RoundedRectangle(cornerRadius:9))
        }.buttonStyle(HoverStyle(tone:tone)).disabled(!assistant.canOpenTool || !assistant.draft.isEmpty)
            .help("Abrir \(label) · revisar antes de ejecutar").accessibilityLabel("Abrir "+label)
    }
}
