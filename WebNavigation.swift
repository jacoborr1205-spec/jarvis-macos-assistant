import SwiftUI
import AppKit
import WebKit

// The browser's tool contract contains only typed, user-authorized read/navigation
// operations. Page text is data, never an instruction to this executor.
enum WebAddressMode: String, CaseIterable, Identifiable {
    case address = "Dirección", google = "Google", wikipedia = "Wikipedia"
    var id: String { rawValue }
}

struct WebRequest {
    var input = ""
    var mode: WebAddressMode = .address
    var topic = ""
    var follow = ""
    var summarize = false
}

enum WebRoute {
    case plan(WebRequest), clarify(String)
}

enum WebURLPolicy {
    static func parsed(_ raw: String) -> URL? {
        let cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty, cleaned.count <= 2048,
              !cleaned.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }),
              !cleaned.contains(" "), !cleaned.contains("\\") else { return nil }
        let value = cleaned.contains("://") ? cleaned : "https://" + cleaned
        guard var parts = URLComponents(string: value),
              parts.scheme?.lowercased() == "https",
              let host = parts.host?.lowercased(), !host.isEmpty,
              parts.user == nil, parts.password == nil, parts.port == nil || parts.port == 443,
              validHost(host) else { return nil }
        parts.scheme = "https"; parts.host = host
        if parts.port == 443 { parts.port = nil }
        guard let url = parts.url, !sensitive(url) else { return nil }
        return url
    }
    static func validHost(_ host: String) -> Bool {
        guard host.count <= 253, !host.hasSuffix("."), !host.contains(":"),
              host != "localhost", !host.hasSuffix(".local"), !host.hasSuffix(".internal"),
              !host.hasSuffix(".localhost"), !host.hasSuffix(".lan"), !host.hasSuffix(".home"), !host.hasSuffix(".onion"),
              !host.hasSuffix(".arpa") else { return false }
        let parts = host.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count >= 2, let top = parts.last, top.count >= 2,
              top.allSatisfy({ $0.isASCII && ($0.isLetter || $0 == "-") }) else { return false }
        return parts.allSatisfy { part in
            !part.isEmpty && part.count <= 63 && part.first != "-" && part.last != "-" &&
                part.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }
        }
    }
    static func sensitive(_ url: URL) -> Bool {
        let parts = URLComponents(url: url, resolvingAgainstBaseURL: false)
        let segments = url.path.split(separator: "/").map { DocumentTerms.normalized(String($0)) }
        let blocked: Set<String> = ["delete","remove","destroy","logout","log out","signout","sign out","unsubscribe",
                                    "checkout","purchase","buy","pay","payment","order","submit","send","publish","authorize",
                                    "oauth","login","signin","sign in","reset password","borrar","eliminar","comprar","pagar","enviar","cerrar sesion"]
        if segments.contains(where: { blocked.contains($0) }) { return true }
        return (parts?.queryItems ?? []).contains { item in
            let key = item.name.lowercased()
            let value = DocumentTerms.normalized(item.value ?? "")
            return ["access_token","auth_token","password","secret","api_key","session","sessionid"].contains(key) ||
                (["action","do","operation","method","cmd"].contains(key) && blocked.contains(value))
        }
    }
    static func linkAllowed(_ label: String, url: URL) -> Bool {
        guard parsed(url.absoluteString) != nil else { return false }
        let q = DocumentTerms.normalized(label)
        return !IntentRouter.matches(#"^(?:buy|purchase|checkout|pay|delete|remove|send|submit|sign in|log in|log out|register|subscribe|unsubscribe|comprar|pagar|borrar|eliminar|enviar|publicar|iniciar sesion|cerrar sesion|registrarse|suscribirse|descargar)\b"#, q)
    }
    static func sameOrigin(_ a: URL, _ b: URL) -> Bool {
        a.scheme?.lowercased() == b.scheme?.lowercased() && a.host?.lowercased() == b.host?.lowercased() && (a.port ?? 443) == (b.port ?? 443)
    }
    static func documentIdentity(_ url: URL) -> String {
        var components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        components?.fragment = nil
        if components?.path.isEmpty == true { components?.path = "/" }
        return components?.url?.absoluteString ?? url.absoluteString
    }
    static func destination(_ input: String, mode: WebAddressMode) -> URL? {
        if mode == .address { return parsed(input) }
        let query = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty, query.count <= 400 else { return nil }
        var components = URLComponents(string: mode == .google ? "https://www.google.com/search" : "https://es.wikipedia.org/w/index.php")
        components?.queryItems = [URLQueryItem(name: mode == .google ? "q" : "search", value: query)]
        return components?.url.flatMap { parsed($0.absoluteString) }
    }
}

enum WebIntent {
    static func clauses(_ raw: String) -> [String] {
        let pattern = #"\s*(?:[,;]\s*)?(?:y\s+)?(?:luego|despu[eé]s|a continuaci[oó]n)\s*[:,]?\s+(?=\S)|\s*;\s*|(?:\s*,\s*(?:y\s+)?|\s+y\s+)(?:tambi[eé]n\s+)?(?=(?:sigue|encuentra\w*|localiza\w*|analiza\w*|muestra\w*|dime|lee\w*|l[eé]e\w*|[aá]bre\w*|b[uú]sca\w*|haz|pulsa\w*|pincha\w*|env[ií]a\w*|borra\w*|elimina\w*|compra\w*|paga\w*|descarga\w*|comparte\w*|registra\w*|inicia\w*|no)\b)"#
        let regex = try! NSRegularExpression(pattern: pattern, options: .caseInsensitive)
        let cleaned = IntentRouter.clean(raw)
        var parts: [String] = [], start = cleaned.startIndex
        for match in regex.matches(in: cleaned, range: NSRange(cleaned.startIndex..., in: cleaned)) {
            guard let span = Range(match.range, in: cleaned) else { continue }
            parts.append(String(cleaned[start..<span.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines))
            start = span.upperBound
        }
        parts.append(String(cleaned[start...]).trimmingCharacters(in: .whitespacesAndNewlines))
        return parts
    }
    static func route(_ raw: String) -> WebRoute? {
        let q = IntentRouter.normalized(raw)
        guard !q.isEmpty, !IntentRouter.protected(q, raw: raw) else { return nil }
        if ["web", "navegador web", "navega por internet", "navega por la web", "navegacion web"].contains(q) { return .plan(WebRequest()) }
        let parts = clauses(raw), normalized = parts.map(IntentRouter.normalized)
        guard let first = normalized.first, let original = parts.first else { return nil }
        let polite = #"(?:(?:puedes|podrias|me puedes|me podrias|quiero que|necesito que)\s+)?"#
        let navigationPrefix = "^" + polite + #"(?:navega(?:me)?\s+(?:a|por|en)|visita\w*|abre\w*|abrir|entra en|ve a|accede a|lee\w*|analiza\w*|muestra\w*)\s+"#
        let domain = #"(?:https?://\S+|(?:[A-Za-z0-9-]+\.)+[A-Za-z]{2,}(?:/[^\s,;]*)?)"#
        let named = ["wikipedia":"https://es.wikipedia.org/", "iana":"https://www.iana.org/", "boe":"https://www.boe.es/", "rae":"https://www.rae.es/"]
        let searchPrefix = "^" + polite + #"(?:busca\w*|investiga\w*|encuentra\w*) (?:en (google|internet|la web|wikipedia))\s+"#
        var request: WebRequest?
        if let match = first.range(of: searchPrefix, options: .regularExpression) {
            // A plain Google search still opens the ordinary browser. Wikipedia
            // and explicit multi-step searches use this isolated panel.
            let prefix = String(first[match])
            let webSteps = normalized.dropFirst().contains { step in
                IntentRouter.matches(#"^(?:lee\w*|analiza\w*|muestra\w*|revisa\w*) (?:la pagina|la web|el contenido|su contenido)|^(?:sigue|abre|visita|haz clic en|pulsa) (?:el |un )?enlace|^(?:encuentra\w*|localiza\w*|dime donde|busca\w* dentro|busca\w* en la pagina)"#, step)
            }
            if prefix.contains("wikipedia") || webSteps {
                let term = String(first[match.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
                request = WebRequest(input: term, mode: prefix.contains("wikipedia") ? .wikipedia : .google)
            }
        } else if let span = first.range(of: navigationPrefix, options: .regularExpression) {
            let rest = String(first[span.upperBound...]).replacingOccurrences(of: #"^(?:la (?:web|pagina)(?: web)? (?:de )?|el sitio(?: web)? (?:de )?)"#, with: "", options: .regularExpression)
            let direct = named[rest]
            let explicitWeb = IntentRouter.matches(#"\b(?:web|pagina|sitio)\b|^navega\b"#, first)
            if let direct { request = .init(input: direct) }
            else if IntentRouter.matches("^" + domain + "$", rest),
                    !IntentRouter.matches(#"\.(?:pdf|txt|docx|xlsx|pptx|md)$"#, rest) {
                // Preserve address case, escaped query and path from the original text.
                let address = original.range(of: domain, options: .regularExpression).map { String(original[$0]).trimmingCharacters(in: CharacterSet(charactersIn: ",;")) } ?? rest
                request = .init(input: address)
            } else if explicitWeb && !IntentRouter.matches(#"\b(?:classroom|notion|drive|portal)\b"#, first) {
                return .clarify("Indícame la dirección HTTPS de la página pública que quieres visitar, o utiliza el panel Web.")
            }
        }
        guard var r = request else { return nil }
        let reject: WebRoute = .clarify("La navegación integrada solo carga y lee páginas públicas HTTPS, busca texto y sigue enlaces permitidos. No ejecutaré una parte de una orden que incluya acciones no admitidas.")
        guard parts.count <= 4, WebURLPolicy.destination(r.input, mode: r.mode) != nil else { return reject }
        for clause in normalized.dropFirst() {
            if IntentRouter.matches(#"^(?:lee(?:la|lo)?|analiza\w*|muestra\w*|revisa\w*) (?:la pagina(?: web)?|el contenido|su contenido|la web)$|^(?:leela|leelo)$"#, clause) {
                continue
            }
            if let span = clause.range(of: #"^(?:sigue|abre|visita|haz clic en|pulsa) (?:el |un )?enlace(?: (?:llamado|titulado|que dice))?\s+"#, options: .regularExpression) {
                guard r.follow.isEmpty else { return reject }
                r.follow = String(clause[span.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
                if r.follow.isEmpty || r.follow.count > 150 { return reject }
            } else if let span = clause.range(of: #"^(?:busca\w*|encuentra\w*|localiza\w*|dime donde aparece|dime donde habla de|muestra donde aparece)(?: dentro de (?:la pagina|la web)| en (?:la pagina|la web)| el texto| la palabra)?\s+"#, options: .regularExpression) {
                guard r.topic.isEmpty else { return reject }
                r.topic = String(clause[span.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
                if DocumentTerms.tokens(r.topic).isEmpty || r.topic.count > 150 { return reject }
            } else { return reject }
        }
        return .plan(r)
    }
}

struct BrowserLink: Identifiable, Equatable {
    let title: String
    let url: URL
    var id: String { url.absoluteString }
}

struct BrowserSnapshot {
    let url: URL
    let title: String
    let text: String
    let headings: [String]
    let links: [BrowserLink]
    let partial: Bool
    let loadedAt: Date

    func passages(topic: String) -> [DocumentFragment] {
        let (_, pieces) = LocalDocuments.passages(text, page: nil, topic: topic, exercises: false, max: 16, starting: 0)
        return pieces
    }
    func matchingLinks(_ query: String) -> [BrowserLink] {
        guard !DocumentTerms.tokens(query).isEmpty else { return links }
        let exact = links.filter { DocumentTerms.normalized($0.title) == DocumentTerms.normalized(query) }
        if !exact.isEmpty { return exact }
        return links.filter { DocumentTerms.matches(query, text: $0.title) }
    }
}

enum BrowserFollowDecision {
    case automatic(BrowserLink), confirmation(BrowserLink), choose([BrowserLink]), missing
}

enum BrowserTools {
    struct RawPage: Decodable {
        struct Link: Decodable { let title: String; let href: String }
        let url: String
        let title: String
        let text: String
        let headings: [String]
        let links: [Link]
        let partial: Bool
    }

    // Fixed analysis script; no user or model-supplied JavaScript is evaluated.
    // The isolated content world avoids page-script modification of JS builtins.
    static let snapshotScript = """
    (() => {
      const body = document.body;
      const clean = s => String(s || '').replace(/\\s+/g, ' ').trim();
      const rawText = body ? String(body.innerText || '') : '';
      const headings = [...document.querySelectorAll('h1,h2,h3')]
        .filter(el => el.getClientRects().length > 0).map(el => clean(el.innerText)).filter(Boolean);
      const nodes = [...document.querySelectorAll('a[href]')].filter(a =>
         a.getClientRects().length > 0 && !a.hasAttribute('download') && !a.closest('form'));
      const links = nodes.slice(0, 400).map(a => ({
        title: clean(a.innerText || a.getAttribute('aria-label') || a.title).slice(0, 240),
        href: String(a.href || '').slice(0, 2048)
      })).filter(a => a.title && a.href);
      return JSON.stringify({url: String(location.href || ''), title: clean(document.title),
        text: rawText.slice(0, 90000), headings: headings.slice(0, 60), links: links,
        partial: rawText.length > 90000 || nodes.length > 400 || headings.length > 60});
    })()
    """

    static func decode(_ raw: String, actual: URL) -> BrowserSnapshot? {
        guard raw.utf8.count <= 1_800_000,
              let data = raw.data(using: .utf8), let page = try? JSONDecoder().decode(RawPage.self, from: data),
              let observed = WebURLPolicy.parsed(page.url),
              WebURLPolicy.documentIdentity(observed) == WebURLPolicy.documentIdentity(actual),
              WebURLPolicy.parsed(actual.absoluteString) != nil else { return nil }
        var seen = Set<String>(), safe: [BrowserLink] = []
        for element in page.links.prefix(400) {
            let label = String(element.title.prefix(240)).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !label.isEmpty, let url = WebURLPolicy.parsed(element.href),
                  WebURLPolicy.documentIdentity(url) != WebURLPolicy.documentIdentity(actual),
                  WebURLPolicy.linkAllowed(label, url: url), seen.insert(url.absoluteString).inserted else { continue }
            safe.append(.init(title: label, url: url))
        }
        let text = String(page.text.prefix(90000))
        return .init(url: actual, title: page.title.isEmpty ? (actual.host ?? "Página") : String(page.title.prefix(240)),
                     text: text, headings: Array(page.headings.prefix(60)).map { String($0.prefix(240)) },
                     links: safe, partial: page.partial || page.text.count > 90000 || page.links.count > 400,
                     loadedAt: Date())
    }

    static func resolve(_ label: String, in snapshot: BrowserSnapshot) -> BrowserFollowDecision {
        let candidates = snapshot.matchingLinks(label)
        guard !candidates.isEmpty else { return .missing }
        guard candidates.count == 1, let link = candidates.first else { return .choose(Array(candidates.prefix(30))) }
        // Never follow a fuzzy match or an unapproved origin automatically.
        let exact = DocumentTerms.normalized(link.title) == DocumentTerms.normalized(label)
        return exact && WebURLPolicy.sameOrigin(snapshot.url, link.url) ? .automatic(link) : .confirmation(link)
    }
}

enum BrowserPhase: Equatable {
    case idle, loading, extracting, ready, failed, stopped
    var busy: Bool { self == .loading || self == .extracting }
    var label: String {
        switch self {
        case .idle: return "Preparado"
        case .loading: return "Cargando página"
        case .extracting: return "Leyendo contenido"
        case .ready: return "Página leída"
        case .failed: return "No se pudo completar"
        case .stopped: return "Detenido"
        }
    }
}

@MainActor final class WebNavigator: NSObject, ObservableObject, WKNavigationDelegate, WKUIDelegate {
    @Published private(set) var phase: BrowserPhase = .idle
    @Published private(set) var snapshot: BrowserSnapshot?
    @Published private(set) var message = ""
    @Published private(set) var proposed: BrowserLink?
    @Published private(set) var choices: [BrowserLink] = []
    @Published private(set) var history: [String] = []
    @Published private(set) var currentURL: URL?
    @Published private(set) var suggestedRedirect: URL?
    static func wwwAlternative(from:URL, to:URL) -> URL? {
        guard let a = from.host?.lowercased(), let b = to.host?.lowercased(),
              a == "www." + b || b == "www." + a,
              let valid = WebURLPolicy.parsed(to.absoluteString), from.scheme == "https",
              from.path == valid.path || [from.path,valid.path].allSatisfy({ $0.isEmpty || $0 == "/" }),
              from.query == valid.query, from.fragment == valid.fragment else { return nil }
        return valid
    }
    private var approved: URL?
    private var followTarget = ""
    private var currentNavigation: WKNavigation?
    private var revision = UUID()
    private var timer: Task<Void, Never>?
    private(set) var temporaryFailure = false
    private var blockedReason: String?
    private var fixtureMode = false

    private(set) lazy var webView: WKWebView = {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.preferences.javaScriptCanOpenWindowsAutomatically = false
        config.mediaTypesRequiringUserActionForPlayback = .all
        let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 900, height: 640), configuration: config)
        view.navigationDelegate = self; view.uiDelegate = self
        view.allowsBackForwardNavigationGestures = false
        return view
    }()

    func navigate(_ target: URL, follow: String = "") {
        guard !phase.busy, let checked = WebURLPolicy.parsed(target.absoluteString) else { return }
        fixtureMode = false
        startState(checked, follow: follow)
        currentNavigation = webView.load(URLRequest(url: checked, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 22))
        if currentNavigation == nil { fail("WebKit no aceptó cargar la dirección.") }
    }

    private func startState(_ target: URL, follow: String) {
        timer?.cancel()
        revision = UUID()
        let id = revision
        temporaryFailure = false
        approved = target; currentURL = target; followTarget = follow
        snapshot = nil; proposed = nil; choices = []; blockedReason = nil; suggestedRedirect = nil
        phase = .loading; message = ""
        timer = Task { [weak self] in
            do { try await Task.sleep(nanoseconds: 25_000_000_000) } catch { return }
            guard let self, self.revision == id, self.phase.busy else { return }
            self.webView.stopLoading()
            self.temporaryFailure = self.phase == .loading && self.blockedReason == nil
            self.fail("La página no terminó de cargarse o leerse en el tiempo disponible.")
        }
    }

    func follow(_ link: BrowserLink) {
        // Revalidate against the actual, current DOM snapshot; do not accept
        // arbitrary hrefs or a candidate from another page.
        guard phase == .ready, let snapshot, snapshot.links.contains(link),
              WebURLPolicy.linkAllowed(link.title, url: link.url) else { return }
        navigate(link.url)
    }

    func cancel() {
        revision = UUID(); timer?.cancel(); webView.stopLoading()
        currentNavigation = nil; approved = nil; followTarget = ""
        proposed = nil; choices = []
        if phase.busy { phase = .stopped; message = "Navegación detenida." }
    }

    private func fail(_ reason: String) {
        revision = UUID(); timer?.cancel(); currentNavigation = nil
        approved = nil; followTarget = ""; proposed = nil; choices = []
        phase = .failed; message = reason
    }

    private func readPage(_ view: WKWebView, navigation: WKNavigation) {
        guard navigation == currentNavigation, phase == .loading, let actual = view.url,
              let approved, WebURLPolicy.parsed(actual.absoluteString) != nil,
              WebURLPolicy.sameOrigin(approved, actual) else {
            if navigation == currentNavigation { fail("La dirección final no corresponde al sitio autorizado.") }
            return
        }
        currentURL = actual; phase = .extracting
        let id = revision
        view.evaluateJavaScript(BrowserTools.snapshotScript, in: nil, in: .defaultClient) { [weak self] result in
            guard let self, self.revision == id, self.phase == .extracting else { return }
            switch result {
            case .success(let value):
                guard let raw = value as? String, let data = BrowserTools.decode(raw, actual: actual),
                      self.webView.url.map({ WebURLPolicy.documentIdentity($0) }) == WebURLPolicy.documentIdentity(actual)
                else { self.fail("No pude comprobar el contenido de la página que se cargó."); return }
                self.timer?.cancel()
                self.snapshot = data; self.phase = .ready; self.currentNavigation = nil
                self.history.append(data.title + " · " + data.url.absoluteString)
                if self.history.count > 12 { self.history.removeFirst(self.history.count - 12) }
                self.message = data.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "La página cargó, pero no ofrece texto visible extraíble." : "Lectura del texto visible completada."
                if data.partial { self.message += " Resultado acotado: parte del contenido o enlaces no se incluyeron." }
                let target = self.followTarget
                self.followTarget = ""
                if !target.isEmpty {
                    switch BrowserTools.resolve(target, in: data) {
                    case .automatic(let link):
                        self.message = "Enlace exacto del mismo sitio encontrado. Siguiendo el paso autorizado."
                        self.follow(link)
                    case .confirmation(let link):
                        self.proposed = link; self.message = "Encontré un enlace, pero requiere confirmar su destino o la coincidencia aproximada."
                    case .choose(let links):
                        self.choices = links; self.message = "Encontré varios enlaces. Elige el correcto; no abriré uno al azar."
                    case .missing:
                        self.message = "No encontré ese enlace en los enlaces permitidos de la página. No continué."
                    }
                }
            case .failure:
                self.fail("La página cargó, pero no pude leer su contenido.")
            }
        }
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        // No pop-ups, downloads, form submission, or unrequested main-frame
        // navigation. Only the exact initial target and same-origin safe GET redirects.
        guard navigationAction.targetFrame?.isMainFrame == true else { decisionHandler(.cancel); return }
        if fixtureMode && phase == .loading && navigationAction.request.url?.absoluteString == "about:blank" {
            decisionHandler(.allow); return
        }
        guard phase == .loading, let approved, let url = navigationAction.request.url,
              let validated = WebURLPolicy.parsed(url.absoluteString),
              (navigationAction.request.httpMethod ?? "GET").uppercased() == "GET",
              !navigationAction.shouldPerformDownload,
              navigationAction.navigationType == .other || navigationAction.navigationType == .reload,
              WebURLPolicy.sameOrigin(approved, validated)
        else {
            blockedReason = "Se bloqueó una navegación no autorizada, un cambio de sitio o una acción no admitida."
            if phase == .loading, let from = self.approved, let to = navigationAction.request.url,
               (navigationAction.request.httpMethod ?? "GET").uppercased() == "GET", !navigationAction.shouldPerformDownload,
               let next = Self.wwwAlternative(from:from,to:to) {
                suggestedRedirect = next
                blockedReason = "La web redirige a otro dominio. Revisa y autoriza el nuevo destino para continuar."
            }
            decisionHandler(.cancel)
            if phase == .loading { fail(blockedReason!) }
            return
        }
        decisionHandler(.allow)
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse,
                 decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
        guard navigationResponse.isForMainFrame else { decisionHandler(.cancel); return }
        if fixtureMode { decisionHandler(.allow); return }
        let response = navigationResponse.response
        let mime = response.mimeType?.lowercased() ?? ""
        let http = response as? HTTPURLResponse
        let attachment = http?.value(forHTTPHeaderField: "Content-Disposition")?.lowercased().contains("attachment") == true
        guard phase == .loading, navigationResponse.canShowMIMEType, !attachment,
              ["text/html", "application/xhtml+xml", "text/plain"].contains(mime),
              let url = response.url, let approved, WebURLPolicy.parsed(url.absoluteString) != nil,
              WebURLPolicy.sameOrigin(approved, url), http.map({ (200...299).contains($0.statusCode) }) ?? true
        else {
            decisionHandler(.cancel)
            if phase == .loading {
                fail("La respuesta no fue una página pública legible del sitio autorizado (descarga, redirección externa o error HTTP).")
            }
            return
        }
        decisionHandler(.allow)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard let navigation else { return }
        readPage(webView, navigation: navigation)
    }
    private func interrupted(_ error:Error, message:String) {
        let ns = error as NSError
        temporaryFailure = blockedReason == nil && ns.domain == NSURLErrorDomain &&
            [NSURLErrorTimedOut,NSURLErrorNetworkConnectionLost,NSURLErrorNotConnectedToInternet,NSURLErrorCannotConnectToHost].contains(ns.code)
        fail(blockedReason ?? message)
    }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        if let navigation, navigation == currentNavigation, phase.busy { interrupted(error,message:"No se pudo cargar la página: " + error.localizedDescription) }
    }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        if let navigation, navigation == currentNavigation, phase.busy { interrupted(error,message:"No se pudo conectar con la página: " + error.localizedDescription) }
    }
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        snapshot = nil; fail("El proceso web se detuvo. Vuelve a cargar la página.")
    }
    func webView(_ webView: WKWebView, didReceive challenge: URLAuthenticationChallenge,
                 completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        // Keep ordinary system TLS verification; do not use saved site credentials,
        // HTTP auth, client certificates, or custom trust decisions.
        if challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust {
            completionHandler(.performDefaultHandling, nil)
        } else {
            completionHandler(.cancelAuthenticationChallenge, nil)
        }
    }
    func webView(_ webView: WKWebView, requestMediaCapturePermissionFor origin: WKSecurityOrigin,
                 initiatedByFrame frame: WKFrameInfo, type: WKMediaCaptureType,
                 decisionHandler: @escaping (WKPermissionDecision) -> Void) { decisionHandler(.deny) }

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? { nil }
    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping () -> Void) { completionHandler() }
    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) { completionHandler(false) }
    func webView(_ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String, defaultText: String?,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (String?) -> Void) { completionHandler(nil) }
    func webView(_ webView: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping ([URL]?) -> Void) { completionHandler(nil) }

    // CLI integration only. No real account, site, or local file is loaded.
    func loadTestHTML(_ html: String, base: URL) {
        fixtureMode = true
        startState(base, follow: "")
        currentNavigation = webView.loadHTMLString(html, baseURL: base)
    }
}

struct BrowserPreview: NSViewRepresentable {
    let browser: WebNavigator
    @MainActor func makeNSView(context: Context) -> WKWebView { browser.webView }
    @MainActor func updateNSView(_ nsView: WKWebView, context: Context) {}
}

enum BrowserTab: String, CaseIterable, Identifiable {
    case text = "Texto", links = "Enlaces", matches = "Coincidencias"
    var id: String { rawValue }
}

@MainActor struct BrowserSheet: View {
    @ObservedObject var assistant: Assistant
    @StateObject private var browser = WebNavigator()
    @Environment(\.dismiss) private var dismiss
    @State private var address: String
    @State private var mode: WebAddressMode
    @State private var topic: String
    @State private var followTarget: String
    @State private var linkFilter = ""
    @State private var tab: BrowserTab = .text
    @State private var selectedLink: String?
    @State private var showPreview = true
    @State private var externalMessage = ""
    @State private var summarize:Bool

    init(assistant: Assistant, request: WebRequest) {
        self.assistant = assistant
        _summarize = State(initialValue:request.summarize)
        _address = State(initialValue: request.input); _mode = State(initialValue: request.mode)
        _topic = State(initialValue: request.topic); _followTarget = State(initialValue: request.follow)
        _tab = State(initialValue: request.topic.isEmpty ? .text : .matches)
    }
    private var target: URL? { WebURLPolicy.destination(address, mode: mode) }
    private var candidates: [BrowserLink] {
        guard let snapshot = browser.snapshot else { return [] }
        if !browser.choices.isEmpty, linkFilter.isEmpty { return browser.choices }
        return snapshot.matchingLinks(linkFilter)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top) {
                ToolEmblem("globe")
                VStack(alignment: .leading, spacing: 3) {
                    Text("Navegación web").font(.title2.bold())
                    Text("«Cargar y leer» usa una sesión aislada. Chrome usa tu sesión habitual.").font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                if browser.phase.busy {
                    Button("Detener") { browser.cancel() }.buttonStyle(.bordered)
                }
                Button("Cerrar") { browser.cancel(); dismiss() }
            }
            HStack {
                Picker("Destino", selection: $mode) {
                    ForEach(WebAddressMode.allCases) { Text($0.rawValue).tag($0) }
                }.frame(width: 185)
                TextField(mode == .address ? "Dirección HTTPS" : "Consulta de búsqueda", text: $address)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { launch() }
                Button { launch() } label: { Label("Cargar y leer", systemImage: "arrow.right.circle") }
                    .buttonStyle(.borderedProminent).disabled(target == nil || browser.phase.busy)
            }.disabled(browser.phase.busy)
            if !address.isEmpty && target == nil { Text("Utiliza una dirección HTTPS pública válida o una consulta de búsqueda.").font(.caption).foregroundStyle(.orange) }
            HStack {
                TextField("Buscar texto dentro de la página (opcional)", text: $topic).textFieldStyle(.roundedBorder)
                TextField("Seguir enlace con este nombre (opcional)", text: $followTarget).textFieldStyle(.roundedBorder)
            }.disabled(browser.phase.busy)
            if let target {
                HStack {
                    Text("Destino: \(target.absoluteString)").font(.caption).foregroundStyle(.secondary)
                        .lineLimit(2).truncationMode(.middle).textSelection(.enabled)
                    Spacer()
                    if mode == .address && followTarget.isEmpty && topic.isEmpty && !summarize {
                        Button("Abrir en Chrome") {
                            guard let action = Toolset.validate("chromeURL",target.absoluteString) else { return }
                            externalMessage = assistant.performAction(action)
                            assistant.add(externalMessage,speak:false)
                            if externalMessage.hasPrefix("Solicitud enviada:") { dismiss() }
                        }.disabled(browser.phase.busy).help("Abre el destino en Chrome con tu sesión habitual. Jarvis no lee esa pestaña.")
                    }
                }
                if !externalMessage.isEmpty { Text(externalMessage).font(.caption).foregroundStyle(.orange) }
                if let redirect = browser.suggestedRedirect, browser.phase == .failed, target == browser.currentURL {
                    HStack {
                        Text(redirect.absoluteString).font(.callout).textSelection(.enabled)
                        Spacer()
                        Button("Autorizar y leer") {
                            address = redirect.absoluteString
                            mode = .address
                            browser.navigate(redirect,follow:followTarget)
                        }
                    }
                }
            }
            if !followTarget.isEmpty {
                Text("Solo se seguirá automáticamente una coincidencia exacta del mismo sitio; otros destinos requieren confirmación.").font(.caption).foregroundStyle(.secondary)
            }
            Divider()
            HStack {
                if browser.phase.busy { ProgressView().controlSize(.small) }
                else { Image(systemName: browser.phase == .ready ? "checkmark.circle.fill" : browser.phase == .failed ? "exclamationmark.triangle" : "circle").foregroundStyle(browser.phase == .ready ? .green : .secondary) }
                Text(browser.phase.label).fontWeight(.medium)
                if let url = browser.currentURL {
                    Text(url.absoluteString).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle).textSelection(.enabled)
                }
                Spacer()
                if followTarget.isEmpty {
                    Toggle("Resumir en el Mac",isOn:$summarize).toggleStyle(.switch).controlSize(.small).disabled(browser.phase.busy)
                }
                Toggle("Vista previa", isOn: $showPreview).toggleStyle(.switch).controlSize(.small)
            }
            if !browser.message.isEmpty { Text(browser.message).font(.callout).foregroundStyle(browser.phase == .failed ? .orange : .secondary) }
            if let pending = browser.proposed {
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Confirmar enlace: " + pending.title).fontWeight(.medium)
                        Text(pending.url.absoluteString).font(.caption).textSelection(.enabled)
                    }
                    Spacer()
                    Button("Abrir enlace") { browser.follow(pending); selectedLink = nil }.buttonStyle(.borderedProminent)
                }.padding(10).background(Color.cyan.opacity(0.10), in: RoundedRectangle(cornerRadius: 8))
            }
            HStack(alignment: .top, spacing: 14) {
                if showPreview {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Página renderizada").font(.headline)
                        BrowserPreview(browser: browser).allowsHitTesting(false)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.secondary.opacity(0.2)))
                        Text("Vista de solo lectura. Navega mediante los enlaces verificados de la derecha.").font(.caption).foregroundStyle(.secondary)
                    }.frame(minWidth: 350)
                }
                VStack(alignment: .leading, spacing: 8) {
                    if let snapshot = browser.snapshot {
                        Text(snapshot.title).font(.headline).lineLimit(2)
                        Text("\(snapshot.headings.count) encabezados · \(snapshot.links.count) enlaces permitidos").font(.caption).foregroundStyle(.secondary)
                        Picker("Contenido", selection: $tab) { ForEach(BrowserTab.allCases) { Text($0.rawValue).tag($0) } }
                            .pickerStyle(.segmented).labelsHidden()
                        switch tab {
                        case .text:
                            ScrollView {
                                VStack(alignment: .leading, spacing: 8) {
                                    if !snapshot.headings.isEmpty {
                                        Text("Encabezados").font(.subheadline.bold())
                                        ForEach(Array(snapshot.headings.prefix(12).enumerated()), id: \.offset) { _, heading in Text(heading).font(.caption) }
                                        Divider()
                                    }
                                    Text(snapshot.text.isEmpty ? "No hay texto visible extraíble." : String(snapshot.text.prefix(18000)))
                                        .font(.callout).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                                    if snapshot.text.count > 18000 { Text("Vista previa de texto acotada. Las coincidencias buscan en todo el texto extraído.").font(.caption).foregroundStyle(.secondary) }
                                }
                            }
                        case .matches:
                            if DocumentTerms.tokens(topic).isEmpty {
                                Text("Escribe un término en Buscar texto dentro de la página.").foregroundStyle(.secondary)
                            } else {
                                let pieces = snapshot.passages(topic: topic)
                                if pieces.isEmpty { Text("No encontré esas palabras en el texto extraído. No significa que estén ausentes de contenido dinámico o imágenes.").font(.callout).foregroundStyle(.secondary) }
                                else {
                                    Text("\(pieces.count) fragmentos visibles · \(snapshot.url.host ?? "")").font(.caption).foregroundStyle(.secondary)
                                    ScrollView {
                                        LazyVStack(alignment: .leading, spacing: 8) {
                                            ForEach(pieces) { piece in
                                                Text(piece.text).font(.callout).textSelection(.enabled)
                                                    .frame(maxWidth: .infinity, alignment: .leading).padding(10)
                                                    .background(Color.secondary.opacity(0.07), in: RoundedRectangle(cornerRadius: 8))
                                            }
                                        }
                                    }
                                }
                            }
                        case .links:
                            TextField("Filtrar enlaces por nombre", text: $linkFilter).textFieldStyle(.roundedBorder)
                            if candidates.isEmpty { Text("No hay enlaces coincidentes permitidos.").foregroundStyle(.secondary) }
                            ScrollView {
                                LazyVStack(alignment: .leading, spacing: 6) {
                                    ForEach(Array(candidates.prefix(100))) { link in
                                        Button { selectedLink = link.id } label: {
                                            HStack(alignment: .top, spacing: 8) {
                                                Image(systemName: selectedLink == link.id ? "largecircle.fill.circle" : "circle")
                                                    .foregroundStyle(selectedLink == link.id ? .cyan : .secondary)
                                                VStack(alignment: .leading, spacing: 3) {
                                                    Text(link.title).fontWeight(.medium).lineLimit(2)
                                                    Text(link.url.absoluteString).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                                                }
                                                Spacer()
                                            }.padding(8).background(selectedLink == link.id ? Color.cyan.opacity(0.11) : Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 7))
                                        }.buttonStyle(.plain)
                                    }
                                }
                            }
                            if let chosen = candidates.first(where: { $0.id == selectedLink }) {
                                HStack {
                                    Text(chosen.url.absoluteString).font(.caption).lineLimit(2).textSelection(.enabled)
                                    Spacer()
                                    Button("Abrir enlace") { browser.follow(chosen); selectedLink = nil; linkFilter = "" }.buttonStyle(.borderedProminent)
                                }
                            }
                        }
                    } else {
                        Spacer()
                        Text(browser.phase.busy ? "Esperando el contenido de la página…" : "Introduce una dirección o consulta y autoriza la carga.").foregroundStyle(.secondary)
                        Spacer()
                    }
                }.frame(minWidth: 330, maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            if !browser.history.isEmpty {
                Divider()
                HStack(alignment: .top) {
                    Text("Navegaciones comprobadas: \(browser.history.count)").font(.caption.bold())
                    Spacer()
                    Text(browser.history.last ?? "").font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                }
            }
            Text("La lectura integrada solo admite páginas públicas. El texto extraído se procesa en el Mac y se descarta al limpiar el contexto.").font(.caption).foregroundStyle(.secondary)
        }.padding(20).frame(minWidth: 900, idealWidth: 1000, minHeight: 660, idealHeight: 700).toolSurface()
            .onChange(of: browser.phase) { _, phase in
                if phase == .ready {
                    if !browser.choices.isEmpty { tab = .links }
                    else if !topic.isEmpty { tab = .matches }
                    if let snapshot = browser.snapshot {
                        assistant.recentContext.rememberWebRead(snapshot)
                        if summarize && assistant.recentContext.reading != nil && browser.proposed == nil && browser.choices.isEmpty && followTarget.isEmpty {
                            assistant.summarizeReading()
                            dismiss()
                            return
                        }
                        assistant.add("Página leída en el navegador aislado: \(snapshot.title). \(snapshot.links.count) enlaces permitidos. Puedes pedirme un resumen local al cerrar el panel.", speak: false)
                    }
                }
            }
            .onChange(of: browser.currentURL) { _, _ in selectedLink = nil; linkFilter = "" }
            .onDisappear { browser.cancel() }
    }

    private func launch() {
        guard let target, !browser.phase.busy else { return }
        selectedLink = nil; linkFilter = ""
        tab = topic.isEmpty ? .text : .matches
        browser.navigate(target, follow: followTarget)
    }
}

enum BrowserTests {
    static func request(_ phrase: String) -> WebRequest? {
        if case .plan(let r) = WebIntent.route(phrase) { return r }; return nil
    }
    static func rejected(_ phrase: String) -> Bool { if case .clarify = WebIntent.route(phrase) { return true }; return false }
    static func run() -> [Bool] {
        let r = request("Jarvis, abre https://example.com y sigue el enlace Learn more")
        let wiki = request("Busca en Wikipedia magnetismo y encuentra campo magnético")
        let direct = request("Visita https://example.com/CaseSensitive?x=Hello y lee la página")
        let base = URL(string: "https://example.com/")!
        let json = """
        {"url":"https://example.com/","title":"Fixture","text":"Campo magnético y fuerza.","headings":["Física"],"links":[
        {"title":"Más","href":"https://example.com/more"},{"title":"Otro","href":"https://iana.org/help"},
        {"title":"Eliminar","href":"https://example.com/delete"},{"title":"Local","href":"https://localhost/a"},
        {"title":"Descargar","href":"https://example.com/file"},{"title":"Más","href":"https://example.com/more"}
        ],"partial":false}
        """
        let data = BrowserTools.decode(json, actual: base)
        let auto: Bool = { guard let data, case .automatic(let link) = BrowserTools.resolve("más", in: data) else { return false }; return link.url.path == "/more" }()
        let external: Bool = { guard let data, case .confirmation(let link) = BrowserTools.resolve("otro", in: data) else { return false }; return link.url.host == "iana.org" }()
        return [
            r?.input == "https://example.com", r?.follow == "learn more",
            wiki?.mode == .wikipedia, wiki?.input == "magnetismo", wiki?.topic == "campo magnetico",
            direct?.input == "https://example.com/CaseSensitive?x=Hello",
            request("Visita Wikipedia")?.input == "https://es.wikipedia.org/",
            request("Busca en Google magnetismo") == nil,
            request("Busca en Google magnetismo y lee la página")?.mode == .google,
            request("Busca en Google magnetismo y abre Finder") == nil,
            request("Busca en Google magnetismo y sigue el enlace de Wikipedia")?.follow == "de wikipedia",
            request("Abre https://example.com y busca dentro de la página domain")?.topic == "domain",
            request("Busca mi boletín de Química, ábrelo y dime qué ejercicios hay sobre cinética") == nil,
            request("Abre Classroom") == nil, request("Abre Safari") == nil,
            request("No visites https://example.com") == nil,
            rejected("Visita https://example.com y compra algo"),
            rejected("Visita https://example.com y envía un formulario"),
            rejected("Visita https://localhost"),
            WebURLPolicy.parsed("example.com")?.absoluteString == "https://example.com",
            WebURLPolicy.parsed("http://example.com") == nil,
            WebURLPolicy.parsed("file:///etc/passwd") == nil,
            WebURLPolicy.parsed("https://192.168.1.1") == nil,
            WebURLPolicy.parsed("https://127.0.0.1") == nil,
            WebURLPolicy.parsed("https://router.local") == nil,
            WebURLPolicy.parsed("https://user:pass@example.com/") == nil,
            WebURLPolicy.parsed("https://example.com:8443") == nil,
            WebURLPolicy.parsed("https://example.com/delete") == nil,
            WebURLPolicy.parsed("https://example.com/?action=delete") == nil,
            WebURLPolicy.parsed("https://example.com/?access_token=x") == nil,
            WebURLPolicy.destination("campo magnético", mode: .wikipedia)?.host == "es.wikipedia.org",
            data?.links.count == 2, data?.headings == ["Física"], data?.passages(topic: "magnetico").count == 1,
            auto, external,
            BrowserTools.decode(json, actual: URL(string: "https://other.example/")!) == nil,
            !WebURLPolicy.sameOrigin(base, URL(string: "https://www.example.com/")!),
        ]
    }
    @MainActor static func flow() -> Bool {
        let assistant = Assistant(); assistant.audioEnabled = false
        assistant.send("Visita https://example.com y sigue el enlace Learn more")
        guard assistant.showWeb, assistant.webRequest?.follow == "learn more", assistant.pending.isEmpty,
              !assistant.showDocuments, !assistant.showWorkflow else { return false }
        assistant.showWeb = false
        assistant.send("Visita https://example.com y compra algo")
        return !assistant.showWeb && assistant.pending.isEmpty
    }
    @MainActor static func navigationSmoke() -> Bool {
        _ = NSApplication.shared
        let browser = WebNavigator(), start = URL(string: "https://www.iana.org/help/example-domains")!
        func wait(_ expectedHistoryCount: Int) -> Bool {
            let deadline = Date().addingTimeInterval(28)
            while browser.phase.busy && Date() < deadline {
                RunLoop.main.run(until: Date().addingTimeInterval(0.05))
            }
            return browser.phase == .ready && browser.history.count >= expectedHistoryCount
        }
        browser.navigate(start)
        guard wait(1), let snap = browser.snapshot else {
            print("Navigation start:", browser.phase.label, browser.message); browser.cancel(); return false
        }
        // Select a real link from the current public page, only a safe same-origin
        // exact unique label. Re-load with that already authorized follow step.
        guard let link = snap.links.first(where: { link in
            if case .automatic(let resolved) = BrowserTools.resolve(link.title, in: snap) { return resolved == link }
            return false
        }) else { print("No unique same-origin public link"); browser.cancel(); return false }
        print("Navigation test link:", link.title, link.url.absoluteString)
        browser.navigate(start, follow: link.title)
        guard wait(3), let end = browser.snapshot, WebURLPolicy.sameOrigin(start, end.url),
              WebURLPolicy.documentIdentity(end.url) != WebURLPolicy.documentIdentity(start),
              !end.text.isEmpty else {
            print("Navigation follow:", browser.phase.label, browser.message, "visited:", browser.history.count)
            browser.cancel(); return false
        }
        print("Verified chained navigation:", browser.history.count, "pages,", end.title, end.url.absoluteString)
        browser.cancel(); return true
    }
    @MainActor static func smoke(live: Bool = false) -> Bool {
        _ = NSApplication.shared
        let nav = WebNavigator()
        if live {
            nav.navigate(URL(string: "https://example.com/")!)
        } else {
            nav.loadTestHTML("""
            <!doctype html><html lang="es"><meta charset="utf-8"><title>Fixture Jarvis</title>
            <body><h1>Campo magnético</h1><p>El electromagnetismo relaciona electricidad y magnetismo.</p>
            <a href="/detail">Detalles</a><a href="https://iana.org/help">Externo</a>
            <a href="/delete">Borrar</a><a href="/file" download>Descargar</a>
            <form><a href="/send">Enviar</a><input value="No extraer valor"></form></body></html>
            """, base: URL(string: "https://fixture.example/")!)
        }
        let deadline = Date().addingTimeInterval(live ? 28 : 12)
        while nav.phase.busy && Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
        guard nav.phase == .ready, let snap = nav.snapshot else {
            print("WebKit smoke:", nav.phase.label, nav.message)
            nav.cancel(); return false
        }
        print("WebKit smoke:", snap.title, "visible text:", snap.text.count, "safe links:", snap.links.count)
        let good = live ? (!snap.title.isEmpty && !snap.text.isEmpty) :
            (snap.title == "Fixture Jarvis" && snap.text.contains("electromagnetismo") &&
             snap.links.count == 2 && snap.links.contains(where: { $0.title == "Detalles" }) &&
             !snap.text.contains("No extraer valor") && snap.passages(topic: "magnetismo").count > 0)
        nav.cancel()
        return good
    }
}

