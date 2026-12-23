import SwiftUI
import AppKit

extension Color {
    init(ink value: Int) {
        self.init(.sRGB, red: Double((value >> 16) & 255) / 255,
                  green: Double((value >> 8) & 255) / 255, blue: Double(value & 255) / 255, opacity: 1)
    }
}

let cyan = Color(ink: 0x70DFFF)
let base = Color(ink: 0x090D16)
let panel = Color(ink: 0x141C2C)
let line = Color.white.opacity(0.105)
let iris = Color(ink: 0xA899FF)
let mintLight = Color(ink: 0x59E3C0)
let skyBlue = Color(ink: 0x80AFFF)
let mutedInk = Color(ink: 0xA3B0C7)
let quietInk = Color(ink: 0x8897B2)
let actionBlue = Color(ink: 0x3067DA)

// The ribbon is drawn in the same vector coordinate space for the Dock and the sidebar.
// Each face has its own gradient, so there is no bitmap scaling at small sizes.
struct JarvisMark: View {
    var body: some View {
        Canvas { ctx, size in
            let k = min(size.width, size.height) / 1000
            ctx.scaleBy(x: k, y: k)
            ctx.translateBy(x: -139, y: -108)
            func p(_ x: Double,_ y: Double) -> CGPoint { CGPoint(x:x,y:y) }
            func gradient(_ colors: [Int], _ a: CGPoint,_ b: CGPoint) -> GraphicsContext.Shading {
                .linearGradient(Gradient(colors: colors.map { Color(ink:$0) }), startPoint:a,endPoint:b)
            }
            var back = Path()
            back.move(to:p(209,736))
            back.addQuadCurve(to:p(414,688),control:p(274,714))
            back.addCurve(to:p(516,887),control1:p(328,838),control2:p(412,905))
            back.addLine(to:p(472,954))
            back.closeSubpath()
            ctx.fill(back,with:gradient([0x19FBFF,0x0981DE,0x171C8D],p(332,710),p(420,883)))
            var trunk = Path()
            trunk.move(to:p(481,935))
            trunk.addCurve(to:p(595,593),control1:p(536,876),control2:p(549,774))
            trunk.addLine(to:p(779,310))
            trunk.addLine(to:p(709,858))
            trunk.closeSubpath()
            ctx.fill(trunk,with:gradient([0x00CAFF,0x075BD5,0x101579],p(548,730),p(678,780)))
            var twist = Path()
            twist.move(to:p(594,597))
            twist.addCurve(to:p(670,733),control1:p(583,657),control2:p(608,692))
            twist.addLine(to:p(795,825))
            twist.addLine(to:p(805,352))
            twist.addQuadCurve(to:p(594,597),control:p(621,452))
            ctx.fill(twist,with:gradient([0x39DFFF,0x03498A,0x040D56],p(600,693),p(714,564)))
            var stem = Path()
            stem.move(to:p(749,417))
            stem.addLine(to:p(970,307))
            stem.addCurve(to:p(801,883),control1:p(915,374),control2:p(879,615))
            stem.addLine(to:p(670,733))
            stem.closeSubpath()
            ctx.fill(stem,with:gradient([0x023F79,0x058DF0,0x566CFF,0xAA50FF],p(769,375),p(924,792)))
            var hook = Path()
            hook.move(to:p(209,736))
            hook.addCurve(to:p(512,887),control1:p(204,806),control2:p(373,910))
            hook.addCurve(to:p(670,733),control1:p(621,870),control2:p(652,803))
            hook.addCurve(to:p(800,886),control1:p(739,775),control2:p(825,820))
            let edge = hook
            hook.addCurve(to:p(407,1049),control1:p(753,1004),control2:p(555,1086))
            hook.addCurve(to:p(209,736),control1:p(256,1012),control2:p(155,864))
            hook.closeSubpath()
            ctx.fill(hook,with:gradient([0x8BFFFF,0x1199F5,0x0B45DA,0x2921EF,0x974DFF],p(256,789),p(661,1057)))
            ctx.stroke(edge,with:gradient([0xCEFFFF,0xA7D5FF,0xCAAFFF],p(260,778),p(776,830)),lineWidth:5)
            var glint = Path()
            glint.move(to:p(594,597))
            glint.addCurve(to:p(670,733),control1:p(583,657),control2:p(608,692))
            glint.addLine(to:p(749,417))
            ctx.stroke(glint,with:.color(.white.opacity(0.36)),lineWidth:4)
            var tip = Path()
            tip.move(to:p(594,597))
            tip.addCurve(to:p(675,299),control1:p(621,487),control2:p(651,354))
            tip.addCurve(to:p(1101,170),control1:p(707,216),control2:p(803,211))
            let ridge = tip
            tip.addLine(to:p(1000,308))
            tip.addQuadCurve(to:p(962,331),control:p(988,324))
            tip.addCurve(to:p(594,597),control1:p(782,398),control2:p(631,500))
            ctx.fill(tip,with:gradient([0xECFFFF,0x0AEBFF,0x05B9F0,0x77FBFF],p(706,230),p(860,476)))
            ctx.stroke(ridge,with:.linearGradient(Gradient(colors:[.white.opacity(0.1),.white,.white.opacity(0)]),startPoint:p(595,514),endPoint:p(969,174)),lineWidth:6)
        }.aspectRatio(1,contentMode:.fit).accessibilityHidden(true)
    }
}

struct ApplicationIcon: View {
    var body: some View {
        ZStack {
            let square = RoundedRectangle(cornerRadius: 185,style:.continuous)
            square.fill(LinearGradient(colors:[Color(ink:0x233556),Color(ink:0x050D22),Color(ink:0x0C0D20)],startPoint:.topLeading,endPoint:.bottomTrailing))
                .overlay(square.fill(RadialGradient(colors:[Color(ink:0x005DCC).opacity(0.35),.clear],center:.center,startRadius:25,endRadius:470)))
                .overlay(square.strokeBorder(LinearGradient(colors:[.white.opacity(0.54),cyan.opacity(0.08),iris.opacity(0.38)],startPoint:.topLeading,endPoint:.bottomTrailing),lineWidth:6))
                .frame(width:824,height:824).shadow(color:.black.opacity(0.40),radius:21,y:16)
            JarvisMark().frame(width:635,height:635).offset(x:-9,y:2)
                .shadow(color:Color(ink:0x2868F8).opacity(0.44),radius:32,y:15)
        }.frame(width:1024,height:1024)
    }

    @MainActor static func export(to folder:URL) throws {
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        let renderer = ImageRenderer(content:ApplicationIcon())
        for s in [16,32,128,256,512] {
            for factor in [1,2] {
                let pixels = s * factor
                renderer.scale = CGFloat(pixels) / 1024
                guard let img = renderer.cgImage, img.width == pixels, img.height == pixels,
                      let png = NSBitmapImageRep(cgImage:img).representation(using:.png,properties:[:])
                else { throw CocoaError(.fileWriteUnknown) }
                let name = "icon_\(s)x\(s)" + (factor == 2 ? "@2x" : "") + ".png"
                try png.write(to:folder.appendingPathComponent(name),options:.atomic)
            }
        }
    }
}

struct ToolEmblem: View {
    let name:String
    var tone:Color
    init(_ name:String,_ tone:Color = cyan) { self.name = name; self.tone = tone }
    var body: some View {
        Image(systemName:name).font(.system(size:18,weight:.medium)).foregroundStyle(tone)
            .frame(width:40,height:40)
            .background(tone.opacity(0.105),in:RoundedRectangle(cornerRadius:12))
            .overlay(RoundedRectangle(cornerRadius:12).stroke(tone.opacity(0.19)))
            .accessibilityHidden(true)
    }
}

extension View {
    func toolSurface() -> some View {
        self.background(LinearGradient(colors:[Color(ink:0x111C30),base,Color(ink:0x0D1120)],startPoint:.topLeading,endPoint:.bottomTrailing))
            .preferredColorScheme(.dark).tint(actionBlue)
    }
    func insetSurface(_ tint:Color = .white) -> some View {
        self.background(tint.opacity(0.042),in:RoundedRectangle(cornerRadius:13))
            .overlay(RoundedRectangle(cornerRadius:13).stroke(tint.opacity(0.105)))
    }
}
