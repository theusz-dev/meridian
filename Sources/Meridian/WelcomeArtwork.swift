import SwiftUI

struct WelcomeArtwork: View {
    var body: some View {
        ZStack {
            Circle()
                .fill(RadialGradient(colors: [MeridianTheme.accent.opacity(0.15), .clear],
                                     center: .center, startRadius: 16, endRadius: 105))
                .frame(width: 210, height: 210)

            if let icon = MeridianTheme.icon {
                Image(nsImage: icon)
                    .renderingMode(.original)
                    .resizable()
                    .scaledToFit()
                    .frame(width: 150, height: 150)
            } else {
                Image(systemName: "rectangle.split.2x1.fill")
                    .font(.system(size: 58, weight: .light))
                    .foregroundStyle(MeridianTheme.accent)
            }
        }
    }
}
