import AppKit
import SwiftUI

struct HomeCardLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 7) {
            configuration.icon.foregroundStyle(Color.jarvisAccent)
            configuration.title.foregroundStyle(.primary)
        }
        .font(JarvisTypography.bodyEmphasis)
    }
}

struct HomeDashboardCard<Content: View>: View {
    let title: String
    let symbol: String
    var contentSpacing: CGFloat = 14
    var contentPadding: CGFloat = 16
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: contentSpacing) {
            Label(title, systemImage: symbol)
                .labelStyle(HomeCardLabelStyle())
                .accessibilityAddTraits(.isHeader)
            content
        }
        .padding(contentPadding)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .homeSurface()
    }
}

extension View {
    func homePageDrag(_ change: @escaping (Int) -> Void) -> some View {
        contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 12).onEnded { value in
                let delta = value.translation
                guard abs(delta.width) > max(32, abs(delta.height)) else { return }
                change(delta.width < 0 ? 1 : -1)
            })
    }

    func homeSurface() -> some View {
        let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        return background {
            shape.fill(Color.jarvisPanel)
                .shadow(color: .black.opacity(0.035), radius: 4, y: 2)
                .overlay { shape.strokeBorder(.primary.opacity(0.065), lineWidth: 0.7) }
                .allowsHitTesting(false)
        }
    }
}

struct HomeDashboardHeader: View {
    let pointerTracker: JarvisHomePointerTracker

    let height: CGFloat

    var body: some View {
        TimelineView(.everyMinute) { context in
            HStack(spacing: 24) {
                welcome(at: context.date)
                Spacer(minLength: 0)
                clock(at: context.date)
            }
            .padding(.horizontal, height > 104 ? 28 : 16)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background {
                HomeLandscape(hour: Calendar.current.component(.hour, from: context.date))
            }
        }
    }

    private func welcome(at date: Date) -> some View {
        let diameter = min(82, height * 0.65)
        return HStack(spacing: 14) {
            GeometryReader { geometry in
                let frame = geometry.frame(in: .named(ContentView.homePointerCoordinateSpace))
                let direction = pointerTracker.location.map { location in
                    CGSize(
                        width: min(1, max(-1, (location.x - frame.midX) / 240)),
                        height: min(1, max(-1, (location.y - frame.midY) / 180))
                    )
                }
                JarvisMascotView(
                    diameter: diameter, pointerDirection: direction,
                    promptBubble: AnyView(EmptyView()), isIdle: pointerTracker.isIdle
                )
            }.frame(width: diameter, height: diameter)
            VStack(alignment: .leading, spacing: 7) {
                Text("\(HomeDashboardFormatting.greeting(at: date))，\(displayName)")
                    .font(.system(size: height > 104 ? 27 : 22, weight: .semibold)).accessibilityAddTraits(.isHeader)
                Text(date.formatted(.dateTime.year().month().day().weekday(.wide)))
                    .font(.system(size: 12)).foregroundStyle(.secondary)
            }.lineLimit(1).truncationMode(.tail)
        }
        .frame(maxWidth: 320, alignment: .leading)
    }

    private var displayName: String {
        let name = NSFullUserName().trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? NSUserName() : name
    }

    private func clock(at date: Date) -> some View {
        Text(date.formatted(date: .omitted, time: .shortened))
            .font(.system(size: height > 104 ? 40 : 30, weight: .medium, design: .rounded))
            .monospacedDigit()
            .fixedSize()
    }
}

struct HomeMetricsGrid: View {
    let monitor: HomeSystemMonitor
    let width: CGFloat
    @State private var showsCPUHistory = false
    @State private var showsGPUHistory = false

    private var isCompact: Bool {
        width < 1040
    }

    private var valueFontSize: CGFloat {
        isCompact ? 22 : 25
    }

    private var metricSpacing: CGFloat {
        isCompact ? 8 : 12
    }

    private var cpuColor: Color {
        metricColor(HomeMetricLevel(fraction: monitor.snapshot.cpu))
    }

    private var memoryColor: Color {
        metricColor(HomeMetricLevel(fraction: monitor.snapshot.memoryFraction))
    }

    private var diskColor: Color {
        metricColor(HomeMetricLevel(fraction: monitor.snapshot.diskFraction))
    }

    private var gpuColor: Color {
        metricColor(HomeMetricLevel(fraction: monitor.snapshot.gpu))
    }

    private var temperatureReminderColor: Color {
        switch monitor.snapshot.thermalStatus {
        case .warm: .orange
        case .hot, .critical: .red
        default: .secondary
        }
    }

    private func metricColor(_ level: HomeMetricLevel?) -> Color {
        guard let level else { return .secondary }
        let rgb = level.rawValue
        return Color(
            red: Double((rgb >> 16) & 0xFF) / 255,
            green: Double((rgb >> 8) & 0xFF) / 255,
            blue: Double(rgb & 0xFF) / 255
        )
    }

    var body: some View {
        // A single row should fill the dashboard band. LazyVGrid keeps its
        // intrinsic height, leaving extra space around shorter metric cards.
        HStack(alignment: .top, spacing: 0) {
            historyButton("CPU", symbol: "cpu", presented: $showsCPUHistory, reading: \.cpu) {
                usageBody(
                    monitor.snapshot.cpu, color: cpuColor,
                    detail: monitor.snapshot.thermalStatus.temperatureReminder(for: monitor.snapshot.temperatures.cpu),
                    detailColor: temperatureReminderColor,
                    temperature: HomeDashboardFormatting.temperature(monitor.snapshot.temperatures.cpu)
                )
                if let guidance = monitor.snapshot.thermalStatus.guidance {
                    Text(guidance)
                        .font(.system(size: 10))
                        .foregroundStyle(temperatureReminderColor)
                        .lineLimit(2)
                        .frame(height: 22, alignment: .leading)
                }
            }
            Divider().padding(.vertical, 16)
            historyButton("GPU", symbol: "square.stack.3d.up", presented: $showsGPUHistory, reading: \.gpu) {
                usageBody(
                    monitor.snapshot.gpu, color: gpuColor,
                    detail: monitor.snapshot.thermalStatus.temperatureReminder(for: monitor.snapshot.temperatures.gpu),
                    detailColor: temperatureReminderColor,
                    temperature: HomeDashboardFormatting.temperature(monitor.snapshot.temperatures.gpu)
                )
            }
            Divider().padding(.vertical, 16)
            metric(title: "内存", symbol: "memorychip") {
                usageBody(
                    monitor.snapshot.memoryFraction, color: memoryColor,
                    detail: "\(HomeDashboardFormatting.bytes(monitor.snapshot.memoryUsed)) / \(HomeDashboardFormatting.bytes(monitor.snapshot.memoryTotal))"
                )
            }
            Divider().padding(.vertical, 16)
            metric(title: "磁盘", symbol: "internaldrive") {
                usageBody(
                    monitor.snapshot.diskFraction, color: diskColor,
                    detail: "\(HomeDashboardFormatting.bytes(monitor.snapshot.diskUsed)) / \(HomeDashboardFormatting.bytes(monitor.snapshot.diskTotal))"
                )
            }
            Divider().padding(.vertical, 16)
            metric(title: "网络", symbol: "network") {
                let upload = HomeDashboardFormatting.rate(monitor.snapshot.upload)
                let download = HomeDashboardFormatting.rate(monitor.snapshot.download)
                VStack(alignment: .leading, spacing: 5) {
                    networkRow(upload, symbol: "arrow.up", title: "上传")
                    networkRow(download, symbol: "arrow.down", title: "下载")
                }
                .font(.system(size: 15, weight: .medium))
                .monospacedDigit()
                .frame(height: 48, alignment: .leading)
            }
        }
        .homeSurface()
    }

    private func historyButton(
        _ title: String, symbol: String, presented: Binding<Bool>,
        reading: KeyPath<HomeSystemSnapshot, Double?>,
        @ViewBuilder content: () -> some View
    ) -> some View {
        Button { presented.wrappedValue = true } label: {
            metric(title: "\(title) · 整机", symbol: symbol, showsHistory: true, content: content)
                .contentShape(Rectangle())
        }
        .buttonStyle(JarvisPressButtonStyle())
        .jarvisHoverFeedback(in: RoundedRectangle(cornerRadius: 16), scale: 1)
        .help("查看整机 \(title) 的近期使用率和峰值")
        .popover(isPresented: presented, arrowEdge: .top) {
            HomeUsageHistory(title: title, values: monitor.history.map { $0[keyPath: reading] })
        }
    }

    private func usageBody(
        _ fraction: Double?, color: Color, detail: String? = nil, detailColor: Color = .secondary, temperature: String? = nil
    ) -> some View {
        HStack(spacing: 0) {
            ring(fraction, color: color, temperature: temperature)
            Spacer(minLength: 4)
            VStack(alignment: .trailing, spacing: 3) {
                Text(HomeDashboardFormatting.percent(fraction))
                    .font(.system(size: valueFontSize, weight: .semibold))
                    .monospacedDigit().lineLimit(1)
                if let detail {
                    Text(detail).font(.system(size: 10)).foregroundStyle(detailColor)
                        .lineLimit(1).minimumScaleFactor(0.8)
                }
            }
            .multilineTextAlignment(.trailing)
            .frame(height: 48, alignment: .topTrailing)
        }
        .frame(maxWidth: .infinity).frame(height: 48)
        .accessibilityElement(children: .combine)
    }

    private func networkRow(_ value: String, symbol: String, title: String) -> some View {
        HStack(spacing: 0) {
            Image(systemName: symbol).foregroundStyle(Color.jarvisAccent).frame(width: 18)
            Spacer(minLength: metricSpacing)
            Text(value).lineLimit(1).minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title) \(value)")
    }

    private func ring(_ value: Double?, color: Color, temperature: String? = nil) -> some View {
        let diameter: CGFloat = isCompact ? 40 : 42
        return ZStack {
            Circle().stroke(color.opacity(0.12), lineWidth: 6)
            Circle().trim(from: 0, to: value ?? 0).stroke(color, style: StrokeStyle(lineWidth: 6, lineCap: .round))
                .rotationEffect(.degrees(-90))
            if let temperature {
                Text(temperature)
                    .font(.system(size: isCompact ? 10 : 11, weight: .medium))
                    .monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
                    .frame(width: diameter - 10)
            }
        }
        .frame(width: diameter, height: diameter).padding(3)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(temperature.map { "温度 \($0)" } ?? "")
        .accessibilityHidden(temperature == nil)
    }

    private func metric(
        title: String, symbol: String, showsHistory: Bool = false,
        @ViewBuilder content: () -> some View
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 4) {
                Label(title, systemImage: symbol)
                    .font(JarvisTypography.sectionLabel).foregroundStyle(.secondary)
                Spacer(minLength: 0)
                if showsHistory {
                    Image(systemName: "chart.xyaxis.line")
                        .font(.caption).foregroundStyle(Color.jarvisAccent).accessibilityHidden(true)
                }
            }
            .frame(height: 16)
            content()
        }
        .padding(isCompact ? 12 : 14).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

private struct HomeUsageHistory: View {
    let title: String
    let values: [Double?]

    var body: some View {
        let valid = values.compactMap { $0 }
        let average = valid.isEmpty ? nil : valid.reduce(0, +) / Double(valid.count)
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("整机 \(title) 使用率").font(JarvisTypography.bodyEmphasis)
                Spacer()
                Text("最近 \(values.count) 次采样").foregroundStyle(.secondary).font(.caption)
            }
            HStack(alignment: .bottom, spacing: 3) {
                ForEach(0 ..< HomeSystemMonitor.historyLimit, id: \.self) { index in
                    let offset = index + values.count - HomeSystemMonitor.historyLimit
                    let value = values.indices.contains(offset) ? values[offset] : nil
                    Capsule().fill(Color.primary.opacity(0.055))
                        .overlay(alignment: .bottom) {
                            if let value {
                                Capsule().fill(Color.jarvisAccent)
                                    .frame(height: max(1, 66 * value))
                            }
                        }
                        .help(HomeDashboardFormatting.percent(value))
                }
            }
            .frame(height: 66)
            .accessibilityHidden(true)
            HStack {
                Text("当前 \(HomeDashboardFormatting.percent(values.last.flatMap { $0 }))")
                Spacer()
                Text("平均 \(HomeDashboardFormatting.percent(average))")
                Spacer()
                Text("峰值 \(HomeDashboardFormatting.percent(valid.max()))")
            }.font(JarvisTypography.captionEmphasis).monospacedDigit()
            Text("包括所有应用和系统进程。仅在首页活跃时采样，缺失的读数不计入平均值。")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(18)
        .frame(width: 310)
    }
}
