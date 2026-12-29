import SwiftUI

struct HomeCalendarCard: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var month: Date

    init(month: Date = .now) {
        _month = State(initialValue: month)
    }

    @Environment(\.scenePhase) private var scenePhase
    @State private var holidays: [String: ChinaHolidayDay] = [:]
    private var calendar: Calendar {
        var value = Calendar(identifier: .gregorian)
        value.firstWeekday = 2
        return value
    }

    var body: some View {
        HomeDashboardCard(title: "日历", symbol: "calendar", contentSpacing: 10, contentPadding: 14) {
            let days = HomeDashboardFormatting.calendarGrid(containing: month, calendar: calendar)
            VStack(spacing: 10) {
                monthControls
                VStack(spacing: 3) {
                    weekdayHeader
                    GeometryReader { geometry in
                        let rowHeight = HomeDashboardLayout.calendarRowHeight(availableHeight: geometry.size.height)
                        weekRows(days, rowHeight: rowHeight, columnWidth: geometry.size.width / 7)
                            .id(month)
                            .transition(.opacity)
                    }
                    .frame(maxHeight: HomeDashboardLayout.calendarPreferredRowHeight * CGFloat(HomeDashboardLayout.calendarWeeks))
                    .homePageDrag(shift)
                    .clipped()
                    .animation(JarvisMotion.animation(.easeOut(duration: 0.14), reduceMotion: reduceMotion), value: month)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
        }
        .task(id: scenePhase) {
            guard scenePhase == .active else { return }
            holidays = await ChinaHolidaySubscription.shared.cached().days
            while !Task.isCancelled {
                let fresh = await ChinaHolidaySubscription.shared.refresh()
                guard !Task.isCancelled else { return }
                holidays = fresh.days
                do { try await Task.sleep(for: .seconds(900)) } catch { return }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in
            month = Date()
        }
    }

    private func shift(by offset: Int) {
        if let next = HomeDashboardFormatting.shiftedMonth(from: month, by: offset, calendar: calendar) {
            month = next
        }
    }

    private func monthButton(_ title: String, symbol: String, offset: Int) -> some View {
        Button {
            shift(by: offset)
        } label: {
            Image(systemName: symbol).font(.system(size: 10, weight: .semibold)).frame(width: 26, height: 26).contentShape(Circle())
        }
        .buttonStyle(JarvisPressButtonStyle()).jarvisHoverFeedback(in: Circle()).accessibilityLabel(title)
    }

    private var monthControls: some View {
        HStack(spacing: 8) {
            Menu {
                let current = calendar.component(.month, from: month)
                Button("上一年") { shift(by: -12) }
                Divider()
                ForEach(1 ... 12, id: \.self) { target in
                    Button {
                        shift(by: target - current)
                    } label: {
                        if target == current {
                            Label("\(target) 月", systemImage: "checkmark")
                        } else {
                            Text("\(target) 月")
                        }
                    }
                }
                Divider()
                Button("下一年") { shift(by: 12) }
            } label: {
                HStack(spacing: 5) {
                    Text(month.formatted(.dateTime.year().month()))
                        .font(.system(size: 14, weight: .semibold)).monospacedDigit()
                        .lineLimit(1).minimumScaleFactor(0.8)
                    Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold)).foregroundStyle(.secondary)
                }
            }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize(horizontal: false, vertical: true)
            .help("跳到指定月份，或在日期区域左右拖动切月")
            Spacer()
            monthButton("上一月", symbol: "chevron.left", offset: -1)
            Button("今天") {
                month = Date()
            }
            .buttonStyle(JarvisPressButtonStyle()).font(JarvisTypography.captionEmphasis)
            .padding(.horizontal, 8).frame(height: 24)
            .background(Color.jarvisAccent.opacity(0.1), in: Capsule())
            .jarvisHoverFeedback(in: Capsule())
            monthButton("下一月", symbol: "chevron.right", offset: 1)
        }
    }

    private var weekdayHeader: some View {
        HStack(spacing: 0) {
            ForEach(["一", "二", "三", "四", "五", "六", "日"], id: \.self) { day in
                Text(day).font(.system(size: 11)).foregroundStyle(.secondary).frame(maxWidth: .infinity)
            }
        }
    }

    private func weekRows(_ days: [Date], rowHeight: CGFloat, columnWidth: CGFloat) -> some View {
        VStack(spacing: 0) {
            ForEach(0 ..< HomeDashboardLayout.calendarWeeks, id: \.self) { week in
                HStack(spacing: 0) {
                    ForEach(0 ..< 7, id: \.self) { weekday in
                        let index = week * 7 + weekday
                        if days.indices.contains(index) {
                            dayCell(days[index], height: rowHeight)
                                .frame(width: columnWidth, height: rowHeight)
                        }
                    }
                }
            }
        }
    }

    private func dayCell(_ date: Date, height: CGFloat) -> some View {
        let current = calendar.isDate(date, equalTo: month, toGranularity: .month)
        let today = current && calendar.isDateInToday(date)
        let holiday = current ? ChinaHolidayCalendar.entry(for: date, calendar: calendar, subscribedDays: holidays) : nil
        let fullDate = date.formatted(.dateTime.year().month().day().weekday())
        let tint: Color = holiday?.isWorkday == true ? .orange : (holiday?.kind == .rest ? .red : .jarvisAccent)
        let scale = min(1, height / 39)
        return VStack(spacing: 3 * scale) {
            Text("\(calendar.component(.day, from: date))")
                .font(.system(size: height >= 39 ? 13 : 11, weight: today ? .semibold : .regular))
                .foregroundStyle(today ? Color.white : .primary)
                .frame(width: 26, height: max(14, 22 * scale))
                .background {
                    if today {
                        Circle().fill(Color.jarvisAccent).frame(width: 24, height: 24).scaleEffect(max(0.7, scale))
                    }
                }
            Group {
                if let holiday {
                    Text(holiday.label)
                        .font(.system(size: max(6.5, 8 * scale), weight: .medium))
                        .foregroundStyle(tint)
                        .lineLimit(1).minimumScaleFactor(0.6)
                        .padding(.horizontal, 4 * scale).frame(height: 14 * scale)
                        .background(tint.opacity(0.12), in: Capsule())
                } else {
                    Color.clear.frame(height: 14 * scale)
                }
            }.frame(maxWidth: .infinity)
        }
        .frame(maxWidth: .infinity)
        .opacity(current ? 1 : 0.32)
        .accessibilityHidden(!current)
        .help(holiday.map { "\(fullDate) · \($0.label)" } ?? fullDate)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(holiday.map { "\(fullDate)，\($0.label)" } ?? fullDate)
    }
}
