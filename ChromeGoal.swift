import Foundation

// Only user language creates a plan. Web content supplies candidates, never new steps.
enum TabInstruction:Equatable {
    case follow(String), expand(String), activate(String), locate(String), summary, question(String)
    var label:String {
        switch self {
        case .follow(let q):return "Seguir «\(q)»"
        case .expand(let q):return "Desplegar «\(q)»"
        case .activate(let q):return "Abrir «\(q)»"
        case .locate(let q):return "Buscar «\(q)» en el texto"
        case .summary:return "Resumir en este Mac"
        case .question(let q):return "Responder con la lectura · " + q
        }
    }
    var target:String? {
        switch self { case .follow(let s),.expand(let s),.activate(let s): return s; default:return nil }
    }
    var isSummary:Bool {
        switch self { case .summary,.question:return true; default:return false }
    }
}

struct TabRequest:Equatable {
    var start:URL?
    var actions:[TabInstruction] = []
    var inquiry:Inquiry?
    var sample:Bool { start == ChromeSample.index }
    static var demo:Self { .init(start:ChromeSample.index,actions:[.expand("Ver temas"),.follow("Magnetismo"),.summary]) }
    var labels:[String] {
        let first = start == nil ? ["Leer la pestaña seleccionada"] :
            [sample ? "Abrir la práctica en Chrome" : "Abrir en Chrome · " + (start?.absoluteString ?? ""), "Leer la nueva pestaña"]
        return first + actions.map(\.label)
    }
}

enum TabRoute:Equatable {
    case plan(TabRequest), clarify
    static let help = "Puedo leer la pestaña de Chrome que elijas, buscar texto, seguir un enlace o desplegar un apartado. Prueba «En Chrome, sigue el enlace Domain Names y resúmelo». No he realizado ninguna acción."
    static func parse(_ raw:String)->TabRoute? {
        if let route=Inquiry.route(raw) {return route}
        let text = IntentRouter.clean(raw)
        let q = IntentRouter.normalized(text)
        let explicit = q.has(#"\b(?:google )?chrome\b"#)
        let tab = q.has(#"\b(?:esta pestana|(?:la |mi )?pestana (?:actual|activa|de (?:google )?chrome|que tengo abierta))\b"#)
        guard tab || explicit else {return nil}
        if ["pestana de chrome","mi pestana de chrome","pestana actual","control de chrome","controla chrome"].contains(q) {return .plan(.init())}
        if ["prueba de chrome","prueba chrome","demo de chrome","prueba la navegacion en chrome","prueba jarvis en chrome"].contains(q) { return .plan(.demo) }
        let read = q.has(#"\b(?:lee\w*|resum\w*|de que (?:va|trata|habla)|en que consiste|contenido|botones|enlaces|pestana|pestanas|que (?:hay|pone|dice|ves|tengo abierto)|analiza\w*|mira\w*|explica\w*|ideas principales|sigue|pulsa\w*|despliega\w*|clic|click|pincha\w*|expande\w*)\b"#)
        // Leave ordinary launches and searches to the existing browser router.
        guard tab || read || q.has(#"^(?:en (?:google )?chrome|chrome)\s*[,;:]"#) else {return nil}
        guard raw.count <= 640, !q.has(CommandPlanner.risk), !q.has(#"\b(?:no|ni|nunca|omite|oculta|salta|cancela|acepta|modifica|rechaza|vota|rellena|suscribe\w*|apunta\w*|inscrib\w*)\b"#),MemoryPrivacy.safeContent(raw) else {return .clarify}
        if q.has(#"^(?:abre\w*|entra en|visita) (?:google )?(?:chrome|classroom|notion|drive)\b"#) {return .clarify}
        var clean = text.replacingOccurrences(of:#"^(?:(?:me )?(?:puedes|podr[ií]as)|quiero que|necesito que|me gustar[ií]a que)\s+"#,with:"",options:[.regularExpression,.caseInsensitive])
        clean = clean.replacingOccurrences(of:#"^(?:me )?(?:resumas|resumieras|hagas un resumen de) "#,with:"resumeme ",options:[.regularExpression,.caseInsensitive])
        clean = clean.replacingOccurrences(of:#"^(?:en |desde |usando |con )?(?:google )?chrome\s*[:,;]?\s*"#,with:"",options:[.regularExpression,.caseInsensitive])
        clean = clean.replacingOccurrences(of:#"\s+(?:en|de|desde|con|del|usando) (?:mi )?(?:google )?chrome\b"#,with:"",options:[.regularExpression,.caseInsensitive])
        let separator = #"\s*(?:[,;]\s*(?:y\s+)?|(?:\s+y\s+|\s+)(?=(?:luego|despu[eé]s|a continuaci[oó]n)\b)|\s+y\s+(?=(?:res[uú]m\w*|lee\w*|l[eé]e\w*|abre\w*|dime|sigue|pulsa\w*|haz\w*|busca\w*|localiza\w*|encuentra\w*|entra|ve|despliega\w*|expande\w*|dame|pincha\w*)\b))(?:(?:luego|despu[eé]s|a continuaci[oó]n)\s*[,]?\s*)?"#
        let parts = clean.replacingOccurrences(of:separator,with:"\n",options:[.regularExpression,.caseInsensitive])
            .components(separatedBy:"\n").map{IntentRouter.clean($0)}
        guard !parts.isEmpty, parts.count <= 5, !parts.contains(where:\.isEmpty) else {return .clarify}
        var req = TabRequest()
        let scope = #"(?:esta|esa|mi|la)(?: (?:pagina|web|pestana))(?: web)?(?: actual| activa| abierta| que (?:tengo|esta) abierta| que estoy viendo)?"#
        for (i,p) in parts.enumerated() {
            var v = IntentRouter.normalized(p)
            if i == 0,case .plan(let r)? = WebIntent.route(p),r.mode == .address,
               let url = WebURLPolicy.parsed(r.input),ReadingStep.publicPage(url),ChromeGuard.destination(url),
               r.topic.isEmpty,r.follow.isEmpty {
                req.start = url;continue
            }
            v = v.replacingOccurrences(of:"^(?:en|desde|dentro de) " + scope + #"\s+"#,with:"",options:.regularExpression)
            v = v.replacingOccurrences(of:#"\s+(?:en|de|dentro de) "# + scope + "$",with:"",options:.regularExpression)
            v = v.replacingPattern(#"^(?:dime |cuentame )?(?:de que va|de que trata|en que consiste) "#,"resume ")
            v = v.replacingPattern(#"^(?:pulsa en|pincha sobre|haz clic sobre|haz click sobre) "#,"pulsa ")
            if v.has(#"^(?:que ves|que hay|que pone|que dice|que tengo abierto|que estoy viendo|que hay abierto|que enlaces hay|que botones hay|que enlaces y botones hay|que botones y enlaces hay|muestrame la pestana|lee la pestana)$"#) {continue}
            if v.has(#"^(?:lee\w*|analiza\w*|mira\w*|revisa\w*|muestra\w*|dime|que|que tengo|ensena\w*) (?:el |los |la |las )?(?:(?:enlaces|botones|controles)(?: y (?:los )?(?:enlaces|botones))?(?: hay| tiene)?|contenido|que (?:dice|hay|pone|ves|tengo abierto)|hay|ves|tengo abierto|pone|dice|aparece)$"#) ||
                v.has(#"^(?:lee\w*|analiza\w*|mira\w*|revisa\w*|muestra\w*|dime que (?:dice|pone)|que (?:pone|dice)) "# + scope + "$") ||
                v.has("^(?:" + scope + #")$|^(?:lee|leela|leelo|leeme|revisa|mira|controla|lista los enlaces)$"#) {
                continue
            }
            if v.has(#"^(?:resumeme|resume|resumir|resumelo|resumela|resumemelo|resumemela|hazme un resumen|haz un resumen|dame (?:las )?ideas principales|de que (?:trata|va))(?: (?:de )?(?:"# + scope + #"|lo que (?:ves|hay|tengo abierto)|su contenido|el contenido|el texto|esto|lo que dice|el destino|la pagina de destino))?$"#) {
                guard i == parts.count-1 else {return .clarify}
                req.actions.append(.summary); continue
            }
            if v.has(#"^(?:que dice sobre|que pone sobre|que significa|que dice de|explicame|de que habla|como se|donde (?:pone|dice)) "#), i == parts.count-1 {
                req.actions.append(.question(v)); continue
            }
            guard req.actions.count < 3, !req.actions.contains(where:{ if case .locate = $0 { return true };return false }) else {return .clarify}
            let rules:[(String,(String)->TabInstruction)] = [
                (#"^(?:busca\w*|localiza\w*|encuentra\w*) (?:la palabra |el texto |el termino )?(.+)$"#,TabInstruction.locate),
                (#"^(?:despliega\w*|expande\w*|amplia\w*|(?:pulsa\w*|abre\w*|haz clic en|haz click en|pincha en) (?:el )?boton) (?:(?:el )?(?:apartado|menu|boton) )?(.+)$"#,TabInstruction.expand),
                (#"^(?:sigue|visita|(?:entra en|ve a|abre\w*|pulsa\w*|haz clic en|haz click en|pincha en) (?:el |un )?(?:enlace|link)) (?:(?:el |un )?(?:enlace|link) )?(?:(?:de|llamado|que dice) )?(.+)$"#,TabInstruction.follow),
                (#"^(?:entra en|ve a|abre\w*|pulsa\w*|haz clic en|haz click en|pincha en|toca) (.+)$"#,TabInstruction.activate)]
            var matched = false
            for (pattern,make) in rules {
                guard let part = v.group(pattern) else {continue}
                let name = part.trimmingCharacters(in:.whitespacesAndNewlines.union(.init(charactersIn:"“”«»\"'‘’")))
                guard ChromeGuard.label(name), !name.has(#"\b(?:despues|luego|y tambien|o bien)\b|://|[;/]"#) else {return .clarify}
                req.actions.append(make(name));matched = true; break
            }
            if !matched {return .clarify}
        }
        return .plan(req)
    }
}

enum ChromeGuard {
    static func key(_ raw:String)->String {
        ControlIntent.normalize(raw).replacingOccurrences(of:#"\s+"#,with:" ",options:.regularExpression)
    }
    static func readable(_ url:URL)->Bool {
        if ChromeSample.contains(url) {return true}
        guard url.scheme == "https",WebURLPolicy.parsed(url.absoluteString) != nil,
              let host = url.host?.lowercased(), !unsafePath(url.path), MemoryPrivacy.safeContent(url.absoluteString) else {return false}
        let sensitive = ["accounts.google.com","passwords.google.com","mail.google.com","wallet.google.com","icloud.com","paypal.com","banking","login.live.com"]
        return !sensitive.contains(where:{ host == $0 || host.hasSuffix("."+$0) })
    }
    static func unsafePath(_ path:String)->Bool {
        let raw = (path.removingPercentEncoding ?? path)
        let q = DocumentTerms.normalized(raw)
        return q.has(#"\b(?:api|signout|logout|sign out|log out|login|log in|signin|sign in|signup|authorize|oauth|account|settings|passwords?|sessions?|confirm|payment|pay|billing|checkout|cart|orders?|purchase|subscribe|unsubscribe|invites?|join|login|token|banco|banca|pago|carrito|clave|cuenta|iniciar sesion|cerrar sesion|enviar|borrar|eliminar|entregar|edit|delete|remove|send|submit|publish|reset|download|descargar|upload|save|accept|consent|compartir)\b"#)
            || raw.has(#"(?i)\.(?:exe|app|tar|dmg|zip|gz|pkg|pdf|mobileconfig|ics|docx|xlsx|pptx|command|sh)$"#)
    }
    static func destination(_ url:URL)->Bool {
        readable(url) && url.query == nil && url.fragment == nil && !url.absoluteString.contains("%25")
    }
    static func mayFollow(_ from:URL,_ to:URL)->Bool {
        if ChromeSample.contains(from) || ChromeSample.contains(to) {return from == ChromeSample.index && to == ChromeSample.lesson}
        return destination(to) && WebURLPolicy.sameOrigin(from,to) && WebURLPolicy.documentIdentity(from) != WebURLPolicy.documentIdentity(to)
    }
    static func label(_ raw:String)->Bool {
        let q = DocumentTerms.normalized(raw)
        return raw.count <= 150 && MemoryPrivacy.safeContent(raw) && !ControlIntent.risky(q,bundle:"com.google.Chrome") &&
            !q.has(CommandPlanner.risk) && !q.has(#"\b(?:buy|checkout|sign in|sign up|log in|log out|delete|edit|subscribe|unsubscribe|download|upload|checkout|publish|register|invite|save|consent|allow|agree|accept|join|deny|reject|confirm|confirmar|confirma|proceed|continue|acepto|aceptar|rechazar|permitir|iniciar sesion|suscribirse|registrarse|inscribirse|unirse|continuar|guardar|finalizar|entrega|opciones de pago|actualizar|acceder|autorizar|cuenta|pedido|configuracion|ajustes|editar|facturacion|anadir al carrito)\b"#)
            && !raw.unicodeScalars.contains{CharacterSet.controlCharacters.contains($0) || CharacterSet.illegalCharacters.contains($0) || (0x202A...0x202E).contains($0.value) || (0x2066...0x2069).contains($0.value)}
    }
    static func display(_ url:URL)->String {
        if ChromeSample.contains(url) {return url == ChromeSample.index ? "Práctica local · Física" : "Práctica local · Magnetismo"}
        return url.host ?? "Chrome"
    }
}

enum ChromeSample {
    static let index = Bundle.main.bundleURL.appendingPathComponent("Contents/Resources/JarvisPractica.html")
    static let lesson = Bundle.main.bundleURL.appendingPathComponent("Contents/Resources/JarvisMagnetismo.html")
    static func contains(_ url:URL)->Bool {url == index || url == lesson}
    static let style = """
    <!doctype html><html lang="es"><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
    <style>
    *{box-sizing:border-box}body{margin:0;background:#0a101e;color:#eef4ff;font:18px/1.65 system-ui,-apple-system,sans-serif}
    main{max-width:760px;margin:9vh auto;padding:32px}small{color:#8eddec;font-weight:600;letter-spacing:.08em}h1{font-size:clamp(34px,6vw,57px);font-weight:620;letter-spacing:-.043em;line-height:1.04;margin:24px 0}
    p{color:#c7d7e9}details,article{margin-top:30px;border:1px solid #2a405a;border-radius:20px;background:#111e33;padding:21px 26px}
    summary{cursor:pointer;font-weight:600}a{display:block;color:#78dcfc;padding:14px 0;text-underline-offset:5px}
    strong{color:#b4adff}article p:last-child{margin-bottom:0}article p:first-child{margin-top:0}
    </style>
    """
    static let intro = style + """
    <title>Física · Práctica de Jarvis</title><main><small>JARVIS &nbsp; / &nbsp; FÍSICA</small>
    <h1>Repaso de Física</h1><p>Esta práctica funciona sin conexión.</p>
    <p>La cinemática estudia cómo se mueven los cuerpos. Para describir un movimiento se usan la posición, la velocidad y la aceleración respecto a un sistema de referencia.</p>
    <details><summary>Ver temas</summary><p>La gravitación explica la atracción entre cuerpos con masa. Según la ley de Newton, si duplicas la distancia entre dos masas puntuales, la fuerza se reduce a la cuarta parte.</p><a href="JarvisMagnetismo.html">Magnetismo</a></details></main></html>
    """
    static let page = style + """
    <title>Magnetismo · Práctica de Jarvis</title><main><small>FÍSICA &nbsp; / &nbsp; 2.º DE BACHILLERATO</small>
    <h1>Magnetismo</h1>
    <p>Un campo magnético uniforme puede curvar la trayectoria de una partícula cargada sin cambiar su rapidez.</p>
    <article><p><strong>Fuerza magnética.</strong> La fuerza es perpendicular a la velocidad y al campo. Su módulo es |q| v B sen θ, donde θ es el ángulo entre la velocidad y el campo.</p>
    <p><strong>Movimiento circular.</strong> Si la velocidad es perpendicular al campo y solo actúa la fuerza magnética, el radio es r = m v / (|q| B) en el régimen no relativista.</p>
    <p><strong>Trabajo.</strong> Al ser perpendicular al desplazamiento, la fuerza magnética no realiza trabajo. La energía cinética se mantiene constante.</p></article></main></html>
    """
    static func generate() throws {
        for (url,source) in [(index,intro),(lesson,page)] {
            try source.write(to:url,atomically:true,encoding:.utf8)
        }
    }
}

