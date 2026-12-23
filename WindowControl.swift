import SwiftUI
import AppKit
import ApplicationServices

enum ControlIntent {
    static func normalize(_ input:String)->String {
        input.folding(options:[.diacriticInsensitive,.caseInsensitive],locale:Locale(identifier:"es_ES")).trimmingCharacters(in:.whitespacesAndNewlines)
    }
    static func query(_ input:String)->String? {
        var q=normalize(input).replacingOccurrences(of:"¿",with:"").replacingOccurrences(of:"?",with:"").replacingOccurrences(of:".",with:"")
        for p in ["oye, jarvis, ","oye jarvis, ","oye jarvis ","jarvis, ","jarvis "] where q.hasPrefix(p) {q=String(q.dropFirst(p.count));break}
        if ["controla mi pantalla","controla la pantalla","controla esta ventana","control de pantalla","control de aplicaciones","controla una aplicacion"].contains(q) {return ""}
        for p in ["haz clic en ","haz click en ","pulsa ","presiona ","pincha en ","toca "] where q.hasPrefix(p) {
            var target=String(q.dropFirst(p.count))
            for a in ["el boton ","la opcion ","el control ","el ","la ","los ","las "] where target.hasPrefix(a) {target=String(target.dropFirst(a.count));break}
            return target
        }
        return nil
    }
    static func risky(_ label:String,bundle:String)->Bool {
        let q=normalize(label)
        if bundle=="com.apple.calculator" && ["borrar todo","eliminar","clear","all clear","delete"].contains(q) {return false}
        let blocked=["eliminar","borrar","delete","remove","trash","papelera","enviar","send","publicar","publish","post","pagar","pay","comprar","buy","purchase","checkout","transferir","transfer","confirmar pedido","place order","compartir","share","exportar","export","cerrar sesion","sign out","logout","restablecer","reset","format","formatear","instalar","install","desinstalar","uninstall","autorizar","authorize","conceder","grant","aceptar contrato","agree","submit","entregar","suspender","shutdown","reiniciar","restart"]
        return blocked.contains { keyword in q==keyword || q.hasPrefix(keyword+" ") || q.contains(" "+keyword+" ") || q.hasSuffix(" "+keyword) }
    }
    static func sensitive(_ label:String,subrole:String)->Bool {
        let s=normalize(label+" "+subrole)
        return ["secure","password","contrasena","passcode","token","api key","api_key","clave","secret","credential","credencial","tarjeta","card number","pin","cvv","codigo de seguridad"].contains{ s.contains($0) }
    }
}

struct CalculatorRequest {
    static let bundleID = "com.apple.calculator"
    private static let spokenNumbers = ["cero", "uno", "dos", "tres", "cuatro", "cinco", "seis",
                                        "siete", "ocho", "nueve", "diez", "once", "doce", "trece",
                                        "catorce", "quince", "dieciseis", "diecisiete", "dieciocho",
                                        "diecinueve", "veinte"]

    private enum Operator: String {
        case add = "+", subtract = "−", multiply = "×", divide = "÷", squareRoot = "√"

        var control: [String] {
            switch self {
            case .add: return ["sumar", "add", "+", "plus"]
            case .subtract: return ["restar", "subtract", "-", "−", "minus"]
            case .multiply: return ["multiplicar", "multiply", "×", "*"]
            case .divide: return ["dividir", "divide", "÷", "/"]
            case .squareRoot: return ["raiz cuadrada", "square root", "raiz cuadrada de x", "square root of x", "raiz cuadrada de un numero", "√x", "²√x", "2√x", "√"]
            }
        }
    }

    private let left: String
    private let operation: Operator
    private let right: String?
    var requiresScientific: Bool { operation == .squareRoot }
    var expression: String {
        if requiresScientific { return "√(\(left))" }
        return "\(left) \(operation.rawValue) \(right ?? "")"
    }

    private var controls: [[String]] {
        var result = [["borrar todo", "all clear", "clear all", "ac"]] + Self.keys(for: left) + [operation.control]
        if let right { result += Self.keys(for: right) }
        result += [["es igual a", "igual", "equals", "equal", "="]]
        return result
    }
    // A public labels-only representation used by the local regression tests.
    var expectedControls: [[String]] { controls }

    static func calculationRequested(_ input: String) -> Bool {
        let q = ControlIntent.normalize(input)
        return q.range(of: #"\b(?:raiz|raices|calcula|calcular|calculame|calculas|suma|sumar|resta|restar|multiplica|multiplicar|divide|dividir|potencia|elevado|logaritmo|seno|coseno|tangente|porcentaje|factorial|operacion|cuenta)\b|√|[0-9]\s*[+×*/÷^%−-]\s*[0-9]"#, options: .regularExpression) != nil
    }

    static func rootCommand(in input: String) -> String? {
        var q = ControlIntent.normalize(input)
            .trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "¿?¡!.,;")))
        // The entire remainder must be a root of a single operand. Do not ignore a second operation.
        guard q.range(of: #"\bcalculadora\b"#, options: .regularExpression) != nil,
              q.range(of: #"^(?:no|nunca|si|explica|como|que es)\b"#, options: .regularExpression) == nil else { return nil }
        q = q.replacingOccurrences(of: #"^(?:abre|abreme|abrir) (?:la )?calculadora y\s+"#, with: "", options: .regularExpression)
        q = q.replacingOccurrences(of: #"^(?:(?:en|con|usando) (?:la |mi )?(?:app |aplicacion )?calculadora(?: cientifica)?[,;:]?\s+)"#, with: "", options: .regularExpression)
        q = q.replacingOccurrences(of: #"\s+(?:en|con|usando|utilizando) (?:la |mi )?(?:app |aplicacion )?calculadora(?: cientifica)?$"#, with: "", options: .regularExpression)
        q = q.replacingOccurrences(of: #"\b(?:en|con|usando|utilizando) (?:la |mi )?(?:app |aplicacion )?calculadora(?: cientifica)?\b[,;:]?"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        q = q.replacingOccurrences(of: #"^(?:(?:me puedes|me podrias|puedes|podrias|quiero que|necesito que|me gustaria que|a ver si)\s+)"#, with: "", options: .regularExpression)
        q = q.replacingOccurrences(of: #"^(?:(?:me )?(?:calcula(?:r|me|s)?|haz(?:me)?|hacer|saca(?:r|me|s)?|haces|hacerme|resuelve(?:me)?|dime|obten(?:me)?|halla(?:me)?|cuanto es|cual es|cuanto da)\s+)"#, with: "", options: .regularExpression)
        q = q.replacingOccurrences(of: #"^(?:la )?"#, with: "", options: .regularExpression)
        if let parts = capture(#"^(?:raiz(?: cuadrada)? (?:de|del) (?:numero )?|√\s*)(.+)$"#, in: q),
           let value = parts.first {
            return "raiz cuadrada de " + value
        }
        return nil
    }

    static func command(in input: String) -> String? {
        var normalized = ControlIntent.normalize(input)
            .trimmingCharacters(in: CharacterSet(charactersIn: "¿?¡!. "))
        for prefix in ["oye, jarvis, ", "oye jarvis, ", "oye jarvis ", "jarvis, ", "jarvis "] {
            if normalized.hasPrefix(prefix) {
                normalized = String(normalized.dropFirst(prefix.count))
                break
            }
        }
        for suffix in [", por favor", " por favor"] where normalized.hasSuffix(suffix) {
            normalized = String(normalized.dropLast(suffix.count))
            break
        }
        if let root = rootCommand(in: normalized) { return root }
        let targets = [" en la aplicacion calculadora", " en la app calculadora",
                       " en la calculadora", " en calculadora"]
        guard let suffix = targets.first(where: { normalized.hasSuffix($0) }) else { return nil }
        let body = String(normalized.dropLast(suffix.count))
        let verbs = ["suma ", "resta ", "multiplica ", "divide ", "calcula ", "haz "]
        return verbs.contains(where: { body.hasPrefix($0) }) ? body : nil
    }

    static func parse(command: String) -> CalculatorRequest? {
        let root = command.replacingOccurrences(of: #"^(?:(?:calcula|haz|saca) (?:la )?)"#, with: "", options: .regularExpression)
        if let parts = capture(#"^(?:raiz(?: cuadrada)? (?:de|del) (?:numero )?|√\s*)(.+)$"#, in: root),
           let operand = parts.first {
            let raw = operand.trimmingCharacters(in: .whitespacesAndNewlines)
            let stripped = raw.hasPrefix("(") && raw.hasSuffix(")") ? String(raw.dropFirst().dropLast()) : raw
            guard let value = number(stripped), !value.hasPrefix("-") else { return nil }
            return CalculatorRequest(left: value, operation: .squareRoot, right: nil)
        }
        let phrases: [(String, Operator, Bool)] = [
            (#"^suma (.+?) (?:y|mas|con) (.+)$"#, .add, false),
            (#"^resta (.+?) a (.+)$"#, .subtract, true),
            (#"^resta (.+?) menos (.+)$"#, .subtract, false),
            (#"^multiplica (.+?) por (.+)$"#, .multiply, false),
            (#"^divide (.+?) (?:entre|por) (.+)$"#, .divide, false)
        ]
        for (pattern, operation, reverse) in phrases {
            if let parts = capture(pattern, in: command) {
                return make(parts[reverse ? 1 : 0], operation, parts[reverse ? 0 : 1])
            }
        }

        guard let parts = capture(#"^(?:calcula|haz)\s+(.+?)\s*(\+|[-−]|[×*]|[÷/]|(?:\s+(?:mas|menos|por|entre)\s+))\s*(.+)$"#,
                                  in: command) else { return nil }
        let operation: Operator
        switch parts[1].trimmingCharacters(in: .whitespaces) {
        case "+", "mas": operation = .add
        case "-", "−", "menos": operation = .subtract
        case "*", "×", "por": operation = .multiply
        case "/", "÷", "entre": operation = .divide
        default: return nil
        }
        return make(parts[0], operation, parts[2])
    }

    private static func make(_ left: String, _ operation: Operator, _ right: String) -> CalculatorRequest? {
        guard let lhs = number(left), let rhs = number(right) else { return nil }
        return CalculatorRequest(left: lhs, operation: operation, right: rhs)
    }

    private static func number(_ input: String) -> String? {
        var value = input.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "−", with: "-")
        var negative = false
        if let sign = ["menos ", "-"].first(where: { value.hasPrefix($0) }) {
            negative = true
            value = String(value.dropFirst(sign.count)).trimmingCharacters(in: .whitespaces)
        }
        if let index = spokenNumbers.firstIndex(of: value) { value = String(index) }
        else {
            let extra = ["veintiuno":21,"veintidos":22,"veintitres":23,"veinticuatro":24,"veinticinco":25,"veintiseis":26,"veintisiete":27,"veintiocho":28,"veintinueve":29,"cien":100,"doscientos":200,"trescientos":300,"cuatrocientos":400,"quinientos":500,"seiscientos":600,"setecientos":700,"ochocientos":800,"novecientos":900,"mil":1000]
            if let n = extra[value] { value = String(n) }
            else {
                let tens = ["treinta":30,"cuarenta":40,"cincuenta":50,"sesenta":60,"setenta":70,"ochenta":80,"noventa":90]
                if let n = tens[value] { value = String(n) }
                else if let parts = capture(#"^(treinta|cuarenta|cincuenta|sesenta|setenta|ochenta|noventa) y (.+)$"#, in: value),
                        let n = tens[parts[0]], let unit = spokenNumbers.firstIndex(of: parts[1]), (1...9).contains(unit) { value = String(n + unit) }
            }
        }
        guard value.count <= 6,
              value.range(of: #"^[0-9]+(?:[.,][0-9]+)?$"#, options: .regularExpression) != nil else {
            return nil
        }
        return (negative ? "-" : "") + value.replacingOccurrences(of: ".", with: ",")
    }

    private static func capture(_ pattern: String, in input: String) -> [String]? {
        let range = NSRange(input.startIndex..., in: input)
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: input, range: range) else { return nil }
        return (1..<match.numberOfRanges).compactMap { index in
            Range(match.range(at: index), in: input).map { String(input[$0]) }
        }
    }

    private static func keys(for value: String) -> [[String]] {
        var result = value.filter { $0 != "-" }.map { character -> [String] in
            character == "," ? ["coma", "punto", "decimal", "decimal point", ",", "."] : [String(character)]
        }
        if value.hasPrefix("-") { result.append(["cambiar signo", "change sign", "toggle sign", "±"]) }
        return result
    }

    func steps(in snapshot: AXControlSnapshot) throws -> [AXStep] {
        guard snapshot.target.bundle == Self.bundleID else { throw AXControlError.blocked }
        return try controls.enumerated().map { index, aliases in
            var matches = snapshot.items.filter {
                $0.kind == .press && aliases.contains(ControlIntent.normalize($0.label))
            }
            // On macOS Calculator, AC is absent while an expression is being edited.
            // Delete is NOT equivalent to AC: the dedicated clear step will verify zero
            // and stop if it cannot clear safely.
            if index == 0 && matches.isEmpty {
                matches = snapshot.items.filter {
                    $0.kind == .press && ["eliminar", "delete"].contains(ControlIntent.normalize($0.label))
                }
            }
            guard matches.count == 1, let item = matches.first else {
                throw AXControlError.calculatorButton(aliases[0])
            }
            return AXStep(item: item, text: "", clearsCalculator: index == 0)
        }
    }
}

struct AXTarget: Identifiable {
    let id = UUID()
    let pid: pid_t
    let bundle: String
    let name: String
    let title: String
    let window: AXUIElement
}
enum ControlKind:String {case press="Pulsar";case write="Escribir"}
struct AXControlItem:Identifiable {
    let id=UUID()
    let ref:AXUIElement
    let label:String
    let role:String
    let kind:ControlKind
}
struct AXControlSnapshot {
    let target:AXTarget
    let window:AXUIElement
    let items:[AXControlItem]
}
struct AXStep:Identifiable {
    let id=UUID()
    let item:AXControlItem
    let text:String
    var clearsCalculator: Bool = false
    var description:String {
        if clearsCalculator { return "Borrar la operación anterior de Calculadora y comprobar que queda 0 (máx. 64 pulsaciones)." }
        return item.kind == .press ? "Pulsar «"+item.label+"»" : "Insertar «"+String(text.prefix(80))+(text.count>80 ? "…" : "")+"» en «"+item.label+"»"
    }
}
enum AXControlError:LocalizedError {
    case permission,windowMissing,changed,blocked,noInsertion,failed(Int32),calculatorButton(String),calculatorNotCleared
    var errorDescription:String? {
        switch self {
        case .permission:return "Necesitas conceder permiso de accesibilidad a Jarvis."
        case .windowMissing:return "No pude identificar de forma inequívoca esa ventana. Selecciónala otra vez."
        case .changed:return "La ventana o el control cambió. He detenido el plan; vuelve a leer los controles."
        case .blocked:return "Esa acción está bloqueada en esta versión de Jarvis."
        case .noInsertion:return "No es seguro escribir en ese campo: no está vacío o hay texto seleccionado. Coloca el cursor sin seleccionar texto."
        case .failed(let code):return "macOS no pudo realizar la acción (código \(code))."
        case .calculatorNotCleared:
            return "No pude verificar que la Calculadora esté a cero. He detenido el plan antes de introducir el número. Borra la operación anterior y vuelve a leer los controles."
        case .calculatorButton(let label):
            if label == "raiz cuadrada" { return "No encuentro el botón de raíz cuadrada. Activa el modo Científico y vuelve a leer los controles." }
            return "No pude identificar «\(label)» de forma inequívoca. Comprueba el modo de Calculadora y vuelve a leer los controles."
        }
    }
}
enum AXControls {
    static func value(_ e:AXUIElement,_ attr:String)->CFTypeRef? {
        var out:CFTypeRef?
        return AXUIElementCopyAttributeValue(e,attr as CFString,&out) == .success ? out:nil
    }
    static func string(_ e:AXUIElement,_ attr:String)->String {value(e,attr) as? String ?? ""}
    static func label(_ e:AXUIElement)->String {
        for a in [kAXTitleAttribute,kAXDescriptionAttribute,kAXHelpAttribute,kAXPlaceholderValueAttribute] {
            let str=string(e,a).trimmingCharacters(in:.whitespacesAndNewlines)
            if !str.isEmpty {return String(str.prefix(160))}
        }
        return ""
    }
    static func frame(_ e:AXUIElement)->CGRect? {
        guard let rawP=value(e,kAXPositionAttribute),let rawS=value(e,kAXSizeAttribute),
              CFGetTypeID(rawP)==AXValueGetTypeID(),CFGetTypeID(rawS)==AXValueGetTypeID() else{return nil}
        let p=rawP as! AXValue;let s=rawS as! AXValue
        var origin=CGPoint.zero;var size=CGSize.zero
        guard AXValueGetValue(p,.cgPoint,&origin),AXValueGetValue(s,.cgSize,&size) else{return nil}
        return CGRect(origin:origin,size:size)
    }
    static func actions(_ e:AXUIElement)->[String] {
        var out:CFArray?
        guard AXUIElementCopyActionNames(e,&out) == .success else{return []}
        return out as? [String] ?? []
    }
    static func settable(_ e:AXUIElement,_ a:String)->Bool {
        var allowed:DarwinBoolean=false
        return AXUIElementIsAttributeSettable(e,a as CFString,&allowed) == .success && allowed.boolValue
    }
    static func window(_ target:AXTarget)throws->AXUIElement {
        guard AXIsProcessTrusted() else{throw AXControlError.permission}
        guard let app=NSRunningApplication(processIdentifier:target.pid),!app.isTerminated,app.bundleIdentifier==target.bundle else{throw AXControlError.windowMissing}
        let root=AXUIElementCreateApplication(target.pid)
        AXUIElementSetMessagingTimeout(root,0.5)
        let candidates = candidateWindows(root, pid: target.pid)
        guard let match = candidates.first(where: { CFEqual($0, target.window) }) else {
            throw AXControlError.windowMissing
        }
        return match
    }
    static func selectScientificMode(_ target: AXTarget) throws {
        guard AXIsProcessTrusted(), target.bundle == CalculatorRequest.bundleID,
              let app = NSRunningApplication(processIdentifier: target.pid),
              app.bundleIdentifier == CalculatorRequest.bundleID, !app.isTerminated else { throw AXControlError.blocked }
        _ = try window(target)
        let root = AXUIElementCreateApplication(target.pid)
        AXUIElementSetMessagingTimeout(root, 0.5)
        guard let raw = value(root, kAXMenuBarAttribute), CFGetTypeID(raw) == AXUIElementGetTypeID(),
              let menus = value(raw as! AXUIElement, kAXChildrenAttribute) as? [AXUIElement] else { throw AXControlError.changed }
        let view = menus.filter { ["visualizacion", "ver", "view"].contains(ControlIntent.normalize(label($0))) }
        guard view.count == 1, let menu = view.first else { throw AXControlError.changed }
        func find(_ e: AXUIElement, _ depth: Int) -> [AXUIElement] {
            guard depth <= 3 else { return [] }
            if string(e,kAXRoleAttribute) == "AXMenuItem", ["cientifica","scientific"].contains(ControlIntent.normalize(label(e))) { return [e] }
            return (value(e,kAXChildrenAttribute) as? [AXUIElement] ?? []).prefix(100).flatMap { find($0, depth + 1) }
        }
        let candidates = find(menu, 0)
        guard candidates.count == 1, let item = candidates.first, (value(item,kAXEnabledAttribute) as? Bool) != false,
              actions(item).contains(kAXPressAction) else { throw AXControlError.changed }
        let result = AXUIElementPerformAction(item,kAXPressAction as CFString)
        guard result == .success else { throw AXControlError.failed(result.rawValue) }
    }
    // AXWindows may be empty (e.g. another Space) while AXMainWindow is valid.
    // Accept only live AXWindow elements owned by the exact target process,
    // exclude sheets/minimized windows, and deduplicate by accessibility identity.
    static func candidateWindows(_ root: AXUIElement, pid: pid_t) -> [AXUIElement] {
        var candidates = Array((value(root, kAXWindowsAttribute) as? [AXUIElement] ?? []).prefix(50))
        for attribute in [kAXMainWindowAttribute, kAXFocusedWindowAttribute] {
            if let raw = value(root, attribute), CFGetTypeID(raw) == AXUIElementGetTypeID() {
                candidates.append(raw as! AXUIElement)
            }
        }
        var unique: [AXUIElement] = []
        for candidate in candidates {
            var owner: pid_t = 0
            guard AXUIElementGetPid(candidate, &owner) == .success, owner == pid,
                  string(candidate, kAXRoleAttribute) == "AXWindow",
                  (value(candidate, kAXMinimizedAttribute) as? Bool) != true,
                  !unique.contains(where: { CFEqual($0, candidate) }) else { continue }
            unique.append(candidate)
        }
        return unique
    }
    static func targets(pid: pid_t, bundle: String, name: String) -> [AXTarget] {
        guard AXIsProcessTrusted(),
              let app = NSRunningApplication(processIdentifier: pid),
              !app.isTerminated, app.bundleIdentifier == bundle else { return [] }
        let root = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(root, 0.5)
        let windows = candidateWindows(root, pid: pid)
        return windows.map {
            let title = string($0, kAXTitleAttribute)
            return AXTarget(pid: pid, bundle: bundle, name: name,
                            title: title.isEmpty ? "Ventana sin título" : title, window: $0)
        }
    }
    static func collect(_ window:AXUIElement,target:AXTarget)->[AXControlItem] {
        var items:[AXControlItem]=[]
        var visited=0
        let deadline=Date().addingTimeInterval(5)
        let pressRoles:Set<String>=["AXButton","AXRadioButton","AXCheckBox","AXPopUpButton","AXDisclosureTriangle","AXTab","AXLink","AXMenuButton"]
        func visit(_ e:AXUIElement,_ depth:Int) {
            guard depth<=12,visited<650,items.count<160,Date()<deadline else{return};visited+=1
            let role=string(e,kAXRoleAttribute);let subrole=string(e,kAXSubroleAttribute)
            if role=="AXSecureTextField" || subrole=="AXSecureTextField" {return}
            if (value(e,kAXEnabledAttribute) as? Bool) != false {
                if pressRoles.contains(role) {
                    let title=label(e)
                    if !title.isEmpty,!ControlIntent.risky(title,bundle:target.bundle),actions(e).contains(kAXPressAction) {
                        items.append(AXControlItem(ref:e,label:title,role:role,kind:.press))
                    }
                } else if ["AXTextField","AXTextArea","AXComboBox"].contains(role) {
                    let title=label(e)
                    // Never read a field's value to obtain its label.
                    if !title.isEmpty,!ControlIntent.sensitive(title,subrole:subrole),
                       (settable(e,kAXSelectedTextAttribute) || settable(e,kAXValueAttribute)) {
                        items.append(AXControlItem(ref:e,label:title,role:role,kind:.write))
                    }
                }
            }
            if let children=value(e,kAXChildrenAttribute) as? [AXUIElement] {
                for child in children.prefix(100) {visit(child,depth+1)}
            }
        }
        visit(window,0)
        return items
    }
    static func snapshot(_ target:AXTarget)throws->AXControlSnapshot {
        let w=try window(target)
        return AXControlSnapshot(target:target,window:w,items:collect(w,target:target))
    }
    // Intentionally only read static display text inside the confirmed Calculator window;
    // no editable fields, other applications, network, or persisted history.
    static func calculatorDisplay(_ target: AXTarget) throws -> [String] {
        guard target.bundle == CalculatorRequest.bundleID else { throw AXControlError.blocked }
        let current = try window(target)
        var found: [String] = []
        var visited = 0
        func visit(_ e: AXUIElement, _ depth: Int) {
            guard depth <= 12, visited < 650 else { return }
            visited += 1
            if string(e,kAXRoleAttribute) == "AXStaticText",
               let raw = value(e,kAXValueAttribute) as? String {
                let cleaned = raw.unicodeScalars.filter {
                    ![UInt32(0x200E),0x200F,0x061C,0x202A,0x202B,0x202C,0x202D,0x202E,0x2066,0x2067,0x2068,0x2069].contains($0.value)
                }.map(String.init).joined().trimmingCharacters(in: .whitespacesAndNewlines)
                if !cleaned.isEmpty { found.append(cleaned) }
            }
            for child in (value(e,kAXChildrenAttribute) as? [AXUIElement] ?? []).prefix(100) {
                visit(child, depth + 1)
            }
        }
        visit(current, 0)
        return found
    }

    private static func clearCalculator(_ snapshot: AXControlSnapshot) throws {
        guard snapshot.target.bundle == CalculatorRequest.bundleID else { throw AXControlError.blocked }
        let clearNames = ["borrar todo", "all clear", "clear all", "ac"]
        let deleteNames = ["eliminar", "delete"]
        let deadline = Date().addingTimeInterval(12)
        for _ in 0..<64 {
            try Task.checkCancellation()
            guard Date() < deadline else { throw AXControlError.calculatorNotCleared }
            let display = try calculatorDisplay(snapshot.target)
            if display == ["0"] { return }
            guard !display.isEmpty else { throw AXControlError.calculatorNotCleared }
            let current = try window(snapshot.target)
            guard CFEqual(current,snapshot.window) else { throw AXControlError.changed }
            let controls = collect(current,target:snapshot.target).filter { $0.kind == .press }
            let clear = controls.filter { clearNames.contains(ControlIntent.normalize($0.label)) }
            let delete = controls.filter { deleteNames.contains(ControlIntent.normalize($0.label)) }
            let selected = clear.isEmpty ? delete : clear
            guard selected.count == 1, let button = selected.first,
                  actions(button.ref).contains(kAXPressAction) else { throw AXControlError.calculatorNotCleared }
            try Task.checkCancellation()
            let result = AXUIElementPerformAction(button.ref,kAXPressAction as CFString)
            guard result == .success else { throw AXControlError.failed(result.rawValue) }
            Thread.sleep(forTimeInterval: 0.12)
            let after = try calculatorDisplay(snapshot.target)
            if after == ["0"] { return }
            // A stale or unchanged display must never lead to blindly appending digits.
            if after == display {
                Thread.sleep(forTimeInterval: 0.15)
                let retry = try calculatorDisplay(snapshot.target)
                if retry == ["0"] { return }
                if retry == display { throw AXControlError.calculatorNotCleared }
            }
        }
        throw AXControlError.calculatorNotCleared
    }

    static func action(_ step:AXStep,in snapshot:AXControlSnapshot)throws {
        let current=try window(snapshot.target)
        guard CFEqual(current,snapshot.window) else{throw AXControlError.changed}
        let live=collect(current,target:snapshot.target)
        guard let item=live.first(where:{CFEqual($0.ref,step.item.ref) && $0.kind==step.item.kind && $0.label==step.item.label && $0.role==step.item.role}) else{throw AXControlError.changed}
        let e=item.ref
        if step.clearsCalculator {
            guard item.kind == .press, snapshot.target.bundle == CalculatorRequest.bundleID,
                  ["borrar todo","all clear","clear all","ac","eliminar","delete"].contains(ControlIntent.normalize(item.label)) else { throw AXControlError.blocked }
            try clearCalculator(snapshot)
            return
        }
        if item.kind == .press {
            guard !ControlIntent.risky(item.label,bundle:snapshot.target.bundle),actions(e).contains(kAXPressAction) else{throw AXControlError.blocked}
            let result=AXUIElementPerformAction(e,kAXPressAction as CFString)
            guard result == .success else{throw AXControlError.failed(result.rawValue)}
        } else {
            guard !step.text.isEmpty,step.text.count<=500,!ControlIntent.sensitive(item.label,subrole:string(e,kAXSubroleAttribute)) else{throw AXControlError.blocked}
            var range=CFRange(location:0,length:0)
            if let raw=value(e,kAXSelectedTextRangeAttribute), CFGetTypeID(raw)==AXValueGetTypeID(),
               AXValueGetValue(raw as! AXValue,.cfRange,&range),range.length==0,settable(e,kAXSelectedTextAttribute) {
                let r=AXUIElementSetAttributeValue(e,kAXSelectedTextAttribute as CFString,step.text as CFString)
                guard r == .success else{throw AXControlError.failed(r.rawValue)}
            } else if let old=value(e,kAXValueAttribute) as? String,old.isEmpty,settable(e,kAXValueAttribute) {
                let r=AXUIElementSetAttributeValue(e,kAXValueAttribute as CFString,step.text as CFString)
                guard r == .success else{throw AXControlError.failed(r.rawValue)}
            } else {throw AXControlError.noInsertion}
        }
    }
}

@MainActor final class ControlSession:ObservableObject {
    @Published var snapshot:AXControlSnapshot?
    @Published var selected:AXControlItem?
    @Published var plan:[AXStep]=[]
    @Published var busy=false
    @Published var permitted=AXIsProcessTrusted()
    @Published var status="Selecciona una ventana."
    @Published var error=""
    private var revision=UUID()
    private var work:Task<Void,Never>?
    func requestPermission() {
        let options=[kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String:true] as CFDictionary
        permitted=AXIsProcessTrustedWithOptions(options)
        if !permitted {error="Activa Jarvis en Ajustes del Sistema → Privacidad y seguridad → Accesibilidad y vuelve a comprobar."}
    }
    func checkPermission(){permitted=AXIsProcessTrusted();if permitted {error=""}}
    func resetTarget(){revision=UUID();work?.cancel();snapshot=nil;selected=nil;plan=[];busy=false;error="";status="Selecciona una ventana."}
    func inspect(_ target:AXTarget, calculator: CalculatorRequest? = nil) {
        guard !busy else{return}
        checkPermission();guard permitted else{error="Falta permiso de accesibilidad.";return}
        resetTarget();busy=true;status="Leyendo controles de "+target.name+"…"
        let token=UUID();revision=token
        work=Task { [weak self] in
            do {
                let result=try await Task.detached(priority:.userInitiated){try AXControls.snapshot(target)}.value
                guard let self,self.revision==token,!Task.isCancelled else{return}
                self.snapshot = result
                if let calculator {
                    self.plan = try calculator.steps(in: result)
                    self.status = "Plan preparado para \(calculator.expression)."
                } else {
                    self.status = "\(result.items.count) controles utilizables"
                }
            } catch {
                guard let self,self.revision==token,!Task.isCancelled else{return}
                self.error=error.localizedDescription;self.status="Sin controles"
            }
            guard let self,self.revision==token else{return};self.busy=false
        }
    }
    func add(_ item:AXControlItem,text:String) {
        guard !busy,plan.count<8,snapshot != nil else{return}
        if item.kind == .write && (text.isEmpty || text.count>500) {error="Escribe entre 1 y 500 caracteres.";return}
        plan.append(AXStep(item:item,text:item.kind == .write ? text : ""));error=""
    }
    func removeLast(){guard !busy,!plan.isEmpty else{return};plan.removeLast()}
    func execute() {
        guard !busy,let snapshot,!plan.isEmpty,AXIsProcessTrusted() else{return}
        let steps=plan;let token=UUID();revision=token;busy=true;error="";status="Ejecutando plan…";plan=[]
        work=Task { [weak self] in
            var done=0
            do {
                for step in steps {
                    try Task.checkCancellation()
                    let actionTask = Task.detached(priority: .userInitiated) { try AXControls.action(step,in:snapshot) }
                    try await withTaskCancellationHandler(operation: { try await actionTask.value },
                                                          onCancel: { actionTask.cancel() })
                    done += 1
                    try await Task.sleep(nanoseconds:220_000_000)
                }
                guard let self,self.revision==token else{return}
                self.status="macOS aceptó \(done)/\(steps.count) acciones. Verifica el resultado."
                _=NSRunningApplication(processIdentifier:snapshot.target.pid)?.activate()
            } catch {
                guard let self,self.revision==token else{return}
                self.error=error.localizedDescription;self.status="Plan detenido: \(done)/\(steps.count) acciones aceptadas."
            }
            guard let self,self.revision==token else{return}
            self.busy=false;self.selected=nil;self.snapshot=nil
        }
    }
    func stop() {revision=UUID();work?.cancel();busy=false;snapshot=nil;selected=nil;plan=[];status="Detenido. Las acciones ya realizadas no se deshacen."}
}

struct ControlSheet:View {
    @Environment(\.dismiss) private var dismiss
    @State private var applications: [NSRunningApplication] = []
    @State private var appPID: pid_t?
    @State private var targets: [AXTarget] = []
    @State private var selectedID: UUID?
    @State private var loadingWindows = false
    @State private var scanID = UUID()
    @StateObject private var session=ControlSession()
    @State var search:String
    var calculator: CalculatorRequest? = nil
    @State private var launchTask: Task<Void, Never>?
    @State private var input=""
    @State private var confirm=false
    private var results:[AXControlItem] {
        let q=ControlIntent.normalize(search)
        return (session.snapshot?.items ?? []).filter{q.isEmpty || ControlIntent.normalize($0.label).contains(q)}
    }
    var body:some View {
        VStack(alignment:.leading,spacing:14) {
            header
            HStack(alignment:.top,spacing:14) {
                windowPicker
                controls
                planPanel
            }
            Text("Jarvis solo interactúa con la ventana seleccionada. No se envían controles, campos ni texto a GPT; las acciones sensibles quedan bloqueadas.").font(.caption).foregroundStyle(.secondary)
        }.padding(20).frame(width:1000,height:650).toolSurface()
            .onAppear { refreshApps() }
            .onChange(of: appPID) { _, _ in refreshWindows() }
            .onChange(of: selectedID) { _, id in
                guard !session.busy else { return }
                session.resetTarget()
                if let calculator, let target = targets.first(where: { $0.id == id }),
                   target.bundle == CalculatorRequest.bundleID {
                    session.inspect(target, calculator: calculator)
                }
            }
            .onDisappear { scanID = UUID(); launchTask?.cancel(); session.stop() }
            .alert("¿Ejecutar plan de control?",isPresented:$confirm) {
                Button("Cancelar",role:.cancel){}
                Button("Ejecutar") {session.execute()}
            } message: {Text("Se ejecutarán \(session.plan.count) acciones en \(session.snapshot?.target.name ?? "la ventana seleccionada"). Comprueba los controles y el texto. Las acciones ya realizadas no se pueden deshacer automáticamente.")}
    }
    private var header:some View {
        HStack {
            ToolEmblem("cursorarrow.click.2",skyBlue)
            VStack(alignment:.leading,spacing:3){Text("Control asistido").font(.title2.weight(.semibold));Text("Elige la ventana y prepara un plan de interacción.").font(.caption).foregroundStyle(.secondary)}
            Spacer()
            if session.busy {ProgressView().controlSize(.small);Button("Detener"){session.stop()}}
            Button("Cerrar"){session.stop();dismiss()}.keyboardShortcut(.cancelAction)
        }
    }
    private func refreshApps() {
        session.checkPermission()
        applications = NSWorkspace.shared.runningApplications.filter {
            $0.activationPolicy == .regular && !$0.isTerminated &&
            $0.bundleIdentifier != nil && $0.bundleIdentifier != Bundle.main.bundleIdentifier
        }.sorted { ($0.localizedName ?? "") < ($1.localizedName ?? "") }
        if let appPID, !applications.contains(where: { $0.processIdentifier == appPID }) {
            self.appPID = nil
        }
        if calculator != nil, appPID == nil, session.permitted {
            let running = applications.filter { $0.bundleIdentifier == CalculatorRequest.bundleID }
            if running.count == 1 {
                appPID = running[0].processIdentifier
                return
            }
            if running.isEmpty {
                launchCalculator()
                return
            }
        }
        refreshWindows()
    }
    private func launchCalculator() {
        guard launchTask == nil else { return }
        let workspace = NSWorkspace.shared
        guard let url = workspace.urlForApplication(withBundleIdentifier: CalculatorRequest.bundleID) else {
            session.error = "No he encontrado la aplicación Calculadora."
            return
        }
        let config = NSWorkspace.OpenConfiguration()
        config.activates = false
        loadingWindows = true
        launchTask = Task {
            defer { launchTask = nil; loadingWindows = false }
            do {
                let app = try await workspace.openApplication(at: url, configuration: config)
                try await Task.sleep(nanoseconds: 300_000_000)
                guard !Task.isCancelled else { return }
                if !applications.contains(where: { $0.processIdentifier == app.processIdentifier }) {
                    applications.append(app)
                }
                appPID = app.processIdentifier
            } catch {
                if !Task.isCancelled { session.error = "No he podido abrir la Calculadora. Ábrela y actualiza la lista." }
            }
        }
    }
    private func useScientificMode() {
        guard calculator?.requiresScientific == true, !session.busy,
              let target = targets.first(where: { $0.id == selectedID }),
              target.bundle == CalculatorRequest.bundleID else { return }
        session.resetTarget()
        loadingWindows = true
        let token = UUID(); scanID = token
        Task {
            do {
                try await Task.detached(priority: .userInitiated) { try AXControls.selectScientificMode(target) }.value
                try await Task.sleep(nanoseconds: 350_000_000)
                guard scanID == token else { return }
                refreshWindows()
            } catch {
                guard scanID == token else { return }
                loadingWindows = false
                session.error = "No pude cambiar de modo. En Calculadora, selecciona Visualización → Científica y actualiza los controles."
            }
        }
    }
    private func refreshWindows() {
        let token = UUID()
        scanID = token
        targets = []
        selectedID = nil
        loadingWindows = false
        session.resetTarget()
        guard session.permitted,
              let app = applications.first(where: { $0.processIdentifier == appPID }),
              let bundle = app.bundleIdentifier else { return }
        let pid = app.processIdentifier
        let name = app.localizedName ?? bundle
        loadingWindows = true
        Task {
            let autoPrepare = calculator != nil && bundle == CalculatorRequest.bundleID
            let found = await Task.detached(priority: .userInitiated) {
                for attempt in 0..<(autoPrepare ? 4 : 1) {
                    let found = AXControls.targets(pid: pid, bundle: bundle, name: name)
                    if !found.isEmpty { return found }
                    if attempt < 3 && autoPrepare { try? await Task.sleep(nanoseconds: 350_000_000) }
                }
                return []
            }.value
            guard scanID == token else { return }
            targets = found
            if found.count == 1 { selectedID = found[0].id }
            loadingWindows = false
        }
    }
    private var windowPicker: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Ventanas").font(.headline)
                Spacer()
                Button { refreshApps() } label: { Image(systemName: "arrow.clockwise") }
                    .buttonStyle(.borderless).disabled(session.busy)
                    .help("Actualizar aplicaciones y comprobar el permiso")
            }
            if !session.permitted {
                Text("Se necesita permiso de accesibilidad de macOS.").font(.caption).foregroundStyle(.orange)
                Button("Conceder accesibilidad") { session.requestPermission(); refreshApps() }
                    .buttonStyle(.borderedProminent).tint(cyan).foregroundStyle(.black)
                Button("Comprobar permiso") { refreshApps() }
                Button("Abrir Ajustes") {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
                        NSWorkspace.shared.open(url)
                    }
                }
            } else {
                Picker("Aplicación", selection: $appPID) {
                    Text("Elige aplicación").tag(nil as pid_t?)
                    ForEach(applications, id: \.processIdentifier) { app in
                        Text(app.localizedName ?? "Aplicación").tag(Optional(app.processIdentifier))
                    }
                }.disabled(session.busy || launchTask != nil)
                if loadingWindows { ProgressView().controlSize(.small) }
                if !loadingWindows, appPID != nil, targets.isEmpty {
                    Text("macOS no ha expuesto ninguna ventana utilizable. Deja una ventana abierta, sin minimizar, y actualiza la lista.").font(.caption).foregroundStyle(.secondary)
                }
                List(targets, selection: $selectedID) { target in
                    Text(target.title).tag(target.id)
                }.disabled(session.busy)
                if calculator?.requiresScientific == true,
                   targets.first(where: { $0.id == selectedID })?.bundle == CalculatorRequest.bundleID {
                    Button("Activar modo científico") { useScientificMode() }
                        .buttonStyle(.bordered)
                        .disabled(session.busy || loadingWindows)
                    Text("Cambia la vista de Calculadora; el cálculo solo se ejecutará tras confirmarlo.")
                        .font(.caption2).foregroundStyle(.secondary)
                }
                Button("Leer controles") {
                    if let target = targets.first(where: { $0.id == selectedID }) {
                        session.inspect(target, calculator: target.bundle == CalculatorRequest.bundleID ? calculator : nil)
                    }
                }.buttonStyle(.borderedProminent).tint(cyan).foregroundStyle(.black)
                    .disabled(selectedID == nil || session.busy || loadingWindows)
            }
        }.padding(12).frame(width: 225).background(panel, in: RoundedRectangle(cornerRadius: 12))
    }
    private var controls:some View {
        VStack(alignment:.leading,spacing:10) {
            Text("Controles disponibles").font(.headline)
            TextField("Buscar botón o campo…",text:$search).textFieldStyle(.roundedBorder)
            if session.snapshot==nil {
                VStack(spacing:8){Image(systemName:"cursorarrow.rays").font(.system(size:35)).foregroundStyle(cyan.opacity(0.5));Text(session.status).font(.caption).foregroundStyle(.secondary)}.frame(maxWidth:.infinity,maxHeight:.infinity)
            } else {
                ScrollView {
                    LazyVStack(alignment:.leading,spacing:5) {
                        ForEach(results) { item in
                            Button {session.selected=item;input=""} label:{
                                HStack{
                                    Image(systemName:item.kind == .press ? "hand.tap":"character.cursor.ibeam").foregroundStyle(cyan).frame(width:20)
                                    Text(item.label).font(.system(size:12)).lineLimit(2);Spacer()
                                    Text(item.kind.rawValue).font(.system(size:9)).foregroundStyle(.secondary)
                                }.padding(8).background(session.selected?.id==item.id ? cyan.opacity(0.13):Color.white.opacity(0.04),in:RoundedRectangle(cornerRadius:7))
                            }.buttonStyle(.plain).disabled(session.busy)
                        }
                    }
                }
                if let item=session.selected {
                    if item.kind == .write {TextField("Texto a insertar (máx. 500)",text:$input).textFieldStyle(.roundedBorder)}
                    Button("Añadir \(item.label) al plan") {session.add(item,text:input)}.buttonStyle(.borderedProminent).tint(cyan).foregroundStyle(.black).disabled(session.plan.count>=8 || session.busy)
                }
            }
        }.padding(12).frame(maxWidth:.infinity).background(panel,in:RoundedRectangle(cornerRadius:12))
    }
    private var planPanel:some View {
        VStack(alignment:.leading,spacing:10) {
            HStack {
                Text(calculator?.expression ?? "Plan").font(.headline)
                Spacer()
                Text("\(session.plan.count) pasos").font(.caption).foregroundStyle(.secondary)
            }
            if session.plan.isEmpty {Text("Añade los controles que Jarvis debe pulsar o los campos donde debe insertar texto.").font(.caption).foregroundStyle(.secondary)}
            ScrollView {
                LazyVStack(alignment:.leading,spacing:8) {
                    ForEach(session.plan) { step in Text(step.description).font(.system(size:12)).frame(maxWidth:.infinity,alignment:.leading).padding(8).background(Color.white.opacity(0.05),in:RoundedRectangle(cornerRadius:7)) }
                }
            }
            if !session.error.isEmpty{Text(session.error).font(.caption).foregroundStyle(.orange)}
            Text(session.status).font(.caption).foregroundStyle(.secondary)
            HStack {Button("Quitar último"){session.removeLast()}.disabled(session.plan.isEmpty || session.busy);Spacer();Button("Ejecutar plan"){confirm=true}.buttonStyle(.borderedProminent).tint(cyan).foregroundStyle(.black).disabled(session.plan.isEmpty || session.busy)}
        }.padding(12).frame(width:265).background(panel,in:RoundedRectangle(cornerRadius:12))
    }
}

