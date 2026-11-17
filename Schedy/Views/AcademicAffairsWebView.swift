//
//  AcademicAffairsWebView.swift
//  Schedy
//
//  导入流程中的内嵌浏览器：打开教务系统、地址栏、进度条、「导入当前页」抓取课程数据。
//

import SwiftUI
import WebKit

struct AcademicAffairsWebView: View {
    let initialURL: URL
    let academicAffairsType: AcademicAffairsType
    @Binding var urlBarText: String
    @Binding var pendingLoadURL: URL?
    @Binding var requestHTML: Bool
    let isImporting: Bool
    @State private var browserState = BrowserNavigationState()
    @State private var command: BrowserCommand?
    @State private var addressDraft = ""
    @State private var isEditingAddress = false
    @FocusState private var addressIsFocused: Bool
    let onCourseDataReceived: (URL?, Result<String, Error>) -> Void

    var body: some View {
        AcademicAffairsWebViewRepresentable(
            initialURL: initialURL,
            academicAffairsType: academicAffairsType,
            urlBarText: $urlBarText,
            pendingLoadURL: $pendingLoadURL,
            requestHTML: $requestHTML,
            browserState: $browserState,
            command: command,
            onCourseDataReceived: onCourseDataReceived
        )
            .overlay {
                if !hasWebPage && !browserState.isLoading {
                    ContentUnavailableView {
                        Label(String(localized: "browser.empty.title", defaultValue: "Open Your School System"), systemImage: "globe")
                    } description: {
                        Text(String(localized: "browser.empty.description", defaultValue: "Enter your school's website below, then sign in and open your timetable."))
                    } actions: {
                        Button(String(localized: "browser.action.enter_address", defaultValue: "Enter Website Address")) {
                            addressDraft = ""
                            isEditingAddress = true
                        }
                        .buttonStyle(.bordered)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color(uiColor: .systemBackground))
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                browserToolbar
            }
            .onChange(of: addressIsFocused) { _, focused in
                if !focused { isEditingAddress = false }
            }
    }

    private var browserToolbar: some View {
        VStack(spacing: 8) {
            urlBar
            if !isEditingAddress {
                HStack(spacing: 12) {
                    Button { send(.back) } label: {
                        Image(systemName: "chevron.backward").frame(width: 44, height: 44)
                    }
                    .disabled(!browserState.canGoBack || isImporting)
                    .accessibilityLabel(String(localized: "browser.action.back", defaultValue: "Previous Page"))

                    Button { send(.forward) } label: {
                        Image(systemName: "chevron.forward").frame(width: 44, height: 44)
                    }
                    .disabled(!browserState.canGoForward || isImporting)
                    .accessibilityLabel(String(localized: "browser.action.forward", defaultValue: "Next Page"))

                    Spacer(minLength: 8)

                    Button {
                        requestHTML = true
                    } label: {
                        HStack(spacing: 6) {
                            if isImporting {
                                ProgressView().tint(.white)
                            } else {
                                Image(systemName: "square.and.arrow.down")
                            }
                            Text(isImporting
                                 ? String(localized: "browser.action.importing", defaultValue: "Importing…")
                                 : String(localized: "browser.action.import", defaultValue: "Import Timetable"))
                        }
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 6)
                        .frame(minHeight: 32)
                    }
                    .buttonStyle(.borderedProminent)
                    .buttonBorderShape(.capsule)
                    .disabled(isImporting || !hasWebPage)
                }
                .font(.body.weight(.medium))
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 12)
        .padding(.bottom, 8)
        .background(.regularMaterial)
        .overlay(alignment: .top) { Divider().opacity(0.4) }
    }

    private var urlBar: some View {
        HStack(spacing: 8) {
            if isEditingAddress {
                TextField(String(localized: "browser.url.placeholder", defaultValue: "Enter or paste a URL"), text: $addressDraft)
                    .textFieldStyle(.plain)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                    .submitLabel(.go)
                    .focused($addressIsFocused)
                    .onSubmit { tryLoadURL() }
                    .onAppear { addressIsFocused = true }
                    .accessibilityLabel(String(localized: "browser.url.label", defaultValue: "Website Address"))
                Button {
                    addressIsFocused = false
                    isEditingAddress = false
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                        .frame(width: 44, height: 48)
                }
                .accessibilityLabel(String(localized: "common.action.cancel", defaultValue: "Cancel"))
            } else {
                Button {
                    addressDraft = hasWebPage ? urlBarText : ""
                    isEditingAddress = true
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: hasWebPage ? "globe" : "magnifyingglass")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Text(displayAddress)
                            .font(.subheadline)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .foregroundStyle(hasWebPage ? .primary : .secondary)
                    }
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .padding(.leading, 44)
                    .contentShape(Rectangle())
                }
                .accessibilityLabel(String(localized: "browser.url.label", defaultValue: "Website Address"))
                .accessibilityValue(hasWebPage ? urlBarText : "")
                .disabled(isImporting)

                Button { send(browserState.isLoading ? .stop : .reload) } label: {
                    Image(systemName: browserState.isLoading ? "xmark" : "arrow.clockwise")
                        .font(.subheadline.weight(.medium))
                        .frame(width: 44, height: 48)
                }
                .disabled(!hasWebPage || isImporting)
                .accessibilityLabel(browserState.isLoading
                    ? String(localized: "browser.action.stop", defaultValue: "Stop Loading")
                    : String(localized: "browser.action.reload", defaultValue: "Reload Page"))
            }
        }
        .font(.subheadline)
        .buttonStyle(.plain)
        .padding(.leading, isEditingAddress ? 16 : 0)
        .background(SchedyAppearance.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(alignment: .bottomLeading) {
            if browserState.isLoading {
                GeometryReader { geometry in
                    Rectangle()
                        .fill(Color.accentColor)
                        .frame(width: geometry.size.width * max(0.03, min(browserState.progress, 1)), height: 2)
                        .frame(maxHeight: .infinity, alignment: .bottom)
                }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(.primary.opacity(0.06), lineWidth: 0.5)
                .allowsHitTesting(false)
        }
    }

    private var hasWebPage: Bool {
        guard let scheme = URL(string: urlBarText)?.scheme?.lowercased() else { return false }
        return scheme == "http" || scheme == "https"
    }

    private var displayAddress: String {
        guard hasWebPage, let host = URL(string: urlBarText)?.host else {
            return String(localized: "browser.url.placeholder", defaultValue: "Enter or paste a URL")
        }
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }

    private func send(_ action: BrowserCommand.Action) {
        command = BrowserCommand(action: action)
    }

    private func tryLoadURL() {
        guard let url = normalizeURL(from: addressDraft) else { return }
        pendingLoadURL = url
        addressIsFocused = false
        isEditingAddress = false
    }

    private func normalizeURL(from raw: String) -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if let url = URL(string: trimmed), url.scheme != nil { return url }
        return URL(string: "http://" + trimmed)
    }
}

private struct BrowserNavigationState: Equatable {
    var progress: Double = 1
    var isLoading = false
    var canGoBack = false
    var canGoForward = false
}

private struct BrowserCommand {
    enum Action { case back, forward, reload, stop }
    let id = UUID()
    let action: Action
}

private struct AcademicAffairsWebViewRepresentable: UIViewControllerRepresentable {
    let initialURL: URL
    let academicAffairsType: AcademicAffairsType
    @Binding var urlBarText: String
    @Binding var pendingLoadURL: URL?
    @Binding var requestHTML: Bool
    @Binding var browserState: BrowserNavigationState
    let command: BrowserCommand?
    let onCourseDataReceived: (URL?, Result<String, Error>) -> Void

    func makeUIViewController(context: Context) -> AcademicAffairsWebViewController {
        let vc = AcademicAffairsWebViewController(initialURL: initialURL, academicAffairsType: academicAffairsType)
        vc.onCourseDataReceived = onCourseDataReceived
        vc.onHTMLRequestConsumed = { DispatchQueue.main.async { requestHTML = false } }
        vc.onURLChange = { url in
            DispatchQueue.main.async {
                urlBarText = url?.absoluteString ?? ""
            }
        }
        vc.onStateChange = { state in
            DispatchQueue.main.async {
                browserState = state
            }
        }
        return vc
    }

    func updateUIViewController(_ uiViewController: AcademicAffairsWebViewController, context: Context) {
        if let command, context.coordinator.lastCommandID != command.id {
            context.coordinator.lastCommandID = command.id
            uiViewController.perform(command.action)
        }
        if let url = pendingLoadURL {
            if context.coordinator.pendingURL != url {
                context.coordinator.pendingURL = url
                uiViewController.loadURL(url)
            }
            DispatchQueue.main.async { pendingLoadURL = nil }
        } else {
            context.coordinator.pendingURL = nil
        }
        if requestHTML {
            if !context.coordinator.captureRequested {
                context.coordinator.captureRequested = true
                uiViewController.requestHTMLCapture()
            }
        } else {
            context.coordinator.captureRequested = false
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    final class Coordinator {
        var lastCommandID: UUID?
        var pendingURL: URL?
        var captureRequested = false
    }
}

private final class AcademicAffairsWebViewController: UIViewController, WKNavigationDelegate, WKUIDelegate {
    private var webView: WKWebView!
    private let initialURL: URL
    private let academicAffairsType: AcademicAffairsType
    private var navigationObservations: [NSKeyValueObservation] = []
    private var titleObservation: NSKeyValueObservation?
    private var pendingHTMLRequest = false
    private var waitingForInjectedResult = false
    private var originalTitle: String?
    var onCourseDataReceived: ((URL?, Result<String, Error>) -> Void)?
    var onHTMLRequestConsumed: (() -> Void)?
    var onURLChange: ((URL?) -> Void)?
    var onStateChange: ((BrowserNavigationState) -> Void)?

    init(initialURL: URL, academicAffairsType: AcademicAffairsType) {
        self.initialURL = initialURL
        self.academicAffairsType = academicAffairsType
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        let config = WKWebViewConfiguration()
        webView = WKWebView(frame: view.bounds, configuration: config)
        webView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.allowsBackForwardNavigationGestures = true
        view.addSubview(webView)
        navigationObservations = [
            webView.observe(\.estimatedProgress, options: [.new]) { [weak self] _, _ in self?.publishState() },
            webView.observe(\.isLoading, options: [.new]) { [weak self] _, _ in self?.publishState() },
            webView.observe(\.canGoBack, options: [.new]) { [weak self] _, _ in self?.publishState() },
            webView.observe(\.canGoForward, options: [.new]) { [weak self] _, _ in self?.publishState() },
            webView.observe(\.url, options: [.new]) { [weak self] webView, _ in self?.onURLChange?(webView.url) }
        ]
        titleObservation = webView.observe(\.title, options: [.new]) { [weak self] webView, _ in
            self?.handleTitleChange(webView.title)
        }
        // A new WKWebView is already blank; avoid a needless loading state before address entry.
        if initialURL.absoluteString != "about:blank" {
            webView.load(URLRequest(url: initialURL))
        }
    }

    deinit {
        navigationObservations.forEach { $0.invalidate() }
        titleObservation?.invalidate()
    }

    func loadURL(_ url: URL) {
        webView.load(URLRequest(url: url))
    }

    func perform(_ action: BrowserCommand.Action) {
        switch action {
        case .back: webView.goBack()
        case .forward: webView.goForward()
        case .reload: webView.reload()
        case .stop: webView.stopLoading()
        }
    }

    private func publishState() {
        onStateChange?(BrowserNavigationState(
            progress: webView.estimatedProgress,
            isLoading: webView.isLoading,
            canGoBack: webView.canGoBack,
            canGoForward: webView.canGoForward
        ))
    }

    // MARK: - WKNavigationDelegate
    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        decisionHandler(.allow)
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        onURLChange?(webView.url)
    }

    func webView(_ webView: WKWebView, didReceiveServerRedirectForProvisionalNavigation navigation: WKNavigation!) {
        onURLChange?(webView.url)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        onURLChange?(webView.url)
        if pendingHTMLRequest {
            pendingHTMLRequest = false
            captureCourseDataNow()
        }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {}

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {}

    // MARK: - WKUIDelegate
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if navigationAction.targetFrame == nil, navigationAction.request.url != nil {
            webView.load(navigationAction.request)
        }
        return nil
    }

    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping () -> Void) {
        let alert = UIAlertController(title: nil, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .default) { _ in completionHandler() })
        present(alert, animated: true)
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
        let alert = UIAlertController(title: nil, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: String(localized: "common.action.cancel", defaultValue: "Cancel"), style: .cancel) { _ in completionHandler(false) })
        alert.addAction(UIAlertAction(title: String(localized: "common.action.ok", defaultValue: "OK"), style: .default) { _ in completionHandler(true) })
        present(alert, animated: true)
    }

    func webView(_ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String, defaultText: String?, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (String?) -> Void) {
        let alert = UIAlertController(title: nil, message: prompt, preferredStyle: .alert)
        alert.addTextField { textField in
            textField.text = defaultText
        }
        alert.addAction(UIAlertAction(title: String(localized: "common.action.cancel", defaultValue: "Cancel"), style: .cancel) { _ in completionHandler(nil) })
        alert.addAction(UIAlertAction(title: String(localized: "common.action.ok", defaultValue: "OK"), style: .default) { _ in
            completionHandler(alert.textFields?.first?.text)
        })
        present(alert, animated: true)
    }

    // MARK: - Course data capture
    func requestHTMLCapture() {
        onHTMLRequestConsumed?()
        if webView.isLoading {
            pendingHTMLRequest = true
            return
        }
        captureCourseDataNow()
    }

    private func captureCourseDataNow() {
        if academicAffairsType.usesRegexHTMLParser {
            captureHTMLNow()
        } else {
            injectCourseCaptureNow()
        }
    }

    private func captureHTMLNow() {
        captureHTML { [weak self] url, html in
            self?.onCourseDataReceived?(url, .success("HTML_PAGE|" + html))
        }
    }

    private func captureHTML(completion: @escaping (URL?, String) -> Void) {
        let js = """
        (function() {
          var html = document.documentElement ? document.documentElement.outerHTML : "";
          if (html && html.length > 100) return html;
          var body = document.body ? document.body.innerText : "";
          return body ? "<pre>" + body + "</pre>" : html;
        })();
        """
        webView.evaluateJavaScript(js) { [weak self] result, _ in
            let html = (result as? String) ?? ""
            completion(self?.webView.url, html)
        }
    }

    private func injectCourseCaptureNow() {
        guard !waitingForInjectedResult else { return }
        waitingForInjectedResult = true
        originalTitle = webView.title

        let js = AcademicAffairsInjectedCourseParser.providerScript(for: academicAffairsType)
        webView.evaluateJavaScript(js) { [weak self] _, error in
            guard let self else { return }
            if let error {
                self.finishInjectedCapture(.failure(error))
                return
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 15) { [weak self] in
                guard let self, self.waitingForInjectedResult else { return }
                self.finishInjectedCapture(.failure(AcademicAffairsWebViewError.timeout))
            }
        }
    }

    private func handleTitleChange(_ title: String?) {
        guard waitingForInjectedResult, let title else { return }
        if title.hasPrefix("KEBIAO_OK:") {
            let payload = String(title.dropFirst("KEBIAO_OK:".count))
            finishInjectedCapture(.success(payload))
        } else if title.hasPrefix("KEBIAO_ERR:") {
            let message = String(title.dropFirst("KEBIAO_ERR:".count))
            finishInjectedCapture(.failure(AcademicAffairsWebViewError.provider(message)))
        }
    }

    private func finishInjectedCapture(_ result: Result<String, Error>) {
        guard waitingForInjectedResult else { return }
        waitingForInjectedResult = false
        let callback = onCourseDataReceived
        let url = webView.url
        if let originalTitle {
            webView.evaluateJavaScript("document.title = \(Self.javascriptStringLiteral(originalTitle));", completionHandler: nil)
        }
        callback?(url, result)
    }

    private static func javascriptStringLiteral(_ value: String) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: [value]),
              let json = String(data: data, encoding: .utf8),
              json.count >= 2 else {
            return "''"
        }
        return String(json.dropFirst().dropLast())
    }

    func captureWebArchive(completion: @escaping (Data?) -> Void) {
        webView.createWebArchiveData { result in
            completion(try? result.get())
        }
    }
}

private extension AcademicAffairsType {
    var usesRegexHTMLParser: Bool {
        switch self {
        case .qiangZhi, .chaoXing:
            return true
        default:
            return false
        }
    }
}

private enum AcademicAffairsWebViewError: LocalizedError {
    case provider(String)
    case timeout

    var errorDescription: String? {
        switch self {
        case .provider(let message):
            // Script messages are protocol tokens; translate them at the native UI boundary.
            switch message {
            case "请先进入教务系统的课表查询页面后再点击导入":
                return String(localized: "import.school.error.open_timetable", defaultValue: "Open your timetable page in the school system before importing.")
            case "未查询到课程数据", "未能提取到课程数据":
                return String(localized: "import.school.error.no_courses", defaultValue: "No course data was found.")
            case "网络请求失败":
                return String(localized: "import.school.error.network", defaultValue: "The network request failed.")
            case "未查找到强智课表表格", "未查找到URP课表表格", "未能定位南软课表",
                 "未查找到金智课表表格", "未查找到金智教务课表表格", "超星 DOM 需针对不同高校结构微调适配":
                return String(localized: "import.school.error.unsupported_layout", defaultValue: "The timetable could not be found. Open your timetable page and try again. This school's page layout may not be supported yet.")
            default:
                if message.hasPrefix("请求失败 (HTTP ") {
                    let status = String(message.dropFirst("请求失败 (HTTP ".count).dropLast())
                    return String(localized: "import.school.error.http", defaultValue: "Request failed (HTTP \(status)).")
                }
                if message.hasPrefix("数据解析失败 ") {
                    let detail = String(message.dropFirst("数据解析失败 ".count))
                    return String(localized: "import.school.error.parse_failed", defaultValue: "Unable to parse course data: \(detail)")
                }
                return String(localized: "import.school.error.failed", defaultValue: "School system import failed: \(message)")
            }
        case .timeout:
            return String(localized: "import.school.error.timeout", defaultValue: "The import script timed out. Open your timetable page and try again.")
        }
    }
}
