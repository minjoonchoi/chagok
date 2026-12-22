import SwiftUI

struct CalendarHistory: View {
    @Environment(Wallet.self) private var state
    @Environment(\.chagokTheme) private var theme
    @Binding var selection: Date?
    let displayed: [Entry]
    let revealDetails: () -> Void

    var body: some View {
        let calendar = LedgerCalendar(
            month: state.month, displayed: displayed, includeExcluded: state.filter.excluded == true,
            now: state.clock)
        let selected = calendar.selection(selection)
        VStack(spacing: 8) {
            if !state.filter.active {
                amounts(calendar.totals)
                    .accessibilityIdentifier("calendarMonthTotals")
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: 7), spacing: 3) {
                ForEach(["일", "월", "화", "수", "목", "금", "토"], id: \.self) { title in
                    Text(title).font(.caption.weight(.medium)).foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                }
                ForEach(0..<calendar.leadingBlanks, id: \.self) { _ in
                    Color.clear.frame(height: 1).accessibilityHidden(true)
                }
                ForEach(calendar.days) { day in
                    CalendarDayButton(day: day, selected: day.id == selected?.id) {
                        selection = day.id
                        revealDetails()
                    }
                }
            }
            .dynamicTypeSize(...DynamicTypeSize.xLarge)
            .environment(\.layoutDirection, .leftToRight)
            if let peak = calendar.days.max(by: { $0.totals.spend < $1.totals.spend }), peak.totals.spend > 0
            {
                Button {
                    selection = peak.id
                    revealDetails()
                } label: {
                    Label(
                        "가장 많이 쓴 날 · " + Seoul.text(peak.id, "M월 d일") + " · " + peak.totals.spend.won,
                        systemImage: "calendar"
                    ).font(.subheadline).frame(minHeight: 44)
                }.buttonStyle(.borderless)
            }
            Text("+는 들어온 돈, −는 쓴 돈보다 환불이 많은 날이에요. 10만 원부터 반올림해요.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding(.vertical, 6)
        .listRowInsets(EdgeInsets(top: 0, leading: 6, bottom: 0, trailing: 6))

        if let day = selected {
            VStack(alignment: .leading, spacing: 6) {
                Text(Seoul.text(day.id, "M월 d일 EEEE") + " · \(day.rows.count)건")
                    .font(.headline).accessibilityIdentifier("selectedCalendarDate")
                if day.rows.isEmpty {
                    Text(state.filter.active ? "이날은 조건에 맞는 거래가 없어요." : "이날은 기록한 거래가 없어요.")
                        .font(.subheadline).foregroundStyle(.secondary)
                } else {
                    amounts(day.totals).accessibilityIdentifier("calendarDayTotals")
                    if day.totals.refunds > 0 {
                        Text("환불받은 " + day.totals.refunds.won + "을 뺐어요")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
            }.padding(.vertical, 6).id("calendarDetails")
            ForEach(day.rows) { row in EntryLine(row: row) }
        }
    }

    private func amounts(_ totals: Totals) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 16) { figures(totals) }.fixedSize(horizontal: true, vertical: false)
            VStack(alignment: .leading, spacing: 4) { figures(totals) }
        }
        .font(.subheadline.weight(.semibold)).monospacedDigit()
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private func figures(_ totals: Totals) -> some View {
        Text("쓴 돈 " + totals.spend.won).foregroundStyle(theme.ink)
        Text("들어온 돈 " + totals.income.won).foregroundStyle(ChagokTheme.mint.ink)
    }
}

private struct CalendarDayButton: View {
    @Environment(\.chagokTheme) private var theme
    let day: LedgerCalendar.Day
    let selected: Bool
    let pick: () -> Void

    private var spoken: String {
        let date = (day.isToday ? "오늘, " : "") + Seoul.text(day.id, "M월 d일 EEEE")
        if day.isFuture { return date + ", 미래 날짜" }
        if day.rows.isEmpty { return date + ", 거래 없음" }
        return date + ", \(day.rows.count)건, 쓴 돈 " + day.totals.spend.won + ", 들어온 돈 "
            + day.totals.income.won + ", 환불 " + day.totals.refunds.won
    }

    var body: some View {
        let totals = day.totals
        Button(action: pick) {
            VStack(spacing: 1) {
                Text(String(day.number)).font(.subheadline.weight(day.isToday || selected ? .bold : .regular))
                    .foregroundStyle(day.isFuture ? Color.secondary : Color.primary)
                    .underline(day.isToday, color: theme.ink)
                let hasSpend =
                    !day.rows.isEmpty && (totals.spend != 0 || totals.income == 0 || totals.refunds > 0)
                Text(hasSpend ? LedgerCalendar.compact(totals.spend) : " ")
                    .foregroundStyle(theme.ink)
                Text(totals.income > 0 ? "+" + LedgerCalendar.compact(totals.income) : " ")
                    .foregroundStyle(ChagokTheme.mint.ink)
            }
            .font(.caption2.weight(.medium)).lineLimit(1).monospacedDigit().minimumScaleFactor(0.72)
            .frame(maxWidth: .infinity, minHeight: 54)
            .background(selected ? theme.wash : Color.clear, in: RoundedRectangle(cornerRadius: 12))
            .overlay {
                if selected { RoundedRectangle(cornerRadius: 12).strokeBorder(theme.ink, lineWidth: 1.5) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).disabled(day.isFuture)
        .accessibilityLabel(spoken)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("calendarDay-\(day.number)")
    }
}
