//
//  ScheduleGridView.swift
//  Schedy
//
//  主课程表网格：周×星期×节次，左右滑动切换周、考虑调课；表头日期、导入/导出/添加课程入口。
//

import SwiftData
import SwiftUI

/// 课程预览的上下文：课程 + 来源周 + 是否非本周（半透明），用于 sheet(item:) 保证周次一致
private struct CoursePreviewContext: Identifiable {
    let course: Course
    let sourceWeek: Int
    let isNotThisWeek: Bool
    let id = UUID()
}

/// 复用 DateFormatter，避免在滚动/翻页时重复创建造成卡顿
private enum ScheduleDateFormatters {
    static let shortMD: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale.current
        f.setLocalizedDateFormatFromTemplate("Md")
        return f
    }()
    static let monthDay: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale.current
        f.setLocalizedDateFormatFromTemplate("MMMd")
        return f
    }()
}

/// 当周课程网格预计算结果，避免每个格子重复 filter 课程列表，减轻翻页卡顿
private struct WeekCourseGrid {
    /// [dayIndex 0..<7][slotIndex]，该格是否有课程在此「开始」且本周有课
    let starting: [[Course?]]
    /// 调课时显示跨节数，0 表示使用 course.periodSpan
    let startingPeriodSpanOverride: [[Int]]
    /// 该格课程若因调课显示，则为该条调课记录（用于点击时用 r.week 作为来源周，避免误成「当前表周」）
    let startingReschedule: [[CourseReschedule?]]
    /// [dayIndex 0..<7][slotIndex]，该格是否有课程在此「开始」且仅其他周有课（非本周半透明）
    let notThisWeek: [[Course?]]
    /// [dayIndex 0..<7][slotIndex]，该格是否被任意本周课程占用
    let hasCourse: [[Bool]]

    init?(week: Int, schedule: Schedule?, sortedSlots: [TimeSlotItem], maxWeeks: Int) {
        guard let schedule = schedule else { return nil }
        let slotCount = sortedSlots.count
        var starting = [[Course?]](repeating: [Course?](repeating: nil, count: slotCount), count: 7)
        var startingPeriodSpanOverride = [[Int]](repeating: [Int](repeating: 0, count: slotCount), count: 7)
        var startingReschedule = [[CourseReschedule?]](repeating: [CourseReschedule?](repeating: nil, count: slotCount), count: 7)
        var notThisWeek = [[Course?]](repeating: [Course?](repeating: nil, count: slotCount), count: 7)
        var hasCourse = [[Bool]](repeating: [Bool](repeating: false, count: slotCount), count: 7)
        var upcomingCourses: [(course: Course, week: Int, dayIndex: Int, slotIndex: Int)] = []

        func slotIndex(forPeriod period: Int) -> Int? {
            sortedSlots.firstIndex(where: { $0.periodIndex == period })
        }

        // 1. 正常排课：本周有课且未调课的课程放在原位置
        for c in schedule.courses ?? [] {
            let dayIndex = c.dayOfWeek - 1
            guard dayIndex >= 0, dayIndex < 7 else { continue }

            let startSlot = slotIndex(forPeriod: c.periodIndex)
            if c.appliesToWeek(week) {
                guard c.reschedule(forWeek: week) == nil else { continue }
                if let startSlot {
                    starting[dayIndex][startSlot] = c
                }
                for (slotIndex, slot) in sortedSlots.enumerated()
                where slot.periodIndex >= c.periodIndex && slot.periodIndex <= c.effectivePeriodEnd {
                    hasCourse[dayIndex][slotIndex] = true
                }
            } else if week < maxWeeks, let startSlot,
                      let nextWeek = (week + 1...maxWeeks).first(where: { c.appliesToWeek($0) }) {
                upcomingCourses.append((c, nextWeek, dayIndex, startSlot))
            }
        }

        // 2. 调课目标：凡「调至本周」的课程，在本周新时间格显示，并记录是哪条调课（点击时用其来源周）
        for c in schedule.courses ?? [] {
            for r in c.reschedules ?? [] where r.effectiveNewWeek == week {
                let newDayIndex = r.newDayOfWeek - 1
                guard newDayIndex >= 0, newDayIndex < 7,
                      let startSlot = slotIndex(forPeriod: r.newPeriodStart) else { continue }
                starting[newDayIndex][startSlot] = c
                startingPeriodSpanOverride[newDayIndex][startSlot] = r.periodSpan
                startingReschedule[newDayIndex][startSlot] = r
                let endSlot = slotIndex(forPeriod: r.newPeriodEnd) ?? startSlot
                for idx in startSlot...min(endSlot, slotCount - 1) {
                    hasCourse[newDayIndex][idx] = true
                }
            }
        }

        // 3. 预留本周课程块实际覆盖的行，再按最近开课周安排可以完整显示的半透明课程块。
        var occupiedSlots = hasCourse
        for dayIndex in starting.indices {
            for (slotIndex, course) in starting[dayIndex].enumerated() {
                guard let course else { continue }
                let override = startingPeriodSpanOverride[dayIndex][slotIndex]
                let span = override > 0 ? override : course.periodSpan
                for index in slotIndex..<min(slotIndex + span, slotCount) {
                    occupiedSlots[dayIndex][index] = true
                }
            }
        }

        upcomingCourses.sort {
            ($0.week, $0.slotIndex, $0.course.periodSpan, $0.course.name)
                < ($1.week, $1.slotIndex, $1.course.periodSpan, $1.course.name)
        }
        for (course, _, dayIndex, slotIndex) in upcomingCourses {
            let coveredSlots = slotIndex..<min(slotIndex + course.periodSpan, slotCount)
            guard coveredSlots.allSatisfy({ !occupiedSlots[dayIndex][$0] }) else { continue }
            notThisWeek[dayIndex][slotIndex] = course
            for index in coveredSlots {
                occupiedSlots[dayIndex][index] = true
            }
        }

        self.starting = starting
        self.startingPeriodSpanOverride = startingPeriodSpanOverride
        self.startingReschedule = startingReschedule
        self.notThisWeek = notThisWeek
        self.hasCourse = hasCourse
    }
}

struct ScheduleGridView: View {
    /// 非 nil 时在顶部显示「关闭」按钮（如从课程表 Tab 列表全屏打开时）
    var onDismiss: (() -> Void)? = nil

    @Binding var selectedWeek: Int?
    var isInSplitTimetable = false

    @Environment(\.modelContext) private var modelContext
    @Environment(\.scenePhase) private var scenePhase
    @ScaledMetric(relativeTo: .caption) private var minimumDayWidth: CGFloat = 44
    @ScaledMetric(relativeTo: .caption) private var splitMinimumDayWidth: CGFloat = 40
    @Query(sort: \Schedule.name) private var schedules: [Schedule]
    @Query(sort: \TimeSlotPreset.name) private var presets: [TimeSlotPreset]
    @AppStorage(ScheduleDisplayKeys.activeScheduleName) private var activeScheduleName: String = String(localized: "schedule.default.name", defaultValue: "My Timetable")
    @AppStorage(ScheduleDisplayKeys.activeTimeSlotPresetName) private var activeTimeSlotPresetName: String = ""
    @AppStorage(ScheduleDisplayKeys.showHorizontalLines) private var showHorizontalLines = ScheduleDisplayKeys.gridLinesVisibleByDefault
    @AppStorage(ScheduleDisplayKeys.showVerticalLines) private var showVerticalLines = ScheduleDisplayKeys.gridLinesVisibleByDefault
    @AppStorage(ScheduleDisplayKeys.showWeekends) private var showWeekends: Bool = true
    @AppStorage(ScheduleDisplayKeys.firstWeekday) private var firstWeekdayRaw: Int = 2

    /// 当前查看的周次（1-based），左右滑动切换
    private var viewingWeek: Int {
        get { min(max(1, selectedWeek ?? defaultViewingWeek), effectiveMaxWeeks) }
        nonmutating set { selectedWeek = newValue }
    }

    @State private var showAddCourse = false
    @State private var showScheduleImport = false
    @State private var showScheduleExport = false
    /// 导出：生成 CSV 后要分享的临时文件 URL，非 nil 时弹出系统分享面板
    @State private var shareExportURL: ShareableExportItem?
    /// 点击课程块时带来源周与是否「非本周」，保证调课周次与点击一致；半透明课程仅展示卡片
    @State private var coursePreviewContext: CoursePreviewContext?
    @State private var courseToEdit: Course?

    private let dayLabels = WeekdayLabels.columnLabels

    /// 根据「每周第一天」和「是否显示周末」得到要显示的星期列顺序（1=周一 … 7=周日）
    private var displayDayIndices: [Int] {
        let order: [Int] = firstWeekdayRaw == 1 ? [7, 1, 2, 3, 4, 5, 6] : [1, 2, 3, 4, 5, 6, 7]
        if showWeekends { return order }
        return order.filter { $0 >= 1 && $0 <= 5 }
    }

    private var activeSchedule: Schedule? {
        schedules.first { $0.name == activeScheduleName } ?? schedules.first
    }

    /// 当前课表绑定的时间段；未绑定时使用全局默认预设
    private var activePreset: TimeSlotPreset? {
        if let bound = activeSchedule?.timeSlotPreset { return bound }
        if !activeTimeSlotPresetName.isEmpty {
            return presets.first { $0.name == activeTimeSlotPresetName }
        }
        return presets.first
    }

    private var sortedSlots: [TimeSlotItem] {
        guard let p = activePreset else { return [] }
        return (p.slots ?? []).sorted { $0.periodIndex < $1.periodIndex }
    }

    /// 课表显示周数：1 到 effectiveMaxWeeks（有课的最大周 + 1，空课表为 1 周）
    private var effectiveMaxWeeks: Int { activeSchedule?.effectiveMaxWeeks ?? 1 }

    @ScaledMetric(relativeTo: .caption) private var regularRowHeight: CGFloat = 64
    @ScaledMetric(relativeTo: .caption) private var splitRowHeight: CGFloat = 50
    /// 时间列宽度，表头/表格行/课程块 overlay 共用，保证对齐
    @ScaledMetric(relativeTo: .caption2) private var regularTimeColumnWidth: CGFloat = 48
    @ScaledMetric(relativeTo: .caption2) private var splitTimeColumnWidth: CGFloat = 40
    @ScaledMetric(relativeTo: .caption) private var regularDayHeaderHeight: CGFloat = 56
    @ScaledMetric(relativeTo: .caption) private var splitDayHeaderHeight: CGFloat = 50

    private var rowHeight: CGFloat { isInSplitTimetable ? splitRowHeight : regularRowHeight }
    private var timeColumnWidth: CGFloat { isInSplitTimetable ? splitTimeColumnWidth : regularTimeColumnWidth }
    private var dayHeaderHeight: CGFloat { isInSplitTimetable ? splitDayHeaderHeight : regularDayHeaderHeight }

    /// 根据学期第一天计算「第 week 周、周 day」对应的日期（周一=1）
    private func date(forWeek week: Int, day: Int) -> Date? {
        guard let schedule = activeSchedule else { return nil }
        let cal = Calendar.current
        let start = cal.startOfDay(for: schedule.semesterStartDate)
        let days = (week - 1) * 7 + (day - 1)
        return cal.date(byAdding: .day, value: days, to: start)
    }

    private func dateString(forWeek week: Int, day: Int) -> String {
        guard let d = date(forWeek: week, day: day) else { return "" }
        return ScheduleDateFormatters.shortMD.string(from: d)
    }

    /// 导出当前课表为 CSV 并弹出系统分享面板
    private func performCSVExport() {
        guard let schedule = activeSchedule else { return }
        let csv = CSVExport.csvString(from: schedule)
        let fileName = (schedule.name.isEmpty ? String(localized: "navigation.timetable.title", defaultValue: "Timetable") : schedule.name)
            .replacingOccurrences(of: "/", with: "-")
            + ".csv"
        let tempDir = FileManager.default.temporaryDirectory
        let fileURL = tempDir.appendingPathComponent(fileName)
        do {
            try csv.write(to: fileURL, atomically: true, encoding: .utf8)
            shareExportURL = ShareableExportItem(url: fileURL)
        } catch {
            // 可后续用 alert 提示失败
        }
    }

    /// 今日日期文案，如 "2月26日"
    private var todayDateString: String {
        ScheduleDateFormatters.monthDay.string(from: Date())
    }

    /// 根据当前日期与学期第一天计算：第X周 / 未开学 / 学期已结束
    private var semesterWeekStatusString: String {
        guard let schedule = activeSchedule else { return "—" }
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        let start = cal.startOfDay(for: schedule.semesterStartDate)
        if today < start { return String(localized: "schedule.semester.not_started", defaultValue: "Semester Hasn't Started") }
        let days = cal.dateComponents([.day], from: start, to: today).day ?? 0
        let week = days / 7 + 1
        if week > effectiveMaxWeeks { return String(localized: "schedule.semester.ended", defaultValue: "Semester Ended") }
        return String(localized: "schedule.week.label", defaultValue: "Week \(week)")
    }

    /// 打开 app 时默认显示的周次：当前周；未开学或学期已结束则为第 1 周
    private var defaultViewingWeek: Int {
        guard let schedule = activeSchedule else { return 1 }
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        let start = cal.startOfDay(for: schedule.semesterStartDate)
        if today < start { return 1 }
        let days = cal.dateComponents([.day], from: start, to: today).day ?? 0
        let week = days / 7 + 1
        if week > effectiveMaxWeeks { return 1 }
        return min(max(1, week), effectiveMaxWeeks)
    }

    private var title: String {
        activeSchedule?.name ?? String(localized: "navigation.timetable.title", defaultValue: "Timetable")
    }

    var body: some View {
        if isInSplitTimetable {
            content.timetablePaneTitle(title)
        } else {
            NavigationStack {
                content
                    .navigationTitle(title)
                    .navigationBarTitleDisplayMode(.inline)
            }
        }
    }

    private var content: some View {
        GeometryReader { geometry in
            let dayWidth = isInSplitTimetable ? splitMinimumDayWidth : minimumDayWidth
            let minimumWidth = timeColumnWidth + dayWidth * CGFloat(displayDayIndices.count)
            let needsHorizontalScroll = geometry.size.width < minimumWidth
            if needsHorizontalScroll {
                ScrollView(.horizontal) {
                    scheduleTable(week: viewingWeek)
                        .frame(width: minimumWidth, height: geometry.size.height)
                }
            } else {
                ScrollViewReader { proxy in
                    ScrollView(.horizontal) {
                        LazyHStack(spacing: 0) {
                            ForEach(1...effectiveMaxWeeks, id: \.self) { week in
                                scheduleTable(week: week)
                                    .containerRelativeFrame(.horizontal)
                                    .frame(height: geometry.size.height)
                                    .id(week)
                            }
                        }
                        .scrollTargetLayout()
                    }
                    .scrollTargetBehavior(.paging)
                    .scrollPosition(id: weekScrollPosition, anchor: .leading)
                    .scrollIndicators(.hidden)
                    .task(id: geometry.size.width) {
                        // 等待新页宽完成布局，再按当前周对齐，避免沿用旧像素偏移。
                        await Task.yield()
                        guard !Task.isCancelled else { return }
                        proxy.scrollTo(viewingWeek, anchor: .leading)
                    }
                }
            }
        }
        .background(SchedyAppearance.scheduleBackground)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .padding(.horizontal, 8)
        .padding(.bottom, 8)
        .sensoryFeedback(.impact(weight: .light), trigger: viewingWeek)
        .safeAreaInset(edge: .top, spacing: 0) {
            weekIndicator
        }
        .schedyPageStyle()
        .toolbar { scheduleToolbar }
        .sheet(isPresented: $showScheduleImport) {
            ScheduleImportView()
        }
        .sheet(isPresented: $showScheduleExport) {
            ScheduleExportView(onExportCSV: {
                performCSVExport()
            })
        }
        .sheet(isPresented: $showAddCourse) {
            CourseEditSheet(
                course: nil,
                schedule: activeSchedule,
                preset: activePreset,
                defaultWeek: viewingWeek,
                defaultDay: nil,
                defaultPeriod: nil
            )
        }
        .sheet(item: $coursePreviewContext) { ctx in
            CoursePreviewSheet(
                course: ctx.course,
                sourceWeek: ctx.sourceWeek,
                isNotThisWeek: ctx.isNotThisWeek,
                preset: activePreset,
                onEdit: {
                    coursePreviewContext = nil
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                        courseToEdit = ctx.course
                    }
                }
            )
        }
        .sheet(item: $courseToEdit) { c in
            CourseEditSheet(course: c, schedule: activeSchedule, preset: activePreset)
        }
        .sheet(item: $shareExportURL) { item in
            ShareExportSheet(fileURL: item.url) {
                shareExportURL = nil
            }
        }
        .onAppear {
            seedDefaultScheduleIfNeeded(modelContext: modelContext)
            if activeScheduleName.isEmpty {
                activeScheduleName = schedules.first?.name ?? String(localized: "schedule.default.name", defaultValue: "My Timetable")
            }
            refreshWidgetData(modelContext: modelContext, activeScheduleName: activeScheduleName)
            scheduleCourseReminders(modelContext: modelContext)
            // 延迟再刷一次，确保 @Query 已就绪、数据已写入 App Group，小组件能读到
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(600))
                refreshWidgetData(modelContext: modelContext, activeScheduleName: activeScheduleName)
            }
        }
        .onChange(of: activeScheduleName) { _, _ in
            refreshWidgetData(modelContext: modelContext, activeScheduleName: activeScheduleName)
            scheduleCourseReminders(modelContext: modelContext)
        }
        .onChange(of: effectiveMaxWeeks) { _, maxWeeks in
            if let selectedWeek, selectedWeek > maxWeeks {
                viewingWeek = maxWeeks
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                refreshWidgetData(modelContext: modelContext, activeScheduleName: activeScheduleName)
                scheduleCourseReminders(modelContext: modelContext)
            }
        }
    }

    // 交给系统摆放按钮，Duo 的侧边工具栏也能自动避开相机和折叠区域。
    @ToolbarContentBuilder
    private var scheduleToolbar: some ToolbarContent {
        if let onDismiss {
            ToolbarItem(placement: .cancellationAction) {
                Button(String(localized: "common.action.close", defaultValue: "Close"), action: onDismiss)
            }
        }
        ToolbarItem(placement: .primaryAction) {
            Button { showAddCourse = true } label: {
                Label(String(localized: "course.create.title", defaultValue: "Add Course"), systemImage: "plus")
            }
        }
        ToolbarItem(placement: .primaryAction) {
            Menu {
                Button { showScheduleImport = true } label: {
                    Label(String(localized: "import.title", defaultValue: "Import Timetable"), systemImage: "square.and.arrow.down")
                }
                Button { showScheduleExport = true } label: {
                    Label(String(localized: "export.title", defaultValue: "Export Timetable"), systemImage: "square.and.arrow.up")
                }
                .disabled(activeSchedule == nil)
                Section(String(localized: "schedule.action.switch", defaultValue: "Switch Timetable")) {
                    ForEach(schedules, id: \.name) { schedule in
                        Button {
                            activeScheduleName = schedule.name
                        } label: {
                            if schedule.name == activeSchedule?.name {
                                Label(schedule.name, systemImage: "checkmark")
                            } else {
                                Text(schedule.name)
                            }
                        }
                    }
                }
            } label: {
                Label(String(localized: "schedule.manage.title", defaultValue: "Manage Timetables"), systemImage: "slider.horizontal.3")
            }
        }
    }

    /// 以周次标识保持分页位置，宽窄布局切换时不让新分页容器重置为第一页。
    private var weekScrollPosition: Binding<Int?> {
        Binding(
            get: { viewingWeek },
            set: { week in
                if let week {
                    viewingWeek = min(max(1, week), effectiveMaxWeeks)
                }
            }
        )
    }

    private func changeWeek(by offset: Int) {
        viewingWeek = min(max(1, viewingWeek + offset), effectiveMaxWeeks)
    }

    /// 周次属于内容上下文；按钮由系统工具栏负责摆放。
    private var weekIndicator: some View {
        ViewThatFits(in: .horizontal) {
            HStack {
                weekPicker
                Spacer(minLength: 8)
                Text(todayDateString)
                Text(semesterWeekStatusString)
                    .foregroundStyle(.secondary)
            }
            VStack(alignment: .leading, spacing: 4) {
                weekPicker
                Text(verbatim: "\(todayDateString) · \(semesterWeekStatusString)")
                    .foregroundStyle(.secondary)
            }
        }
        .font(.subheadline)
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(SchedyAppearance.background)
    }

    private var weekPicker: some View {
        Menu {
            Section {
                Button { changeWeek(by: -1) } label: {
                    Label(String(localized: "schedule.week.previous", defaultValue: "Previous Week"), systemImage: "chevron.left")
                }
                .disabled(viewingWeek <= 1)
                Button { changeWeek(by: 1) } label: {
                    Label(String(localized: "schedule.week.next", defaultValue: "Next Week"), systemImage: "chevron.right")
                }
                .disabled(viewingWeek >= effectiveMaxWeeks)
                Button { viewingWeek = defaultViewingWeek } label: {
                    Label(String(localized: "schedule.week.current", defaultValue: "This Week"), systemImage: "calendar.badge.clock")
                }
            }
            Section(String(localized: "schedule.week.jump", defaultValue: "Go to Week")) {
                Picker(String(localized: "schedule.week.view", defaultValue: "View Week"), selection: Binding(get: { viewingWeek }, set: { viewingWeek = $0 })) {
                    ForEach(1...effectiveMaxWeeks, id: \.self) { week in
                        Text(String(localized: "schedule.week.label", defaultValue: "Week \(week)")).tag(week)
                    }
                }
                .pickerStyle(.inline)
            }
        } label: {
            HStack(spacing: 4) {
                Text(String(localized: "schedule.week.label", defaultValue: "Week \(viewingWeek)"))
                Image(systemName: "chevron.up.chevron.down")
                    .font(.caption2)
            }
            .frame(minHeight: 28)
        }
        .fixedSize()
        .accessibilityLabel(String(localized: "schedule.week.view", defaultValue: "View Week"))
        .accessibilityValue(String(localized: "schedule.week.label", defaultValue: "Week \(viewingWeek)"))
    }

    private func scheduleTable(week: Int) -> some View {
        let grid = WeekCourseGrid(week: week, schedule: activeSchedule, sortedSlots: sortedSlots, maxWeeks: effectiveMaxWeeks)
        return VStack(spacing: 0) {
            // 固定表头：不随滚动
            HStack(alignment: .top, spacing: 0) {
                timeColumnHeader
                ForEach(displayDayIndices, id: \.self) { day in
                    dayHeader(day: day, week: week)
                }
            }
            .background(SchedyAppearance.scheduleBackground)

            if showHorizontalLines {
                Divider().opacity(0.6)
            }

            ScrollViewReader { proxy in
                ScrollView {
                    ZStack(alignment: .top) {
                        LazyVStack(spacing: 0) {
                            Color.clear.frame(height: 0).id("top")
                            ForEach(Array(sortedSlots.enumerated()), id: \.element.periodIndex) { slotIndex, slot in
                                scheduleRow(periodSlot: slot, grid: grid, slotIndex: slotIndex)
                            }
                        }
                        .overlay(alignment: .top) {
                            courseBlocksOverlay(grid: grid, week: week)
                        }
                    }
                    .padding(.bottom, 24)
                }
                .frame(maxHeight: .infinity)
                .onChange(of: week) { _, _ in
                    proxy.scrollTo("top", anchor: .top)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// 与表格行同结构的 overlay，只画课程块；跨节课程块向下溢出。
    private func courseBlocksOverlay(grid: WeekCourseGrid?, week: Int) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(sortedSlots.enumerated()), id: \.element.periodIndex) { slotIndex, _ in
                HStack(alignment: .top, spacing: 0) {
                    Color.clear.frame(width: timeColumnWidth).frame(height: rowHeight)
                    ForEach(displayDayIndices, id: \.self) { day in
                        courseBlockCell(grid: grid, tableWeek: week, slotIndex: slotIndex, dayIndex: day - 1)
                            .overlay(alignment: .leading) {
                                if showVerticalLines { verticalDivider }
                            }
                    }
                }
                .frame(height: rowHeight)
            }
        }
        .drawingGroup(opaque: false, colorMode: .nonLinear)
    }

    private func courseBlockCell(grid: WeekCourseGrid?, tableWeek: Int, slotIndex: Int, dayIndex: Int) -> some View {
        let c = grid?.starting[dayIndex][slotIndex]
        let cNotThisWeek = grid?.notThisWeek[dayIndex][slotIndex]
        let spanOverrideRaw = grid?.startingPeriodSpanOverride[dayIndex][slotIndex] ?? 0
        let spanOverride = spanOverrideRaw > 0 ? spanOverrideRaw : nil
        let reschedule = grid?.startingReschedule[dayIndex][slotIndex]
        /// 若该格是「调课目标」显示，用调课记录的来源周；否则用表格所在周
        let sourceWeek = reschedule?.week ?? tableWeek
        return cellContent(c: c, cNotThisWeek: cNotThisWeek, spanOverride: spanOverride, sourceWeek: sourceWeek)
    }

    @ViewBuilder
    private func cellContent(c: Course?, cNotThisWeek: Course?, spanOverride: Int?, sourceWeek: Int) -> some View {
        if let c = c {
            let span = spanOverride ?? c.periodSpan
            Color.clear
                .frame(maxWidth: .infinity)
                .frame(height: rowHeight)
                .overlay(alignment: .top) {
                    CourseCellView(course: c, periodSpanOverride: spanOverride, isInSplitTimetable: isInSplitTimetable) {
                        coursePreviewContext = CoursePreviewContext(course: c, sourceWeek: sourceWeek, isNotThisWeek: false)
                    }
                    .frame(height: rowHeight * CGFloat(span) - 2)
                    .padding(1)
                }
        } else if let c = cNotThisWeek {
            Color.clear
                .frame(maxWidth: .infinity)
                .frame(height: rowHeight)
                .overlay(alignment: .top) {
                    CourseCellView(course: c, isNotThisWeek: true, isInSplitTimetable: isInSplitTimetable) {
                        coursePreviewContext = CoursePreviewContext(course: c, sourceWeek: sourceWeek, isNotThisWeek: true)
                    }
                    .frame(height: rowHeight * CGFloat(c.periodSpan) - 2)
                    .padding(1)
                }
        } else {
            Color.clear
                .frame(maxWidth: .infinity)
                .frame(height: rowHeight)
                .allowsHitTesting(false)
        }
    }

    /// 竖线（用于网格竖线开关，仅画在星期列左侧，避免与节次列重叠；60% 透明度）
    private var verticalDivider: some View {
        Rectangle()
            .fill(Color(.separator).opacity(0.6))
            .frame(width: 1)
    }

    private var timeColumnHeader: some View {
        VStack(spacing: 2) {
            Text(String(localized: "course.field.period", defaultValue: "Period"))
                .font(.caption)
                .fontWeight(.semibold)
                .foregroundStyle(.secondary)
        }
        .frame(width: timeColumnWidth, height: dayHeaderHeight)
    }

    private func dayHeader(day: Int, week: Int) -> some View {
        VStack(spacing: 2) {
            Text(dayLabels[day - 1])
                .font(.caption)
                .fontWeight(.semibold)
                .foregroundStyle(.secondary)
            Text(dateString(forWeek: week, day: day))
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
        .frame(maxWidth: .infinity)
        .frame(height: dayHeaderHeight)
        .overlay(alignment: .leading) {
            if showVerticalLines { verticalDivider }
        }
    }

    /// 表格行：只画时间列 + 空位/占位，课程块由 courseBlocksOverlay 统一画在上层（使用预计算 grid）
    private func scheduleRow(periodSlot: TimeSlotItem, grid: WeekCourseGrid?, slotIndex: Int) -> some View {
        let period = periodSlot.periodIndex
        return HStack(alignment: .top, spacing: 0) {
            VStack(alignment: .center, spacing: 2) {
                Text(verbatim: "\(period)")
                    .font(.caption)
                    .fontWeight(.medium)
                Text(periodSlot.startTimeString)
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                Text(periodSlot.endTimeString)
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
            .frame(width: timeColumnWidth, alignment: .center)
            .frame(height: rowHeight)
            .padding(.vertical, isInSplitTimetable ? 0 : 6)

            ForEach(displayDayIndices, id: \.self) { day in
                let hasCourse = grid?.hasCourse[day - 1][slotIndex] ?? false
                Group {
                    if hasCourse {
                        Color.clear
                            .frame(maxWidth: .infinity)
                            .frame(height: rowHeight)
                            .contentShape(Rectangle())
                    } else {
                        Color.clear
                            .frame(maxWidth: .infinity)
                            .frame(height: rowHeight)
                    }
                }
                .overlay(alignment: .leading) {
                    if showVerticalLines { verticalDivider }
                }
            }
        }
        .frame(height: rowHeight)
        .background(Color.clear)
        .overlay(alignment: .bottom) {
            if showHorizontalLines {
                Divider().opacity(0.6)
            }
        }
    }
}

// MARK: - 课程块色板（插画风，由课程名稳定哈希决定颜色；前景白字）
private enum MacaronPalette {
    /// 插画风色系：草莓红、南瓜橙、蜂蜜黄、牛油果绿、青柠绿、天空蓝、湖水蓝、葡萄紫、蓝莓紫、覆盆子粉、可可棕
    static let colors: [Color] = [
        Color(red: 214/255.0, green: 69/255.0, blue: 80/255.0),   // 草莓红 #D64550
        Color(red: 230/255.0, green: 126/255.0, blue: 34/255.0),   // 南瓜橙 #E67E22
        Color(red: 197/255.0, green: 157/255.0, blue: 15/255.0),  // 蜂蜜黄 #C59D0F
        Color(red: 46/255.0, green: 139/255.0, blue: 87/255.0),   // 牛油果绿 #2E8B57
        Color(red: 31/255.0, green: 175/255.0, blue: 139/255.0),  // 青柠绿 #1FAF8B
        Color(red: 47/255.0, green: 128/255.0, blue: 237/255.0),  // 天空蓝 #2F80ED
        Color(red: 27/255.0, green: 108/255.0, blue: 168/255.0), // 湖水蓝 #1B6CA8
        Color(red: 123/255.0, green: 97/255.0, blue: 255/255.0),  // 葡萄紫 #7B61FF
        Color(red: 91/255.0, green: 79/255.0, blue: 207/255.0),   // 蓝莓紫 #5B4FCF
        Color(red: 214/255.0, green: 51/255.0, blue: 132/255.0), // 覆盆子粉 #D63384
        Color(red: 141/255.0, green: 85/255.0, blue: 36/255.0),   // 可可棕 #8D5524
    ]

    /// 由课程名字符串计算稳定哈希值（同一课程名在任何时候都得到相同颜色）
    private static func stableHash(for string: String) -> Int {
        var hash = 5381
        for codeUnit in string.utf8 {
            hash = ((hash << 5) &+ hash) &+ Int(codeUnit)
        }
        return hash
    }

    static func color(forCourseName name: String) -> Color {
        let index = abs(stableHash(for: name)) % colors.count
        return colors[index]
    }
}

// MARK: - 课程预览卡片（点击课程后先展示；本周课程可编辑/调课，半透明「非本周」仅展示卡片）
private struct CoursePreviewSheet: View {
    let course: Course
    let sourceWeek: Int
    /// 半透明课程（非本周）：仅展示卡片，不显示调课与编辑
    let isNotThisWeek: Bool
    let preset: TimeSlotPreset?
    var onEdit: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var showRescheduleSheet = false

    private var cardAccent: Color { MacaronPalette.color(forCourseName: course.name) }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    VStack(spacing: 0) {
                        RoundedRectangle(cornerRadius: 0)
                            .fill(cardAccent.gradient)
                            .frame(height: 6)
                        VStack(alignment: .leading, spacing: 20) {
                            Text(course.name)
                                .font(.title2)
                                .fontWeight(.semibold)
                                .foregroundStyle(.primary)
                            VStack(alignment: .leading, spacing: 12) {
                                if let t = course.teacher, !t.isEmpty {
                                    row(icon: "person.fill", text: t)
                                }
                                if let loc = course.location, !loc.isEmpty {
                                    row(icon: "mappin.circle.fill", text: loc)
                                }
                                row(icon: "calendar", text: course.weekRangesDisplayString)
                                row(icon: "clock.fill", text: String(localized: "course.schedule.summary", defaultValue: "\(course.dayOfWeekName) · Periods \(course.periodIndex)–\(course.effectivePeriodEnd)"))
                                if let credits = course.credits {
                                    row(icon: "number.circle.fill", text: String(localized: "course.credits.summary", defaultValue: "Credits: \(credits.formatted())"))
                                }
                            }
                            .padding(.vertical, 4)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(24)
                    }
                    .listRowInsets(EdgeInsets(top: 16, leading: 20, bottom: 8, trailing: 20))
                    .listRowBackground(SchedyAppearance.surface)
                }
                if !isNotThisWeek {
                    Section {
                        Button {
                            showRescheduleSheet = true
                        } label: {
                            Label(String(localized: "reschedule.title", defaultValue: "Reschedule"), systemImage: "calendar.badge.clock")
                        }
                    }
                }
            }
            .schedyPageStyle()
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(String(localized: "common.action.close", defaultValue: "Close")) { dismiss() }
                }
                if !isNotThisWeek {
                    ToolbarItem(placement: .primaryAction) {
                        Button {
                            onEdit()
                        } label: {
                            Label(String(localized: "common.action.edit", defaultValue: "Edit"), systemImage: "pencil")
                        }
                    }
                }
            }
            .sheet(isPresented: $showRescheduleSheet) {
                RescheduleSheet(course: course, week: sourceWeek, preset: preset)
            }
        }
    }

    private func row(icon: String, text: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon)
                .font(.body)
                .foregroundStyle(cardAccent)
                .frame(width: 22, alignment: .center)
            Text(text)
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
    }
}

/// 用于 .sheet(item:) 的导出项，包装 URL 以符合 Identifiable
private struct ShareableExportItem: Identifiable {
    let id = UUID()
    let url: URL
}

/// SwiftUI 分享面板容器
private struct ShareExportSheet: View {
    let fileURL: URL
    let onComplete: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                Text(String(localized: "export.ready.title", defaultValue: "Export Ready"))
                    .font(.headline)
                Text(fileURL.lastPathComponent)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                ShareLink(item: fileURL) {
                    Label(String(localized: "export.csv.share_action", defaultValue: "Share or Save CSV"), systemImage: "square.and.arrow.up")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                Button(String(localized: "common.action.close", defaultValue: "Close")) {
                    onComplete()
                    dismiss()
                }
                .buttonStyle(.bordered)
            }
            .padding()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .schedyPageStyle()
            .navigationTitle(String(localized: "export.title", defaultValue: "Export Timetable"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(String(localized: "common.action.close", defaultValue: "Close")) {
                        onComplete()
                        dismiss()
                    }
                }
            }
        }
    }
}

// MARK: - 课程格子（支持跨多节高度；可选「非本周」半透明样式；调课时用 periodSpanOverride 显示跨节）
private struct CourseCellView: View {
    let course: Course
    /// 为 true 时：半透明显示并标注 [非本周]（该时间段在其他周有课、本周无课）
    var isNotThisWeek: Bool = false
    /// 调课后的显示跨节数，nil 表示使用 course.periodSpan
    var periodSpanOverride: Int? = nil
    var isInSplitTimetable = false
    let onTap: () -> Void

    private var effectiveSpan: Int { periodSpanOverride ?? course.periodSpan }

    var body: some View {
        Button(action: onTap) {
            VStack(alignment: .leading, spacing: isInSplitTimetable ? 3 : 4) {
                Text(course.name)
                    .font(isInSplitTimetable ? .caption2.weight(.semibold) : .caption.weight(.heavy))
                    .lineLimit(isInSplitTimetable && effectiveSpan == 1 ? 3 : 5)
                    .multilineTextAlignment(.leading)
                    .foregroundStyle(.white)
                    .layoutPriority(isInSplitTimetable ? 1 : 0)
                if let loc = course.location, !loc.isEmpty, !isInSplitTimetable || effectiveSpan > 1 {
                    Text(loc)
                        .font(.caption2)
                        .lineLimit(isInSplitTimetable ? 1 : nil)
                        .foregroundStyle(.white.opacity(0.9))
                }
                if !isInSplitTimetable, let t = course.teacher, !t.isEmpty {
                    Text(t)
                        .font(.caption2)
                        .foregroundStyle(.white.opacity(0.9))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(maxHeight: .infinity)
            .padding(.horizontal, isInSplitTimetable ? 3 : 6)
            .padding(.vertical, isInSplitTimetable ? 4 : 6)
            .background(courseCellColor)
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .opacity(isNotThisWeek ? 0.55 : 0.9)
        }
        .buttonStyle(.plain)
    }

    private var courseCellColor: Color {
        MacaronPalette.color(forCourseName: course.name).opacity(isNotThisWeek ? 0.7 : 0.92)
    }
}

#Preview {
    @Previewable @State var week: Int?
    ScheduleGridView(selectedWeek: $week)
        .modelContainer(for: [Schedule.self, Course.self, CourseReschedule.self, TimeSlotPreset.self, TimeSlotItem.self], inMemory: true)
}
