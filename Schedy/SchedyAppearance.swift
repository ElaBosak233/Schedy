import SwiftUI

/// 页面与导航栏共用语义底色，课表网格使用独立的动态颜色资源。
enum SchedyAppearance {
    static let background = Color(uiColor: .systemGroupedBackground)
    static let surface = Color(uiColor: .secondarySystemGroupedBackground)
    static let scheduleBackground = Color("ScheduleBackground")
}

private struct SchedyPageStyle: ViewModifier {
    let navigationBackground: Visibility
    let backgroundEdges: Edge.Set

    func body(content: Content) -> some View {
        content
            .background(SchedyAppearance.background, ignoresSafeAreaEdges: backgroundEdges)
            // 大标题列表使用 automatic，保留系统的标题展开与折叠行为。
            .toolbarBackground(SchedyAppearance.background, for: .navigationBar)
            .toolbarBackground(navigationBackground, for: .navigationBar)
    }
}

extension View {
    func timetablePaneTitle(_ title: String) -> some View {
        safeAreaInset(edge: .top, spacing: 0) {
            Text(title)
                .font(.title2.weight(.semibold))
                .lineLimit(1)
                .accessibilityAddTraits(.isHeader)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .background(SchedyAppearance.background)
        }
    }

    /// 应用于 NavigationStack 内的页面根内容，供列表、表单和自定义页面共用。
    func schedyPageStyle(
        navigationBackground: Visibility = .visible,
        backgroundEdges: Edge.Set = [.horizontal, .bottom]
    ) -> some View {
        modifier(SchedyPageStyle(navigationBackground: navigationBackground, backgroundEdges: backgroundEdges))
    }
}
