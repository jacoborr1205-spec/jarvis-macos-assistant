import SwiftUI

struct InquiryPanel:View {
    @ObservedObject var model:ChromeSession
    @State private var showTrail=false
    @State private var showSources=false

    var body:some View {
        if let goal=model.request.inquiry {
            VStack(alignment:.leading,spacing:14) {
                if model.phase == .review {
                    review(goal)
                } else {
                    HStack(spacing:10) {
                        Image(systemName:model.phase == .done ? "checkmark.circle.fill":"scope")
                            .foregroundStyle(model.resultKind?.degraded == true ? .orange : mintLight)
                        VStack(alignment:.leading,spacing:3) {
                            Text(verbatim:goal.topic).font(.system(size:18,weight:.semibold)).textSelection(.enabled)
                            Text(verbatim:model.phase == .done ? model.resultSource : goal.scope.rawValue+" · "+goal.format.rawValue)
                                .font(.callout).foregroundStyle(mutedInk).lineLimit(2).textSelection(.enabled)
                        }
                        Spacer()
                        if model.phase == .done {
                            Button(showTrail ? "Ocultar pasos":"Ver pasos") {showTrail.toggle()}
                        }
                    }
                    if model.phase != .done || showTrail {trail}
                    if model.phase == .choose && !model.fileChoices.isEmpty {filePicker.id("choices")}
                    if model.phase == .done,let answer=model.resultKind {result(answer)}
                }
            }.frame(maxWidth:.infinity,alignment:.leading)
                .onChange(of:model.phase) { _,_ in showTrail=false;showSources=false }
        }
    }
    private func review(_ goal:Inquiry)->some View {
        VStack(alignment:.leading,spacing:15) {
            VStack(alignment:.leading,spacing:9) {
                SectionName("Qué quieres entender")
                TextField("Escribe un tema, por ejemplo, magnetismo",text:$model.editTopic)
                    .textFieldStyle(.plain).font(.system(size:19,weight:.medium))
                    .padding(.horizontal,13).frame(height:42).insetSurface(skyBlue)
                if !model.editTopic.isEmpty && model.correctedTopic==nil {
                    Text("Escribe solo el nombre del tema.").font(.caption).foregroundStyle(.orange)
                }
                Picker("Resultado",selection:$model.editFormat) {
                    ForEach(Inquiry.Format.allCases,id:\.self) {format in Text(format.rawValue).tag(format)}
                }.pickerStyle(.segmented).labelsHidden()
            }
            VStack(alignment:.leading,spacing:10) {
                SectionName("Dónde buscar")
                Picker("Fuente",selection:Binding(get:{goal.scope},set:{model.editSource($0)})) {
                    ForEach(Inquiry.Scope.allCases,id:\.self){scope in Text(scope.rawValue).tag(scope)}
                }.pickerStyle(.segmented).labelsHidden().disabled(model.loading)
                if goal.scope.needsFolder {
                    HStack {
                        Button("Elegir carpeta…",systemImage:"folder") {model.chooseNotes()}
                        Text(verbatim:model.notesFolder?.path ?? "Falta elegir una carpeta").font(.caption).lineLimit(2).truncationMode(.middle).foregroundStyle(mutedInk)
                    }
                }
            }
            VStack(alignment:.leading,spacing:12) {
                if goal.scope.needsTab {
                    Label(goal.scope == .practice ? "Abriré la práctica local de Física y buscaré el tema en el texto." : "Leeré la pestaña que elijas. Si encuentro suficiente texto, me detendré ahí.",systemImage:goal.scope == .practice ? "graduationcap" : "macwindow")
                        .fixedSize(horizontal:false,vertical:true)
                    Toggle(isOn:$model.exploreLinks) {
                        VStack(alignment:.leading,spacing:5) {
                            Text("Permitir hasta tres acciones de navegación").fontWeight(.medium)
                            Text("Solo índices desplegables, secciones relacionadas y enlaces del mismo sitio. Si hay dudas, te pediré que elijas.").font(.caption).foregroundStyle(mutedInk).fixedSize(horizontal:false,vertical:true)
                        }
                    }.toggleStyle(.switch).controlSize(.small)
                }
                if goal.scope.needsFolder {
                    Label((goal.scope == .combined ? "Si Chrome no aporta suficiente texto, buscaré" : "Buscaré")+" por nombre y, si hace falta, por contenido. Leeré hasta 12 PDF, TXT o MD de la carpeta y sus subcarpetas, con un máximo de 30 páginas por archivo.",systemImage:"folder")
                        .fixedSize(horizontal:false,vertical:true)
                }
                if goal.scope == .practice {
                    Divider()
                    Text("Prueba con cinemática, gravitación o magnetismo. El recorrido cambia según lo que encuentre.")
                        .font(.callout).foregroundStyle(cyan).fixedSize(horizontal:false,vertical:true)
                }
            }.font(.system(size:13)).lineSpacing(2).frame(maxWidth:.infinity,alignment:.leading).padding(16).insetSurface(iris)
        }
    }
    private var trail:some View {
        VStack(alignment:.leading,spacing:10) {
            SectionName("Cómo avancé")
            ForEach(model.trace) {step in
                HStack(alignment:.top,spacing:10) {
                    Image(systemName:"circle.fill").font(.system(size:7)).foregroundStyle(cyan).padding(.top,5)
                    VStack(alignment:.leading,spacing:3) {
                        Text(verbatim:step.title).fontWeight(.medium)
                        Text(verbatim:step.detail).font(.caption).foregroundStyle(mutedInk)
                    }
                }.fixedSize(horizontal:false,vertical:true)
            }
            if model.phase == .working {Text(model.activity).foregroundStyle(cyan).font(.callout)}
        }.frame(maxWidth:.infinity,alignment:.leading).padding(15).insetSurface()
    }
    private var filePicker:some View {
        VStack(alignment:.leading,spacing:9) {
            SectionName("Apuntes con contenido relacionado")
            ForEach(model.fileChoices) {file in
                HStack {
                    VStack(alignment:.leading,spacing:4) {
                        Text(verbatim:file.candidate.relativePath).fontWeight(.medium).lineLimit(2)
                        Text(verbatim:file.matches.first?.text ?? "").font(.caption).foregroundStyle(mutedInk).lineLimit(2)
                    }
                    Spacer()
                    Button("Usar este") {model.chooseFile(file)}
                }.padding(12).insetSurface(skyBlue)
            }
        }
    }
    private func result(_ answer:InquiryAnswer)->some View {
        VStack(alignment:.leading,spacing:14) {
            VStack(alignment:.leading,spacing:10) {
                SectionName(answer.generated ? "Respuesta local" : "Texto de la fuente")
                Text(verbatim:answer.text).font(.system(size:14)).lineSpacing(4).textSelection(.enabled)
                    .fixedSize(horizontal:false,vertical:true)
            }.frame(maxWidth:.infinity,alignment:.leading).padding(16).insetSurface(cyan)
            if let file=model.fromFile {
                Text(verbatim:file.candidate.relativePath).font(.caption).foregroundStyle(mutedInk).textSelection(.enabled)
            } else if let url=model.page?.url,!ChromeSample.contains(url),url.query==nil,url.fragment==nil {
                Text(verbatim:url.absoluteString).font(.caption).foregroundStyle(cyan).textSelection(.enabled)
            }
            if model.resultPartial {Text("Lectura parcial de la fuente.").font(.caption).foregroundStyle(.orange)}
            if answer.generated {
                DisclosureGroup(isExpanded:$showSources) {
                    ForEach(Array(model.evidence.enumerated()),id:\.offset) {n,item in
                        VStack(alignment:.leading,spacing:5) {
                            Text("[\(n+1)]  "+item.location).foregroundStyle(cyan).fontWeight(.medium)
                            Text(verbatim:item.text).lineSpacing(3).textSelection(.enabled)
                        }.frame(maxWidth:.infinity,alignment:.leading).padding(.vertical,8)
                    }
                } label:{Text("Consultar fragmentos (\(model.evidence.count))").fontWeight(.medium)}
                Text("Comprueba los detalles con la fuente. La respuesta del modelo puede contener errores.").font(.caption).foregroundStyle(mutedInk)
            }
        }
    }
}
