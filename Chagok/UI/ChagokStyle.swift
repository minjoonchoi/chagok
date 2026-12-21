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

enum LedgerFriend: String, CaseIterable, Identifiable {
    case rabbit = "Rabbit"
    case dog = "Dog"
    case cat = "Cat"
    case ant = "Ant"

    static let storageKey = "chagok.friend"
    var id: String { rawValue }
    var title: String {
        switch self {
        case .rabbit: "토끼"
        case .dog: "강아지"
        case .cat: "고양이"
        case .ant: "개미"
        }
    }
    func asset(_ pose: String) -> String { rawValue + "-" + pose }
}

struct FriendChoices: View {
    @AppStorage(LedgerFriend.storageKey) private var friend = LedgerFriend.rabbit
    @Environment(\.chagokTheme) private var theme
    @Environment(\.dynamicTypeSize) private var type
    var onSelect: () -> Void = {}

    var body: some View {
        let column = GridItem(.flexible(), spacing: 12)
        LazyVGrid(columns: Array(repeating: column, count: type.isAccessibilitySize ? 1 : 2), spacing: 12) {
            ForEach(LedgerFriend.allCases) { item in
                let selected = item == friend
                Button {
                    friend = item
                    onSelect()
                } label: {
                    VStack(spacing: 6) {
                        Image(decorative: item.asset("saving")).resizable().scaledToFit().frame(height: 88)
                        Text(item.title).font(.headline)
                    }
                    .padding(.vertical, 12).frame(maxWidth: .infinity)
                    .foregroundStyle(selected ? theme.ink : Color.primary)
                    .background(
                        selected ? theme.wash : Color(uiColor: .secondarySystemGroupedBackground),
                        in: RoundedRectangle(cornerRadius: 20)
                    )
                    .overlay {
                        if selected {
                            RoundedRectangle(cornerRadius: 20).strokeBorder(theme.ink, lineWidth: 2)
                        }
                    }
                    .overlay(alignment: .topTrailing) {
                        if selected {
                            Image(systemName: "checkmark.circle.fill").foregroundStyle(theme.ink).padding(8)
                                .accessibilityHidden(true)
                        }
                    }
                }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
                    .accessibilityIdentifier("friend-" + item.id)
            }
        }
    }
}

struct FriendButton<Content: View>: View {
    @AppStorage(LedgerFriend.storageKey) private var friend = LedgerFriend.rabbit
    @Environment(\.chagokTheme) private var theme
    @State private var choosing = false
    @ViewBuilder var content: () -> Content

    var body: some View {
        Button {
            choosing = true
        } label: {
            content().frame(maxWidth: .infinity, maxHeight: .infinity).contentShape(Rectangle())
                .overlay(alignment: .bottomTrailing) {
                    Image(systemName: "pencil").font(.caption.bold()).padding(5)
                        .background(.regularMaterial, in: Circle()).foregroundStyle(theme.ink)
                }
        }.buttonStyle(.plain).accessibilityLabel("캐릭터 선택").accessibilityValue(friend.title)
            .accessibilityIdentifier("friendPicker")
            .sheet(isPresented: $choosing) {
                NavigationStack {
                    ScrollView { FriendChoices { choosing = false }.padding() }
                        .background(Color(uiColor: .systemGroupedBackground))
                        .navigationTitle("함께할 친구 선택").navigationBarTitleDisplayMode(.inline)
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) { Button("닫기") { choosing = false } }
                        }
                }.presentationDetents([.medium, .large])
            }
    }
}

struct PocketFriend: View {
    @AppStorage(LedgerFriend.storageKey) private var friend = LedgerFriend.rabbit
    @Environment(\.accessibilityReduceMotion) private var reduced
    var trigger: Int64
    var mood: SpendingPulse.Mood = .steady
    var body: some View {
        Image(friend.asset(mood.rawValue)).renderingMode(.original).resizable().scaledToFit()
            .phaseAnimator([0, 1, 2], trigger: "\(friend.id)-\(mood.rawValue)-\(trigger)") { view, phase in
                let up = phase == 1 && !reduced
                view.offset(y: up ? (mood == .saving ? -6 : -2) : 0)
                    .rotationEffect(.degrees(up ? (mood == .watching ? 5 : -4) : 0))
            } animation: { _ in
                reduced ? nil : .smooth(duration: 0.2)
            }
            .accessibilityHidden(true).allowsHitTesting(false)
    }
}
enum FriendScene: String, CaseIterable {
    case welcome = "Welcome"
    case shortcut = "Shortcut"
    case capture = "Capture"
    case recorded = "Recorded"
    case complete = "Complete"
}

struct SceneFriend: View {
    @AppStorage(LedgerFriend.storageKey) private var friend = LedgerFriend.rabbit
    let scene: FriendScene
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var appeared = false

    var body: some View {
        let reward = scene == .recorded || scene == .complete
        let spring = reward && !reduced && !appeared
        Image(decorative: friend.asset(scene.rawValue)).renderingMode(.original).resizable().scaledToFit()
            .scaleEffect(spring ? 0.76 : 1, anchor: .bottom)
            .rotationEffect(.degrees(spring ? -8 : 0))
            .onAppear {
                withAnimation(reduced ? nil : .spring(duration: 0.38, bounce: 0.38)) { appeared = true }
            }
            .accessibilityHidden(true).allowsHitTesting(false)
    }
}

struct CategoryStamp: View {
    let name: String
    var size: CGFloat = 36
    static func asset(for name: String) -> String {
        switch name {
        case "식비": "Stamp-Meal"
        case "카페": "Stamp-Cafe"
        case "장보기": "Stamp-Market"
        case "교통": "Stamp-Transit"
        case "주거·통신": "Stamp-Home"
        case "육아·돌봄": "Stamp-Care"
        case "보험": "Stamp-Insurance"
        case "구독": "Stamp-Subscription"
        case "의료": "Stamp-Health"
        case "여가": "Stamp-Leisure"
        case "기타": "Stamp-Other"
        case "수입": "Stamp-Income"
        case "이체": "Stamp-Transfer"
        case "정산": "Stamp-Settlement"
        case "환불": "Stamp-Refund"
        default: "Stamp-Unsorted"
        }
    }
    var body: some View {
        Image(decorative: Self.asset(for: name)).renderingMode(.original).resizable().scaledToFit()
            .frame(width: size, height: size).accessibilityHidden(true)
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
                PocketFriend(trigger: Int64(ChagokTheme.allCases.firstIndex(of: selected) ?? 0)).frame(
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
            Section("함께할 친구") {
                FriendChoices().listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
            }
        }.navigationTitle("캐릭터와 테마").navigationBarTitleDisplayMode(.inline)
    }
}
