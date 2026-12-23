import SwiftUI
import AVFoundation

// The synthesizer is the source of truth for playback. No microphone sampling or polling.
final class SpeechObserver: NSObject, AVSpeechSynthesizerDelegate {
    var update: (@MainActor (Bool) -> Void)?
    private func signal(_ value:Bool) {
        Task { @MainActor [weak self] in self?.update?(value) }
    }
    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didStart utterance: AVSpeechUtterance) { signal(true) }
    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) { signal(false) }
    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) { signal(false) }
}

enum LiveSignal: Equatable {
    case idle, listening, processing, speaking, approval, problem, studying, paused, checking
    var tone:Color {
        switch self {
        case .idle: return mintLight
        case .listening: return cyan
        case .speaking, .studying: return iris
        case .approval, .paused: return Color(ink:0xFFCA7A)
        case .problem: return Color(ink:0xFF998C)
        default: return skyBlue
        }
    }
    var moving:Bool { self == .listening || self == .speaking || self == .processing }
}

extension Assistant {
    var signal:LiveSignal {
        if listening { return .listening }
        if busy { return .processing }
        if !error.isEmpty { return .problem }
        if !pending.isEmpty || proposedIntent != nil { return .approval }
        if speaking && audioEnabled { return .speaking }
        if let timer = studyTimer, timer.active { return timer.phase == .running ? .studying : .paused }
        return checkingConnection ? .checking : .idle
    }
    var signalText:String {
        switch signal {
        case .listening: return "Escuchando"
        case .processing: return status
        case .checking: return "Comprobando GPT"
        case .approval: return "Esperando confirmación"
        case .speaking: return "Hablando"
        case .studying: return "En estudio"
        case .paused: return "Estudio en pausa"
        case .problem: return "Revisar aviso"
        case .idle: return "Preparado"
        }
    }
}

struct SignalLight: View {
    let signal:LiveSignal
    @Environment(\.accessibilityReduceMotion) private var reduce
    @Environment(\.scenePhase) private var phase
    var body: some View {
        if signal.moving {
            TimelineView(.animation(minimumInterval:1/18,paused:reduce || phase != .active)) { time in
                let t = reduce ? 0 : time.date.timeIntervalSinceReferenceDate * 7
                HStack(spacing:2) {
                    ForEach(0..<5,id:\.self) { i in
                        Capsule().fill(signal.tone).frame(width:2,height:4 + (i == 2 ? 11 : 7) * abs(sin(t+Double(i)*0.82)))
                    }
                }
            }.frame(height:16).accessibilityHidden(true)
        } else {
            Circle().fill(signal.tone).frame(width:7,height:7).shadow(color:signal.tone.opacity(0.7),radius:5).accessibilityHidden(true)
        }
    }
}

// A field of twisted elliptical strands projected onto the front and back of a sphere.
// Idle, inactive windows and Reduce Motion use a single frame.
struct Aura: View {
    let signal:LiveSignal
    @Environment(\.accessibilityReduceMotion) private var reduce
    @Environment(\.scenePhase) private var phase
    private var moving:Bool { signal.moving && !reduce && phase == .active }
    var body: some View {
        TimelineView(.animation(minimumInterval:1/24,paused:!moving)) { tick in
            let time = moving ? tick.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy:120) : 0
            Canvas { context,size in
                let scale = min(size.width,size.height)/252
                context.translateBy(x:size.width/2,y:size.height/2)
                context.scaleBy(x:scale,y:scale)
                Self.draw(&context,phase:time,signal:signal)
            }
        }.aspectRatio(1,contentMode:.fit).accessibilityHidden(true).allowsHitTesting(false)
    }

    private static func draw(_ ctx:inout GraphicsContext, phase t:Double, signal:LiveSignal) {
        let c = Color(ink:0x41EDFF), v = signal == .listening ? mintLight : Color(ink:0xAB80FF)
        let blue = Color(ink:0x3367FF)
        func disk(_ x:Double,_ y:Double,_ r:Double) -> Path {
            Path(ellipseIn:CGRect(x:x-r,y:y-r,width:r*2,height:r*2))
        }
        let color = GraphicsContext.Shading.linearGradient(Gradient(colors:[c,Color(ink:0x54C4FF),Color(ink:0x7284FF),v]),
                                                            startPoint:CGPoint(x:-85,y:-34),endPoint:CGPoint(x:78,y:33))
        func haze(_ x:Double,_ y:Double,_ r:Double,_ tint:Color,_ alpha:Double) {
            ctx.fill(disk(x,y,r),with:.radialGradient(Gradient(colors:[tint.opacity(alpha),tint.opacity(alpha*0.32),.clear]),center:CGPoint(x:x,y:y),startRadius:0,endRadius:r))
        }
        haze(-39,-12,112,c,0.19)
        haze(39,26,105,v,0.24)
        ctx.fill(disk(0,0,98),with:.radialGradient(Gradient(stops:[
            .init(color:Color(ink:0x071325).opacity(0.26),location:0),
            .init(color:blue.opacity(0.10),location:0.66),
            .init(color:blue.opacity(0.26),location:0.94),
            .init(color:c.opacity(0.14),location:1)]),center:.zero,startRadius:0,endRadius:98))
        ctx.blendMode = .plusLighter
        for i in 0..<265 {
            let a = Double(i)*2.39996
            let r = 93 + 30*abs(sin(Double(i)*6.128))
            let x = cos(a)*r, y = sin(a)*r
            ctx.fill(disk(x,y,0.32+0.54*abs(cos(a*11))),with:.color((x < 0 ? c : v).opacity(0.16+0.44*abs(sin(a*6)))))
        }
        let wave = t * (signal == .listening ? 2.4 : 1.35)
        let pulse = 1 + sin(3*t)*0.029
        ctx.scaleBy(x:pulse,y:pulse)
        for group in 0..<4 {
            let twist = [0.58, -0.74, 0.19, -0.05][group] + sin(wave*0.48)*0.18
            let cosT = cos(twist), sinT = sin(twist)
            let n = group == 3 ? 17 : 32
            let shift = [0.3,1.9,3.8,1.0][group] + 0.8*sin(wave)
            for i in 0...n {
                let f = Double(i)/Double(n)
                let lat = f*2-1
                let depth = [0.66,0.59,0.28,0.975][group]
                let amp = [0.29,0.32,0.35,0.037][group]
                let radius = (group == 3 ? 100.0 : 95.0) - 6*lat*lat
                var path = Path()
                for j in 0...108 {
                    let a = Double(j)*Double.pi/54
                    let b = cos(a)
                    let d = sin(a)
                    let ripple = sin(2*a+shift+lat*1.1) * amp
                    let x = radius*b*(1+0.035*cos(3*a+shift+lat))
                    let y = radius*d*(depth + ripple + amp*0.82*lat)
                    let point = CGPoint(x:x*cosT-y*sinT,y:x*sinT+y*cosT)
                    if j == 0 { path.move(to:point) } else { path.addLine(to:point) }
                }
                path.closeSubpath()
                let rim = i == 0 || i == n
                ctx.opacity = rim ? 0.72 : (group == 3 ? 0.12 : 0.20 + 0.13*abs(lat))
                ctx.stroke(path,with:color,lineWidth:rim ? 1.08 : 0.64)
                if rim {
                    ctx.opacity = 0.062
                    ctx.stroke(path,with:color,lineWidth:4.5)
                }
            }
        }
        ctx.opacity = 1
        for i in 0..<6 {
            let a = [0.56,2.38,3.69,4.14,5.48,1.36][i]+wave*0.34
            let x = 97*cos(a), y = 97*sin(a)
            let tint = x < 0 ? c : v
            haze(x,y,15,tint,0.52)
            haze(x,y,6,tint,0.72)
            ctx.fill(disk(x,y,i%2 == 0 ? 1.65 : 1.1),with:.color(.white))
        }
    }
}
