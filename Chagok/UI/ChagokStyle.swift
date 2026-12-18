import SwiftUI
import UIKit

enum ChagokTheme: String, CaseIterable, Identifiable {
    case peach, lilac, mint
    var id: String { rawValue }
    var title: String {
        switch self {
        case .peach: "복숭아 우유"
        case .lilac: "라일락"
        case .mint: "민트 티"
        }
    }
    var ink: Color {
        switch self {
        case .peach: Self.color(0xAE405B, 0xFFABBC)
        case .lilac: Self.color(0x7051AA, 0xCAB5FF)
        case .mint: Self.color(0x157162, 0x8ADBC9)
        }
    }
    var wash: Color {
        switch self {
        case .peach: Self.color(0xFFE7E1, 0x432930)
        case .lilac: Self.color(0xEEE7FF, 0x342E49)
        case .mint: Self.color(0xDDF5EB, 0x193B36)
        }
    }
    static func color(_ light: Int, _ dark: Int) -> Color {
        Color(
            uiColor: UIColor { traits in
                let n = traits.userInterfaceStyle == .dark ? dark : light
                return UIColor(
                    red: CGFloat(n >> 16) / 255, green: CGFloat((n >> 8) & 255) / 255,
                    blue: CGFloat(n & 255) / 255, alpha: 1)
            })
    }
}
extension EnvironmentValues {
    @Entry var chagokTheme: ChagokTheme = .peach
}

struct PocketRabbit: View {
    @Environment(\.accessibilityReduceMotion) private var reduced
    var trigger: Int64
    var mood: SpendingPulse.Mood = .steady
    var body: some View {
        Image("Rabbit-" + mood.rawValue).renderingMode(.original).resizable().scaledToFit()
            .phaseAnimator([0, 1, 2], trigger: "\(mood.rawValue)-\(trigger)") { view, phase in
                let up = phase == 1 && !reduced
                view.offset(y: up ? (mood == .saving ? -6 : -2) : 0)
                    .rotationEffect(.degrees(up ? (mood == .watching ? 5 : -4) : 0))
            } animation: { _ in
                reduced ? nil : .smooth(duration: 0.2)
            }
            .accessibilityHidden(true).allowsHitTesting(false)
    }
}
struct CategoryStamp: View {
    let name: String
    private var symbol: String {
        switch name {
        case "식비": "fork.knife"
        case "카페": "cup.and.saucer.fill"
        case "장보기": "basket.fill"
        case "교통": "bus.fill"
        case "주거·통신": "house.fill"
        case "육아·돌봄": "heart.fill"
        case "보험": "shield.fill"
        case "구독": "play.rectangle.fill"
        case "의료": "cross.fill"
        case "여가": "sparkles"
        case "수입": "arrow.down.left"
        case "이체", "정산": "arrow.left.arrow.right"
        case "환불": "arrow.uturn.backward"
        default: "tag.fill"
        }
    }
    private var color: Color {
        switch name {
        case "카페", "장보기": ChagokTheme.color(0x865221, 0xF4C193)
        case "교통", "구독", "이체": ChagokTheme.lilac.ink
        case "수입", "환불", "의료": ChagokTheme.mint.ink
        default: ChagokTheme.peach.ink
        }
    }
    var body: some View {
        Image(systemName: symbol).font(.system(size: 15, weight: .medium)).foregroundStyle(color)
            .frame(width: 36, height: 36).background(color.opacity(0.11), in: Circle()).accessibilityHidden(
                true)
    }
}
struct ThemePicker: View {
    @AppStorage("haru.theme") private var selected = ChagokTheme.peach
    @Environment(\.accessibilityReduceMotion) private var reduced
    var body: some View {
        List {
            HStack {
                VStack(alignment: .leading, spacing: 6) {
                    Text("차곡이와 미리보기").font(.subheadline)
                    Text(selected.title).font(.title3.bold())
                }
                Spacer()
                PocketRabbit(trigger: Int64(ChagokTheme.allCases.firstIndex(of: selected) ?? 0)).frame(
                    width: 84, height: 80)
            }.listRowBackground(selected.wash)
            Section("테마") {
                ForEach(ChagokTheme.allCases) { theme in
                    Button {
                        withAnimation(reduced ? nil : .easeInOut(duration: 0.2)) { selected = theme }
                    } label: {
                        HStack {
                            Circle().fill(theme.ink).frame(width: 28, height: 28).overlay(
                                Circle().strokeBorder(theme.wash, lineWidth: 5))
                            Text(theme.title).foregroundStyle(.primary)
                            Spacer()
                            if selected == theme { Image(systemName: "checkmark").foregroundStyle(theme.ink) }
                        }.frame(minHeight: 44).contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityIdentifier("theme-" + theme.id).accessibilityAddTraits(
                        selected == theme ? .isSelected : [])
                }
            }
        }.navigationTitle("테마").navigationBarTitleDisplayMode(.inline)
    }
}
