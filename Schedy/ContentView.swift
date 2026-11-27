//
//  ContentView.swift
//  Schedy
//
//  主界面：根据可用空间在标签页和并排课表之间切换。
//

import SwiftData
import SwiftUI

struct ContentView: View {
    @SceneStorage("selectedTab") private var selectedTab = 0
    @SceneStorage("lastTimetableTab") private var lastTimetableTab = 0
    @Environment(\.modelContext) private var modelContext
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @ScaledMetric(relativeTo: .caption) private var minimumPaneWidth: CGFloat = 390
    @AppStorage(ScheduleDisplayKeys.activeScheduleName) private var activeScheduleName: String = String(localized: "schedule.default.name", defaultValue: "My Timetable")
    @State private var viewingWeek: Int?
    @State private var lastFold: (width: CGFloat, frame: CGRect)?

    var body: some View {
        ZStack {
            SchedyAppearance.background.ignoresSafeArea()
            GeometryReader { geometry in
                let showsSplit = UIDevice.current.userInterfaceIdiom == .phone
                    && horizontalSizeClass == .regular
                    && geometry.size.width > geometry.size.height
                    && geometry.size.width >= 2 * minimumPaneWidth
                tabs(showsSplit: showsSplit)
            }
        }
        .tint(.accentColor)
        .onAppear {
            refreshScheduleServices()
        }
        .onChange(of: selectedTab, initial: true) { _, tab in
            if tab != 2 {
                lastTimetableTab = tab
            }
        }
        .onChange(of: activeScheduleName) { _, _ in
            viewingWeek = nil
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                refreshScheduleServices()
            }
        }
    }

    private func tabs(showsSplit: Bool) -> some View {
        let splitIsAvailable: Bool
        if #available(iOS 27.1, *) {
            splitIsAvailable = showsSplit
        } else {
            splitIsAvailable = false
        }

        return TabView(selection: splitIsAvailable ? splitSelection : $selectedTab) {
            if #available(iOS 27.1, *), splitIsAvailable {
                splitTimetable
                    .tag(1)
                    .tabItem { timetableLabel }
            } else {
                TodayView()
                    .tag(0)
                    .tabItem {
                        Label(String(localized: "navigation.today.title", defaultValue: "Today"), systemImage: "list.bullet.rectangle")
                    }

                ScheduleGridView(selectedWeek: $viewingWeek)
                    .tag(1)
                    .tabItem { timetableLabel }
            }

            NavigationStack {
                SettingsRootView()
            }
            .tag(2)
            .tabItem {
                Label(String(localized: "navigation.settings.title", defaultValue: "Settings"), systemImage: "gearshape")
            }
        }
    }

    @available(iOS 27.1, *)
    private var splitTimetable: some View {
        NavigationStack {
            GeometryReader { geometry in
                let reportedFold = geometry.reservedRegions(kind: .division, options: .includeInactive)
                    .first { $0.frame.height > $0.frame.width }?.frame
                let width = geometry.size.width
                // 姿态切换期间系统可能暂时没有报告折痕，沿用同一宽度下的位置。
                let fold = reportedFold ?? (lastFold?.width == width ? lastFold?.frame : nil)
                let center = min(max(0, fold?.midX ?? width / 2), width)
                // 摊平时也给折痕留空间，使两栏在合页活动时保持对齐。
                let gutter = max(40, fold?.width ?? 0)
                let leadingWidth = max(0, center - gutter / 2)
                let trailingWidth = max(0, width - center - gutter / 2)

                HStack(spacing: gutter) {
                    TodayView(isInSplitTimetable: true)
                        .padding(.leading, 12)
                        .frame(width: leadingWidth)
                    ScheduleGridView(selectedWeek: $viewingWeek, isInSplitTimetable: true)
                        .frame(width: trailingWidth)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .onChange(of: reportedFold, initial: true) { _, frame in
                    if let frame {
                        lastFold = (width, frame)
                    }
                }
            }
            .background(SchedyAppearance.background.ignoresSafeArea())
        }
    }

    private var splitSelection: Binding<Int> {
        Binding(
            get: { selectedTab == 2 ? 2 : 1 },
            set: { tab in
                if tab == 2 {
                    selectedTab = 2
                } else if selectedTab == 2 {
                    selectedTab = lastTimetableTab
                }
            }
        )
    }

    private var timetableLabel: some View {
        Label(String(localized: "navigation.timetable.title", defaultValue: "Timetable"), systemImage: "calendar")
    }

    private func refreshScheduleServices() {
        scheduleCourseReminders(modelContext: modelContext)
        refreshWidgetData(modelContext: modelContext, activeScheduleName: activeScheduleName)
    }
}

#Preview {
    ContentView()
}
