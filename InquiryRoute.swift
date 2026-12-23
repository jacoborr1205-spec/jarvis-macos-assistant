import Foundation

// Only user language can set a topic, scope and output. A correction produces
// another proposal, never an authorization to use an earlier tab or folder.
struct Inquiry:Equatable,Sendable {
    enum Scope:String,CaseIterable,Sendable {
        case tab="Chrome", notes="Apuntes", combined="Chrome y apuntes", practice="Práctica"
        var needsTab:Bool {self != .notes}
        var needsFolder:Bool {self == .notes || self == .combined}
    }
    enum Format:String,CaseIterable,Sendable {
        case explain="Explicación", summary="Resumen", quotes="Fragmentos"
    }
    let topic:String
    var scope:Scope
    var format:Format
    var request:TabRequest {TabRequest(start:scope == .practice ? ChromeSample.index:nil,inquiry:self)}
    static let demo = Inquiry(topic:"magnetismo",scope:.practice,format:.explain)
    static let help = "Indica el tema y dónde quieres que lo busque. Por ejemplo, «Investiga el magnetismo en Chrome y explícamelo» o «Busca la ley de Hess en mis apuntes y resúmela»."

    static func topicFrom(_ raw:String)->String? {
        let edges=CharacterSet(charactersIn:"“”«»\"'‘’ ")
        var v=IntentRouter.clean(raw).trimmingCharacters(in:edges)
        for prefix in [#"^(?:el|las?|los|un|una) "#,#"^(?:apartado|tema|cap[ií]tulo) (?:sobre |de |del )?"#,#"^(?:el|las?|los) "#] {
            v=v.replacingPattern(prefix)
        }
        v=v.trimmingCharacters(in:edges)
        let n=IntentRouter.normalized(v)
        guard (2...100).contains(v.count),!DocumentTerms.tokens(v).isEmpty,
              v.has(#"^[\p{L}\d][\p{L}\d ’'\-]*$"#),n.split(separator:" ").count<=12,
              MemoryPrivacy.safeContent(v),!n.has(CommandPlanner.risk),!n.has(GoalPlanner.unsupported),
              !n.has(#"\b(?:no|tampoco|sin|nunca|ni|salvo|excepto|o|despues|luego|abre\w*|abrir|inicia\w*|acepta\w*|sigue|pincha\w*|ejecuta\w*|descarga\w*|formulario|boton|enlace|chrome|google|pestana|web|pagina|busca\w*|analiza\w*|resum\w*|explica\w*|apuntes|historial|cuentas?|datos personales|carpeta|classroom|notion|drive|envia\w*|hazme|haz|quiero|ahora|lee\w*|clic|click|debes|verificacion|temas|anterior|esto|eso|todo|algo|indice|mas|informacion|ayuda)\b"#),
              !n.has(#"^(?:me|mis|mi|puedes|que|como|donde|cuando|por que|cual|desde|de|en|sobre|para|si|aqui|ahi|lo que|contenido|prueba|practica)(?: |$)|\b(?:en|de|y|si|para|a)$"#),
              !n.has(#"\by (?:\w+me|me |dame|dime|ve |trae|pon|mira|toca|prepara|muestra|coge|guard\w*)"#)
              else {return nil}
        return v
    }

    private static let practice = #"\b(?:en |de |con |usando |desde |dentro de )?(?:la |esta )?(?:practica|demo|ficha de prueba) (?:de )?(?:fisica|jarvis|autonomia)\b"#
    private static let chrome = #"\b(?:(?:desde|usando|en|con|de|dentro de|por|segun) )?(?:lo que tengo abierto en |(?:(?:la|mi|esta|esa) )?(?:pagina web|pagina|web|pestana|ventana)(?: que (?:tengo|esta) abierta| actual| abierta| activa)? (?:en |de )?)?(?:mi )?(?:google )?chrome\b|\b(?:(?:desde|usando|en|con|de|dentro de|por|segun) )?(?:esta pestana|(?:la |mi )?pestana (?:actual|activa|que tengo abierta))\b"#
    private static let notes = #"\b(?:(?:en|usando|de|con|entre|por|dentro de|segun|desde) )?(?:la carpeta de )?(?:mis|los|estos) (?:apuntes|archivos de clase|documentos de clase)\b"#
    static func route(_ raw:String)->TabRoute? {
        var q=IntentRouter.normalized(raw)
        guard q.count<=540 else {return nil}
        // Permit a specific negative condition only when it restricts a
        // read-only fallback. All other negations keep their normal meaning.
        let fallback = #"\bchrome,? (?:y,? )?si no (?:lo |la )?(?:encuentras|ves|aparece|esta|hay nada|hay informacion|sale|te sirve|tienes suficiente informacion|das con ello),? (?:mira|busca|miralo|buscalo|prueba|revisa|consulta) (?:en )?mis apuntes\b"#
        let conditional=q.has(fallback)
        if conditional {q=q.replacingPattern(fallback,"chrome y en mis apuntes")}
        q=q.replacingPattern(#"\b(?:no (?:pillo|entiendo|me queda clar[ao]|acabo de entender|consigo entender|me entero de)|me cuesta entender|ando perdid[oa] con|echame una mano con|aclarame) "#,"explicame ")
            .replacingPattern(#",? (?:¿?me (?:lo |la )?(?:aclaras|explicas)|¿?me ayudas|¿?puedes explicarmelo)$"#,"")
        if q.has(#"^(?:(?:haz|inicia|abre|ejecuta) (?:la )?)?(?:demo|prueba) (?:de )?(?:autonomia|autonoma|adaptativa)(?: de (?:chrome|jarvis))?$"#) {return .plan(demo.request)}
        let sample=q.has(practice),tab=q.has(chrome),files=q.has(notes)
        let direct=q.has(#"^(?:investiga\w*|explora\w*|indaga\w*) "#)
        guard sample || tab || files || direct else {return nil}
        let explicit=direct || q.has(#"\b(?:investiga\w*|averigua\w*|explora\w*|indaga\w*|investigues|encuentra\w* informacion|busca\w* informacion|localiza\w* informacion)\b"#)
        let seeks=q.has(#"\b(?:busca\w*|busques|encuentra\w*|encuentres|localiza\w*|mira\w*|saca\w*)\b"#)
        let answer=q.has(#"\b(?:explica\w*|expliques|entender|resum\w*|sintetiza\w*|entienda|ideas principales|lo importante|dime que|cuentame|en que consiste|fragmentos|parrafos|citas textuales)\b"#)
        let asks=q.has(#"\b(?:explicame|entender|me explicas|explicarme|que dice\w* (?:sobre|de)|hablame de|hazme un resumen (?:sobre|del tema|de [\w]+ en)|resumeme .+ en (?:mis apuntes|chrome))\b"#)
        guard sample || explicit || (seeks && (answer || conditional)) || asks else {return nil}
        if !sample && q.has(#"\b(?:abre\w*|visita|despliega\w*|entra|sigue|pulsa\w*|link|enlace|https?|www|pulsar|ve a|boton)\b"#) {return nil}
        if q.has(#"\b(?:archivo|pdf|pdfs|documento|descargas|escritorio)\b"#) && !sample {return nil}
        guard MemoryPrivacy.safeContent(raw),!q.has(CommandPlanner.risk),!q.has(GoalPlanner.unsupported),
              !q.has(#"\b(?:no|nunca|ni|excepto|omite|sin|alternativa|ignorar|solo en|privad\w*|siempre|cada dia|todos los dias)\b"#),
              !(sample && files) else {return .clarify}
        var v=q
        if tab && files {
            guard let t=q.range(of:chrome,options:.regularExpression),let f=q.range(of:notes,options:.regularExpression),
                  t.upperBound<=f.lowerBound,
                  String(q[t.upperBound..<f.lowerBound]).has(#"^\s*,?\s*y(?: luego)?\s*$"#) else {return .clarify}
            v.replaceSubrange(t.lowerBound..<f.upperBound,with:" ")
        } else {
            if sample {v=v.replacingPattern(practice," ")}
            if tab {v=v.replacingPattern(chrome," ")}
            if files {v=v.replacingPattern(notes," ")}
        }
        let source:Scope=sample ? .practice : (tab && files ? .combined : (files ? .notes : .tab))
        v=v.replacingPattern(#"[,;:¡!¿?]+"#," ").replacingPattern(#"\s+"#," ").trimmingCharacters(in:.whitespaces)
        v=v.replacingPattern(#"^(?:porfa|por favor|oye) "#)
        v=v.replacingPattern(#"^(?:(?:me )?(?:puedes|podrias)|quiero que(?: me)?|necesito que(?: me)?|me gustaria que|a ver si (?:me )?puedes|me puedes ayudar a) "#)
        v=v.replacingPattern(#"^(?:porfa|por favor|oye|me) "#).replacingPattern(#" (?:porfa|por favor|para mi|porfi)$"#)
        let explains=q.has(#"\b(?:explica\w*|expliques|entender|en que consiste)\b"#)
        let summarize=q.has(#"\b(?:resum\w*|ideas principales|sintetiza\w*)\b"#) || (!explains && q.has(#"\blo importante\b"#))
        let format:Format=summarize ? .summary :
              q.has(#"\b(?:fragmentos|citas textuales|coincidencias|parrafos)\b"#) ? .quotes : .explain
        let end = #"\s+(?:y |para )?(?:luego )?(?:me (?:lo |la )?)?(?:resum(?:e|elo|ela|emelo|emela|as|ir|irlo|irla|elo todo)|explic(?:a|ame|amelo|amela|armelo|arlo|arla|as|aselo|ame eso)|expliques|dime (?:lo importante|que es|de que va)|saca(?:me)? (?:las )?ideas principales|sintetiza(?:lo|la)?|(?:dame|hazme|haz|quiero) (?:un (?:breve )?resumen|las ideas principales|lo importante|una explicacion))(?: (?:breve|corto|facil|en pocas palabras|para que lo entienda|con tus palabras|en tres puntos|en 3 puntos|lo importante))?$"#
        v=v.replacingPattern(end)
        let initial=v
        v=v.replacingPattern(#"^(?:ayudame a (?:entender|repasar)|(?:necesito|quiero|me gustaria) (?:entender|repasar|investigar|saber)|explica(?:me|rme|s)?|hablame de|hazme un resumen|resumeme|dime que (?:hay|pone|dice)|que (?:dice|pone)|cuentame|dame (?:las )?ideas principales|busca(?:me|rme|r)?|busques|averigua(?:me|r)?|indaga|mira(?:me)?|encuentra(?:me)?|encuentres|localiza(?:me)?|investiga(?:me|r)?|investigues|explora(?:me)?|saca(?:me)?) "#)
        if v==initial && !sample {return explicit || files ? .clarify:nil}
        v=v.replacingPattern(#"^(?:todo lo que (?:haya|encuentres|dice|pone)|lo que (?:dice|pone|hay)|informacion|info|los fragmentos|los parrafos|las citas textuales|las coincidencias|un resumen|datos|algo) "#)
        v=v.replacingPattern(#"^(?:sobre|acerca de|de|del|en|que es|en que consiste|como funciona|lo de|lo del) "#)
        v=v.replacingPattern(#"^(?:que es|como funciona|en que consiste|el tema de) "#)
        guard let topic=topicFrom(v) else {return .clarify}
        return .plan(Inquiry(topic:topic,scope:source,format:format).request)
    }
    func revised(_ raw:String)->Inquiry? {
        let q=IntentRouter.normalized(raw)
        guard let term=q.group(#"^(?:y ahora|y sobre|y del?|y de la|y que (?:dice|hay) (?:de|sobre)|ahora (?:haz )?lo mismo (?:con|para|sobre)|lo mismo (?:con|para|sobre)|mejor (?:sobre|con)|no[,]? mejor|cambia el tema a) (.+)$"#),
              let topic=Self.topicFrom(term) else {return nil}
        return Inquiry(topic:topic,scope:scope,format:format)
    }
}
