import SwiftUI

/// A resolution-independent woodblock print for the sample desktop.
struct KyotoPoster: View {
    var body: some View {
        Canvas { context, size in
            guard size.width > 0, size.height > 0 else { return }
            context.scaleBy(x: size.width / 1000, y: size.height / 600)
            printScene(context, aspect: size.height * 1000 / (size.width * 600))
        }
        .accessibilityLabel("Kyoto, Japan. A crimson pagoda and cherry blossom above a lake at sunset.")
    }

    private func printScene(_ ink: GraphicsContext, aspect: CGFloat) {
        func color(_ hex: Int) -> Color {
            Color(red: Double(hex >> 16) / 255, green: Double(hex >> 8 & 255) / 255,
                  blue: Double(hex & 255) / 255)
        }
        func rect(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ c: Color) {
            ink.fill(Path(CGRect(x: x, y: y, width: w, height: h)), with: .color(c))
        }
        func disk(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat, _ c: Color) {
            let rx = r * min(1.15, max(0.8, aspect))
            ink.fill(Path(ellipseIn: CGRect(x: x - rx, y: y - r, width: rx * 2, height: r * 2)), with: .color(c))
        }
        func shape(_ c: Color, _ points: [CGFloat]) {
            var path = Path()
            path.move(to: CGPoint(x: points[0], y: points[1]))
            for i in stride(from: 2, to: points.count, by: 2) {
                path.addLine(to: CGPoint(x: points[i], y: points[i+1]))
            }
            path.closeSubpath()
            ink.fill(path, with: .color(c))
        }
        var seed: UInt64 = 146
        func rng() -> CGFloat {
            seed = seed &* 6364136223846793005 &+ 1
            return CGFloat(seed >> 40) / 16777216
        }
        let night = color(0x152339), pine = color(0x223650), cream = color(0xffefd0)
        let red = color(0xdc4833), amber = color(0xffad65)
        ink.fill(Path(CGRect(x: 0, y: 0, width: 1000, height: 600)), with: .linearGradient(
            Gradient(colors: [color(0x17425b), color(0x64899a), color(0xffb088), cream]),
            startPoint: .zero, endPoint: CGPoint(x: 0, y: 410)))
        disk(605, 197, 102, color(0xff6545))
        for _ in 0..<50 {
            let x = rng() * 1000, y = 160 + rng() * 188
            shape(cream.opacity(0.35), [x-90,y,x+80,y,x+25,y-1-rng()*4,x,y-2])
        }

        // Snow and shadow follow separate ridges on the mountain.
        shape(color(0x506188), [56,409,243,346,322,300,371,264,430,207,480,207,
                               551,268,621,308,690,344,849,409])
        shape(color(0x374669), [180,397,360,312,430,207,467,207,493,275,457,248,
                               538,350,418,278,441,264,380,342,437,396])
        shape(cream, [317,304,373,261,430,207,448,210,456,206,480,207,550,267,611,303,
                      528,267,549,292,493,250,510,277,469,238,457,255,443,231,405,278,
                      421,242,383,292,390,266])
        shape(color(0xb3c4cc), [351,282,430,207,448,210,455,227,443,221,405,278,421,242])
        for i in 0..<3 {
            let y = 332 + CGFloat(i)*32
            var points: [CGFloat] = [0,427]
            for step in 0...80 {
                let x = CGFloat(step)*12.5
                let ridge = 40 * sin(x / 109 - CGFloat(i)) + 13 * cos(x / 41)
                points += [x, min(422, y - ridge + rng()*8)]
            }
            shape([color(0x7486a0), color(0x415e77), pine][i], points + [1000,427])
        }
        ink.fill(Path(CGRect(x: 0, y: 427, width: 1000, height: 173)), with: .linearGradient(
            Gradient(colors: [color(0xffbf92), color(0x628b9c), pine]),
            startPoint: CGPoint(x: 0, y: 427), endPoint: CGPoint(x: 0, y: 600)))
        for _ in 0..<240 {
            let x = rng()*1000, y = 428+rng()*171
            rect(x,y,5+40*rng(),1+rng()*2,abs(x-592)<rng()*85 ? amber : cream.opacity(rng()*0.45))
        }
        // One small fishing sail.
        shape(cream, [418,477,418,432,392,476])
        shape(night, [378,479,439,479,430,485,389,485])
        shape(night, [574,600,620,549,692,536,756,482,815,462,1000,404,1000,600])

        // The spire, finial and five swept roofs.
        let x: CGFloat = 806
        shape(night, [x-9,196,x,46,x+9,196])
        disk(x,69,5,amber)
        for i in 0..<10 {
            let w = CGFloat(6+i)
            rect(x-w,92+CGFloat(i)*6,w*2,4,night)
        }
        for i in (0..<5).reversed() {
            let y = 158 + CGFloat(i)*65
            let w = 94 + CGFloat(i)*11
            let b = w * 0.51
            rect(x-b,y+34,2*b,74,red)
            rect(x-b,y+39,2*b,30,color(0x912d32))
            rect(x-b*0.18,y+54,b*1.18,54,color(0x702639))
            for j in -3...3 {
                let a = x+CGFloat(j)*b/3.5
                rect(a-5,y+69,10,22,j < 0 ? amber : night)
                rect(a-1,y+69,2,22,red)
            }
            rect(x-b-15,y+92,b*2+30,8,night)
            rect(x-b-17,y+85,b*2+34,4,red)
            shape(night, [x-w,y+33,x-w*0.83,y+36,x-w*0.48,y+30,x-15,y+9,x,y-4,x+15,y+9,
                          x+w*0.48,y+30,x+w*0.83,y+36,x+w,y+33,x+w-17,y+48,
                          x+b,y+61,x-b,y+61,x-w+17,y+48])
            shape(color(0x46516a), [x-w,y+33,x-w*0.48,y+30,x,y-4,x-15,y+34,x-w*0.64,y+42])
            rect(x-b,y+58,b*2,3,amber)
        }

        // Cluster the blossom on the ends of branches, keeping the skyline legible.
        shape(night,[0,600,0,520,77,503,149,535,237,558,300,600])
        shape(night,[0,387,137,446,257,435,359,465,263,445,133,462,0,422])
        shape(night,[52,418,99,348,215,315,111,355,75,431])
        shape(night,[1000,480,879,505,704,588,589,600,1000,600])
        for (cx,cy) in [(55,315),(155,334),(223,307),(25,383),(146,438),(258,429),
                        (324,449),(60,515),(166,553),(970,479),(899,513),(820,554),(707,585)] {
            for _ in 0..<105 {
                let a = rng()*6.283, r = sqrt(rng())
                let px = CGFloat(cx)+cos(a)*r*66, py = CGFloat(cy)+sin(a)*r*36
                let tone = (py-CGFloat(cy))/40+rng()
                disk(px,py,3+rng()*10,tone < 0.18 ? color(0xffd4bb) : tone < 0.95 ? color(0xf68e93) : color(0xb84d68))
            }
        }
        var text = ink
        let scale = min(1, aspect)
        text.scaleBy(x: scale, y: scale/aspect)
        let title = Text("KYOTO").font(.system(size: 97, weight: .bold, design: .serif)).tracking(5).foregroundColor(cream)
        let sub = Text("JAPAN   /   35° N").font(.system(size: 20, weight: .semibold)).tracking(5).foregroundColor(cream)
        text.draw(title, at: CGPoint(x: 48, y: 28), anchor: .topLeading)
        text.draw(sub, at: CGPoint(x: 55, y: 147), anchor: .topLeading)
    }
}
