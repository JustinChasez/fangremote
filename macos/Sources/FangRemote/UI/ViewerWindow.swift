import AppKit
import WebKit

/// Window hosting the remote machine's web viewer, so no browser is needed.
final class ViewerWindow: NSWindow {}

@MainActor
final class ViewerWindowController: NSObject, NSWindowDelegate, WKNavigationDelegate, WKUIDelegate, WKDownloadDelegate {
    private static var open: [String: ViewerWindowController] = [:]

    private let key: String
    private let url: URL
    private let peerName: String
    private let window: ViewerWindow
    private let webView: WKWebView
    private var titleObservation: NSKeyValueObservation?

    /// Shows the viewer for `url`, reusing its window if one is open. Returns true if it was.
    static func show(url: URL, peerName: String) -> Bool {
        let key = url.absoluteString
        let existing = open[key]
        let controller = existing ?? ViewerWindowController(key: key, url: url, peerName: peerName)
        open[key] = controller
        NSApp.setActivationPolicy(.regular)
        controller.window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        return existing != nil
    }

    private init(key: String, url: URL, peerName: String) {
        self.key = key
        self.url = url
        self.peerName = peerName
        let config = WKWebViewConfiguration()
        config.mediaTypesRequiringUserActionForPlayback = []
        webView = WKWebView(frame: .zero, configuration: config)
        window = ViewerWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1280, height: 800),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        super.init()
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.underPageBackgroundColor = .black
        window.title = peerName
        window.backgroundColor = .black
        window.isReleasedWhenClosed = false
        window.collectionBehavior.insert(.fullScreenPrimary)
        window.contentMinSize = NSSize(width: 480, height: 300)
        window.contentView = webView
        window.initialFirstResponder = webView
        window.delegate = self
        window.center()
        window.setFrameAutosaveName("FangRemote.viewer.\(key)")
        titleObservation = webView.observe(\.title) { [weak self] _, _ in
            MainActor.assumeIsolated {
                guard let self, let title = self.webView.title, !title.isEmpty else { return }
                self.window.title = title
            }
        }
        webView.load(URLRequest(url: url))
    }

    func windowWillClose(_ notification: Notification) {
        // Unload the page so the remote session ends with the window.
        webView.loadHTMLString("", baseURL: nil)
        Self.open[key] = nil
        MainWindowController.hideDockIconIfNoWindows(closing: window)
    }

    private func presentLoadError(_ error: Error) {
        let code = (error as NSError).code
        // 102: WebKit reports a navigation that became a download as "frame load interrupted".
        guard code != NSURLErrorCancelled, code != 102 else { return }
        window.close()
        NonModalAlert.presentError(
            tag: "open-peer-failed",
            title: AppLanguage.t("alert.openFailed", ["name": peerName]),
            summary: AppLanguage.t("alert.checkTailscale"),
            context: "Open remote desktop (\(peerName))",
            rawError: error.localizedDescription,
            status: "peer=\(peerName)"
        )
    }

    // MARK: Navigation

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        presentLoadError(error)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        webView.load(URLRequest(url: url))
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        decisionHandler(action.shouldPerformDownload ? .download : .allow)
    }

    func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse,
                 decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
        decisionHandler(response.canShowMIMEType ? .allow : .download)
    }

    // Links meant for a new tab belong in the user's browser.
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let url = action.request.url, ["http", "https"].contains(url.scheme?.lowercased() ?? "") {
            NSWorkspace.shared.open(url)
        }
        return nil
    }

    // MARK: File transfer

    func webView(_ webView: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping ([URL]?) -> Void) {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = parameters.allowsMultipleSelection
        panel.canChooseDirectories = parameters.allowsDirectories
        panel.beginSheetModal(for: window) { completionHandler($0 == .OK ? panel.urls : nil) }
    }

    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
        download.delegate = self
    }

    func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) {
        download.delegate = self
    }

    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse,
                  suggestedFilename: String, completionHandler: @escaping (URL?) -> Void) {
        completionHandler(Self.downloadDestination(for: suggestedFilename))
    }

    func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
        NSAlert(error: error).beginSheetModal(for: window)
    }

    /// A free path in `folder`; the name comes from the remote machine, so only its last component is used.
    static func downloadDestination(
        for filename: String,
        in folder: URL? = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
    ) -> URL? {
        guard let folder else { return nil }
        var name = (filename as NSString).lastPathComponent
        if ["", ".", "..", "/"].contains(name) { name = "download" }
        let base = (name as NSString).deletingPathExtension
        let ext = (name as NSString).pathExtension
        var candidate = folder.appendingPathComponent(name)
        var n = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = folder.appendingPathComponent(ext.isEmpty ? "\(base) \(n)" : "\(base) \(n).\(ext)")
            n += 1
        }
        return candidate
    }
}
