import SwiftUI
import AppKit
import CoreGraphics
import ScreenCaptureKit
import Vision
import CoreText

enum VisionIntent {
    static func wanted(_ input: String) -> Bool {
        var q = input.folding(options:[.diacriticInsensitive,.caseInsensitive],locale:Locale(identifier:"es_ES"))
            .trimmingCharacters(in:.whitespacesAndNewlines)
        q = q.replacingOccurrences(of:"¿",with:"").replacingOccurrences(of:"?",with:"").replacingOccurrences(of:".",with:"")
        for pre in ["jarvis, ","jarvis ","oye jarvis, ","oye jarvis "] where q.hasPrefix(pre) {
            q=String(q.dropFirst(pre.count)); break
        }
        return ["que ves en mi pantalla","que ves en la pantalla","mira mi pantalla","mira la pantalla","analiza mi pantalla","analiza la pantalla","lee mi pantalla","lee la pantalla","ver pantalla","ver mi pantalla","captura mi pantalla","captura la pantalla"].contains(q)
    }
}
enum VisionText {
    static func read(_ image:CGImage) throws -> String {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["es-ES","en-US"]
        request.usesLanguageCorrection = true
        try VNImageRequestHandler(cgImage:image,options:[:]).perform([request])
        return (request.results ?? []).compactMap{$0.topCandidates(1).first?.string}.joined(separator:"\n")
    }
    static func sampleImage() -> CGImage? {
        guard let ctx=CGContext(data:nil,width:850,height:220,bitsPerComponent:8,bytesPerRow:0,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.setFillColor(CGColor(gray:1,alpha:1)); ctx.fill(CGRect(x:0,y:0,width:850,height:220))
        let font=CTFontCreateWithName("Helvetica-Bold" as CFString,56,nil)
        let attr=NSAttributedString(string:"JARVIS 2026",attributes:[NSAttributedString.Key(kCTFontAttributeName as String):font,NSAttributedString.Key(kCTForegroundColorAttributeName as String):CGColor(gray:0,alpha:1)])
        ctx.textPosition=CGPoint(x:42,y:95)
        CTLineDraw(CTLineCreateWithAttributedString(attr),ctx)
        return ctx.makeImage()
    }
}
@MainActor final class WindowVision: ObservableObject {
    @Published var windows:[SCWindow]=[]
    @Published var selectedID:CGWindowID?
    @Published var image:CGImage?
    @Published var text=""
    @Published var status="Selecciona una ventana."
    @Published var busy=false
    @Published var permitted=CGPreflightScreenCaptureAccess()
    @Published var error=""
    private var revision=UUID()
    func requestPermission() {
        permitted=CGPreflightScreenCaptureAccess() || CGRequestScreenCaptureAccess()
        if permitted { refresh() }
        else { error="Permite Jarvis en Ajustes del Sistema → Privacidad y seguridad → Grabación de pantalla. Es posible que debas cerrar y reabrir Jarvis." }
    }
    func refresh() {
        guard !busy else {return}
        permitted=CGPreflightScreenCaptureAccess()
        guard permitted else { error="Se necesita permiso de grabación de pantalla. No se ha capturado nada."; return }
        busy=true; error=""; status="Buscando ventanas…"
        let token=UUID(); revision=token
        Task { [weak self] in
            do {
                let content = try await SCShareableContent.excludingDesktopWindows(true,onScreenWindowsOnly:true)
                guard let self, self.revision==token else{return}
                self.windows=content.windows.filter{ w in
                    w.isOnScreen && w.windowLayer==0 && w.frame.width>200 && w.frame.height>120 &&
                    w.owningApplication?.bundleIdentifier != Bundle.main.bundleIdentifier &&
                    w.owningApplication?.applicationName != nil
                }.sorted { ($0.owningApplication?.applicationName ?? "") < ($1.owningApplication?.applicationName ?? "") }
                if let id=self.selectedID, !self.windows.contains(where:{$0.windowID==id}) { self.selectedID=nil; self.image=nil; self.text="" }
                self.status=self.windows.isEmpty ? "No hay ventanas disponibles. Abre otra aplicación." : "Selecciona la ventana que quieres capturar."
            } catch {
                guard let self, self.revision==token else{return}
                self.error="No se pudieron leer las ventanas. Comprueba los permisos de pantalla."; self.status="Sin captura"
            }
            guard let self, self.revision==token else{return}; self.busy=false
        }
    }
    func select(_ id:CGWindowID) {
        guard !busy else{return}
        selectedID=id; image=nil; text=""; error=""; status="Ventana seleccionada. Pulsa Capturar."
    }
    func capture() {
        guard !busy,let id=selectedID,windows.contains(where:{$0.windowID==id}) else {return}
        guard CGPreflightScreenCaptureAccess() else { error="Se necesita permiso de pantalla.";permitted=false;return }
        image=nil;text="";error="";busy=true;status="Capturando solo esa ventana…"
        let token=UUID();revision=token
        Task { [weak self] in
            do {
                // Refresh the window list to avoid reusing an ID or stale window.
                let current=try await SCShareableContent.excludingDesktopWindows(true,onScreenWindowsOnly:true)
                guard let self,self.revision==token else{return}
                guard let original=self.windows.first(where:{$0.windowID==id}),
                      let window=current.windows.first(where:{$0.windowID==id && $0.owningApplication?.processID==original.owningApplication?.processID}) else {
                    self.error="La ventana ha cambiado o se ha cerrado. Actualiza la lista.";self.busy=false;self.status="Sin captura";return
                }
                let filter=SCContentFilter(desktopIndependentWindow:window)
                let config=SCStreamConfiguration()
                let scale=min(2.0,1800.0/max(window.frame.width,window.frame.height,1.0))
                config.width=max(1,Int(window.frame.width*scale));config.height=max(1,Int(window.frame.height*scale));config.showsCursor=false
                let captured=try await SCScreenshotManager.captureImage(contentFilter:filter,configuration:config)
                guard self.revision==token else{return}
                self.image=captured;self.status="Leyendo texto localmente…"
                let recognized=try await Task.detached(priority:.userInitiated) { try VisionText.read(captured) }.value
                guard self.revision==token else{return}
                self.text=recognized;self.status=recognized.isEmpty ? "Captura preparada · sin texto detectable" : "Captura preparada · texto detectado"
            } catch {
                guard let self,self.revision==token else{return}
                self.error=self.image==nil ? "No se pudo capturar la ventana. Comprueba los permisos e inténtalo con otra." : "Captura lista, pero el reconocimiento de texto falló."
                self.status=self.image==nil ? "Sin captura" : "Captura preparada"
            }
            guard let self,self.revision==token else{return};self.busy=false
        }
    }
    func discard() {
        revision=UUID();image=nil;text="";selectedID=nil;busy=false;windows=[];status="Sin captura"
    }
}
struct VisionSheet: View {
    @ObservedObject var assistant:Assistant
    @Environment(\.dismiss) private var dismiss
    @StateObject private var observer=WindowVision()
    @State var question:String
    @State private var showSendConfirm=false
    var body:some View {
        VStack(alignment:.leading,spacing:16) {
            HStack {
                ToolEmblem("viewfinder",mintLight)
                VStack(alignment:.leading,spacing:3) {
                    Text("Visión de pantalla").font(.title2.weight(.semibold))
                    Text("Elige una ventana y revisa la captura antes de analizarla.").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button("Cerrar") { observer.discard();dismiss() }.keyboardShortcut(.cancelAction)
            }
            HStack(alignment:.top,spacing:16) {
                VStack(alignment:.leading,spacing:10) {
                    HStack { Text("Ventanas disponibles").font(.headline);Spacer();Button {observer.refresh()} label:{Image(systemName:"arrow.clockwise")}.buttonStyle(.borderless).disabled(observer.busy).help("Actualizar") }
                    if !observer.permitted {
                        Text("Jarvis necesita permiso de grabación de pantalla de macOS.").font(.caption)
                        Button("Solicitar permiso") {observer.requestPermission()}.buttonStyle(.borderedProminent).tint(cyan).foregroundStyle(.black)
                        Button("Abrir Ajustes") {
                            if let url=URL(string:"x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {NSWorkspace.shared.open(url)}
                        }.buttonStyle(.bordered)
                        Spacer()
                    } else {
                        ScrollView {
                            LazyVStack(alignment:.leading,spacing:6) {
                                ForEach(observer.windows,id:\.windowID) { w in
                                    Button {observer.select(w.windowID)} label:{
                                        HStack {
                                            Image(systemName:observer.selectedID==w.windowID ? "checkmark.circle.fill":"macwindow").foregroundStyle(cyan)
                                            VStack(alignment:.leading,spacing:3) {
                                                Text(w.owningApplication?.applicationName ?? "Aplicación").font(.system(size:12,weight:.medium))
                                                if let title=w.title,!title.isEmpty { Text(title).font(.caption).foregroundStyle(.secondary).lineLimit(2) }
                                            }
                                            Spacer()
                                        }.padding(9).background(observer.selectedID==w.windowID ? cyan.opacity(0.13) : Color.white.opacity(0.04),in:RoundedRectangle(cornerRadius:8))
                                    }.buttonStyle(.plain).disabled(observer.busy)
                                }
                            }
                        }
                        Button {observer.capture()} label:{Label("Capturar ventana",systemImage:"camera").frame(maxWidth:.infinity)}.buttonStyle(.borderedProminent).tint(cyan).foregroundStyle(.black).disabled(observer.selectedID==nil || observer.busy)
                    }
                }.frame(width:245).padding(14).background(panel,in:RoundedRectangle(cornerRadius:12))
                VStack(alignment:.leading,spacing:9) {
                    HStack {Text("Vista previa").font(.headline);Spacer();if observer.busy {ProgressView().controlSize(.small)};Text(observer.status).font(.caption).foregroundStyle(.secondary)}
                    if let image=observer.image {
                        Image(decorative:image,scale:1).resizable().scaledToFit().frame(maxWidth:.infinity,maxHeight:240).background(.black.opacity(0.25),in:RoundedRectangle(cornerRadius:8)).clipShape(RoundedRectangle(cornerRadius:8))
                        DisclosureGroup("Texto detectado · solo local") {
                            ScrollView {Text(observer.text.isEmpty ? "Sin texto detectado." : observer.text).font(.system(size:11,design:.monospaced)).textSelection(.enabled).frame(maxWidth:.infinity,alignment:.leading)}.frame(maxHeight:85)
                        }.font(.caption)
                        TextField("Pregunta sobre la ventana",text:$question).textFieldStyle(.roundedBorder)
                        HStack(spacing:8) {
                            Button("Analizar texto localmente") {
                                assistant.analyzeWindow(image:nil,ocr:observer.text,question:question,useGPT:false);observer.discard();dismiss()
                            }.disabled(observer.busy || observer.text.isEmpty || !assistant.modelAvailable)
                            Spacer()
                            Button("Enviar captura a GPT") {showSendConfirm=true}.buttonStyle(.borderedProminent).tint(cyan).foregroundStyle(.black).disabled(observer.busy || !assistant.gptConnected)
                        }
                        Text("Local: solo OCR. GPT: envía la imagen revisada y tu pregunta a OpenAI; consume tu cuota.").font(.system(size:10)).foregroundStyle(.secondary)
                    } else {
                        VStack(spacing:10){Image(systemName:"macwindow").font(.system(size:42)).foregroundStyle(cyan.opacity(0.6));Text("Aún no hay captura").font(.headline);Text("No se captura nada hasta que tú lo solicites.").font(.caption).foregroundStyle(.secondary)}.frame(maxWidth:.infinity,maxHeight:.infinity)
                    }
                    if !observer.error.isEmpty {Text(observer.error).font(.caption).foregroundStyle(.orange)}
                }.frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topLeading).padding(14).background(panel,in:RoundedRectangle(cornerRadius:12))
            }
            Text("No se guardan capturas en tu historial ni se envían automáticamente.").font(.caption).foregroundStyle(.secondary)
        }.padding(22).frame(width:905,height:640).toolSurface()
            .onAppear {observer.refresh()}
            .onDisappear {observer.discard()}
            .alert("¿Enviar esta captura a GPT?",isPresented:$showSendConfirm) {
                Button("Cancelar",role:.cancel){}
                Button("Enviar") {
                    guard let image=observer.image else{return}
                    assistant.analyzeWindow(image:image,ocr:"",question:question,useGPT:true);observer.discard();dismiss()
                }
            } message: {Text("La imagen puede contener datos personales. Solo se enviará esta ventana y la pregunta; no se ejecutará ninguna acción. Revisa la captura antes de confirmar.")}
    }
}

