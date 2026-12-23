import SwiftUI
import AppKit

@MainActor struct ChromeSheet:View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var assistant:Assistant
    @StateObject private var model:ChromeSession
    @State private var section=0
    @State private var filter=""
    @State private var showSteps=false
    private let preview:Bool

    init(assistant:Assistant,request:TabRequest,preview:TabPage?=nil) {
        self.assistant=assistant;self.preview=preview != nil
        _model=StateObject(wrappedValue:ChromeSession(request,preview:preview))
    }
    private var subtitle:String {
        if model.isInquiry {
            switch model.phase {
            case .review:return "Elige la fuente y el resultado que necesitas."
            case .working:return model.activity
            case .stopped:return "Búsqueda detenida"
            case .choose:return "Elige una fuente para continuar."
            case .done:return model.resultKind?.degraded == true ? "Encontré fragmentos. Falta validar la respuesta." : "Consulta terminada"
            }
        }
        switch model.phase {
        case .review: return "Revisa los pasos antes de dar permiso."
        case .working:return model.activity
        case .stopped:return "Plan detenido · \(model.done.count) de \(model.request.labels.count) pasos"
        case .choose:return "Comprueba el destino antes de continuar."
        case .done:return "\(model.done.count) de \(model.request.labels.count) pasos comprobados"
        }
    }
    private var trigger:String {
        if model.isInquiry {return "Investigar"}
        if model.request.start != nil {return "Abrir y ejecutar"}
        if model.request.actions.isEmpty {return "Leer pestaña"}
        if model.request.actions == [.summary] {return "Leer y resumir"}
        return "Ejecutar en Chrome"
    }
    var body:some View {
        let chosen=model.chosen
        VStack(alignment:.leading,spacing:15) {
            HStack(spacing:12) {
                ToolEmblem(model.isInquiry ? "text.magnifyingglass" : "macwindow",mintLight)
                VStack(alignment:.leading,spacing:4) {
                    Text(model.isInquiry ? "Investigar un tema" : "Pestaña de Chrome").font(.title2.weight(.semibold))
                    Text(subtitle).foregroundStyle(mutedInk).font(.callout).lineLimit(2)
                }
                Spacer()
                if model.isBusy {ProgressView().controlSize(.small)}
                Button(model.phase == .working ? "Detener" : "Cerrar") {
                    if model.phase == .working {model.stop()} else {dismiss()}
                }
            }
            Divider()
            ScrollViewReader { reader in
                ScrollView {
                    VStack(alignment:.leading,spacing:15) {
                        if model.isInquiry {
                            InquiryPanel(model:model)
                            if !model.canAccess {permission}
                            if model.phase == .review && model.canAccess && model.request.inquiry?.scope.needsTab==true && !model.request.sample {tabPicker}
                            if model.phase == .choose && !model.choices.isEmpty {
                                VStack(alignment:.leading,spacing:8) {
                                    ForEach(model.choices) {item in choice(item,resolve:true)}
                                }.id("choices")
                            }
                        } else if !model.permitted {permission}
                        else if model.phase == .review {review}
                        else if model.phase == .done,let page=model.page {results(page)}
                        else {
                            steps
                            if model.phase == .choose {
                                VStack(alignment:.leading,spacing:10) {
                                    SectionName("Destinos disponibles")
                                    ForEach(model.choices) {item in choice(item,resolve:true)}
                                }.id("choices")
                            }
                            if model.phase == .stopped,let page=model.page,!model.verifying {
                                Text(page.source).font(.callout.weight(.medium)).foregroundStyle(cyan)
                                Text(verbatim:String(page.snapshot.text.prefix(850))).lineSpacing(3).textSelection(.enabled).foregroundStyle(mutedInk)
                            }
                        }
                    }.frame(maxWidth:.infinity,alignment:.leading).padding(2).id("top")
                }
                .onChange(of:model.phase) { _,phase in
                    section=0;filter="";showSteps=false
                    reader.scrollTo(phase == .choose ? "choices" : "top",anchor:.top)
                }
            }
            if !model.notice.isEmpty && model.canAccess {
                Label(model.notice,systemImage:"info.circle").font(.callout)
                    .foregroundStyle(model.phase == .review ? mutedInk : .orange)
                    .fixedSize(horizontal:false,vertical:true).textSelection(.enabled)
            }
            Divider()
            footer(chosen)
        }
        .padding(22).frame(width:730,height:606).toolSurface()
        .interactiveDismissDisabled(model.phase == .working)
        .onAppear {if !preview {model.discover()}}
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for:NSWorkspace.willSleepNotification)) { _ in
            if !preview {model.stop()}
        }
        .onDisappear {model.stop()}
    }
    private var permission:some View {
        VStack(alignment:.leading,spacing:14) {
            Label("Accesibilidad de macOS",systemImage:"hand.raised").font(.headline)
            Text("Jarvis necesita el permiso de Accesibilidad para identificar la pestaña y sus controles. Actívalo para la copia de Jarvis que estás usando en Ajustes del Sistema → Privacidad y seguridad → Accesibilidad.")
                .fixedSize(horizontal:false,vertical:true).lineSpacing(3)
            HStack {
                Button("Solicitar acceso") {model.askPermission()}.buttonStyle(.borderedProminent)
                Button("Abrir Ajustes") {
                    if let url=URL(string:"x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {NSWorkspace.shared.open(url)}
                }
                Button("Comprobar permiso") {model.discover()}
            }
        }.frame(maxWidth:.infinity,alignment:.leading).padding(18).insetSurface(skyBlue)
    }
    private var review:some View {
        VStack(alignment:.leading,spacing:15) {
            if model.request.sample {
                HStack(spacing:15) {
                    ToolEmblem("graduationcap",iris)
                    VStack(alignment:.leading,spacing:5) {
                        Text("Práctica de Física").font(.headline)
                        Text("Jarvis abrirá dos páginas locales de ejemplo en una sola pestaña de Chrome. Puedes ver cada paso sin conexión.").foregroundStyle(mutedInk).lineSpacing(2).fixedSize(horizontal:false,vertical:true)
                    }
                    Spacer(minLength:0)
                }.padding(16).insetSurface(iris)
            } else if model.request.start == nil {
                tabPicker
            }
            steps
            if model.request.start==nil && model.request.actions.isEmpty {
                HStack(spacing:16) {
                    Button("Investigar un tema",systemImage:"text.magnifyingglass") {model.review(Inquiry(topic:"",scope:.tab,format:.explain).request)}
                    Button("Prueba de autonomía",systemImage:"sparkles") {model.review(Inquiry.demo.request)}
                    Button("Práctica guiada",systemImage:"graduationcap") {model.review(.demo)}
                }.buttonStyle(.link).foregroundStyle(cyan)
            }
        }
    }
    private var tabPicker:some View {
                VStack(alignment:.leading,spacing:10) {
                    HStack {
                        SectionName("Pestaña activa de una ventana")
                        Spacer()
                        Button("Actualizar",systemImage:"arrow.clockwise") {model.discover()}.disabled(model.loading)
                    }
                    if !model.tabs.isEmpty {
                        Picker("Pestaña",selection:$model.selected) {
                            Text("Elige la ventana que quieres usar").tag(nil as UUID?)
                            ForEach(Array(model.tabs.enumerated()),id:\.element.id) {i,tab in
                                Text(verbatim:"\(i+1) · "+tab.label).tag(Optional(tab.id))
                            }
                        }.labelsHidden().frame(maxWidth:.infinity)
                        if let tab=model.chosen {
                            Text(verbatim:tab.label).font(.callout).foregroundStyle(cyan).lineLimit(2).textSelection(.enabled)
                        }
                    }
                    Text("Puedo leer ventanas minimizadas si Chrome ofrece su contenido. Si hace falta pulsar algo, te avisaré antes de restaurar la ventana.")
                        .font(.caption).foregroundStyle(mutedInk).fixedSize(horizontal:false,vertical:true)
                }.padding(14).insetSurface(skyBlue)
    }
    private var steps:some View {
        VStack(alignment:.leading,spacing:10) {
            SectionName(model.phase == .review ? "Acciones del plan" : "Ejecución")
            ForEach(Array(model.request.labels.enumerated()),id:\.offset) {i,text in
                if i>0 {Divider()}
                HStack(spacing:12) {
                    let passed=i<model.done.count
                    let current=i==model.done.count && model.phase != .review
                    Image(systemName:passed ? "checkmark.circle.fill" : current ? (model.phase == .working ? "circle.dotted" : "pause.circle") : "circle")
                        .foregroundStyle(passed ? mintLight : current ? cyan : quietInk).font(.system(size:16))
                    VStack(alignment:.leading,spacing:3) {
                        Text(verbatim:text).font(.system(size:14,weight:.medium)).fixedSize(horizontal:false,vertical:true)
                        if passed {Text(verbatim:model.done[i]).font(.caption).foregroundStyle(mutedInk).lineLimit(2)}
                    }
                    Spacer(minLength:0)
                }
            }
        }.frame(maxWidth:.infinity,alignment:.leading).padding(15).insetSurface()
    }
    private func results(_ page:TabPage)->some View {
        VStack(alignment:.leading,spacing:13) {
            HStack(alignment:.top,spacing:10) {
                Image(systemName:"checkmark.circle.fill").foregroundStyle(mintLight).font(.title3)
                VStack(alignment:.leading,spacing:4) {
                    Text(verbatim:page.snapshot.title).font(.headline).textSelection(.enabled)
                    Text(verbatim:ChromeGuard.display(page.url)+(page.snapshot.partial ? " · Lectura parcial" : "")+" · \(page.snapshot.text.count) caracteres")
                        .font(.caption).foregroundStyle(mutedInk)
                    if !ChromeSample.contains(page.url) && page.url.query==nil && page.url.fragment==nil {
                        Text(verbatim:page.url.absoluteString).font(.caption).foregroundStyle(cyan).lineLimit(2).textSelection(.enabled)
                    }
                }
                Spacer()
                Button(showSteps ? "Ocultar pasos" : "Ver pasos") {showSteps.toggle()}
            }
            if showSteps {steps}
            if !model.output.isEmpty {
                VStack(alignment:.leading,spacing:8) {
                    SectionName(model.request.actions.last?.isSummary == true ? "Respuesta local · selección de fragmentos" : "Coincidencias")
                    Text(verbatim:model.output).font(.system(size:14)).lineSpacing(3).fixedSize(horizontal:false,vertical:true).textSelection(.enabled)
                }.frame(maxWidth:.infinity,alignment:.leading).padding(14).insetSurface(cyan)
            }
            let links=page.controls.filter(\.isLink)
            let buttons=page.controls.filter{!$0.isLink}
            Picker("Contenido",selection:$section) {
                Text("Texto").tag(0)
                Text("Enlaces · \(links.count)").tag(1)
                Text("Botones · \(buttons.count)").tag(2)
            }.pickerStyle(.segmented).labelsHidden()
            if section==0 {
                Text(verbatim:page.snapshot.text.isEmpty ? "Sin texto accesible." : page.snapshot.text).font(.system(size:13)).lineSpacing(4).foregroundStyle(mutedInk)
                    .fixedSize(horizontal:false,vertical:true).textSelection(.enabled)
            } else {
                TextField("Filtrar por nombre",text:$filter).textFieldStyle(.roundedBorder)
                let items=(section==1 ? links : buttons).filter {filter.isEmpty || ChromeGuard.key($0.label).contains(ChromeGuard.key(filter))}
                if items.isEmpty {Text("No hay controles que coincidan.").foregroundStyle(mutedInk)}
                LazyVStack(alignment:.leading,spacing:9) {
                    ForEach(items) {item in choice(item,resolve:false)}
                }
            }
        }
    }
    private func choice(_ item:TabControl,resolve:Bool)->some View {
        HStack(spacing:12) {
            Image(systemName:item.isLink ? "link" : "chevron.down.square").foregroundStyle(item.permitted ? cyan : quietInk)
            VStack(alignment:.leading,spacing:4) {
                Text(verbatim:item.label).font(.callout.weight(.medium)).fixedSize(horizontal:false,vertical:true)
                Text(verbatim:item.explanation).font(.caption).foregroundStyle(mutedInk).fixedSize(horizontal:false,vertical:true).textSelection(.enabled)
            }
            Spacer(minLength:0)
            if item.permitted && (resolve || item.expanded != true) {
                Button(resolve ? "Elegir y continuar" : item.isLink ? "Seguir enlace" : "Desplegar") {
                    if resolve {model.select(item)} else {model.act(item)}
                }
            }
        }.padding(12).insetSurface(skyBlue)
    }
    private func footer(_ chosen:TabHandle?)->some View {
        HStack(spacing:14) {
            Label(model.isInquiry ? (model.phase == .working ? "Puedes detener la búsqueda. Los pasos ya ejecutados se conservan." : "El análisis se hace en el Mac. La respuesta y su fuente pasan al chat.") : model.phase == .working ? "Deja que Jarvis maneje esta pestaña. Si cambias de aplicación, la pulsación puede detenerse." :
                    "Lectura local. Solo se activan enlaces del mismo sitio y botones desplegables. Los resultados pasan al chat.",systemImage:"lock")
                .font(.caption).foregroundStyle(mutedInk).fixedSize(horizontal:false,vertical:true)
            Spacer(minLength:5)
            if model.canAccess {
                switch model.phase {
                case .review:
                    if model.request.sample && !model.isInquiry {Button("Elegir pestaña") {model.review(TabRequest())}}
                    Button(trigger) {model.start(chosen,owner:assistant)}.buttonStyle(.borderedProminent).disabled(!model.canStart)
                case .working: EmptyView()
                case .stopped,.choose:
                    if model.isInquiry {Button("Revisar objetivo") {model.changeGoal()}}
                    else {Button("Elegir otra pestaña") {model.review(TabRequest())}}
                    if model.needsRestore {
                        Button("Restaurar y seguir") {model.restoreAndResume()}.buttonStyle(.borderedProminent)
                    } else if model.retry {
                        Button(model.verifying ? "Volver a comprobar" : "Reintentar pendientes") {model.resume()}.buttonStyle(.borderedProminent)
                    }
                case .done:
                    if model.isInquiry {Button("Otra consulta") {model.changeGoal()}}
                    else {Button("Otra pestaña") {model.review(TabRequest())}}
                    if model.output.isEmpty {Button("Resumir") {model.summarize()}.disabled(model.page?.snapshot.text.isEmpty != false)}
                    Button("Listo") {dismiss()}.buttonStyle(.borderedProminent)
                }
            }
        }
    }
}
