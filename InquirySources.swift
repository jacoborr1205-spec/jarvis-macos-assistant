import Foundation

struct InquiryFile:Identifiable,Sendable {
    let candidate:DocumentCandidate
    let root:URL
    let matches:[Evidence]
    let extract:DocumentExtract
    let named:Bool
    var id:String {candidate.id}
    var verified:Bool {LocalDocuments.revalidate(candidate,root:root)}
}

struct NotesSurvey:Sendable {
    var candidates=[InquiryFile]()
    var checked=0
    var byContent=false
    var partial=false
    var problem:String?
    var summary:String {
        let detail = checked==1 ? "1 archivo revisado" : "\(checked) archivos revisados"
        return detail + (byContent ? " · búsqueda ampliada al contenido" : " · por nombre y texto") + (partial ? " · cobertura parcial" : "")
    }
    static let maxFiles=12
    static let maxPages=30
    // First check promising filenames; if none contains the subject, widen
    // to other readable files *inside* the same user-selected directory.
    static func scan(_ raw:URL,goal:Inquiry)->Self {
        var report=Self()
        guard goal.scope.needsFolder,Inquiry.topicFrom(goal.topic) != nil,
              let root=LocalDocuments.validatedRoot(raw),root==raw else {
            report.problem="No puedo comprobar la carpeta elegida. Vuelve a seleccionarla."
            return report
        }
        let deadline=Date().addingTimeInterval(22)
        let result=LocalDocuments.search(root:root,query:"",kind:.all,mode:.name,entryLimit:2000,timeLimit:6)
        guard result.error==nil else {report.problem=result.error;return report}
        report.partial=result.partial
        let matcher=TopicMatcher(goal.topic)
        let allowed=result.files.filter { $0.readable && MemoryPrivacy.safeContent($0.name) }
        let groups=Dictionary(grouping:allowed){matcher.matches($0.url.deletingPathExtension().lastPathComponent)}
        let rest=groups[false] ?? []
        for named in [true,false] {
            if !named && !report.candidates.isEmpty {break}
            let entries=named ? (groups[true] ?? []) : rest
            if !named && !entries.isEmpty {report.byContent=true}
            for file in entries {
                guard !Task.isCancelled,Date()<deadline,report.checked<maxFiles,report.candidates.count<5 else {
                    report.partial=true;return report
                }
                report.checked+=1
                guard LocalDocuments.revalidate(file,root:root) else {report.partial=true;continue}
                var result=LocalDocuments.read(file,root:root,topic:goal.topic,exercises:false,pageLimit:maxPages,deadline:deadline,fragmentLimit:12)
                if result.partial || result.error != nil {report.partial=true}
                guard result.error==nil else {continue}
                var rows=[Evidence](),used=Set<String>()
                var fragments=[DocumentFragment]()
                for section in result.fragments where rows.count<5 {
                    let found=matcher.evidence(in:section.text,location:section.location)
                    for row in found where rows.count<5 && used.insert(row.text).inserted {
                        rows.append(row)
                        fragments.append(.init(id:fragments.count,page:section.page,text:row.text,exercise:nil))
                    }
                }
                guard !rows.isEmpty,!Task.isCancelled,LocalDocuments.revalidate(file,root:root) else {continue}
                result.fragments=fragments
                report.candidates.append(.init(candidate:file,root:root,matches:rows,extract:result,named:named))
            }
        }
        return report
    }
}

enum InquiryIssue:LocalizedError {
    case absent(String),changed,choice,invalid
    var errorDescription:String? {
        switch self {
        case .absent(let reason):return reason
        case .changed:return "La fuente cambió durante la consulta. Revisa el objetivo y vuelve a elegirla."
        case .choice:return "He encontrado el tema en varios archivos. Elige cuál quieres usar."
        case .invalid:return "Revisa el tema y elige una fuente."
        }
    }
}

struct InquiryStep:Identifiable {
    let id=UUID()
    let title:String
    var detail:String
    init(_ title:String,_ detail:String="") {self.title=title;self.detail=detail}
}

