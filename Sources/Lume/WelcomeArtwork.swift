import SwiftUI

struct WelcomeArtwork: View {
    var body: some View {
        ZStack {
            Circle()
                .fill(RadialGradient(colors: [Color(red: 0.67, green: 0.36, blue: 0.18).opacity(0.19), .clear],
                                     center: .center, startRadius: 14, endRadius: 110))
                .frame(width: 220, height: 220)
            RoundedRectangle(cornerRadius: 12)
                .fill(Color(red: 0.17, green: 0.16, blue: 0.19))
                .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(.white.opacity(0.16)) }
                .overlay(alignment: .topLeading) {
                    Image(systemName: "photo").font(.system(size: 17, weight: .light))
                        .padding(13).foregroundStyle(.white.opacity(0.26))
                }
                .frame(width: 127, height: 93)
                .rotationEffect(.degrees(-14))
                .offset(x: -22, y: -5)

            RoundedRectangle(cornerRadius: 12)
                .fill(Color(red: 0.20, green: 0.18, blue: 0.20))
                .overlay {
                    Landscape()
                        .clipShape(RoundedRectangle(cornerRadius: 7))
                        .padding(7)
                }
                .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(.white.opacity(0.24)) }
                .frame(width: 137, height: 100)
                .shadow(color: .black.opacity(0.5), radius: 13, x: 2, y: 9)
                .rotationEffect(.degrees(9))
                .offset(x: 20, y: 5)
        }
    }
}

private struct Landscape: View {
    var body: some View {
        Canvas { context, size in
            let bounds = CGRect(origin: .zero, size: size)
            let warm = Color(red: 0.78, green: 0.53, blue: 0.38)
            let rose = Color(red: 0.43, green: 0.31, blue: 0.39)
            context.fill(Path(bounds), with: .linearGradient(Gradient(colors: [rose, warm]),
                                                              startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
            context.fill(Path(ellipseIn: CGRect(x: size.width * 0.66, y: size.height * 0.24, width: 21, height: 21)),
                         with: .color(Color(red: 1, green: 0.81, blue: 0.57)))
            let layers: [(Color, [(CGFloat, CGFloat)])] = [
                (Color(red: 0.42, green: 0.31, blue: 0.40), [(0, 0.63), (0.23, 0.37), (0.37, 0.55), (0.53, 0.42),
                                                           (0.72, 0.67), (0.89, 0.48), (1, 0.58)]),
                (Color(red: 0.29, green: 0.24, blue: 0.34), [(0, 0.77), (0.22, 0.59), (0.40, 0.71), (0.61, 0.52),
                                                           (0.77, 0.66), (1, 0.62)]),
                (Color(red: 0.19, green: 0.18, blue: 0.25), [(0, 0.86), (0.22, 0.76), (0.41, 0.88), (0.69, 0.76),
                                                           (0.89, 0.80), (1, 0.74)])
            ]
            for (color, points) in layers {
                var path = Path()
                path.move(to: CGPoint(x: 0, y: size.height))
                for (x, y) in points {
                    path.addLine(to: CGPoint(x: x * size.width, y: y * size.height))
                }
                path.addLine(to: CGPoint(x: size.width, y: size.height))
                path.closeSubpath()
                context.fill(path, with: .color(color))
            }
        }
    }
}
